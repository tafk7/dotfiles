#!/bin/bash
# Persistent metadata never makes a corrupt cache or a racing edit look fresh.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
fixture_init
trap fixture_cleanup EXIT
export PATH="$TEST_ROOT/bin:$TEST_SYSTEM_PATH"
unset _DOTFILES_ENV_FINGERPRINT _DOTFILES_ENV_LOADED _DOTFILES_BASE_PATH _DOTFILES_ENV_PATH
export CACHE="$XDG_CACHE_HOME/dotfiles/env-v4" CACHE_CALLS="$TEST_ROOT/calls"
export CACHE_PROBE="$TEST_ROOT/probe.sh"
cat > "$CACHE_PROBE" <<'EOF'
source "$DOTFILES_DIR/shell/env.sh"
[[ "$CACHE_VALUE" == "$1" ]] || exit 20
[[ -n "$_DOTFILES_ENV_FINGERPRINT" ]] || exit 21
[[ -z "${BASH_ENV:-}" ]] || exit 22
typeset -f _dotfiles_env_fingerprint >/dev/null && exit 23
typeset -f _dotfiles_env_store >/dev/null && exit 24
exit 0
EOF
for command in stat mkdir touch mv; do
    printf '#!/bin/bash\nprintf "%%s\\n" "%s" >> "$CACHE_CALLS"\nexec /usr/bin/%s "$@"\n' "$command" "$command" > "$TEST_ROOT/bin/$command"
    chmod +x "$TEST_ROOT/bin/$command"
done
probe() {
    local shell="$1" value="$2"
    if [[ "$shell" == bash ]]; then
        bash --noprofile --norc -c 'source "$CACHE_PROBE" "$1"' _ "$value"
    else
        zsh -dfc 'source "$CACHE_PROBE" "$1"' _ "$value"
    fi
}
check_both() { local shell; for shell in bash zsh; do probe "$shell" "$1" || fail "$shell: $2"; done; }

for shell in bash zsh; do
    /bin/rm -rf "$CACHE"
    printf 'export CACHE_VALUE=original\n' > "$HOME/.shell.env"
    # These cases exercise aged references; recent saves have separate tests.
    /usr/bin/touch -d '2001-01-04 UTC' "$HOME/.shell.env"
    probe "$shell" original || fail "$shell initial cache population"
    [[ -f "$CACHE/current" ]] || fail "$shell did not create a persistent index"
    : > "$CACHE_CALLS"
    check_both original 'fresh trees reuse references'
    [[ ! -s "$CACHE_CALLS" ]] || fail "matching cache ran an external command: $(cat "$CACHE_CALLS")"

    # A damaged index must be checked with stat, then repaired. Equal verified
    # inputs still skip composition, including when the cache cannot be written.
    printf 'export CACHE_VALUE=original\nexport CACHE_LOADS=$(( ${CACHE_LOADS:-0} + 1 ))\n' > "$HOME/.shell.env"
    /usr/bin/touch -d '2001-01-05 UTC' "$HOME/.shell.env"
    if [[ "$shell" == bash ]]; then args=(--noprofile --norc -c); else args=(-dfc); fi
    "$shell" "${args[@]}" '
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_LOADS" == 1 ]] || exit 30
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_LOADS" == 1 ]] || exit 31
        printf broken > "$CACHE/current"
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_LOADS" == 1 ]] || exit 32
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_LOADS" == 1 ]] || exit 33
    ' || fail "$shell corrupt index under a matching parent"

    # Deliberately preserving the exact mtime is the freshness limit. An old
    # parent keeps its value; reload or a fresh tree still reads the new input.
    "$shell" "${args[@]}" '
        source "$DOTFILES_DIR/shell/env.sh"
        cp -p "$HOME/.shell.env" "$CACHE.saved"
        printf "export CACHE_VALUE=longer-value" > "$HOME/.shell.env"
        /usr/bin/touch -r "$CACHE.saved" "$HOME/.shell.env"
        for child in bash zsh; do
            if [[ "$child" == bash ]]; then child_args=(--noprofile --norc -c); else child_args=(-dfc); fi
            "$child" "${child_args[@]}" '\''source "$CACHE_PROBE" original'\'' || exit 34
        done
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_VALUE" == original ]] || exit 35
        unset _DOTFILES_ENV_FINGERPRINT
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$CACHE_VALUE" == longer-value ]] || exit 36
        rm "$CACHE.saved"
    ' || fail "$shell exact-mtime edit limit and forced refresh"
    check_both longer-value 'fresh tree reads a same-mtime edit without trailing newline'
    cp -p "$HOME/.shell.env" "$TEST_ROOT/saved"
    printf '\n# binary comment\0\n' >> "$HOME/.shell.env"
    /usr/bin/touch -r "$TEST_ROOT/saved" "$HOME/.shell.env"
    : > "$CACHE_CALLS"
    check_both longer-value 'NUL content does not prevent cache reuse'
    [[ ! -s "$CACHE_CALLS" ]] || fail 'binary comments forced metadata cache writes'
    printf 'export CACHE_VALUE=older\n' > "$TEST_ROOT/older"
    /usr/bin/touch -d '2001-01-02 03:04:05.123456789 UTC' "$TEST_ROOT/older"
    cp -p "$TEST_ROOT/older" "$HOME/.shell.env"
    check_both older 'cp -p replacement with an older mtime'
    printf 'export CACHE_VALUE=older\n# \303\245\n' > "$HOME/.shell.env"
    /usr/bin/touch -d '2001-01-03 UTC' "$HOME/.shell.env"
    check_both older 'byte length under a multibyte locale'
    : > "$CACHE_CALLS"
    check_both older 'multibyte cache reuse'
    [[ ! -s "$CACHE_CALLS" ]] || fail 'multibyte input did not reuse references'

    # A matching inherited fingerprint cannot excuse an invalid index.
    for damage in corrupt foreign version outside symlink missing missing-ref extra nul truncated; do
        case "$damage" in
            corrupt) printf 'partial' > "$CACHE/current" ;;
            foreign) printf 'foreign\0' > "$CACHE/current" ;;
            version) sed -i 's/^v4|/v3|/' "$CACHE/current" ;;
            outside)
                python3 - "$CACHE/current" "$TEST_ROOT/saved" <<'PY'
