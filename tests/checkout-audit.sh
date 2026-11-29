#!/bin/bash
# Shell and command entry points agree on a checkout reached through a symlink.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
TEST_REPO_ROOT="$ROOT"
source "$ROOT/tests/lib/harness.sh"
fixture_init
pid=""
trap '[[ -z "$pid" ]] || kill "$pid" 2>/dev/null || true; fixture_cleanup' EXIT
unset _DOTFILES_ENV_FINGERPRINT _DOTFILES_BASE_PATH _DOTFILES_ENV_PATH
export PATH="$TEST_SYSTEM_PATH"
ln -s "$ROOT" "$TEST_ROOT/checkout-link"
bash --noprofile --norc -c 'source "$DOTFILES_DIR/shell/env.sh"; source "$DOTFILES_DIR/shell/staleness.sh"; exec sleep 60' &
pid=$!
for _ in {1..50}; do
    compgen -G "$XDG_RUNTIME_DIR/dotfiles/shells/$pid-*" >/dev/null && break
    sleep 0.02
done
out="$("$TEST_ROOT/checkout-link/bin/dotfiles" verify -v 2>&1 || true)"
[[ "$out" != *'stale environment fingerprint'* ]] || fail "symlinked front door marked a current shell stale: $out"
[[ "$out" == *'all current'* ]] || fail "symlinked front door did not report current shell: $out"
printf 'checkout-audit: ok\n'
