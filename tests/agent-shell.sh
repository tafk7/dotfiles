#!/bin/bash
# Hermetic contract tests for the Layer 0 shell path.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
trap fixture_cleanup EXIT
fixture_init
unset _DOTFILES_ENV_FINGERPRINT _DOTFILES_BASE_ENV _PROFILE_LOADED
unset RIPGREP_CONFIG_PATH

mkdir -p "$HOME"
ln -s "$ROOT/entry/profile.sh" "$HOME/.profile"
ln -s "$ROOT/entry/bash.sh" "$HOME/.bashrc"
ln -s "$ROOT/entry/bash_profile" "$HOME/.bash_profile"
ln -s "$ROOT/entry/zshenv" "$HOME/.zshenv"
ln -s "$ROOT/entry/zsh.sh" "$HOME/.zshrc"
ln -s "$ROOT/entry/zprofile" "$HOME/.zprofile"
mkdir -p "$HOME/.shell.env.d"
printf 'export PATH="$HOME/fragment-bin${PATH:+:$PATH}"\n' > "$HOME/.shell.env.d/10-path.sh"

# Cold startup may populate only the metadata cache. Precreate its parents so
# their directory mtimes cannot mask a write elsewhere in HOME/XDG.
mkdir -p "$XDG_CACHE_HOME/dotfiles/env-v3"
layer_snapshot() {
    {
        find "$TEST_ROOT" -path "$XDG_CACHE_HOME/dotfiles/env-v3" -prune -o -printf '%P\t%y\t%m\t%s\t%T@\n'
        find "$TEST_ROOT" -path "$XDG_CACHE_HOME/dotfiles/env-v3" -prune -o -type f -exec sha256sum {} +
    } | LC_ALL=C sort | sha256sum | awk '{print $1}'
}
state_before="$(layer_snapshot)"

bash_result="$(HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" bash --noprofile --norc -c '
    external_fixture_function() { :; }
    source "$DOTFILES_DIR/entry/bash.sh"
    declare -F external_fixture_function >/dev/null || exit 21
    compgen -A function | grep -E "^(_dotfiles_|reload$|proj$|theme$)" || true
')"
[[ -z "$bash_result" ]] || fail "bash Layer 0 leaked interactive/private functions: $bash_result"
rg_config="$(HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" bash --noprofile --norc -c \
    'source "$DOTFILES_DIR/entry/bash.sh"; printf %s "$RIPGREP_CONFIG_PATH"')"
assert_eq "$rg_config" "$HOME/.ripgreprc" "tracked ripgrep config was not activated"

external_fixture_function() { :; }
export -f external_fixture_function
login_result="$(env -u _DOTFILES_ENV_FINGERPRINT -u _DOTFILES_BASE_ENV -u _PROFILE_LOADED \
    HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" bash -lc '
        declare -F external_fixture_function >/dev/null || exit 21
        compgen -A function | grep -E "^(_dotfiles_|reload$|proj$|theme$)" || true
    ')"
[[ -z "$login_result" ]] || fail "bash -lc leaked Layer 1 functions: $login_result"

zsh_result="$(HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" zsh -dfc '
    external_fixture_function() { : }
    source "$DOTFILES_DIR/entry/zshenv"
    (( $+functions[external_fixture_function] )) || exit 21
    print -rl -- ${(k)functions} | grep -E "^(_dotfiles_|reload$|proj$|theme$)" || true
')"
[[ -z "$zsh_result" ]] || fail "zsh Layer 0 leaked interactive/private functions: $zsh_result"
zsh_login_result="$(env -u _DOTFILES_ENV_FINGERPRINT -u _DOTFILES_BASE_ENV -u _PROFILE_LOADED \
    HOME="$HOME" ZDOTDIR="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" zsh -lc \
    'print -rl -- ${(k)functions} | grep -E "^(_dotfiles_|reload$|proj$|theme$)" || true')"
[[ -z "$zsh_login_result" ]] || fail "zsh -lc leaked Layer 1 functions: $zsh_login_result"

[[ -z "$(HOME="$HOME" PATH="$TEST_SYSTEM_PATH" bash --noprofile --norc -c 'source "$1/entry/bash.sh"; alias' _ "$ROOT")" ]] \
    || fail "bash Layer 0 defined aliases"
[[ -z "$(HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" zsh -dfc \
    'source "$DOTFILES_DIR/entry/zshenv"; alias -L | grep -E "^(ll|theme|proj|cx|cl)=" || true')" ]] \
    || fail "zsh Layer 0 defined interactive aliases"

assert_eq "$(layer_snapshot)" "$state_before" "Layer 0 mutated state outside its metadata cache"
cache_before="$(fixture_snapshot "$XDG_CACHE_HOME")"
HOME="$HOME" PATH="$TEST_SYSTEM_PATH" DOTFILES_DIR="$ROOT" bash --noprofile --norc -c \
    'source "$DOTFILES_DIR/entry/bash.sh"'
assert_eq "$(fixture_snapshot "$XDG_CACHE_HOME")" "$cache_before" "matching Layer 0 mutated its cache"
printf 'agent-shell: ok\n'
