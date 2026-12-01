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
echo 'wezterm-ssh: ok'
