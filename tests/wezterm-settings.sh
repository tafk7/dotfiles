#!/bin/bash
# Machine-local settings and config-update migration without Windows or SSH.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NVIM_BIN="$(command -v nvim 2>/dev/null || true)"
[[ -n "$NVIM_BIN" ]] || { echo 'wezterm-settings: skipped (nvim unavailable)'; exit 0; }
TEST_ROOT="$(mktemp -d)"
trap 'rm -rf "$TEST_ROOT"' EXIT
cd "$TEST_ROOT"
"$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-settings.lua" "$ROOT/configs/wezterm.lua"
if [[ "${WEZTERM_SETTINGS_REVIEW:-0}" != 1 ]]; then
  WEZTERM_SETTINGS_REVIEW=1 "$NVIM_BIN" --headless --clean -l "$ROOT/tests/lib/wezterm-settings.lua" "$ROOT/configs/wezterm.lua"
fi
echo 'wezterm-settings: ok'
