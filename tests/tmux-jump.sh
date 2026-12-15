#!/bin/bash
# Alt+J: an fzf popup of every window in every session; typing narrows it,
# Enter moves the client there, and Esc leaves it where it was.
set -euo pipefail
# shellcheck source=tests/lib/tmux-keys.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux-keys.sh"

if ! command -v fzf >/dev/null; then
    printf 'tmux-jump: skipped (fzf not installed)\n'
    exit 0
fi

tk_start

# Session test: windows 1-12, window 12 named c-desk. Session other: one window.
for i in $(seq 2 12); do ti new-window -d -t "test:$i" 'exec sleep 3600'; done
ti rename-window -t test:12 c-desk
ti new-session -d -s other -n far 'exec sleep 3600'
ti select-window -t test:1
client=$(ti list-clients -F '#{client_name}')
# Where the client is, not the newest session a bare query would report.
at() { tk_expect "$client $1" "client at $1" ti list-clients -F '#{client_name} #{session_name}:#{window_index}'; }
at test:1

popup_up() { tk_client_screen | grep -q 'jump>'; }
popup_gone() { ! popup_up; }

# A window number, past Alt+1-0's reach.
tk_raw '\ej'
tk_until popup_up || fail 'Alt+J did not open the jump popup'
tk_raw '11'
sleep 0.3
tk_raw '\r'
at test:11

# Part of a name.
tk_raw '\ej'
tk_until popup_up || fail 'Alt+J did not open the jump popup again'
tk_raw 'c-de'
sleep 0.3
tk_raw '\r'
at test:12

# Another session's window.
tk_raw '\ej'
tk_until popup_up || fail 'Alt+J did not open the jump popup a third time'
tk_raw 'far'
sleep 0.3
tk_raw '\r'
at other:1

# Esc closes the popup and leaves the client where it was.
tk_raw '\ej'
tk_until popup_up || fail 'Alt+J did not open the jump popup a fourth time'
tk_esc
tk_until popup_gone || fail 'Esc did not close the jump popup'
at other:1

printf 'tmux-jump: all tests passed\n'