import pathlib, re, sys
index = pathlib.Path(sys.argv[1])
data, count = re.subn(rb'ref\.-?\d+\.\d+\.[A-Za-z0-9]+\.\d+\|',
                      sys.argv[2].encode() + b'|', index.read_bytes(), count=1)
assert count == 1
index.write_bytes(data)
PY
                ;;
            symlink)
                cp "$CACHE/current" "$TEST_ROOT/foreign-index"
                rm "$CACHE/current"
                ln -s "$TEST_ROOT/foreign-index" "$CACHE/current"
                ;;
            missing) rm "$CACHE/current" ;;
            missing-ref|extra)
                python3 - "$CACHE/current" "$damage" <<'PY'
import pathlib, re, sys
index = pathlib.Path(sys.argv[1])
data = index.read_bytes()
reference = re.search(rb'ref\.-?\d+\.\d+\.[A-Za-z0-9]+\.\d+\|', data).group()[:-1]
if sys.argv[2] == 'extra':
    index.write_bytes(data + reference + b'|')
else:
    (index.parent / reference.decode()).unlink()
PY
                ;;
            nul) printf '\0' >> "$CACHE/current" ;;
            truncated) truncate -s -1 "$CACHE/current" ;;
        esac
        : > "$CACHE_CALLS"
        check_both older "$damage index recovery"
        [[ -s "$CACHE_CALLS" ]] || fail "$damage index did not recompute"
        : > "$CACHE_CALLS"
        check_both older "$damage index steady state"
        [[ ! -s "$CACHE_CALLS" ]] || fail "$damage index was not repaired"
    done
    printf '%s cache validation: ok\n' "$shell"
done

# Concurrent initial writers publish complete snapshots with immutable refs.
/bin/rm -rf "$CACHE"
pids=()
for n in {1..12}; do
    if (( n % 2 )); then shell=bash; else shell=zsh; fi
    probe "$shell" older > "$TEST_ROOT/writer-$n.log" 2>&1 &
    pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid" || fail "concurrent writer $pid"; done
: > "$CACHE_CALLS"
check_both older 'concurrent publication'
[[ ! -s "$CACHE_CALLS" ]] || fail 'concurrent publication left an invalid cache'
printf 'concurrent cache writers: ok\n'

