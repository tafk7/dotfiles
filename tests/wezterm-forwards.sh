#!/bin/bash
# WezTerm's Ctrl+Alt+P against a fake wezterm module, run by Neovim's LuaJIT:
# the toggle query, the tunnel's command line and wait, and the user variable
# that `viz open` sets to open a page on a forwarded port, and only there.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NVIM_BIN="$(command -v nvim 2>/dev/null || true)"
[[ -n "$NVIM_BIN" ]] || { echo 'wezterm-forwards: skipped (nvim unavailable)'; exit 0; }

TEST_ROOT="$(mktemp -d)"
driver="$TEST_ROOT/driver.lua"
trap 'rm -rf "$TEST_ROOT"' EXIT
cat > "$driver" <<'EOF'
local config_path = arg[1]
local calls, opened, toasts, background, pane_argv
local handlers, GLOBAL = {}, {}   -- GLOBAL outlives config reloads, as in WezTerm
local master_ok, master_pid, add_fail_port, hold_ready = true, '73', nil, true
local function has_value(list, value) for _, v in ipairs(list) do if v == value then return true end end return false end

local function reset(forwards_out, forwards_ok, port_ok, route, distro)
  calls, opened, toasts, background = {}, {}, {}, nil
  pane_argv = { 'ssh.exe', '-p', '22', 'devbox' }
  if route == 'wsl' then
    pane_argv = distro and { 'wsl.exe', '-d', distro, '--exec', 'ssh', 'devbox' }
      or { 'wsl.exe', 'ssh', 'devbox' }
  end
  package.loaded.wezterm = {
    GLOBAL = GLOBAL,
    config_builder = function() return {} end,
    action = setmetatable({}, { __index = function(_, name)
      return setmetatable({ name = name }, { __call = function(self, a) return { name = self.name, arg = a } end })
    end }),
    action_callback = function(fn) return { callback = fn } end,
    on = function(event, fn) handlers[event] = fn end,
    run_child_process = function(argv)
      -- Config resolution is covered by wezterm-ssh; keep the operation
      -- transcript here focused on check/query/forward/cancel/readiness.
      if argv[1] == 'wsl.exe' and has_value(argv, '-G') then return true, 'controlpath /home/you/.ssh/cm-tab\n', '' end
      table.insert(calls, argv)
      if argv[1] == 'wsl.exe' then
        if has_value(argv, 'check') then return master_ok, '', master_ok and ('Master running (pid=' .. master_pid .. ')') or 'no master' end
        if has_value(argv, 'forward') then
          return not (add_fail_port and table.concat(argv, ' '):find(add_fail_port, 1, true)), '', 'bind failed'
        end
        if has_value(argv, 'cancel') then return true, '', '' end
        if argv[#argv]:find('forwards status', 1, true) then return hold_ready, '', '' end
        return forwards_ok, forwards_out, forwards_ok and '' or 'viz forward failed'
      end
      if argv[1] == 'ssh' then return forwards_ok, forwards_out, forwards_ok and '' or 'viz forward failed' end
      if argv[1] == 'powershell.exe' then return port_ok, '', '' end
      return false, '', 'unexpected'
    end,
    background_child_process = function(argv) background = argv end,
    open_with = function(url) table.insert(opened, url) end,
  }
  if route == 'wsl' then
    local f = assert(io.open(config_path, 'rb')); local source = f:read('*a'); f:close()
    source = source:gsub("local SSH_ROUTE = 'windows'", "local SSH_ROUTE = 'wsl'")
    if distro then source = source:gsub('local SSH_WSL_DISTRO = nil', "local SSH_WSL_DISTRO = '" .. distro .. "'") end
    return assert(loadstring(source))()
  end
  return dofile(config_path)
end

local function fail(msg) io.stderr:write('FAIL: ' .. msg .. '\n'); os.exit(1) end
local function has(list, value) for _, v in ipairs(list) do if v == value then return true end end return false end

local window = { toast_notification = function(_, title, msg) table.insert(toasts, msg) end }
local pane = { get_foreground_process_info = function()
  return { name = pane_argv[1], argv = pane_argv }
end }
local function press(config)
  for _, k in ipairs(config.keys) do
    if k.key == 'phys:P' and k.mods == 'CTRL|ALT' then return k.action.callback(window, pane) end
  end
  fail('Ctrl+Alt+P is not bound')
end

-- Two tools: one tunnel with both forwards and a hold, then the pages that have a URL.
local config = reset('viz\t21001\t/run/user/1001/viz/http.sock\thttp://127.0.0.1:21001/__viz/login?code=x\r\n'
  .. 'other\t21002\tlocalhost:8080\t-\n', true, true)
press(config)
local query = calls[1]
if not (query[1] == 'ssh' and has(query, 'BatchMode=yes') and has(query, 'ClearAllForwardings=yes')
        and query[#query - 1] == 'devbox' and query[#query] == 'bash -lc "forwards toggle"') then
  fail('forwards query: ' .. table.concat(query, ' '))
end
if not background then fail('no tunnel started') end
if not (background[1] == 'cmd.exe' and has(background, '/s') and has(background, '/c')) then
  fail('tunnel not run through cmd /s /c: ' .. table.concat(background, ' '))
end
local expected_line = 'ssh -n -T -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=15'
  .. ' -o ServerAliveCountMax=3 -L 127.0.0.1:21001:/run/user/1001/viz/http.sock'
  .. " -L 127.0.0.1:21002:localhost:8080 devbox bash -lc 'forwards hold viz other' >NUL 2>&1"
if #background ~= 5 or table.concat(background, '|') ~= 'cmd.exe|/d|/s|/c|' .. expected_line then
  fail('Windows background argv changed: ' .. table.concat(background, '|'))
end
local line = background[#background]
for _, want in ipairs({ 'ssh -n -T ', 'ExitOnForwardFailure=yes', 'BatchMode=yes', 'ServerAliveInterval=15',
                        '-L 127.0.0.1:21001:/run/user/1001/viz/http.sock', '-L 127.0.0.1:21002:localhost:8080',
                        " devbox bash -lc 'forwards hold viz other' >NUL 2>&1" }) do
  if not line:find(want, 1, true) then fail('tunnel lacks ' .. want .. ': ' .. line) end
end
if line:find('"', 1, true) or line:find('ClearAllForwardings', 1, true) then fail('tunnel command: ' .. line) end
if not (calls[2] and calls[2][1] == 'powershell.exe' and calls[2][#calls[2]]:find('@(21001,21002)', 1, true)) then
  fail('no wait for both ports')
end
if #opened ~= 0 then fail('opening the tunnel opened ' .. table.concat(opened, ' ')) end
if not (toasts[1] or ''):find('devbox: viz 21001, other 21002', 1, true) then fail('toast: ' .. tostring(toasts[1])) end

-- `viz open` on the host: a page opens on a forwarded port, nothing else does.
local function viz_open(value, name)
  opened, toasts = {}, {}
  handlers['user-var-changed'](window, pane, name or 'viz_open', value)
end
viz_open('21001 /__viz/login?code=x&next=%2F2026-11-06%2Fa.html')
if opened[1] ~= 'http://127.0.0.1:21001/__viz/login?code=x&next=%2F2026-11-06%2Fa.html' then
  fail('viz open: ' .. table.concat(opened, ' '))
end
viz_open('9999 /')
if #opened ~= 0 or not (toasts[1] or ''):find('not forwarded', 1, true) then fail('opened an unforwarded port') end
for _, bad in ipairs({ '21001 //evil.example/', '21001 /a b', '21001 /x"&calc', '21001', 'x /' }) do
  viz_open(bad)
  if #opened ~= 0 then fail('opened ' .. opened[1] .. ' for ' .. bad) end
end
viz_open('21001 /', 'other_var')
if #opened ~= 0 then fail('acted on another user variable') end

-- Pressed while open: the host closed them; no tunnel, and no page opens there.
press(reset('closed\n', true, true))
if background or #opened ~= 0 or not (toasts[1] or ''):find('devbox: closed', 1, true) then
  fail('toggle off: ' .. tostring(toasts[1]))
end
viz_open('21001 /')
if #opened ~= 0 then fail('opened a page on a closed tunnel') end

-- A line with cmd.exe metacharacters is not a forward.
press(reset('viz\t21001\t/tmp/x&calc\thttp://127.0.0.1:21001/\n', true, true))
if background then fail('forwarded a target with & in it') end

-- One tool failing still forwards the rest, and the toast says what failed.
press(reset('viz\t21001\t/s\thttp://127.0.0.1:21001/\n', false, true))
if not background or not (toasts[1] or ''):find('viz forward failed', 1, true) then
  fail('partial failure: ' .. tostring(toasts[1]))
end

-- Nothing to forward: no tunnel, no page.
press(reset('', false, true))
if background or #opened ~= 0 or not (toasts[1] or ''):find('No forwards from devbox', 1, true) then
  fail('empty forwards: ' .. tostring(toasts[1]))
end

-- Ports that never answer: not recorded as forwarded.
GLOBAL.forwarded_ports = nil
press(reset('viz\t21001\t/s\thttp://127.0.0.1:21001/\n', true, false))
if not (toasts[1] or ''):find('did not come up', 1, true) then fail('dead tunnel: ' .. tostring(toasts[1])) end
viz_open('21001 /')
if #opened ~= 0 then fail('opened a page on a tunnel that never came up') end

-- The command palette lists it.
local entries = handlers['augment-command-palette'] and handlers['augment-command-palette']() or {}
if not (entries[1] and entries[1].brief:find('Ctrl+Alt+P', 1, true) and entries[1].action.callback) then
  fail('no command palette entry')
end

-- WSL adds forwards to the existing master and keeps a shared hold channel.
local listing = 'viz\t21001\t/run/user/1001/viz/http.sock\t-\nother\t21002\tlocalhost:8080\t-\n'
GLOBAL.forwarded_ports, GLOBAL.shared_forwards = nil, nil
config = reset(listing, true, true, 'wsl', 'Ubuntu')
press(config)
if not (calls[1][1] == 'wsl.exe' and has(calls[1], 'check') and has(calls[1], 'Ubuntu')) then fail('no WSL master check') end
for i, spec in ipairs { '127.0.0.1:21001:/run/user/1001/viz/http.sock', '127.0.0.1:21002:localhost:8080' } do
  local a = calls[i + 2]
  if not (has(a, '-O') and has(a, 'forward') and has(a, '-L') and has(a, spec)
      and has(a, 'ControlMaster=no') and has(a, 'BatchMode=yes') and has(a, 'ProxyCommand=false')) then
    fail('WSL forward: ' .. table.concat(a, ' '))
  end
end
if not (background and background[1] == 'wsl.exe' and has(background, 'sh') and has(background, 'Ubuntu')) then fail('no WSL hold supervisor') end
local script = background[#background]
local f = assert(io.open(arg[2], 'wb')); f:write(script); f:close()
if os.getenv('WEZTERM_SUPERVISOR_OUT') then
  local f = assert(io.open(os.getenv('WEZTERM_SUPERVISOR_OUT'), 'wb')); f:write(script); f:close()
end
for _, text in ipairs { 'forwards hold --shared viz other', 'trap cleanup EXIT', "'cancel'", 'forwards close', 'ClearAllForwardings=yes', '>/dev/null 2>&1' } do
  if not script:find(text, 1, true) then fail('hold supervisor lacks ' .. text) end
end
if calls[#calls][1] ~= 'powershell.exe' then fail('no Windows localhost readiness check') end
viz_open('21001 /')
if opened[1] ~= 'http://127.0.0.1:21001/' then fail('WSL forward not recorded') end

-- Rejected connection identity cannot toggle or open a page on another master.
for _, args in ipairs {
  { 'wsl.exe', 'ssh', '-p22', 'devbox' },
  { 'wsl.exe', 'ssh', 'devbox', '-l', 'root' },
  { 'wsl.exe', 'ssh', 'devbox', '-p', '2222' },
} do
  for _, perform in ipairs { function() press(config) end, function() viz_open('21001 /') end } do
    calls, toasts = {}, {}
    pane_argv = args; perform()
    if #calls ~= 0 or #toasts ~= 1 or not toasts[1]:find('start the tab as ssh ALIAS', 1, true) then
      fail('connection options were silently discarded')
    end
  end
end
for _, perform in ipairs { function() press(config) end, function() viz_open('21001 /') end } do
  calls, toasts = {}, {}
  pane_argv = { 'wsl.exe', '-d', 'Another', 'ssh', 'devbox' }; perform()
  if #calls ~= 0 or #toasts ~= 1 or not toasts[1]:find('WSL distribution mismatch', 1, true) then
    fail('distribution mismatch addressed another master')
  end
end

-- Reloaded config retains the exact specifications needed to cancel.
press(reset('closed\n', true, true, 'wsl', 'Ubuntu'))
if not (has(calls[3], 'cancel') and has(calls[4], 'cancel') and #calls == 4) then fail('WSL close did not cancel both ports') end
if background then fail('WSL close started a tunnel') end
viz_open('21001 /')
if #opened ~= 0 then fail('opened a cancelled WSL port') end

-- Default distro omits -d; no master means one toast and no other action.
master_ok = false
press(reset(listing, true, true, 'wsl'))
if not (#calls == 1 and not has(calls[1], '-d') and not background and #toasts == 1
    and toasts[1] == 'devbox: not connected; reconnect the tab') then fail('WSL disconnect handling') end
master_ok = true

local function has_remote_close()
  for _, a in ipairs(calls) do if a[#a] == 'bash -lc "forwards close"' then return true end end
end
hold_ready = false
press(reset(listing, true, true, 'wsl'))
if not has_remote_close() then fail('failed hold left remote hold running') end
if not toasts[1]:find('hold on devbox did not start', 1, true) or GLOBAL.shared_forwards.devbox then fail('failed shared hold not cleaned up') end
hold_ready = true

-- A partial bind failure cancels previously added ports and never starts hold.
add_fail_port = '21002'
press(reset(listing, true, true, 'wsl'))
if background or not has(calls[5], 'cancel') or not toasts[1]:find('bind failed', 1, true) then fail('WSL partial bind cleanup') end
add_fail_port = nil

-- A listener WSL exposes but Windows cannot reach is cleaned up and rejected.
press(reset(listing, true, false, 'wsl'))
if not has_remote_close() then fail('unreachable listener left remote hold running') end
if not toasts[1]:find('did not come up', 1, true) then fail('WSL localhost failure toast') end
if not (has(calls[#calls - 2], 'cancel') and has(calls[#calls - 1], 'cancel')) then fail('WSL localhost failure cleanup') end
if GLOBAL.forwarded_ports.devbox then fail('WSL unreachable ports allowed browser opens') end

-- Disconnect and a replacement master cannot reuse the old browser allowlist.
press(reset(listing, true, true, 'wsl'))
master_ok = false
viz_open('21001 /')
if #opened ~= 0 or toasts[1] ~= 'devbox: not connected; reconnect the tab' then fail('dead master allowed browser open') end
master_ok = true
press(reset(listing, true, true, 'wsl'))
master_pid = '74'
viz_open('21001 /')
if #opened ~= 0 or not toasts[1]:find('not forwarded', 1, true) then fail('replacement master inherited old forwards') end
EOF

"$NVIM_BIN" --headless --clean -l "$driver" "${WEZTERM_TEST_CONFIG:-$ROOT/configs/wezterm.lua}" "$TEST_ROOT/supervisor.sh"
# Execute the generated supervisor against a fake SSH master. A replacement
# master must never lose its forwards when the old hold finishes.
mkdir "$TEST_ROOT/bin"
cat > "$TEST_ROOT/bin/ssh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SHIM_LOG"
for arg do
  case "$arg" in
    check) printf 'Master running (pid=%s)\n' "$SHIM_PID" >&2; exit 0 ;;
    cancel) exit 0 ;;
  esac
done
exit 0
EOF
chmod +x "$TEST_ROOT/bin/ssh"
for pid in 74 73; do
  shim_log="$TEST_ROOT/ssh-$pid.log"
  PATH="$TEST_ROOT/bin:$PATH" SHIM_LOG="$shim_log" SHIM_PID="$pid" sh "$TEST_ROOT/supervisor.sh"
  python3 - "$shim_log" "$pid" <<'PY_CHECK'
from pathlib import Path
import sys
calls = Path(sys.argv[1]).read_text().splitlines()
checks = [line for line in calls if ' -O check ' in line]
cancels = [line for line in calls if ' -O cancel ' in line]
if sys.argv[2] == '73':
    assert len(checks) == 1 and len(cancels) == 2, ('same master supervisor missed cleanup', calls)
else:
    assert len(checks) == 1 and len(cancels) == 0, ('replacement master supervisor canceled forwards', calls)
PY_CHECK
done
if [[ "${WEZTERM_SKIP_MUTATIONS:-0}" != 1 ]]; then
  python3 "$ROOT/tests/lib/wezterm-forward-mutations.py" "$ROOT" "$TEST_ROOT"
fi
echo 'wezterm-forwards: ok'
