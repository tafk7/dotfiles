#!/bin/bash
# dotfiles verify: sections built from outcome records, the exit status per
# class (convergence 1, incomplete 3, health 2), and -v.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
trap 'pkill -P $$ 2>/dev/null || true; fixture_cleanup' EXIT
# What verify reports depends on the machine: nothing of the caller's session
# or of the host's own tools may reach it.
fixture_clean_environment
fixture_init
unset DOTFILES_OPERATION
export NO_COLOR=1 DOTFILES_TEST_PLATFORM=ubuntu DOTFILES_TEST_ARCH=x86_64 DOTFILES_TEST_OS_VERSION=24.04
export DOTFILES_TEST_SYSTEMD_RUNNING=0 DOTFILES_OPERATION_WAIT=1
# Nothing here may consult the host's packages.
printf '#!/bin/sh\nexit 1\n' > "$TEST_ROOT/bin/dpkg-query"
chmod +x "$TEST_ROOT/bin/dpkg-query"
system_path="$(fixture_system_path)" || exit 1
export PATH="$TEST_ROOT/bin:$system_path"

verify() {
    local rc=0
    VERIFY_OUTPUT="$("$ROOT/bin/dotfiles" verify "$@" 2>&1)" || rc=$?
    VERIFY_RC="$rc"
}

"$ROOT/setup.sh" --config --no-hooks --no-theme >/dev/null 2>&1 \
    || fail "fixture setup failed"
verify
assert_eq "$VERIFY_RC" 0 "a converged config-tier machine: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" != *"  ok "* ]] || fail "passing checks shown without -v"
verify -v
[[ "$VERIFY_OUTPUT" == *$'Configs\n'*"  ok   $HOME/.bashrc"* ]] || fail "-v did not list passing checks: $VERIFY_OUTPUT"
# The checks bin/verify used to make on its own: identity (a note), the hook
# (skipped under no-hooks), EDITOR's single source, and the agent shell.
[[ "$VERIFY_OUTPUT" == *$'Git\n'"  note user: not configured; commits are refused (run: git profile add NAME --default)"$'\n'"  ok   pre-commit hook: skipped (no-hooks)"* ]] \
    || fail "Git section: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" == *"  ok   EDITOR: set only in shell/env.sh"* ]] || fail "EDITOR check: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" == *$'Agent shell\n'"  ok   functions: "*"  ok   aliases: none"*"  ok   BASH_ENV: unset"*"  ok   PATH: "* ]] \
    || fail "Agent shell section: $VERIFY_OUTPUT"

# --tier checks a tier's components in place of the profile's, and an unknown
# tier or option is a usage error before any check runs.
verify --tier bash
assert_eq "$VERIFY_RC" 1 "the bash tier on a config-tier machine"
[[ "$VERIFY_OUTPUT" == *"fix  ripgrep: missing"* ]] || fail "--tier bash did not expect its tools: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" != *wsl2-ssh-agent* ]] || fail "--tier bash on native Ubuntu expected the WSL-only bridge: $VERIFY_OUTPUT"
verify --tier=config
assert_eq "$VERIFY_RC" 0 "--tier=config: $VERIFY_OUTPUT"
for bad in "--tier bogus" "--tier" "--bogus" "--editor-plugins"; do
    # shellcheck disable=SC2086
    verify $bad
    assert_eq "$VERIFY_RC" 64 "verify $bad"
done

# A capability option expects its components; one that cannot apply here
# needs the operator. Azure's CLI has no Ubuntu 26.04 packages.
DOTFILES_TEST_OS_VERSION=26.04 verify
[[ "$VERIFY_OUTPUT" != *azure* ]] || fail "azure-cli checked without being asked for: $VERIFY_OUTPUT"
DOTFILES_TEST_OS_VERSION=26.04 verify --azure
assert_eq "$VERIFY_RC" 2 "an inapplicable requested capability: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" == *"warn azure-cli: requested, but it cannot apply here"* ]] || fail "--azure: $VERIFY_OUTPUT"

# --all also looks at what the profile does not select: missing ones are
# notes, not work for setup.
verify --all
[[ "$VERIFY_RC" != 1 ]] || fail "--all made unselected components setup's work: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" == *"note bat: not installed (not selected here)"* ]] || fail "--all: $VERIFY_OUTPUT"

# On WSL, the clipboard commands setup installs are checked.
WSL_DISTRO_NAME=Ubuntu verify
assert_eq "$VERIFY_RC" 1 "WSL without clipboard commands"
[[ "$VERIFY_OUTPUT" == *$'WSL\n'"  fix  clipboard: "* ]] || fail "WSL clipboard: $VERIFY_OUTPUT"
# The fixture was set up as native Linux. WSL also needs its managed SSH
# defaults before it can be considered converged.
[[ "$VERIFY_OUTPUT" == *"$HOME/.ssh/config.d/20-wsl.conf: missing"* ]] || fail "WSL SSH config: $VERIFY_OUTPUT"
mkdir -p "$HOME/.ssh/config.d"
ln -s "$ROOT/configs/ssh_config_wsl" "$HOME/.ssh/config.d/20-wsl.conf"
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\n' > "$HOME/.local/bin/pbcopy"
chmod +x "$HOME/.local/bin/pbcopy"
WSL_DISTRO_NAME=Ubuntu verify
assert_eq "$VERIFY_RC" 0 "WSL with clipboard commands: $VERIFY_OUTPUT"
rm "$HOME/.local/bin/pbcopy"

