#!/bin/bash
# bin/agents: the list of the agents in every tmux session, in the order of
# whose turn it is, and the jump to the next that needs you (`next`) or to the
# one whose key you press (`pick`), from a shell, from the keys that
# docs/customization.md gives, and from outside tmux. The badge is the real
# one (plugins/shared); the agents are stubs under their names.
set -euo pipefail
# shellcheck source=tests/lib/tmux-keys.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux-keys.sh"

ALT_Q='\eq'
PREFIX_A='\001a'

tk_start
agents="$TK_CHECKOUT/bin/agents"
badge="$TK_CHECKOUT/plugins/shared"
TMUX="$TK_TMUX" "$badge/agent-badge.tmux" wire

# A caller without a terminal, in the session the client shows, as a key's
# run-shell is.
agents() {
    local session
    session=$(ti list-clients -F '#{session_id}' | head -n 1)
    TMUX="${TK_TMUX%,*},${session#\$}" "$agents" </dev/null
}

# state PANE STATE MINUTES: what the badge's hooks write, that long ago.
state() {
    ti set-option -p -t "$1" @cc_pane_state "$2"
    ti set-option -p -t "$1" @cc_pane_since "$(($(date +%s) - $3 * 60 - 20))"
}
# at PANE: put the client there, and let the badge's focus hooks finish.
at() {
    ti switch-client -t "$1"
    lands "$1"
}
lands() {
    tk_expect "$1" "${2:-the pane the client shows}" ti list-clients -F '#{pane_id}'
    sleep 0.3
}
column() { agents | awk -v name="$1" -v column="$2" '$4 == name { print $column }'; }

# Two repositories, one with a second worktree.
repo="$TEST_ROOT/widgets"
git init -q -b main "$repo"
git -C "$repo" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m first
git -C "$repo" worktree add -q -b fix/gears "$TEST_ROOT/widgets-gears"
git clone -q "$repo" "$TEST_ROOT/gadgets"
git -C "$TEST_ROOT/gadgets" checkout -q --detach
commit=$(git -C "$TEST_ROOT/gadgets" rev-parse --short HEAD)

# None yet.
assert_eq "$(agents 2>&1)" "agents: no coding agent is running in tmux" "an empty list"

# Everything in one window: a shell, and two agents in the same repository.
# Then a second session with two more, and one the badge doesn't cover.
agent() { # NAME COMMAND [TITLE]: the stub's pane command
    tk_stub "$2" "$TEST_ROOT/$1.log" --alt ${3:+--title "$3"}
}
pane() { ti "$1" -P -F '#{pane_id}' "${@:2}"; } # a tmux command that makes one
shell=$(pane new-session -d -s main -x 120 -y 40 -c "$repo" 'exec bash --norc --noprofile -i')
left=$(pane split-window -d -h -t "$shell" -c "$repo" "$(agent left claude 'Fix the gears')")
right=$(pane split-window -d -v -t "$left" -c "$repo" "$(agent right codex 'Oil the gears | 歯車')")
far=$(pane new-session -d -s side -x 120 -y 40 -c "$TEST_ROOT/widgets-gears" "$(agent far claude)")
other=$(pane new-window -d -t side: -c "$TEST_ROOT/gadgets" "$(agent other codex 'Read the docs')")
plain=$(pane new-window -d -t side: -c "$TEST_ROOT/home" "$(agent plain opencode)")
for name in left right far other plain; do tk_ready "$TEST_ROOT/$name.log"; done
tk_wait '#{pane_title}' 'Read the docs' "$other"
tk_wait '#{pane_title}' 'Oil the gears | 歯車' "$right"

# The list. Agents in one window differ by their pane; one without a title of
# its own has none, and one without a badge has no state.
state "$left" working 3
state "$right" idle 130
state "$far" needs 7
state "$other" 'done' 3000
assert_eq "$(agents)" "\
  STATE    AGENT     WHERE     REPOSITORY     BRANCH     LAST  TITLE
◆ needs    claude    side:1.1  widgets-gears  fix/gears  7m
● done     codex     side:2.1  gadgets        $(printf '%-9s' "@$commit")  2d    Read the docs
✾ idle     codex     main:1.3  widgets        main       2h    Oil the gears | 歯車
✻ working  claude    main:1.2  widgets        main       3m    Fix the gears
· -        opencode  side:3.1  ~                         -" "the list"

# Claude's subagents, which the badge drops after half an hour; compacting.
now=$(date +%s)
state "$left" 'done' 1
ti set-option -p -t "$left" @cc_pane_agents "a1:$((now - 4000)) a2:$((now - 60))"
assert_eq "$(column main:1.2 2)" subagents "a subagent still running"
ti set-option -p -t "$left" @cc_pane_agents "a1:$((now - 4000))"
assert_eq "$(column main:1.2 2)" 'done' "an expired subagent"
ti set-option -p -t "$right" @cc_pane_agents "a2:$((now - 60))"
assert_eq "$(column main:1.3 2)" idle "Codex's subagents aren't believed"
state "$left" busy 1
assert_eq "$(column main:1.2 2)" compacting "compacting"

