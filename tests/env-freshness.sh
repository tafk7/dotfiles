#!/bin/bash
# Changed environment inputs reach children of an old parent, across shells.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
trap fixture_cleanup EXIT
fixture_init
unset _DOTFILES_ENV_LOADED _DOTFILES_ENV_FINGERPRINT _DOTFILES_BASE_PATH _DOTFILES_ENV_PATH
unset _DOTFILES_BASE_ENV _PROFILE_LOADED BASH_ENV
export PATH="$TEST_SYSTEM_PATH" ZDOTDIR="$HOME"
for mapping in profile.sh:.profile bash.sh:.bashrc bash_profile:.bash_profile zshenv:.zshenv zprofile:.zprofile; do
    ln -s "$ROOT/entry/${mapping%%:*}" "$HOME/${mapping#*:}"
done
mkdir -p "$HOME/.shell.env.d" "$HOME/harness bin"
export FRESHNESS_CHILD="$TEST_ROOT/child.sh"
cat > "$FRESHNESS_CHILD" <<'EOF'
[[ "$ENV_LOADS" == "$EXPECTED_LOADS" && "$FRESHNESS_VALUE" == "$EXPECTED_VALUE" ]] || exit 20
[[ -z "${BASH_ENV:-}" ]] || exit 22
if [[ -n "${EXPECTED_HARNESS:-}" ]]; then
    [[ "$PATH" == "$HOME/harness bin:"* ]] || exit 23
fi
total=$(printf '%s\n' "$PATH" | tr : '\n' | wc -l)
unique=$(printf '%s\n' "$PATH" | tr : '\n' | sort -u | wc -l)
[[ "$total" == "$unique" ]] || exit 24
EOF
export FRESHNESS_NESTED="$TEST_ROOT/nested.sh"
cat > "$FRESHNESS_NESTED" <<'EOF'
unset _DOTFILES_ENV_FINGERPRINT _PROFILE_LOADED
source "$HOME/.profile"
export EXPECTED_LOADS=$(( EXPECTED_LOADS + 1 ))
source "$FRESHNESS_CHILD" || exit
if (( $1 )); then
    bash -lc 'source "$FRESHNESS_NESTED" "$1"' _ "$(( $1 - 1 ))" || exit
fi
EOF
for parent in bash zsh; do
    printf 'export FRESHNESS_VALUE=old\nexport ENV_LOADS=$(( ${ENV_LOADS:-0} + 1 ))\n' > "$HOME/.shell.env"
    touch -d '2001-01-02 UTC' "$HOME/.shell.env"
    rm -f "$HOME/.shell.env.d/10-new.sh"
    "$parent" -c '
        source "$HOME/.profile"
        export EXPECTED_LOADS=1 EXPECTED_VALUE=old
        for child in bash zsh; do "$child" -lc '\''source "$FRESHNESS_CHILD"'\'' || exit; done
        # Distinct aged mtimes isolate this steady-cache skip/refresh test.
        # Recent same-tick saves are covered in env-cache-review.py.
        printf "export FRESHNESS_VALUE=new-value\nexport ENV_LOADS=\$(( \${ENV_LOADS:-0} + 1 ))\n" > "$HOME/.shell.env"
        touch -d "2001-01-03 UTC" "$HOME/.shell.env"
        export EXPECTED_LOADS=2 EXPECTED_VALUE=new-value
        for child in bash zsh; do "$child" -lc '\''source "$FRESHNESS_CHILD"'\'' || exit; done
        [[ "$FRESHNESS_VALUE" == old && "$ENV_LOADS" == 1 ]] || exit 25
        printf "export PATH=\"\$HOME/fragment-bin:\$PATH\"\nexport FRESHNESS_VALUE=fragment\n" > "$HOME/.shell.env.d/10-new.sh"
        touch -d "2001-01-04 UTC" "$HOME/.shell.env.d/10-new.sh"
        export EXPECTED_VALUE=fragment EXPECTED_HARNESS=1
        export PATH="$HOME/harness bin:$PATH"
        for child in bash zsh; do "$child" -lc '\''source "$FRESHNESS_CHILD"'\'' || exit; done
        # Every nested refresh rebuilds the layer, and retains the harness.
        for n in 1 2 3 4 5 6; do
            unset _DOTFILES_ENV_FINGERPRINT _PROFILE_LOADED
            source "$HOME/.profile"
        done
        export EXPECTED_LOADS=7
        source "$FRESHNESS_CHILD" || exit
        for child in bash zsh; do "$child" -lc '\''source "$FRESHNESS_CHILD"'\'' || exit; done
        for child in bash zsh; do "$child" -lc '\''source "$FRESHNESS_NESTED" 8'\'' || exit; done
        # Removing a fragment retires its PATH contribution. Its other exports
        # deliberately persist until a fresh environment.
        rm "$HOME/.shell.env.d/10-new.sh"
        bash -lc '\''[[ ":$PATH:" != *":$HOME/fragment-bin:"* && "$ENV_LOADS" == 8 ]]'\'' || exit
    ' || fail "$parent parent freshness, nesting and harness PATH"
