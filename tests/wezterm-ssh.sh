#!/bin/bash
# Both SSH routes and Windows/WSL path handling, without Windows or a login.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NVIM_BIN="$(command -v nvim 2>/dev/null || true)"
[[ -n "$NVIM_BIN" ]] || { echo 'wezterm-ssh: skipped (nvim unavailable)'; exit 0; }
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT
cd "$TEST_ROOT"
"$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/configs/wezterm.lua"
WEZTERM_TRANSFER_REVIEW=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/configs/wezterm.lua"
WEZTERM_TRANSFER_ROUND2=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/configs/wezterm.lua"
WEZTERM_TRANSFER_ROUND3=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/configs/wezterm.lua"
WEZTERM_TRANSFER_ROUND4=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/configs/wezterm.lua"
# Freeze the previously shipped config (e94506a): an older laptop must fetch the new
# config through the unchanged single-file update protocol before batching.
DOTFILES_LEGACY_CONFIG_REQUEST="$(HOME="$TEST_ROOT/home" setsid -w "$ROOT/bin/dl" --wezterm 2>/dev/null | python3 -c 'import base64,re,sys; print(base64.b64decode(re.search(rb"SetUserVar=dl_config=([A-Za-z0-9+/=]+)",sys.stdin.buffer.read())[1]).decode())')"
export DOTFILES_LEGACY_CONFIG_REQUEST
WEZTERM_LEGACY_UPDATE=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-ssh.lua" "$ROOT/tests/fixtures/wezterm-update-base.lua" "$ROOT/configs/wezterm.lua"
echo 'wezterm-ssh: ok'