# On a terminal the list keeps to its width, and has color unless NO_COLOR is set.
on_terminal() { # COLUMNS [VARIABLE=VALUE]
    script -qec "stty cols $1 rows 30; env ${2:-A=} TMUX='$TK_TMUX' '$agents'" /dev/null </dev/null | tr -d '\r'
}
narrow=$(on_terminal 60 NO_COLOR=1)
[[ "$narrow" == *'side:1.1'*'7m'* ]] || fail "the narrow list lost a column: $narrow"
widest=$(python3 -c 'import sys; print(max(len(line.rstrip("\n")) for line in sys.stdin))' <<<"$narrow")
((widest <= 60)) || fail "the narrow list is $widest wide"
[[ "$narrow" != *$'\e'* ]] || fail "color in spite of NO_COLOR"
[[ "$(on_terminal 100)" == *$'\e[31m◆'* ]] || fail "no color on a terminal"

# The keys, by the lines the docs give.
grep -E "^bind .*bin/agents" "$TK_CHECKOUT/docs/customization.md" > "$HOME/.tmux.local.conf"
assert_eq "$(wc -l < "$HOME/.tmux.local.conf")" 2 "the docs' lines for the keys"
ti source-file "$HOME/.tmux.local.conf"

# Alt+Q, from the shell in one window with two agents. First the one waiting
# for an answer, in the other session; then those that finished, the first to
# finish first, though going to one makes the badge call its neighbour seen;
# then round to the one still unanswered, and from there, nowhere.
at "$shell"
state "$left" 'done' 5
state "$right" 'done' 9
state "$far" needs 2
state "$other" working 1
tk_raw "$ALT_Q"
lands "$far" "the agent that needs an answer"
tk_raw "$ALT_Q"
lands "$right" "the first to finish"
tk_wait '#{@cc_pane_state}' idle "$left"
assert_eq "$(column main:1.2 2)" 'done' "an agent seen only because the jump went beside it"
assert_eq "$(column 'main:1.3*' 2)" idle "the agent the client is on"
tk_raw "$ALT_Q"
lands "$left" "its neighbour in the same window"
tk_raw "$ALT_Q"
lands "$far" "the unanswered one again"
tk_raw "$ALT_Q"
tk_until tk_contains "no other agent needs you (2 idle, 1 working, 1 without a badge)" tk_client_screen \
    || fail "no message when no other agent needs you: $(tk_client_screen | tail -n 2)"
lands "$far" "nothing left to go to"

# A new turn makes an agent due again, and two unanswered ones take turns.
state "$other" needs 1
state "$left" 'done' 0
tk_raw "$ALT_Q"
lands "$other" "a new prompt before a visited one"
tk_raw "$ALT_Q"
lands "$left" "an agent that finished again"
tk_raw "$ALT_Q"
lands "$far" "the unanswered one visited longest ago"
tk_raw "$ALT_Q"
lands "$other" "the other unanswered one"

# In one window the badge counts every agent as seen at any change of pane, so
# there `next` goes through the ones at rest, the last to finish first. It
# doesn't leave the window for one at rest.
state "$far" idle 1
state "$other" idle 1
state "$left" idle 8
state "$right" idle 4
at "$shell"
ti send-keys -t "$shell" "TMUX='$TK_TMUX' '$agents' next" Enter
lands "$right" "from the shell to the last to finish"
tk_raw "$ALT_Q"
lands "$left" "to the other one at rest"
tk_raw "$ALT_Q"
lands "$right" "round the window again"
state "$left" working 0
at "$shell"
state "$right" working 0
ti send-keys -t "$shell" "clear; '$agents' next; echo status \$?" Enter
tk_until tk_screen_has "status 1" "$shell" || fail "next with nothing to go to: $(ti capture-pane -p -t "$shell")"
tk_screen_has "agents: no agent needs you" "$shell" || fail "no message in the shell"
lands "$shell" "nothing to go to from the shell"

# A zoomed window opens for the other pane.
state "$left" needs 1
ti resize-pane -Z -t "$shell"
tk_raw "$ALT_Q"
lands "$left" "out of a zoomed pane"
assert_eq "$(ti display-message -p -t "$left" '#{window_zoomed_flag}')" 0 "the window stayed zoomed"

