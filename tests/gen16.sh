#!/bin/bash
# bin/gen16: 16 characters drawn from letters, digits and the listed specials, with
# at least one digit and at least one special character, every time.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
fail() { echo "FAIL: line ${BASH_LINENO[0]}: $*" >&2; exit 1; }
gen="$ROOT/bin/gen16"
[ -x "$gen" ] || fail "bin/gen16 is not executable"

specials='!@#$%^&*()_=+[]{};:,.?-'
seen=""
for _ in $(seq 300); do
    out=$("$gen")
    [ "${#out}" -eq 16 ] || fail "length ${#out}, not 16: $out"
    case "$out" in *[0-9]*) ;; *) fail "no digit: $out" ;; esac
    # The specials as single characters, never a range: ')-_' read by tr as a range
    # would let a letter or digit stand in for the special one.
    has_special=no
    for ((i = 0; i < ${#out}; i++)); do
        c=${out:i:1}
        case "$c" in [A-Za-z0-9]) ;; *)
            [[ "$specials" == *"$c"* ]] || fail "character outside the set: '$c' in $out"
            has_special=yes ;;
        esac
    done
    [ "$has_special" = yes ] || fail "no special character: $out"
    seen+="$out"$'\n'
done
[ "$(sort -u <<< "$seen" | grep -c .)" -gt 290 ] || fail "outputs repeat"
echo "gen16: ok"