# A missing config is work for setup: exit 1.
rm "$HOME/.editorconfig"
verify
assert_eq "$VERIFY_RC" 1 "missing config"
[[ "$VERIFY_OUTPUT" == *"fix  $HOME/.editorconfig: missing"* ]] || fail "missing config not reported: $VERIFY_OUTPUT"
ln -s "$ROOT/configs/editorconfig" "$HOME/.editorconfig"

# Tailscale that setup cannot finish (not connected) needs the operator: exit 2.
printf '#!/bin/sh\nexit 1\n' > "$TEST_ROOT/bin/tailscale"
chmod +x "$TEST_ROOT/bin/tailscale"
"$ROOT/bin/dotfiles" profile --add tail --no-apply >/dev/null
verify
assert_eq "$VERIFY_RC" 2 "health finding: $VERIFY_OUTPUT"
[[ "$VERIFY_OUTPUT" == *"note tailscale: satisfied by an external install at $TEST_ROOT/bin/tailscale"* ]] \
    || fail "an external install was not an advisory: $VERIFY_OUTPUT"

# A check that cannot be made outranks a health finding: exit 3.
ledger="$XDG_STATE_HOME/dotfiles/components.tsv"
cp "$ledger" "$TEST_ROOT/ledger"
printf 'not a ledger\n' > "$ledger"
verify
assert_eq "$VERIFY_RC" 3 "incomplete check: $VERIFY_OUTPUT"
cp "$TEST_ROOT/ledger" "$ledger"

# Convergence outranks everything: exit 1.
rm "$HOME/.editorconfig"
verify
assert_eq "$VERIFY_RC" 1 "convergence with health findings"
ln -s "$ROOT/configs/editorconfig" "$HOME/.editorconfig"

# Neovim's plugins are checked where the profile expects Neovim (the dev
# tier), not on a config-tier machine that happens to have one.
printf '#!/bin/sh\nprintf "%%s\\n%%s\\n" "$HOME/.config/nvim" "$HOME/.local/share/nvim"\n' > "$TEST_ROOT/bin/nvim"
chmod +x "$TEST_ROOT/bin/nvim"
verify
[[ "$VERIFY_OUTPUT" != *"Editor plugins"* ]] || fail "plugins checked below the dev tier: $VERIFY_OUTPUT"
sed -i 's/^tier\t.*/tier\tdev/' "$XDG_STATE_HOME/dotfiles/profile"
verify
[[ "$VERIFY_OUTPUT" == *$'Editor plugins\n'*"fix  plugins: install vim-plug"* ]] || fail "dev-tier plugins not checked: $VERIFY_OUTPUT"
sed -i 's/^tier\t.*/tier\tconfig/' "$XDG_STATE_HOME/dotfiles/profile"
rm "$TEST_ROOT/bin/nvim"

# An operation in progress makes the result incomplete.
flock "$XDG_STATE_HOME/dotfiles/operation.lock" sleep 20 &
holder=$!
sleep 0.3
verify
[[ "$VERIFY_OUTPUT" == *"?? "*"operation: in progress"* ]] || fail "a running operation was not reported: $VERIFY_OUTPUT"
assert_eq "$VERIFY_RC" 3 "verify during an operation"
kill "$holder"

# The WezTerm copy on Windows: its revision, sent over SSH, against the repo's.
# Nothing is said outside SSH; a missing or different revision is a note.
revision="$(source "$ROOT/lib/wezterm.sh"; wezterm_revision_in "$ROOT/configs/wezterm.lua")"
[[ "$revision" == "$(source "$ROOT/lib/wezterm.sh"; wezterm_revision_of "$ROOT/configs/wezterm.lua")" ]] \
    || fail "configs/wezterm.lua's stamp is stale (bash lib/wezterm.sh --stamp)"
VERIFY_OUTPUT="$(env -u TMUX -u SSH_CONNECTION -u LC_TAFK_WEZTERM "$ROOT/bin/dotfiles" verify -v 2>&1)" || true
[[ "$VERIFY_OUTPUT" != *"WezTerm config"* ]] || fail "WezTerm checked outside SSH: $VERIFY_OUTPUT"
VERIFY_OUTPUT="$(env -u TMUX -u LC_TAFK_WEZTERM SSH_CONNECTION='10.0.0.2 1 10.0.0.1 22' "$ROOT/bin/dotfiles" verify 2>&1)" || true
[[ "$VERIFY_OUTPUT" == *"note WezTerm config: not reported over SSH"* ]] || fail "an unreported WezTerm revision: $VERIFY_OUTPUT"
VERIFY_OUTPUT="$(env -u TMUX SSH_CONNECTION='10.0.0.2 1 10.0.0.1 22' LC_TAFK_WEZTERM=000000000000 "$ROOT/bin/dotfiles" verify 2>&1)" || true
[[ "$VERIFY_OUTPUT" == *"note WezTerm config: the copy on Windows (000000000000) is not configs/wezterm.lua ($revision)"* ]] \
    || fail "a stale WezTerm copy: $VERIFY_OUTPUT"
VERIFY_OUTPUT="$(env -u TMUX SSH_CONNECTION='10.0.0.2 1 10.0.0.1 22' LC_TAFK_WEZTERM="$revision" "$ROOT/bin/dotfiles" verify -v 2>&1)" || true
[[ "$VERIFY_OUTPUT" == *"ok   WezTerm config: the copy on Windows matches"* ]] || fail "a current WezTerm copy: $VERIFY_OUTPUT"

printf 'dotfiles-verify: ok\n'
