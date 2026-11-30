"""Prove the forward regressions detect removal of each cleanup guard."""

import os
from pathlib import Path
import subprocess
import sys

repo, temporary = map(Path, sys.argv[1:])
source = (repo / "configs/wezterm.lua").read_text()
undo = "undo(specs, true)"
assert source.count(undo) == 2
parts = source.split(undo)
mutations = [
    (
        "same-master",
        source.replace("  if expected then\n", "  if false then\n", 1),
        "replacement master supervisor canceled forwards",
    ),
    (
        "hold-failure-close",
        parts[0] + "undo(specs, false)" + parts[1] + undo + parts[2],
        "failed hold left remote hold running",
    ),
    (
        "localhost-failure-close",
        parts[0] + undo + parts[1] + "undo(specs, false)" + parts[2],
        "unreachable listener left remote hold running",
    ),
    (
        "windows-background",
        source.replace("'cmd.exe', '/d', '/s', '/c',", "'cmd.exe', '/s', '/c',", 1),
        "Windows background argv changed",
    ),
    (
        "last-tab-live-pane",
        source.replace("if live[id] then kept[id] = true else", "if false then kept[id] = true else", 1),
        "closed forwards while their tab is open",
    ),
    (
        "last-tab-second-tab",
        source.replace("if ok and on and bare_host(on) == bare_host(host) then kept[id] = true end",
                       "if false then kept[id] = true end", 1),
        "closed forwards while a second tab is on the host",
    ),
    (
        "last-tab-grace",
        source.replace("local RECONNECT_GRACE = 60\n", "local RECONNECT_GRACE = 0\n", 1),
        "second tab reconnecting as the opener closed lost the forwards",
    ),
    (
        "last-tab-passive-host",
        source.replace("pcall(ssh_host_of, p, true)", "pcall(ssh_host_of, p)", 1),
        "missed a remaining tab",
    ),
    (
        "last-tab-global-copy",
        source.replace("if changed then forward_panes()[host] = kept end", "if changed then holders[host] = kept end", 1),
        "rewriting the closed host away lost hostz's adopted tab",
    ),
    (
        "last-tab-busy",
        source.replace("  if forwards_busy(host) then\n    return fail(", "  if false then\n    return fail(", 1),
        "opened forwards while their close was pending",
    ),
    (
        "last-tab-busy-host",
        source.replace("local function forwards_key(host) return bare_host(host) end",
                       "local function forwards_key(host) return host end", 1),
        "a user@host tab opened forwards while their close was pending",
    ),
    (
        "last-tab-generation",
        source.replace("  if not latest_forwards_op(host, generation) then return end\n", "", 1),
        "a stale close forgot the reopened forwards",
    ),
    (
        "last-tab-fresh-panes",
        source.replace("        live = live_panes() -- tabs may have come or gone while it waited\n", "", 1),
        "hostz closed on panes listed before hosta's close waited",
    ),
    (
        "client-watch-minute",
        source.replace('[ "$empty" -le "$polls" ]', '[ "$empty" -lt "$polls" ]', 1),
        "the watch closed before a full minute without the tab",
    ),
    (
        "busy-bound",
        source.replace("local BUSY_SECONDS = 420\n", "local BUSY_SECONDS = 60\n", 1),
        "a press a minute into a live close ran",
    ),
    (
        "toggle-owned",
        source.replace("  if not owned() then return end\n  if ok and (out or ''):match('^closed') then",
                       "  if ok and (out or ''):match('^closed') then", 1),
        "a stale toggle",
    ),
    (
        "readiness-owned",
        source.replace(
            "  local ok, pid, err, failed = master_query(host, true)\n"
            "  if not latest_forwards_op(host, generation) then return nil end\n"
            "  master_apply(host, ok, pid, failed)\n",
            "  local ok, pid, err, failed = master_query(host, true)\n"
            "  master_apply(host, ok, pid, failed)\n"
            "  if not latest_forwards_op(host, generation) then return nil end\n",
            1,
        ),
        "a stale readiness check",
    ),
    (
        "bound-host",
        source.replace("command and ('timeout ' .. seconds .. ' ' .. command)", "command", 1),
        "forwards query",
    ),
    (
        "bound-wsl",
        source.replace("local argv = { 'timeout', tostring(seconds or LOCAL_SECONDS) }", "local argv = {}", 1),
        "a child without its limit",
    ),
    (
        "bound-windows",
        source.replace("'-o', 'ConnectTimeout=10',\n", "\n", 1),
        "an ssh without its limits",
    ),
    (
        "last-tab-idle",
        source.replace("if holders[host] ~= nil and ports[host] ~= nil then", "if true then", 1),
        "idle after the close",
    ),
    (
        "client-watch-user",
        source.replace("host=' .. shell_quote(bare_host(host))", "host=' .. shell_quote(host)", 1),
        "opened from user@host, the watch closed under that tab",
    ),
    (
        "client-watch-subsystem",
        source.replace('          if (c == "s") ok = 0\n', "", 1),
        "helper, hold or master ssh counted as an interactive client",
    ),
    (
        "client-watch-helpers",
        source.replace("      /ControlMaster=no/ { ok = 0 }\n", "", 1),
        "helper, hold or master ssh counted as an interactive client",
    ),
    (
        "client-watch-clients",
        source.replace('[ "$comm" = ssh ] || continue', '[ "$comm" = none ] || continue', 1),
        "supervisor ended the hold while a tab is on the host",
    ),
    (
        "wslhost-parent",
        source.replace(
            "local info = wsl_foreground(pane:get_foreground_process_info())",
            "local info = pane:get_foreground_process_info()",
            1,
        ),
        "missed a remaining tab reported as wslhost.exe",
    ),
    (
        "query-bound",
        source.replace("local REMOTE_SECONDS, QUERY_SECONDS, LOCAL_MARGIN = 15, 90, 5", "local REMOTE_SECONDS, QUERY_SECONDS, LOCAL_MARGIN = 15, 15, 5", 1),
        "forwards query",
    ),
    (
        "close-by-id",
        source.replace("closed, cancel, err = close_hold(host, id)", "closed, cancel, err = close_hold(host, nil)", 1),
        "an old close ended the newer opening's hold",
    ),
    (
        "supervisor-held",
        source.replace('2>/dev/null)" in *closed|*none) \'', '2>/dev/null)" in *) \'', 1),
        "cleanup cancelled a newer opening's forwards",
    ),
]
for name, changed, expected in mutations:
    assert changed != source, name + ": mutation did not change the source"
    config = temporary / (name + ".lua")
    config.write_text(changed)
    result = subprocess.run(
        ["bash", str(repo / "tests/wezterm-forwards.sh")],
        env={**os.environ, "WEZTERM_TEST_CONFIG": str(config), "WEZTERM_SKIP_MUTATIONS": "1"},
        capture_output=True,
        text=True,
        timeout=30,
    )
    output = result.stdout + result.stderr
    assert result.returncode != 0 and expected in output, (name, result.returncode, output)
    print(name + ": removed guard detected (" + expected + ")")
