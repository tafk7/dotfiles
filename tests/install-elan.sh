#!/bin/bash
# The elan installer is pinned, staged and safe to adopt without replacing
# existing settings or project toolchains. Everything here is offline.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
trap fixture_cleanup EXIT
fixture_init
export PATH="$TEST_ROOT/bin:$TEST_SYSTEM_PATH" NO_COLOR=1
export ELAN_CALLS="$TEST_ROOT/elan-calls" ELAN_ARCHIVE="$TEST_ROOT/elan.tar.gz"
export DOTFILES_VERSIONS_LOCK="$TEST_ROOT/versions.lock"
cp "$ROOT/versions.lock" "$DOTFILES_VERSIONS_LOCK"
version="$(awk -F '\t' '$1 == "elan" {sub(/^v/, "", $3); print $3; exit}' "$DOTFILES_VERSIONS_LOCK")"
[[ -n "$version" ]] || fail "elan has no pin"
mkdir -p "$TEST_ROOT/archive"
cat > "$TEST_ROOT/archive/elan-init" <<'EOF'
#!/bin/bash
set -eu
printf '%s\n' "$*" >> "$ELAN_CALLS"
[[ "$*" == '-y --no-modify-path --default-toolchain none' ]] || exit 1
mkdir -p "$ELAN_HOME/bin"
printf '#!/bin/sh\necho "elan %s"\n' "$FAKE_ELAN_VERSION" > "$ELAN_HOME/bin/elan"
chmod +x "$ELAN_HOME/bin/elan"
for name in lean lake leanc; do ln -s elan "$ELAN_HOME/bin/$name"; done
[[ "${FAIL_ELAN:-0}" == 0 ]]
EOF
chmod +x "$TEST_ROOT/archive/elan-init"
tar -czf "$ELAN_ARCHIVE" -C "$TEST_ROOT/archive" elan-init
digest="$(sha256sum "$ELAN_ARCHIVE" | cut -d ' ' -f1)"
awk -F '\t' -v OFS='\t' -v digest="$digest" '$1 == "elan" {$6=digest} {print}' \
    "$DOTFILES_VERSIONS_LOCK" > "$TEST_ROOT/new.lock"
