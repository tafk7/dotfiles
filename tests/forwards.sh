#!/bin/bash
# bin/forwards: a tunnel's hold sets tmux's @forwards while it lives, status
# and close find it by its lock, toggle closes an open tunnel (its connection
# included), and a client that goes away ends the hold at the next heartbeat.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEST_ROOT="$(mktemp -d)"
trap 'kill $(jobs -p) ${hold_child_pid:-} 2>/dev/null || true; rm -rf "$TEST_ROOT"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir -p "$TEST_ROOT/bin" "$TEST_ROOT/run"
chmod 700 "$TEST_ROOT/run"
cat > "$TEST_ROOT/bin/tmux" <<EOF
#!/bin/sh
case "\$1" in list-clients) echo /dev/pts/9 ;; esac
echo "\$*" >> "$TEST_ROOT/tmux.log"
EOF
chmod +x "$TEST_ROOT/bin/tmux"
export PATH="$TEST_ROOT/bin:$PATH" XDG_RUNTIME_DIR="$TEST_ROOT/run" FORWARDS_HEARTBEAT=0.1
forwards="$ROOT/bin/forwards"

wait_for() {   # wait_for EXPECTED: forwards status prints it within 3 s
    local _
    for _ in $(seq 30); do
        [[ "$("$forwards" status 2>/dev/null || true)" == "$1" ]] && return 0
        sleep 0.1
    done
    fail "line ${BASH_LINENO[0]}: status is $("$forwards" status || true), not $1"
}
last_set() { grep '^set-option' "$TEST_ROOT/tmux.log" | tail -1; }

"$forwards" status >/dev/null && fail "status: open with no tunnel"
[[ "$("$forwards" status || true)" == closed ]] || fail "status: not closed"
"$forwards" hold 2>/dev/null && fail "hold without names"

# A hold whose client keeps reading its heartbeat: open, and tmux lit.
( "$forwards" hold viz other | cat >/dev/null ) &
wait_for 'open: viz other'
[[ "$(last_set)" == 'set-option -g @forwards other,viz' ]] || fail "tmux: $(last_set)"
grep -q '^refresh-client -S -t /dev/pts/9$' "$TEST_ROOT/tmux.log" || fail "tmux: status not redrawn"

# Toggle closes it, and tmux goes dim.
[[ "$("$forwards" toggle)" == closed ]] || fail "toggle did not close"
wait_for closed
[[ "$(last_set)" == 'set-option -gu @forwards' ]] || fail "tmux after toggle: $(last_set)"
ls "$TEST_ROOT/run/forwards"/hold.* >/dev/null 2>&1 && fail "toggle left a hold file"

# close ends a hold; with none open it says so and changes nothing.
( "$forwards" hold viz | cat >/dev/null ) &
wait_for 'open: viz'
"$forwards" close
wait_for closed
[[ "$("$forwards" close 2>&1)" == 'forwards: none open' ]] || fail "close with none open"

# An opening's hold may carry an id, OWNER.N. close ID ends that hold and no
# other, and says what it found: closed (it ended it), held (that hold is gone
# but another of OWNER's is live) or none. An id-less close still ends all.
( "$forwards" hold --id m1.1 viz | cat >/dev/null ) &
wait_for 'open: viz'
( "$forwards" hold --shared --id m1.2 viz | cat >/dev/null ) &
wait_for 'open: viz viz'
[[ "$("$forwards" close m1.1)" == closed ]] || fail "close ID did not end its hold"
wait_for 'open: viz'
[[ "$("$forwards" close m1.1)" == held ]] || fail "close ID beside a newer hold of its owner"
[[ "$("$forwards" close m2.1)" == none ]] || fail "close ID of an owner with no hold"
wait_for 'open: viz'
[[ "$("$forwards" close m1.2)" == closed ]] || fail "close ID did not end the newer hold"
wait_for closed
[[ "$("$forwards" close m1.2)" == none ]] || fail "close ID after its hold ended"
rc=0; "$forwards" close 'm1;x' >/dev/null 2>&1 || rc=$?
(( rc == 64 )) || fail "close accepted a malformed id (exit $rc)"
( "$forwards" hold --id m1.3 viz | cat >/dev/null ) &
wait_for 'open: viz'
"$forwards" close
wait_for closed