# Prefix A: the list over what you are doing. A key goes to its row's pane.
at "$shell"
state "$left" idle 6
state "$right" idle 3
state "$far" idle 9
popup() { # TEXT: open it, and wait until it shows TEXT
    tk_raw "$PREFIX_A"
    tk_until tk_contains "$1" tk_client_screen || fail "no popup with '$1': $(tk_client_screen)"
}
closes() { tk_until tk_lacks "Enter for the first" tk_client_screen || fail "$1 left the popup open"; }
popup "4 ✻ idle   claude    side:1.1"
tk_raw 'x' # no such row
tk_raw '4'
lands "$far" "the fourth row's pane"
popup "Enter for the first"
tk_raw '\r'
lands "$other" "Enter goes to the first row"
popup "Enter for the first"
tk_raw 'q'
closes q
lands "$other" "q goes nowhere"
popup "Enter for the first"
gone=$(pane new-window -d -t side: "$(agent gone pi)")
tk_ready "$TEST_ROOT/gone.log"
tk_esc
closes Esc

# A pane that goes while the list is up.
state "$gone" needs 1
popup "needs  pi"
ti kill-pane -t "$gone"
tk_raw '\r'
tk_until tk_contains "agents: can't go to side:4.1" tk_client_screen || fail "no message for a pane that went"
lands "$other" "a pane that went"

# More agents than lines: what fits, and how many don't.
short=$(pane split-window -d -v -l 6 -t "$plain" "exec bash --norc --noprofile -i")
ti send-keys -t "$short" "clear; TMUX='$TK_TMUX' '$agents' pick" Enter
tk_until tk_screen_has "and 2 more" "$short" || fail "nothing about what didn't fit: $(ti capture-pane -p -t "$short")"
tk_screen_has "STATE" "$short" || fail "the header scrolled off"
ti kill-pane -t "$short"

# Each client's key moves that client alone; a window in two sessions is one
# row, and a key stays in its own session.
ti link-window -d -s "main:1" -t "side:9"
assert_eq "$(agents | grep -c 'Oil the gears')" 1 "a window in two sessions"
tmux -L "$TK_OUTER" new-session -d -s second -x 120 -y 41 \
    "env -u TMUX TERM=xterm-256color tmux -L $TK_INNER attach -t main"
tk_until tk_contains main ti list-clients -F '#{client_session}' || fail "the second client never attached"
state "$left" needs 1
tmux -L "$TK_OUTER" send-keys -t second M-q
tk_expect "main:$left
side:$other" "only the client whose key it was" \
    eval "ti list-clients -F '#{client_session}:#{pane_id}' | sort"
ti unlink-window -t side:9
tmux -L "$TK_OUTER" kill-session -t second

# A server started inside another tmux hands its keys that one's TMUX_PANE.
at "$left"
ti set-environment -g TMUX_PANE "$other"
state "$left" idle 1
state "$right" idle 2
tk_raw "$ALT_Q"
lands "$right" "a stale TMUX_PANE"
ti set-environment -gu TMUX_PANE

# Outside tmux: the list, and a jump that attaches.
printf '#!/bin/sh\nexec %q -L %q "$@"\n' "$(command -v tmux)" "$TK_INNER" > "$TEST_ROOT/outside-tmux"
mkdir "$TEST_ROOT/outside"
mv "$TEST_ROOT/outside-tmux" "$TEST_ROOT/outside/tmux"
chmod +x "$TEST_ROOT/outside/tmux"
outside() { env -u TMUX PATH="$TEST_ROOT/outside:$PATH" "$@" "$agents"; }
assert_eq "$(outside | grep -c '^')" 6 "the list outside tmux"
assert_eq "$(outside LC_ALL=C)" "$(outside)" "the list in the C locale"
state "$far" needs 3
tmux -L "$TK_OUTER" new-session -d -s outside -x 120 -y 41 \
    "env -u TMUX -u TMUX_PANE TERM=xterm-256color PATH='$TEST_ROOT/outside:$PATH' '$agents' next"
tk_expect "main:$right
side:$far" "the jump outside tmux attaches there" \
    eval "ti list-clients -F '#{client_session}:#{pane_id}' | sort"

# The badge's own writes are what the list reads.
printf '{}' | TMUX="$TK_TMUX" bash "$badge/scripts/agent-status.sh" needs "$plain"
assert_eq "$(column side:3.1 2)" - "the badge keeps no state for OpenCode"
printf '{}' | TMUX="$TK_TMUX" bash "$badge/scripts/agent-status.sh" thinking "$other"
assert_eq "$(column side:2.1 2) $(column side:2.1 7)" "working now" "Codex at work, by its hook"
printf '{}' | TMUX="$TK_TMUX" bash "$badge/scripts/agent-status.sh" 'done' "$other"
assert_eq "$(column side:2.1 2)" 'done' "Codex finished, by its hook"

status=0
"$agents" nex >/dev/null 2>&1 || status=$?
assert_eq "$status" 2 "a word it doesn't know"

printf 'agents: ok\n'
