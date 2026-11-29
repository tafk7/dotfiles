#!/bin/bash
# Base-layer machine fragments: every startup-reading shell, sorted after the
# main file, once per shell tree; PATH precedence and hygiene survive reload.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
trap fixture_cleanup EXIT
fixture_init
unset _DOTFILES_ENV_FINGERPRINT _DOTFILES_BASE_ENV _PROFILE_LOADED BASH_ENV
export PATH="$TEST_SYSTEM_PATH"
export ZDOTDIR="$HOME"
for mapping in profile.sh:.profile bash.sh:.bashrc bash_profile:.bash_profile zshenv:.zshenv zprofile:.zprofile; do
    ln -s "$ROOT/entry/${mapping%%:*}" "$HOME/${mapping#*:}"
done

# The ssh-style case exercises the non-interactive .bashrc entry sshd uses,
# without making a connection or relying on how Bash was compiled.
probe() {
    local kind="$1" report="$2"
    case "$kind" in
        bash|bash-login) bash -lc "$report" ;;
        bash-ssh) bash --noprofile --norc -c 'source "$HOME/.bashrc"; eval "$1"' _ "$report" ;;
        zsh) zsh -c "$report" ;;
        zsh-login) zsh -lc "$report" ;;
    esac
}
kinds=(bash-login bash-ssh zsh zsh-login)
if (( $# )); then kinds=("$@"); fi
for kind in "${kinds[@]}"; do
    assert_eq "$(probe "$kind" 'printf %s "${ENV_ORDER:-missing}"')" missing "$kind missing directory"
done
mkdir -p "$HOME/.shell.env.d" "$HOME/fragment bin"
export PATH="$TEST_SYSTEM_PATH:$HOME/fragment bin"
for kind in "${kinds[@]}"; do
    assert_eq "$(probe "$kind" 'printf %s "${ENV_ORDER:-empty}"')" empty "$kind empty directory"
done

printf 'export ENV_ORDER=base\n' > "$HOME/.shell.env"
# Create the later fragment first: directory insertion order must not matter.
printf 'export ENV_ORDER="${ENV_ORDER}:last"\n' > "$HOME/.shell.env.d/90-last.sh"
cat > "$HOME/.shell.env.d/10-first.sh" <<'EOF'
export ENV_ORDER="${ENV_ORDER}:first"
export ENV_LOADS=$(( ${ENV_LOADS:-0} + 1 ))
export PATH="$HOME/fragment bin${PATH:+:$PATH}"
EOF
printf '#!/bin/sh\nexit 0\n' > "$HOME/fragment bin/fragment-tool"
chmod +x "$HOME/fragment bin/fragment-tool"
printf 'export ENV_ORDER=wrong\n' > "$HOME/.shell.env.d/20-ignored.txt"
printf 'export ENV_ORDER=wrong\n' > "$HOME/.shell.env.d/30-unreadable.sh"
chmod 000 "$HOME/.shell.env.d/30-unreadable.sh"
mkdir "$HOME/.shell.env.d/40-directory.sh"
ln -s missing "$HOME/.shell.env.d/50-broken.sh"
mkfifo "$HOME/.shell.env.d/60-pipe.sh"
printf 'export ENV_LINKED=present\n' > "$TEST_ROOT/linked-env"
ln -s "$TEST_ROOT/linked-env" "$HOME/.shell.env.d/70-linked.sh"
# This suite checks steady-cache inheritance; recent same-tick saves have
# separate coverage in env-cache-review.py.
for input in "$HOME/.shell.env" "$HOME"/.shell.env.d/*.sh; do
    [[ ! -f "$input" ]] || touch -d '2001-01-02 UTC' "$input"
done
# Root can read mode 000; CI and normal development run as a non-root user.
if [[ -r "$HOME/.shell.env.d/30-unreadable.sh" ]]; then
    printf 'env-fragments: unreadable-file case skipped (privileged reader)\n'
    rm "$HOME/.shell.env.d/30-unreadable.sh"
fi

for kind in "${kinds[@]}"; do
    assert_eq "$(probe "$kind" 'printf "%s|%s|%s" "$ENV_ORDER" "$ENV_LOADS" "$(command -v fragment-tool)"')" \
        "base:first:last|1|$HOME/fragment bin/fragment-tool" "$kind ordering, filtering and PATH"
    probe "$kind" '
        [[ "$PATH" == "$HOME/fragment bin:"* ]] || exit 10
        [[ "$ENV_LOADS" == 1 ]] || exit 11
        [[ "$ENV_LINKED" == present ]] || exit 17
        inherited="$PATH"
        for child in bash zsh; do
            "$child" -lc '\''
                [[ "$ENV_LOADS" == 1 ]] || exit 12
                [[ "$(command -v fragment-tool)" == "$HOME/fragment bin/fragment-tool" ]] || exit 15
                total=$(printf "%s\n" "$PATH" | tr : "\n" | wc -l)
                unique=$(printf "%s\n" "$PATH" | tr : "\n" | sort -u | wc -l)
                [[ "$total" == "$unique" ]] || exit 16
            '\'' || exit 12
        done
        [[ "$(bash -c '\''printf "%s|%s" "$ENV_LOADS" "$PATH"'\'')" == "1|$inherited" ]] || exit 13
        unset _DOTFILES_ENV_FINGERPRINT _PROFILE_LOADED
        source "$HOME/.profile"
        [[ "$ENV_LOADS" == 2 && "$PATH" == "$inherited" ]] || exit 14
    ' || fail "$kind guard and PATH hygiene (exit $?)"
done

# Fragment discovery must preserve the caller's Zsh option, and implementation
# variables must be removed even when env.sh is sourced directly.
zsh -fc '
    for option in nomatch no_nomatch; do
        setopt "$option"
        unset _DOTFILES_ENV_FINGERPRINT
        source "$DOTFILES_DIR/shell/env.sh"
        [[ "$option" == nomatch && -o nomatch || "$option" == no_nomatch && ! -o nomatch ]] || exit 18
        [[ -z "${_dotfiles_env_fragment+x}${_dotfiles_env_fragments+x}${_dotfiles_env_nomatch+x}" ]] || exit 19
    done
' || fail "Zsh option and implementation-variable cleanup"

# Both reload modes clear the exported guard. Minimal interactive startup
# files isolate the real reload command from unrelated tool initialization.
rm "$HOME/.bashrc"
printf 'source "$HOME/.profile"\n' > "$HOME/.bashrc"
printf 'source "$HOME/.profile"\n' > "$HOME/.zshrc"
for test_shell in bash zsh; do
    "$test_shell" -c '
        source "$HOME/.profile"
        source "$DOTFILES_DIR/shell/tools/general.sh"
        inherited="$PATH"
        reload --soft
        [[ "$ENV_LOADS" == 2 && "$PATH" == "$inherited" ]]
    ' || fail "$test_shell soft reload"
    reloaded="$(printf '%s\n' 'printf "RESULT:%s|%s\n" "$ENV_LOADS" "$PATH"' \
        | "$test_shell" -c 'source "$HOME/.profile"; source "$DOTFILES_DIR/shell/tools/general.sh"; reload')"
    assert_eq "$reloaded" "RESULT:2|$(probe "$test_shell" 'printf %s "$PATH"')" "$test_shell reload"
done

# Verification sees the PATH fragment and still reports all four boundary
# checks clean. Source the actual non-interactive .bashrc entry again.
rm "$HOME/.bashrc"
ln -s "$ROOT/entry/bash.sh" "$HOME/.bashrc"
source "$ROOT/lib/outcomes.sh"
source "$ROOT/lib/verify.sh"
report="$(verify_agent_shell)"
[[ "$(printf '%s\n' "$report" | wc -l)" == 4 ]] || fail "agent verification records: $report"
[[ "$report" != *$'advisory\t'* && "$report" == *'no duplicates'* ]] || fail "agent verification: $report"
printf '%s\n' "$report"
printf 'env-fragments: ok\n'