mv "$TEST_ROOT/new.lock" "$DOTFILES_VERSIONS_LOCK"
export FAKE_ELAN_VERSION="$version"
cat > "$TEST_ROOT/bin/curl" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" >> "$TEST_ROOT/curl-calls"
while (( $# )); do
    if [[ "$1" == --output ]]; then dest="$2"; shift; fi
    shift
done
cp "$ELAN_ARCHIVE" "$dest"
EOF
chmod +x "$TEST_ROOT/bin/curl"
export TEST_ROOT
source "$ROOT/lib/install.sh"
source "$ROOT/lib/profile.sh"
profile_reset
PROFILE[tier]=bash
profile_save
profile_before="$(sha256sum "$DOTFILES_PROFILE_FILE" | cut -d ' ' -f1)"
# The clean-install scenario starts with a bash-tier profile. --only narrows
# that profile, so a one-off work-tier setup selects elan and preserves it.
# Fail if the component-only install attempts any host package mutation.
for command in sudo apt-get; do
    cat > "$TEST_ROOT/bin/$command" <<'EOF'
#!/bin/sh
echo 'Unexpected package mutation in component-only elan install' >&2
exit 97
EOF
    chmod +x "$TEST_ROOT/bin/$command"
done
DOTFILES_KEEP_PROFILE=1 "$ROOT/setup.sh" --work --only elan > "$TEST_ROOT/setup-elan.log" 2>&1 \
    || fail "one-off elan setup failed: $(<"$TEST_ROOT/setup-elan.log")"
assert_eq "$(sha256sum "$DOTFILES_PROFILE_FILE" | cut -d ' ' -f1)" "$profile_before" "one-off setup preserves bash profile"
[[ -x "$HOME/.elan/bin/elan" && -x "$HOME/.elan/bin/lake" ]] || fail "elan commands not installed"
grep -q "releases/download/v$version/elan-.*-unknown-linux-gnu.tar.gz" "$TEST_ROOT/curl-calls" || fail "download was not pinned"
obs="$($ROOT/installers/install-elan.sh --observe)"
[[ "$obs" == *owner=dotfiles* && "$obs" == *"identity=version:$version"* && "$obs" == *companions=ok* ]] || fail "elan observation: $obs"
run_installer elan >/dev/null
assert_eq "$(wc -l < "$ELAN_CALLS")" 1 "an owned elan at the pin is reused"

# Adoption keeps the old installation until explicitly requested, then moves
# only bin/. Existing toolchains and settings must survive both paths.
ledger_record elan yes unknown present - "$HOME/.elan/bin/elan" test
mkdir -p "$HOME/.elan/toolchains/existing"
printf 'keep\n' > "$HOME/.elan/toolchains/existing/data"
printf 'default_toolchain = "existing"\n' > "$HOME/.elan/settings.toml"
printf '#!/bin/sh\necho "elan 0.0.1"\n' > "$HOME/.elan/bin/elan"
before="$(fixture_snapshot "$HOME/.elan")"
run_installer elan >/dev/null
assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "an unowned elan is preserved"
FORCE_REINSTALL=true run_installer elan >/dev/null
assert_eq "$(<"$HOME/.elan/settings.toml")/$(<"$HOME/.elan/toolchains/existing/data")" 'default_toolchain = "existing"/keep' "adoption preserves settings and toolchains"
assert_eq "$(wc -l < "$ELAN_CALLS")" 2 "explicit adoption installs the pin"

# Adoption and forced updates must never downgrade a newer installation.
IFS=. read -r major minor patch <<< "$version"
for newer in "$major.$((minor + 10)).0" "$major.$minor.$((patch + 1))" "$((major + 1)).0.0"; do
    printf '#!/bin/sh\necho "elan %s"\n' "$newer" > "$HOME/.elan/bin/elan"
    for mode in unknown:force dotfiles:normal dotfiles:force; do
        ledger_record elan yes "${mode%:*}" present - "$HOME/.elan/bin/elan" test
        before="$(fixture_snapshot "$HOME/.elan")"
        args=()
        [[ "${mode#*:}" != force ]] || args+=(--force)
        status=0
        "$ROOT/installers/install-elan.sh" "${args[@]}" > "$TEST_ROOT/downgrade.log" 2>&1 || status=$?
        if [[ "$mode" == dotfiles:normal ]]; then
            assert_eq "$status" 2 "owned newer elan skips a normal update"
            grep -q "elan $newer is newer than the pin $version; kept" "$TEST_ROOT/downgrade.log" \
                || fail "missing newer-version warning: $(<"$TEST_ROOT/downgrade.log")"
        else
            assert_eq "$status" 1 "forced downgrade is refused"
            grep -q "Refusing to downgrade elan $newer to $version" "$TEST_ROOT/downgrade.log" \
                || fail "missing downgrade refusal: $(<"$TEST_ROOT/downgrade.log")"
        fi
        assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "downgrade refusal preserves elan"
        assert_eq "$(wc -l < "$ELAN_CALLS")" 2 "downgrade refusal never runs the installer"
    done
done

# A documented self-update must not turn normal setup/apply into failures.
PROFILE[tier]=work
profile_save
before="$(fixture_snapshot "$HOME/.elan")"
for operation in setup upgrade apply; do
    case "$operation" in
        setup) command=("$ROOT/setup.sh" --work --only elan) ;;
        upgrade) command=("$ROOT/setup.sh" --work --only elan --upgrade) ;;
        apply) command=("$ROOT/bin/dotfiles" apply --only elan) ;;
    esac
    "${command[@]}" > "$TEST_ROOT/self-update-$operation.log" 2>&1 \
        || fail "$operation failed after elan self-update: $(<"$TEST_ROOT/self-update-$operation.log")"
    assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "$operation preserves newer elan"
    assert_eq "$(wc -l < "$ELAN_CALLS")" 2 "$operation never runs a downgrade installer"
done

# An owned version off the pin converges. Failures before publication leave
# every byte of the existing install in place.
printf '#!/bin/sh\necho "elan 0.0.1"\n' > "$HOME/.elan/bin/elan"
run_installer elan >/dev/null
assert_eq "$(wc -l < "$ELAN_CALLS")" 3 "owned elan moves with the pin"
before="$(fixture_snapshot "$HOME/.elan")"
if FAIL_ELAN=1 "$ROOT/installers/install-elan.sh" --force >/dev/null 2>&1; then fail "failed installer succeeded"; fi
assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "failed update preserves elan"
if FAKE_ELAN_VERSION=0.0.2 "$ROOT/installers/install-elan.sh" --force >/dev/null 2>&1; then fail "wrong version succeeded"; fi
assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "wrong-version update preserves elan"
printf 'corrupt\n' >> "$ELAN_ARCHIVE"
calls="$(wc -l < "$ELAN_CALLS")"
if "$ROOT/installers/install-elan.sh" --force > "$TEST_ROOT/checksum.log" 2>&1; then fail "wrong checksum succeeded"; fi
grep -q 'Checksum mismatch' "$TEST_ROOT/checksum.log" || fail "missing checksum error"
assert_eq "$(wc -l < "$ELAN_CALLS")" "$calls" "an unverified installer never runs"
assert_eq "$(fixture_snapshot "$HOME/.elan")" "$before" "checksum failure preserves elan"

# The real login entries, with no inherited PATH or DOTFILES_DIR.
for mapping in profile.sh:.profile bash.sh:.bashrc bash_profile:.bash_profile zshenv:.zshenv zprofile:.zprofile; do
    ln -s "$ROOT/entry/${mapping%%:*}" "$HOME/${mapping#*:}"
done
for shell in bash zsh; do
    path="$(env -i HOME="$HOME" USER="${USER:-test}" LOGNAME="${LOGNAME:-test}" SHELL="/bin/$shell" TERM=xterm \
        "$shell" -lc 'command -v lake')"
    assert_eq "$path" "$HOME/.elan/bin/lake" "$shell clean login PATH"
done
printf 'install-elan: ok\n'
