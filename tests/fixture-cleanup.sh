#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/tests/lib/harness.sh"
fixture_root="$TEST_ROOT"
trap 'TEST_ROOT="$fixture_root"; fixture_cleanup' EXIT

# A relative root is outside the helper's /tmp guard. Skipping cleanup must
# succeed and preserve everything in that root.
mkdir -p "$fixture_root/relative"
printf 'preserved\n' > "$fixture_root/relative/sentinel"
cd "$fixture_root"
TEST_ROOT=relative
fixture_cleanup || fail 'intentionally skipped cleanup failed'
assert_eq "$(cat relative/sentinel)" preserved 'skipped cleanup removed content'

# Run the real remover on an impossible filename, so it fails without creating
# or removing anything in /tmp. The helper must propagate that failure.
name_max="$(getconf NAME_MAX /tmp)"
printf -v invalid_name '%0*d' "$((name_max + 1))" 0
TEST_ROOT="/tmp/$invalid_name"
if fixture_cleanup > "$fixture_root/removal.err" 2>&1; then
    fail 'cleanup hid a removal failure'
fi
[[ -s "$fixture_root/removal.err" ]] || fail 'the real remover did not report its failure'
printf 'fixture-cleanup: ok\n'