# The client goes away: the next heartbeat ends the hold.
( "$forwards" hold viz | while [[ ! -e "$TEST_ROOT/drop" ]]; do read -r -t 0.05 || true; done ) &
wait_for 'open: viz'
touch "$TEST_ROOT/drop"
wait_for closed
[[ "$(last_set)" == 'set-option -gu @forwards' ]] || fail "tmux after a dropped client: $(last_set)"

# A hold under a connection's sshd (no terminal) ends that connection as it
# ends: ssh keeps a tunnel up while any forwarded connection is open. Under an
# interactive session's sshd (@pts/N), it leaves the session alone.
ln -s "$(command -v bash)" "$TEST_ROOT/bin/sshd"
fake_sshd() {   # fake_sshd TITLE: a process named sshd running a hold
    # Like sshd, it outlives the command it ran.
    printf 'FORWARDS_HEARTBEAT=%s "%s" hold %s viz | cat >/dev/null\nsleep 30\n' "${3:-0.1}" "$forwards" "${2:-}" > "$TEST_ROOT/session"
    ( exec -a "$1" "$TEST_ROOT/bin/sshd" < "$TEST_ROOT/session" ) &
    sshd_pid=$!
    wait_for 'open: viz'
}
fake_sshd 'sshd: tester@notty'
"$forwards" close
wait_for closed
for _ in $(seq 30); do kill -0 "$sshd_pid" 2>/dev/null || break; sleep 0.1; done
kill -0 "$sshd_pid" 2>/dev/null && fail "close left the connection's sshd running"
fake_sshd 'sshd: tester@pts/3'
"$forwards" close
wait_for closed
sleep 0.3
kill -0 "$sshd_pid" 2>/dev/null || fail "close ended an interactive session's sshd"
kill "$sshd_pid" 2>/dev/null || true

# A mux connection may be titled @notty even while another channel has a
# terminal. Its shared hold must leave that sshd (and the other tab) alive.
fake_sshd 'sshd: tester@notty' --shared
"$forwards" close
wait_for closed
sleep 0.3
kill -0 "$sshd_pid" 2>/dev/null || fail 'shared close ended the tab connection'
kill "$sshd_pid" 2>/dev/null || true
fake_sshd 'sshd: tester@notty' --shared
hold_file=("$TEST_ROOT/run/forwards"/hold.*)
kill -TERM "${hold_file[0]##*.}"
wait_for closed
kill -0 "$sshd_pid" 2>/dev/null || fail 'terminating a shared hold ended the tab connection'
kill "$sshd_pid" 2>/dev/null || true
fake_sshd 'sshd: tester@notty' --shared 30
hold_file=("$TEST_ROOT/run/forwards"/hold.*)
hold_child_pid="$(pgrep -P "${hold_file[0]##*.}" sleep || true)"
kill -KILL "${hold_file[0]##*.}"
wait_for closed
kill -0 "$sshd_pid" 2>/dev/null || fail 'killing a shared hold ended the tab connection'
kill "$sshd_pid" 2>/dev/null || true
kill ${hold_child_pid:-} 2>/dev/null || true
unset hold_child_pid

# A hold killed outright leaves a file with a free lock: stale, not open.
( "$forwards" hold viz | cat >/dev/null ) &
wait_for 'open: viz'
pkill -KILL -f "$forwards hold viz" || true
wait_for closed
[[ -z "$(ls -A "$TEST_ROOT/run/forwards")" ]] || fail "files left behind: $(ls -A "$TEST_ROOT/run/forwards")"

echo 'forwards: ok'