# Pause stat after capture, edit, then publish. Copying the *live* timestamp
# would label the old metadata with the new mtime and permit a false skip.
cat > "$TEST_ROOT/bin/stat" <<'EOF'
#!/bin/bash
captured=$(/usr/bin/stat "$@") || exit
if [[ -n "${CACHE_PAUSE:-}" ]]; then
    : > "$CACHE_PAUSE/captured"
    for n in {1..500}; do
        [[ ! -e "$CACHE_PAUSE/release" ]] || break
        /usr/bin/sleep 0.01
    done
    [[ -e "$CACHE_PAUSE/release" ]] || exit 90
fi
printf '%s\n' "$captured"
EOF
chmod +x "$TEST_ROOT/bin/stat"
for shell in bash zsh; do
    /bin/rm -rf "$CACHE"
    mkdir -p "$TEST_ROOT/pause"
    rm -f "$TEST_ROOT/pause/captured" "$TEST_ROOT/pause/release"
    printf 'export CACHE_VALUE=race-one\n' > "$HOME/.shell.env"
    /usr/bin/touch -d '2001-01-04 UTC' "$HOME/.shell.env"
    CACHE_PAUSE="$TEST_ROOT/pause" probe "$shell" race-two > "$TEST_ROOT/race.log" 2>&1 &
    pid=$!
    for n in {1..500}; do
        [[ ! -e "$TEST_ROOT/pause/captured" ]] || break
        sleep 0.01
    done
    [[ -e "$TEST_ROOT/pause/captured" ]] || fail 'stat did not reach capture barrier'
    printf 'export CACHE_VALUE=race-two\n' > "$HOME/.shell.env"
    touch -d '2030-01-02 03:04:05.987654321 UTC' "$HOME/.shell.env"
    : > "$TEST_ROOT/pause/release"
    wait "$pid" || fail "$shell capture/publication race"
    # The value has the same size; only the captured nanosecond mtime catches it.
    if [[ "$shell" == bash ]]; then args=(--noprofile --norc -c); else args=(-dfc); fi
    "$shell" "${args[@]}" 'source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_cache_hit" == 0 ]]' \
        || fail "$shell marked an edit after capture as current"
    check_both race-two 'edit between capture and publication'
    printf '%s capture race: ok\n' "$shell"
done

# Index framing preserves arbitrary input names without interpreting them.
mkdir -p "$HOME/.shell.env.d"
odd_name="$HOME/.shell.env.d/10-odd|"$'\n'"name.sh"
printf '# an input with delimiters in its filename\n' > "$odd_name"
/usr/bin/touch -d '2001-01-04 UTC' "$odd_name"
check_both race-two 'delimited input names'
: > "$CACHE_CALLS"
check_both race-two 'delimited input name cache reuse'
[[ ! -s "$CACHE_CALLS" ]] || fail 'delimited input name did not reuse references'

# Read-only audit discovery never repairs the index or sources the input.
printf 'broken' > "$CACHE/current"
before="$(sha256sum "$CACHE/current")"
bash --noprofile --norc -c 'source "$DOTFILES_DIR/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint' || fail 'read-only metadata discovery'
[[ "$(sha256sum "$CACHE/current")" == "$before" ]] || fail 'metadata audit wrote the cache'

# Trace only the environment layer: unrelated login and runtime hooks can fork.
check_both race-two 'prepare matching trace cache'
if command -v strace >/dev/null 2>&1; then
    for shell in bash zsh; do
        if [[ "$shell" == bash ]]; then args=(--noprofile --norc -c); else args=(-dfc); fi
        strace -f -e trace=process -o "$TEST_ROOT/trace" "$shell" "${args[@]}" \
            'source "$DOTFILES_DIR/shell/env.sh"; source "$DOTFILES_DIR/shell/env.sh"' || fail "$shell matching trace"
        [[ "$(grep -c 'execve(' "$TEST_ROOT/trace")" == 1 ]] || fail "$shell matching path execs"
        if grep -qE '(clone|clone3|fork|vfork)\(' "$TEST_ROOT/trace"; then fail "$shell matching path forks"; fi
    done
else
    printf 'SKIP: matching-path exec/fork trace (strace unavailable)\n'
fi
python3 "$ROOT/tests/env-cache-review.py"
printf 'env-cache: ok\n'
