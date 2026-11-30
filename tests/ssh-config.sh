#!/bin/bash
# WSL sharing defaults are installed only in WSL and respect local overrides.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/tests/lib/harness.sh"
trap fixture_cleanup EXIT
fixture_init
source "$ROOT/setup.sh"
unset WSL_DISTRO_NAME
_IS_WSL=0
config_owner_present wsl && fail 'native Linux selects WSL SSH defaults'
_IS_WSL=1
config_owner_present wsl || fail 'WSL does not select SSH defaults'

# Exercise real config deployment, confined to these two SSH files.
declare -A CONFIG_MAP=( [ssh_config]="$HOME/.ssh/config:symlink:" [ssh_config_wsl]="$HOME/.ssh/config.d/20-wsl.conf:symlink:wsl" )
setup_viz_service() { :; }
setup_wsl_clipboard() { :; }
setup_wsl_ssh_agent() { :; }
write_dotfiles_env() { :; }
reconcile_observed_components() { :; }
export DOTFILES_REFRESH_FOLLOWS=1
NO_HOOKS=true
DRY_RUN=true
phase_setup_configs > "$TEST_ROOT/dry-run.log"
grep -Fq "$HOME/.ssh/config.d/20-wsl.conf" "$TEST_ROOT/dry-run.log" || fail 'dry run omits WSL SSH config'
[[ ! -e "$HOME/.ssh/config" && ! -e "$HOME/.ssh/config.d" ]] || fail 'dry run wrote SSH configs'
DRY_RUN=false
phase_setup_configs > "$TEST_ROOT/install.log"
[[ "$(readlink "$HOME/.ssh/config.d/20-wsl.conf")" == "$ROOT/configs/ssh_config_wsl" ]] || fail 'WSL defaults not linked'
assert_eq "$(stat -c %a "$HOME/.ssh")" 700

# ssh expands ~ from the passwd entry rather than HOME: render fixture paths.
mkdir -p "$TEST_ROOT/ssh/config.d"
sed "s|~/.ssh|$TEST_ROOT/ssh|g" "$ROOT/configs/ssh_config" > "$TEST_ROOT/ssh/config"
sed "s|~/.ssh|$TEST_ROOT/ssh|g" "$ROOT/configs/ssh_config_wsl" > "$TEST_ROOT/ssh/config.d/20-wsl.conf"
ssh -G -F "$TEST_ROOT/ssh/config" dev > "$TEST_ROOT/effective"
for setting in 'controlmaster auto' 'controlpersist 300' 'serveraliveinterval 15' 'serveralivecountmax 3' 'loglevel ERROR' 'sendenv LC_TAFK_WEZTERM'; do
    grep -Fxq "$setting" "$TEST_ROOT/effective" || fail "missing effective WSL setting: $setting"
done
grep -Fq "controlpath $TEST_ROOT/ssh/cm-" "$TEST_ROOT/effective" || fail 'socket not in WSL filesystem'
for host in github.com ssh.dev.azure.com gitlab.com; do
    ssh -G -F "$TEST_ROOT/ssh/config" "$host" > "$TEST_ROOT/git-effective"
    grep -Fxq 'controlmaster false' "$TEST_ROOT/git-effective" || fail "$host shares a connection"
    grep -q '^controlpath ' "$TEST_ROOT/git-effective" && fail "$host can join a shared master"
done
printf 'Host dev\n  ControlPersist 30\n  ServerAliveInterval 5\n' > "$TEST_ROOT/ssh/config.local"
ssh -G -F "$TEST_ROOT/ssh/config" dev > "$TEST_ROOT/local-effective"
grep -Fxq 'controlpersist 30' "$TEST_ROOT/local-effective" || fail 'WSL defaults override config.local'
grep -Fxq 'serveraliveinterval 5' "$TEST_ROOT/local-effective" || fail 'WSL defaults override local keepalive'

_IS_WSL=0
DRY_RUN=true
phase_setup_configs > "$TEST_ROOT/native-dry.log"
grep -Fq "$HOME/.ssh/config.d/20-wsl.conf" "$TEST_ROOT/native-dry.log" && fail 'native setup selects WSL file'
echo 'ssh-config: ok'