done

# Migration: the old guard alone never skips the new environment layer.
_DOTFILES_ENV_LOADED=1 _DOTFILES_ENV_FINGERPRINT='' bash -lc \
    '[[ "$ENV_LOADS" == 1 && -n "$_DOTFILES_ENV_FINGERPRINT" ]]' \
    || fail 'migration from the old exported guard'

# Read-only discovery handles Git refs without spawning Git; a cache miss
# batches metadata, follows targets, and notices same-size mtime changes.
mkdir -p "$TEST_ROOT/repo/.git/refs/heads" "$TEST_ROOT/repo/shell"
cp "$ROOT/shell/env-cache.sh" "$TEST_ROOT/repo/shell/env-cache.sh"
printf 'ref: refs/heads/main\n' > "$TEST_ROOT/repo/.git/HEAD"
printf '%040d\n' 1 > "$TEST_ROOT/repo/.git/refs/heads/main"
printf '#!/bin/sh\nprintf "call\\n" >> "$STAT_CALLS"\nexec /usr/bin/stat "$@"\n' > "$TEST_ROOT/bin/stat"
chmod +x "$TEST_ROOT/bin/stat"
export STAT_CALLS="$TEST_ROOT/stat-calls"
export TEST_ROOT
rm "$HOME/.shell.env"
for shell in bash zsh; do
    printf 'ref: refs/heads/main\n' > "$TEST_ROOT/repo/.git/HEAD"
    printf '%040d\n' 1 > "$TEST_ROOT/repo/.git/refs/heads/main"
    if [[ "$shell" == bash ]]; then args=(--noprofile --norc -c); else args=(-dfc); fi
    "$shell" "${args[@]}" '
        export DOTFILES_DIR="$TEST_ROOT/repo" PATH="$TEST_ROOT/bin:/usr/bin:/bin"
        source "$1/shell/env-fingerprint.sh"
        _dotfiles_env_fingerprint
        [[ ! -e "$STAT_CALLS" ]] || exit 80
        previous="$_dotfiles_env_current"
        printf "%040d\n" 2 > "$DOTFILES_DIR/.git/refs/heads/main"
        _dotfiles_env_fingerprint
        [[ "$previous" != "$_dotfiles_env_current" ]] || exit 81
        printf "export EDITOR=one\n" > "$HOME/.shell.env"
        printf "export PAGER=one\n" > "$HOME/.shell.env.d/10-stat.sh"
        _dotfiles_env_fingerprint
        [[ "$(wc -l < "$STAT_CALLS")" == 1 ]] || exit 82
        previous="$_dotfiles_env_current"
        touch -d "2030-01-02 UTC" "$HOME/.shell.env"
        _dotfiles_env_fingerprint
        [[ "$previous" != "$_dotfiles_env_current" ]] || exit 83
        # Both shells produce exactly the same fingerprint.
        export EXPECTED_FINGERPRINT="$_dotfiles_env_current"
        for other in bash zsh; do
            if [[ "$other" == bash ]]; then args=(-c); else args=(-dfc); fi
            "$other" "${args[@]}" '\''source "$1/shell/env-fingerprint.sh"; _dotfiles_env_fingerprint; [[ "$_dotfiles_env_current" == "$EXPECTED_FINGERPRINT" ]]'\'' _ "$1" || exit 84
        done
        printf "%040d refs/heads/main\n" 2 > "$DOTFILES_DIR/.git/packed-refs"
        rm "$DOTFILES_DIR/.git/refs/heads/main"
        _dotfiles_env_fingerprint
        [[ "$_dotfiles_env_current" == "$EXPECTED_FINGERPRINT" ]] || exit 85
        printf "%040d\n" 2 > "$DOTFILES_DIR/.git/HEAD"
        _dotfiles_env_fingerprint
        [[ "$_dotfiles_env_current" == "$EXPECTED_FINGERPRINT" ]] || exit 86
        rm "$HOME/.shell.env" "$HOME/.shell.env.d/10-stat.sh" "$STAT_CALLS"
    ' _ "$ROOT" || fail "$shell metadata fingerprint (exit $?)"
done
printf 'env-freshness: ok\n'
