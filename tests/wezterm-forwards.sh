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
local getenv = os.getenv
os.getenv = function(name)
  if name == 'USERPROFILE' then return arg[2] end
  return getenv(name)
end
local calls, opened, toasts, background, pane_argv
local pane_id, mux_panes = 1, nil   -- the pressing pane's id; the panes WezTerm's mux lists
local mux_windows                   -- or the mux's windows, each a list of panes
local mux_reads, process_reads = 0, 0
local procs = {}                    -- pid -> process info, for wezterm.procinfo
local hooks, toggle_replies = {}, {}   -- text -> run once inside a call naming it; outputs for the next toggles
local early = {}                       -- text -> run once inside a call naming it, before the host acts on it
local host_holds = {}                  -- the host's live holds by id, as bin/forwards keeps them
local query_takes                      -- seconds the next forwards queries take on the host
-- viz's slowest start that still succeeds (lib/viz/access.py): a first ping,
-- then each retry's pause and ping.
local viz_budget
do
  local f = assert(io.open(arg[4], 'rb')); local viz = f:read('*a'); f:close()
  local tries = tonumber(viz:match('for _ in range%((%d+)%):%s*time%.sleep'))
  local pause = tonumber(viz:match('time%.sleep%(([%d.]+)%)'))
  local ping = tonumber(viz:match("__init__%('localhost', timeout=([%d.]+)%)"))
  if not (tries and pause and ping) then io.stderr:write('FAIL: viz startup budget not found\n'); os.exit(1) end
  viz_budget = ping + tries * (pause + ping)
end
local clock, real_time = 1000, os.time
os.time = function(t) if t then return real_time(t) end return clock end

-- wezterm.GLOBAL as WezTerm stores it (share-data): every reference to an
-- object shares its fields; assigning a table, or a value read from GLOBAL,
-- stores a fresh copy; nil is stored as Null, which indexing reads as nil but
-- pairs still yields, with a truthy value, in key order.
local NULL, NULL_VALUE = {}, setmetatable({}, { __tostring = function() return 'Null' end })
local raw_pairs, raw_ipairs = pairs, ipairs
local new_global
local function plain(v)
  local mt = type(v) == 'table' and getmetatable(v)
  if not (mt and mt.data) then return v end
  local t = {}
  for k, x in raw_pairs(mt.data) do if x ~= NULL then t[k] = plain(x) end end
  return t
end
local function stored(v)
  if v == nil then return NULL end
  if type(v) ~= 'table' then return v end
  local data = {}
  for k, x in raw_pairs(plain(v)) do data[k] = stored(x) end
  return new_global(data)
end
new_global = function(data)
  return setmetatable({}, {
    data = data,
    __index = function(_, k) local x = data[k]; if x == NULL then return nil end return x end,
    __newindex = function(_, k, x) data[k] = stored(x) end,
    __pairs = function()
      local keys = {}
      for k in raw_pairs(data) do table.insert(keys, k) end
      table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
      local i = 0
      return function()
        i = i + 1
        local k = keys[i]
        if k == nil then return nil end
        return k, data[k] == NULL and NULL_VALUE or data[k]
      end
    end,
    __ipairs = function()
      local i = 0
      return function() i = i + 1; local x = data[i]; if x ~= nil and x ~= NULL then return i, x end end
    end,
  })
end
pairs = function(t) local mt = getmetatable(t); if mt and mt.__pairs then return mt.__pairs(t) end return raw_pairs(t) end
ipairs = function(t) local mt = getmetatable(t); if mt and mt.__ipairs then return mt.__ipairs(t) end return raw_ipairs(t) end
local handlers, GLOBAL = {}, new_global({})   -- GLOBAL outlives config reloads, as in WezTerm
local master_ok, master_pid, add_fail_port, hold_ready = true, '73', nil, true
local function has_value(list, value) for _, v in ipairs(list) do if v == value then return true end end return false end

local respond
local function reset(forwards_out, forwards_ok, port_ok, route, distro)
  host_holds = {}
  respond = function(argv)
    local out = forwards_out
    local remote = argv[#argv]
    if remote:find('forwards toggle', 1, true) then
      if #toggle_replies > 0 then out = table.remove(toggle_replies, 1) end
      if query_takes then   -- cut off at the host's limit, or WSL's
        local limit = tonumber(remote:match('^timeout (%d+) ')) or math.huge
        for i, x in ipairs(argv) do if x == 'timeout' and argv[i - 1] == '--exec' then limit = math.min(limit, tonumber(argv[i + 1])) end end
        if query_takes > limit then return false, '', '' end
      end
      if out:match('^closed') then host_holds = {} end
    end
    if remote:find('forwards close', 1, true) then
      local id, answer = remote:match('forwards close ([%w%._%-]+)'), ''
      if not id then host_holds = {}
      elseif host_holds[id] then host_holds[id] = nil; answer = 'closed'
      else
        answer = 'none'
        for other in pairs(host_holds) do if other:match('^[^.]*') == id:match('^[^.]*') then answer = 'held' end end
      end
      return forwards_ok, answer .. '\n', forwards_ok and '' or 'close failed'
    end
    if argv[1] == 'wsl.exe' then
      if has_value(argv, 'check') then return master_ok, '', master_ok and ('Master running (pid=' .. master_pid .. ')') or 'no master' end
      if has_value(argv, 'forward') then
        return not (add_fail_port and table.concat(argv, ' '):find(add_fail_port, 1, true)), '', 'bind failed'
      end
      if has_value(argv, 'cancel') then return true, '', '' end
      if argv[#argv]:find('forwards status', 1, true) then return hold_ready, '', '' end
      return forwards_ok, out, forwards_ok and '' or 'viz forward failed'
    end
    if argv[1] == 'ssh' then return forwards_ok, out, forwards_ok and '' or 'viz forward failed' end
    if argv[1] == 'powershell.exe' then return port_ok, '', '' end
    return false, '', 'unexpected'
  end
  calls, opened, toasts, background = {}, {}, {}, nil
  pane_argv = { 'ssh.exe', '-p', '22', 'devbox' }
  if route == 'wsl' then
    pane_argv = distro and { 'wsl.exe', '-d', distro, '--exec', 'ssh', 'devbox' }
      or { 'wsl.exe', 'ssh', 'devbox' }
  end
  package.loaded.wezterm = {
    GLOBAL = GLOBAL,
    config_builder = function() return {} end,
    add_to_config_reload_watch_list = function() end,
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
      local line = table.concat(argv, ' ')
      for text, before in pairs(early) do
        if line:find(text, 1, true) then early[text] = nil; before(); break end
      end
      local ok, out, err = respond(argv)
      -- Another callback runs while this child is awaited: its result is
      -- already decided, as a child's output can be pending.
      for text, during in pairs(hooks) do
        if line:find(text, 1, true) then hooks[text] = nil; during(); break end
      end
      return ok, out, err
    end,
    background_child_process = function(argv)
      background = argv
      local id = table.concat(argv, ' '):match('forwards hold [%w%- ]-%-%-id ([%w%._%-]+)')
      if id then host_holds[id] = true end
    end,
    procinfo = { get_info_for_pid = function(pid) process_reads = process_reads + 1; return procs[pid] end },
    open_with = function(url) table.insert(opened, url) end,
    mux = { all_windows = function()
      mux_reads = mux_reads + 1
      local windows = {}
      for _, panes in ipairs(mux_windows or { mux_panes or {} }) do
        local tabs = {}
        for _, p in ipairs(panes) do table.insert(tabs, { panes = function() return { p } end }) end
        table.insert(windows, { tabs = function() return tabs end })
      end
      return windows
    end },
  }
  local f = assert(io.open(arg[2] .. '\\.wezterm.local.lua', 'wb'))
  f:write("return { SSH_ROUTE = '" .. (route or 'windows') .. "', SSH_WSL_DISTRO = " .. (distro and string.format('%q', distro) or 'nil') .. " }")
  f:close()
  return dofile(config_path)
end

local function fail(msg) io.stderr:write('FAIL: ' .. msg .. '\n'); os.exit(1) end
local function has(list, value) for _, v in ipairs(list) do if v == value then return true end end return false end

local window = { toast_notification = function(_, title, msg) table.insert(toasts, msg) end }
local pane = { get_foreground_process_info = function()
  process_reads = process_reads + 1
  return { name = pane_argv[1], argv = pane_argv }
end, pane_id = function() return pane_id end }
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
        and query[#query - 1] == 'devbox' and query[#query] == 'timeout 90 bash -lc "forwards toggle"') then
  fail('forwards query: ' .. table.concat(query, ' '))
end
if not background then fail('no tunnel started') end
if not (background[1] == 'cmd.exe' and has(background, '/s') and has(background, '/c')) then
  fail('tunnel not run through cmd /s /c: ' .. table.concat(background, ' '))
end
local hold_id = background[#background]:match("forwards hold %-%-id (w%.%d+%-%d+) viz other")
if not hold_id then fail('the tunnel\'s hold has no id: ' .. background[#background]) end
local expected_line = 'ssh -n -T -o BatchMode=yes -o ExitOnForwardFailure=yes -o ServerAliveInterval=15'
  .. ' -o ServerAliveCountMax=3 -L 127.0.0.1:21001:/run/user/1001/viz/http.sock'
  .. " -L 127.0.0.1:21002:localhost:8080 devbox bash -lc 'forwards hold --id " .. hold_id .. " viz other' >NUL 2>&1"
if #background ~= 5 or table.concat(background, '|') ~= 'cmd.exe|/d|/s|/c|' .. expected_line then
  fail('Windows background argv changed: ' .. table.concat(background, '|'))
end
local line = background[#background]
for _, want in ipairs({ 'ssh -n -T ', 'ExitOnForwardFailure=yes', 'BatchMode=yes', 'ServerAliveInterval=15',
                        '-L 127.0.0.1:21001:/run/user/1001/viz/http.sock', '-L 127.0.0.1:21002:localhost:8080',
                        " viz other' >NUL 2>&1" }) do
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
config = reset(listing, true, true, 'wsl', 'Ubuntu')
pane_argv = { 'wsl.exe', '-d', 'Ubuntu', 'ssh', 'you@devbox' }; press(config)
f = assert(io.open(arg[3], 'wb')); f:write(background[#background]); f:close()
config = reset(listing, true, true, 'wsl', 'Ubuntu'); press(config)
if os.getenv('WEZTERM_SUPERVISOR_OUT') then
  local f = assert(io.open(os.getenv('WEZTERM_SUPERVISOR_OUT'), 'wb')); f:write(script); f:close()
end
for _, text in ipairs { 'forwards hold --shared --id m73.', ' viz other', 'trap cleanup EXIT', "'cancel'", 'forwards close m73.', 'ClearAllForwardings=yes', '>/dev/null 2>&1' } do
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
  for _, a in ipairs(calls) do if a[#a]:find('forwards close', 1, true) then return true end end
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

-- Forwards close with the last tab on their host, as Ctrl+Alt+P's close does,
-- a minute after it closes (a reconnect grace), and never for a tab still
-- open, a tab that comes back within the minute, another host, or forwards
-- never opened.
local GRACE, BUSY = 61, 421
local function tab(id, argv)
  local t = { argv = argv }
  t.pane_id = function() return id end
  t.get_foreground_process_info = function()
    process_reads = process_reads + 1
    return t.info or { name = t.argv[1], argv = t.argv }
  end
  return t
end
local function tick(seconds)
  if not handlers['update-status'] then fail('no update-status handler watches for the last tab') end
  clock = clock + (seconds or 1)
  handlers['update-status'](window, pane)
end
local function remote_closes(host)
  local n = 0
  for _, a in ipairs(calls) do
    if a[#a]:find('forwards close', 1, true) and a[#a - 1] == host then n = n + 1 end
  end
  return n
end
local function cancels(host)
  local n = 0
  for _, a in ipairs(calls) do if has(a, 'cancel') and a[#a] == host then n = n + 1 end end
  return n
end
for _, r in ipairs { 'windows', 'wsl' } do
  local on = function(host, ...)
    local a = r == 'wsl' and { 'wsl.exe', 'ssh' } or { 'ssh.exe' }
    for _, x in ipairs { ... } do table.insert(a, x) end
    table.insert(a, host)
    return a
  end
  local function open(host, id)
    pane_id, pane_argv = id, on(host)
    press(config)
    if not (GLOBAL.forwarded_ports and GLOBAL.forwarded_ports[host]) then fail(r .. ': forwards did not open on ' .. host) end
    calls, toasts = {}, {}
  end
  local function fresh()
    for k in pairs(GLOBAL) do GLOBAL[k] = nil end
    master_ok, master_pid = true, '73'
    config = reset(listing, true, true, r ~= 'windows' and r or nil)
    mux_panes, mux_windows = {}, nil
  end
  local function quiet(what)   -- nothing ran: no command, toast, mux listing or process read
    if #calls ~= 0 or #toasts ~= 0 or mux_reads ~= 0 or process_reads ~= 0 then
      fail(r .. ': ' .. what .. ': calls ' .. #calls .. ', toasts ' .. #toasts .. ', mux ' .. mux_reads .. ', reads ' .. process_reads)
    end
  end

  -- Never opened: nothing runs, whatever the tabs do.
  fresh(); calls, toasts, mux_reads, process_reads = {}, {}, 0, 0
  tick(); mux_panes = { tab(5, on('devbox')) }; tick(); mux_panes = {}; tick(GRACE)
  quiet('acted with no forwards open')

  -- The pressing tab stays: switched away, reconnecting (PowerShell for a
  -- moment), or idle, its forwards stay open, and no process is read.
  fresh(); open('devbox', 1); mux_panes = { pane }; mux_reads, process_reads = 0, 0
  tick(); pane_argv = { 'powershell.exe', '-NoLogo' }; tick(); tick(GRACE)
  if #calls ~= 0 or #toasts ~= 0 then fail(r .. ': closed forwards while their tab is open') end
  if process_reads ~= 0 then fail(r .. ': read processes while the opening tab is open') end

  -- A second tab on the host keeps them; the last one closing closes them, once,
  -- after the grace.
  pane_argv = on('devbox'); mux_panes = { pane, tab(2, on('devbox')) }; tick()
  mux_panes = { tab(2, on('devbox')) }; tick(); tick(GRACE)
  if remote_closes('devbox') ~= 0 then fail(r .. ': closed forwards while a second tab is on the host') end
  mux_panes = {}; tick()
  if remote_closes('devbox') ~= 0 then fail(r .. ': closed forwards before the reconnect grace') end
  tick(GRACE); tick()
  if remote_closes('devbox') ~= 1 then fail(r .. ': last tab closed: ' .. remote_closes('devbox') .. ' remote closes') end
  if r == 'wsl' and (cancels('devbox') ~= 2 or GLOBAL.shared_forwards.devbox) then fail('wsl: last tab did not cancel both forwards') end
  if GLOBAL.forwarded_ports.devbox then fail(r .. ': closed forwards still allow pages') end
  if #toasts > 1 then fail(r .. ': more than one toast for the last tab: ' .. table.concat(toasts, ' | ')) end
  viz_open('21001 /')
  if #opened ~= 0 then fail(r .. ': opened a page after the last tab closed') end
  -- Closed: later status updates list no panes and read no process.
  calls, toasts, mux_reads, process_reads = {}, {}, 0, 0
  mux_panes = { tab(7, { 'powershell.exe' }) }; tick(); tick(); tick(GRACE)
  quiet('idle after the close')

  -- A second tab already on the host, reconnecting (in another window) at the
  -- moment the opening tab closes, keeps them once it is back within the minute.
  fresh(); open('devbox', 1)
  local b = tab(2, on('devbox'))
  mux_windows = { { tab(1, on('devbox')) }, { b } }; tick(); tick()
  b.argv = { 'powershell.exe', '-NoLogo' }; mux_windows = { {}, { b } }; tick(); tick(20)
  b.argv = on('devbox'); tick(); tick(GRACE); tick(GRACE)
  if remote_closes('devbox') ~= 0 then fail(r .. ': second tab reconnecting as the opener closed lost the forwards') end
  mux_windows = { {} }; tick(); tick(GRACE); tick()
  if remote_closes('devbox') ~= 1 then fail(r .. ': adopted second tab closed: ' .. remote_closes('devbox') .. ' remote closes') end

  -- A remaining tab on the same host however it was started: user@host, or
  -- options with values (tools refuse those in WSL, a tab still counts).
  for _, remaining in ipairs { on('you@devbox'), on('devbox', '-p', '22'), on('devbox', '-l', 'you', '-tA') } do
    fresh(); open('devbox', 1)
    mux_panes = { tab(1, on('devbox')), tab(2, remaining) }; tick()
    mux_panes = { tab(2, remaining) }; tick(); tick(GRACE); tick(GRACE)
    if remote_closes('devbox') ~= 0 then fail(r .. ': missed a remaining tab: ' .. table.concat(remaining, ' ')) end
  end
  fresh(); open('you@devbox', 1)
  mux_panes = { tab(2, on('devbox')) }; tick(); tick(GRACE); tick(GRACE)
  if remote_closes('you@devbox') ~= 0 then fail(r .. ': opened as user@host, missed the remaining host tab') end

  -- WezTerm on Windows reports a tab started through WSL as wslhost.exe; the
  -- wsl.exe above it names the host, and that tab keeps the forwards too.
  if r == 'wsl' then
    procs = { [47928] = { name = 'wsl.exe', argv = { 'C:\\Windows\\system32\\wsl.exe', '-d', 'Ubuntu', 'ssh', 'devbox' } } }
    local w = tab(2)
    w.info = { name = 'wslhost.exe', argv = { '', '--distro-id', '{0}', '--parent', '796' }, ppid = 47928 }
    fresh(); open('devbox', 1)
    mux_panes = { tab(1, on('devbox')), w }; tick()
    mux_panes = { w }; tick(); tick(GRACE); tick(GRACE)
    if remote_closes('devbox') ~= 0 then fail('wsl: missed a remaining tab reported as wslhost.exe') end
    mux_panes = {}; tick(); tick(GRACE); tick()
    if remote_closes('devbox') ~= 1 then fail('wsl: the wslhost.exe tab closing did not close the forwards') end
    procs = {}
  end

  -- Another host's forwards stay with its own tab.
  fresh(); open('devbox', 1); open('otherbox', 3)
  mux_panes = { tab(1, on('devbox')), tab(3, on('otherbox')) }; tick()
  mux_panes = { tab(3, on('otherbox')) }; tick(); tick(GRACE); tick()
  if remote_closes('devbox') ~= 1 or remote_closes('otherbox') ~= 0 or not GLOBAL.forwarded_ports.otherbox then
    fail(r .. ': closing one host\'s last tab touched another host')
  end
  if r == 'wsl' and (cancels('otherbox') ~= 0 or not GLOBAL.shared_forwards.otherbox) then fail('wsl: cancelled another host\'s forwards') end

  -- Two hosts' openers gone in one update, a third pane on the second host:
  -- closing the first must not lose the second's adoption of that pane.
  local function holds(host, id)
    local panes = GLOBAL.forward_panes and GLOBAL.forward_panes[host]
    return panes and panes[tostring(id)]
  end
  fresh(); open('hosta', 1); open('hostz', 2)
  mux_panes = { tab(3, on('hostz')) }; tick()
  if not holds('hostz', 3) then fail(r .. ': an update that also handled hosta lost hostz\'s adopted tab') end
  -- hosta closes in the update where hostz's tab changes again.
  mux_panes = { tab(4, on('hostz')) }; tick(GRACE)
  if remote_closes('hosta') ~= 1 then fail(r .. ': hosta closes: ' .. remote_closes('hosta')) end
  if not holds('hostz', 4) then fail(r .. ': closing hosta lost hostz\'s adopted tab') end
  if remote_closes('hostz') ~= 0 then fail(r .. ': closed hostz with its tab open') end
  -- The next update drops closed hosta from the stored object; hostz's tab changes too.
  mux_panes = { tab(5, on('hostz')) }; tick()
  if not holds('hostz', 5) then fail(r .. ': rewriting the closed host away lost hostz\'s adopted tab') end

  -- Ctrl+Alt+P in a new tab while the close awaits the host: refused, and
  -- nothing it would start can be cancelled or forgotten by the old close.
  fresh(); open('devbox', 1); mux_panes = {}; tick()
  local during_calls, during_background
  hooks['forwards close'] = function()
    local before = #calls
    pane_id, pane_argv, background = 9, on('devbox'), nil
    press(config)
    during_calls, during_background = #calls - before, background
  end
  tick(GRACE)
  if not during_calls then fail(r .. ': the close did not run') end
  if during_calls ~= 0 or during_background then fail(r .. ': opened forwards while their close was pending') end
  if not (toasts[1] or ''):find('closing', 1, true) then fail(r .. ': no toast for a press during the close: ' .. table.concat(toasts, ' | ')) end
  calls, toasts = {}, {}
  pane_argv = on('devbox'); press(config)
  if not GLOBAL.forwarded_ports.devbox then fail(r .. ': could not reopen after the close') end

  -- The same from a tab on the host as user@host: the same host, refused too.
  fresh(); open('devbox', 1); mux_panes = {}; tick()
  during_calls, during_background = nil, nil
  hooks['forwards close'] = function()
    local before = #calls
    pane_id, pane_argv, background = 9, on('you@devbox'), nil
    press(config)
    during_calls, during_background = #calls - before, background
  end
  tick(GRACE)
  if during_calls ~= 0 or during_background then fail(r .. ': a user@host tab opened forwards while their close was pending') end

  -- Every child of an operation has a time limit, so a close still waiting a
  -- minute later is live: a press then is refused, whatever the clock says.
  fresh(); open('devbox', 1); mux_panes = {}; tick()
  during_calls, during_background = nil, nil
  hooks['forwards close'] = function()
    clock = clock + 61
    local before = #calls
    pane_id, pane_argv, background = 9, on('devbox'), nil
    press(config); press(config)
    during_calls, during_background = #calls - before, background
  end
  tick(GRACE)
  if during_calls ~= 0 or during_background then fail(r .. ': a press a minute into a live close ran') end

  -- Past BUSY seconds (a reload cut an operation short) a new opening may
  -- start; an old close that returns after it must leave it alone.
  local function survives(what, at)
    local late = 0
    for i = at + 1, #calls do if has(calls[i], 'cancel') then late = late + 1 end end
    if late ~= 0 then fail(r .. ': ' .. what .. ' cancelled the reopened forwards') end
    if not GLOBAL.forwarded_ports.devbox then fail(r .. ': ' .. what .. ' forgot the reopened forwards') end
    if r == 'wsl' and not GLOBAL.shared_forwards.devbox then fail('wsl: ' .. what .. ' forgot the reopened shared forwards') end
    if not holds('devbox', 9) then fail(r .. ': ' .. what .. ' forgot the reopened tab') end
  end
  fresh(); open('devbox', 1); mux_panes = {}; tick()
  local reopened_at
  hooks['forwards close'] = function()
    clock = clock + BUSY
    pane_id, pane_argv = 9, on('devbox')
    press(config)
    reopened_at = #calls
  end
  tick(GRACE)
  if not reopened_at then fail(r .. ': the close did not run') end
  survives('a stale close', reopened_at)
  calls, toasts = {}, {}
  mux_panes = { tab(9, on('devbox')) }; tick(); tick(GRACE)
  if remote_closes('devbox') ~= 0 then fail(r .. ': the reopened forwards closed with their tab open') end

  -- The same for Ctrl+Alt+P's own close: a minute in, a press is refused;
  -- past BUSY seconds, the old toggle's "closed" leaves the new opening alone.
  fresh(); open('devbox', 1)
  during_calls = nil
  toggle_replies = { 'closed\n' }
  hooks['forwards toggle'] = function()
    clock = clock + 61
    local before = #calls
    pane_id, pane_argv = 9, on('devbox')
    press(config)
    during_calls = #calls - before
  end
  pane_id, pane_argv = 1, on('devbox'); press(config)
  if during_calls ~= 0 then fail(r .. ': a press a minute into a live toggle ran') end
  if GLOBAL.forwarded_ports.devbox then fail(r .. ': the toggle did not close') end
  fresh(); open('devbox', 1)
  reopened_at = nil
  toggle_replies = { 'closed\n' }
  hooks['forwards toggle'] = function()
    clock = clock + BUSY
    pane_id, pane_argv = 9, on('devbox')
    press(config)
    reopened_at = #calls
  end
  pane_id, pane_argv = 1, on('devbox'); press(config)
  if not reopened_at then fail(r .. ': the toggle did not run') end
  survives('a stale toggle', reopened_at)

  -- A close names the hold it ends. An old close that reaches the host only
  -- after a newer opening (past BUSY seconds, Ctrl+Alt+P's close, then an
  -- opening) leaves that opening's hold, and in WSL its forwards, alone.
  fresh(); open('devbox', 1); mux_panes = {}; tick()
  reopened_at = nil
  early['forwards close'] = function()
    clock = clock + BUSY
    pane_id, pane_argv = 9, on('devbox')
    toggle_replies = { 'closed\n' }; press(config); press(config)
    reopened_at = #calls
  end
  tick(GRACE)
  if not reopened_at then fail(r .. ': the close did not run') end
  local new_id = (GLOBAL.forward_holds or {}).devbox
  if not (new_id and host_holds[new_id]) then fail(r .. ': an old close ended the newer opening\'s hold') end
  survives('an old close', reopened_at)

  -- The query starts what the tools serve: viz's slowest start that still
  -- succeeds opens (a ninth ping, too); one past the query's limit is cut off
  -- and releases the host.
  for _, takes in ipairs { 17, viz_budget + 10 } do
    fresh(); query_takes = takes
    pane_id, pane_argv = 1, on('devbox'); press(config)
    query_takes = nil
    if not (GLOBAL.forwarded_ports or {}).devbox then fail(r .. ': a forwards query taking ' .. takes .. ' s did not open') end
  end
  fresh(); query_takes = 200; calls, toasts = {}, {}
  pane_id, pane_argv = 1, on('devbox'); press(config)
  query_takes = nil
  if (GLOBAL.forwarded_ports or {}).devbox or (GLOBAL.forward_busy and GLOBAL.forward_busy.devbox) then
    fail(r .. ': a query past its limit opened or kept the host')
  end

  -- WSL: a stale readiness check (old master 73) returning after a newer
  -- opening on master 74 records and clears nothing.
  if r == 'wsl' then
    fresh(); open('devbox', 1); mux_panes = {}; tick()
    reopened_at = nil
    hooks[' -O check '] = function()
      clock = clock + BUSY
      master_pid = '74'
      pane_id, pane_argv = 9, on('devbox')
      press(config)
      reopened_at = #calls
    end
    tick(GRACE)
    if not reopened_at then fail('wsl: the close did not check the master') end
    survives('a stale readiness check', reopened_at)
    if GLOBAL.ssh_masters.devbox ~= '74' then fail('wsl: a stale readiness check recorded master ' .. tostring(GLOBAL.ssh_masters.devbox)) end
  end

  -- Marks: one older than BUSY seconds with nothing live is reclaimed; a
  -- younger one is not. A child cut off at its limit (it fails, printing
  -- nothing) ends the operation and releases the host.
  fresh(); GLOBAL.forward_busy = { devbox = clock - BUSY + 2 }; calls, toasts = {}, {}
  pane_id, pane_argv = 1, on('devbox'); press(config)
  if #calls ~= 0 or not (toasts[1] or ''):find('closing', 1, true) then fail(r .. ': a live mark did not hold') end
  calls, toasts = {}, {}; clock = clock + 2; press(config)
  if not GLOBAL.forwarded_ports.devbox then fail(r .. ': an abandoned mark was not reclaimed') end
  fresh(); config = reset('', false, true, r ~= 'windows' and r or nil)
  pane_id, pane_argv = 1, on('devbox'); press(config)
  if #toasts ~= 1 or (GLOBAL.forward_busy and GLOBAL.forward_busy.devbox) then fail(r .. ': a child cut off at its limit kept the host') end
  config = reset(listing, true, true, r ~= 'windows' and r or nil)
  calls, toasts = {}, {}; pane_argv = on('devbox'); press(config)
  if not GLOBAL.forwarded_ports.devbox then fail(r .. ': could not open after a cut-off child') end

  -- Every child of an opening and a close has its limit: in WSL each runs
  -- under timeout; a command on the host does too, login shell included;
  -- Windows' ssh has a connect timeout and keepalives.
  fresh(); calls = {}
  pane_id, pane_argv = 1, on('devbox'); press(config)       -- an opening
  toggle_replies = { 'closed\n' }; press(config)            -- Ctrl+Alt+P's close
  pane_argv = on('devbox'); press(config); mux_panes = {}; tick(); tick(GRACE)   -- the last-tab close
  if remote_closes('devbox') ~= 1 then fail(r .. ': the limits check missed the last-tab close') end
  for _, a in ipairs(calls) do
    local line = table.concat(a, ' ')
    if a[1] == 'wsl.exe' then
      local at
      for i, x in ipairs(a) do if x == '--exec' then at = i end end
      local want = a[#a]:find('forwards toggle', 1, true) and '95' or '20'
      if not (at and a[at + 1] == 'timeout' and a[at + 2] == want) then fail('wsl: a child without its limit: ' .. line) end
    elseif a[1] == 'ssh' and not (has(a, 'ConnectTimeout=10') and has(a, 'ServerAliveInterval=15') and has(a, 'ServerAliveCountMax=3')) then
      fail('windows: an ssh without its limits: ' .. line)
    end
    local limit = a[#a]:find('forwards toggle', 1, true) and '^timeout 90 ' or '^timeout 15 '
    if a[#a]:find('forwards', 1, true) and not a[#a]:find(limit) then fail(r .. ': a host command without its limit: ' .. a[#a]) end
  end

  -- While one host's close waits on the host, another host's tab comes back:
  -- that host is judged on the panes as they are after the wait.
  fresh(); open('hosta', 1); open('hostz', 2)
  mux_panes = { tab(2, on('hostz')) }; tick()
  mux_panes = {}; tick()
  hooks['forwards close'] = function()
    mux_panes = { tab(3, on('hostz')) }
    clock = clock + 2
  end
  tick(GRACE - 1)
  if remote_closes('hosta') ~= 1 then fail(r .. ': hosta closes: ' .. remote_closes('hosta')) end
  if remote_closes('hostz') ~= 0 or not GLOBAL.forwarded_ports.hostz then
    fail(r .. ': hostz closed on panes listed before hosta\'s close waited')
  end
end

-- WSL: a master already gone took its forwards and hold with it; quiet.
for k in pairs(GLOBAL) do GLOBAL[k] = nil end
config = reset(listing, true, true, 'wsl'); pane_id, pane_argv = 1, { 'wsl.exe', 'ssh', 'devbox' }
press(config); calls, toasts = {}, {}
master_ok = false; mux_panes, mux_windows = {}, nil; tick(); tick(GRACE); tick()
master_ok = true
if remote_closes('devbox') ~= 0 or cancels('devbox') ~= 0 or #toasts ~= 0 then fail('wsl: acted on a dead master') end
if GLOBAL.forwarded_ports.devbox or GLOBAL.shared_forwards.devbox then fail('wsl: dead master left forward state') end
EOF

"$NVIM_BIN" --headless --clean -l "$driver" "${WEZTERM_TEST_CONFIG:-$ROOT/configs/wezterm.lua}" "$TEST_ROOT/supervisor.sh" \
  "$TEST_ROOT/supervisor-user.sh" "$ROOT/lib/viz/access.py"
# Execute the generated supervisor against a fake SSH master. A replacement
# master must never lose its forwards when the old hold finishes.
mkdir "$TEST_ROOT/bin"
cat > "$TEST_ROOT/bin/ssh" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$SHIM_LOG"
for arg do
  case "$arg" in
    check)   # SHIM_NEWER: meanwhile a newer opening on this master closed the hold and started its own
      [ -z "${SHIM_NEWER:-}" ] || echo "$SHIM_NEWER" > "$SHIM_HOLDS"
      printf 'Master running (pid=%s)\n' "$SHIM_PID" >&2; exit 0 ;;
    cancel) exit 0 ;;
  esac
done
# The host's holds (bin/forwards), one id a line in SHIM_HOLDS when set.
holds="${SHIM_HOLDS:-/dev/null}"
case "$*" in
  *'forwards close '*)
    id="${*##*forwards close }"; id="${id%%\"*}"
    if grep -qx "$id" "$holds"; then grep -vx "$id" "$holds" > "$holds.new" || :; mv "$holds.new" "$holds"; echo closed
    elif grep -q "^${id%%.*}\\." "$holds"; then echo held
    else echo none; fi
    exit 0 ;;
  *'forwards close'*) [ -z "${SHIM_HOLDS:-}" ] || : > "$SHIM_HOLDS"; exit 0 ;;
  *'forwards hold'*)
    id="${*##*--id }"; [ -z "${SHIM_HOLDS:-}" ] || echo "${id%% *}" >> "$SHIM_HOLDS"
    [ -z "${SHIM_HOLD:-}" ] || exec sleep "$SHIM_HOLD" ;;
esac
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
# Without WezTerm (it exited, or its tab closed), the supervisor ends the hold
# once no interactive ssh to the host is left in WSL: a fake /proc stands in
# for WSL's processes, and a short poll for the real one.
grep -q '^procs=/proc poll=10 polls=6$' "$TEST_ROOT/supervisor.sh" \
  || { echo 'FAIL: supervisor has no WSL client watch (procs=/proc poll=10 polls=6)' >&2; exit 1; }
sed 's|^procs=/proc poll=10 polls=6$|procs='"$TEST_ROOT"'/proc poll=0.1 polls=3|' "$TEST_ROOT/supervisor.sh" > "$TEST_ROOT/watch.sh"
proc() {   # proc ID COMM ARG...: a process of this user in the fake /proc
  local id="$1" comm="$2"; shift 2
  mkdir -p "$TEST_ROOT/proc/$id"
  printf '%s\n' "$comm" > "$TEST_ROOT/proc/$id/comm"
  printf '%s\0' "$@" > "$TEST_ROOT/proc/$id/cmdline"
}
supervise() {   # supervise [SCRIPT]: run the watching supervisor in the background
  : > "$TEST_ROOT/watch.log"
  PATH="$TEST_ROOT/bin:$PATH" SHIM_LOG="$TEST_ROOT/watch.log" SHIM_PID=73 SHIM_HOLD=30 \
    sh "$TEST_ROOT/${1:-watch.sh}" & supervisor=$!
}
ended() {   # ended SECONDS: the supervisor exits within SECONDS
  local i
  for ((i = 0; i < $1 * 10; i++)); do kill -0 "$supervisor" 2>/dev/null || { wait "$supervisor" || true; return 0; }; sleep 0.1; done
  return 1
}
closed() {   # the hold was closed as Ctrl+Alt+P closes it: remote close, both forwards cancelled
  grep -q 'forwards close' "$TEST_ROOT/watch.log" && [[ "$(grep -c ' -O cancel ' "$TEST_ROOT/watch.log")" == 2 ]]
}
# Not interactive clients: the hold's own ssh and the tools' (ControlMaster=no),
# the master (its title), another host's tab, a non-ssh process naming the host.
not_tabs() {
  rm -rf "$TEST_ROOT/proc"; mkdir -p "$TEST_ROOT/proc"
  proc 101 ssh ssh -o ControlMaster=no -o BatchMode=yes -o ProxyCommand=false -o ControlPath=/home/you/.ssh/cm-tab \
    -n -T -o ClearAllForwardings=yes devbox "bash -lc 'forwards hold --shared viz other'"
  proc 102 ssh /usr/bin/ssh -oControlMaster=no -O check devbox
  proc 103 ssh 'ssh: /home/you/.ssh/cm-tab [mux]'
  proc 104 ssh ssh -tA otherbox
  proc 105 bash bash -c 'ssh devbox'
  proc 106 ssh ssh -o ControlMaster=no devbox
  proc 107 ssh ssh -x -oClearAllForwardings=yes -s devbox sftp
  proc 108 ssh ssh -O check devbox
}
not_tabs
supervise
ended 5 || { kill "$supervisor"; echo 'FAIL: helper, hold or master ssh counted as an interactive client' >&2; exit 1; }
closed || { echo "FAIL: no client: not closed: $(cat "$TEST_ROOT/watch.log")" >&2; exit 1; }
not_tabs; proc 110 ssh ssh -tA devbox; proc 111 ssh /usr/bin/ssh you@devbox
supervise
sleep 1.5
kill -0 "$supervisor" 2>/dev/null || { echo 'FAIL: supervisor ended the hold while a tab is on the host' >&2; exit 1; }
! grep -q 'forwards close\| -O cancel ' "$TEST_ROOT/watch.log" || { echo 'FAIL: closed forwards while a tab is on the host' >&2; exit 1; }
rm -rf "$TEST_ROOT/proc/110"
sleep 1
kill -0 "$supervisor" 2>/dev/null || { echo 'FAIL: user@host tab did not count as a client' >&2; exit 1; }
rm -rf "$TEST_ROOT/proc/111"
ended 5 || { kill "$supervisor"; echo 'FAIL: hold outlived the last interactive client' >&2; exit 1; }
closed || { echo "FAIL: last client gone, but not closed: $(cat "$TEST_ROOT/watch.log")" >&2; exit 1; }
# A client gone just before a poll and back before a full minute (here three
# polls) keeps the hold: the minute counts from the first poll that saw none.
# A sleep shim removes the tab at the end of the second sleep and restores it
# at the end of the fifth, around the checks the watch makes after them.
mkdir -p "$TEST_ROOT/sleepbin"
cat > "$TEST_ROOT/sleepbin/sleep" <<'SLEEP'
#!/bin/sh
[ "$1" = 0.1 ] || exec /bin/sleep "$@"
n=$(($(cat "$SLEEP_COUNT" 2>/dev/null || echo 0) + 1)); echo "$n" > "$SLEEP_COUNT"
/bin/sleep 0.1
[ "$n" != 2 ] || mv "$SLEEP_CLIENT" "$SLEEP_AWAY"
[ "$n" != 5 ] || mv "$SLEEP_AWAY" "$SLEEP_CLIENT"
SLEEP
chmod +x "$TEST_ROOT/sleepbin/sleep"
not_tabs; proc 130 ssh ssh -tA devbox
: > "$TEST_ROOT/watch.log"; rm -f "$TEST_ROOT/sleeps"
PATH="$TEST_ROOT/sleepbin:$TEST_ROOT/bin:$PATH" SLEEP_COUNT="$TEST_ROOT/sleeps" SLEEP_CLIENT="$TEST_ROOT/proc/130" SLEEP_AWAY="$TEST_ROOT/away-130" \
  SHIM_LOG="$TEST_ROOT/watch.log" SHIM_PID=73 SHIM_HOLD=30 sh "$TEST_ROOT/watch.sh" & supervisor=$!
for _ in $(seq 50); do [[ "$(cat "$TEST_ROOT/sleeps" 2>/dev/null)" -ge 7 ]] && break; sleep 0.1; done
kill -0 "$supervisor" 2>/dev/null || { echo 'FAIL: the watch closed before a full minute without the tab' >&2; exit 1; }
! grep -q 'forwards close' "$TEST_ROOT/watch.log" || { echo 'FAIL: the watch closed before a full minute without the tab' >&2; exit 1; }
rm -rf "$TEST_ROOT/proc/130"
ended 5 || { kill "$supervisor"; echo 'FAIL: hold outlived the tab that came back' >&2; exit 1; }
# Opened from a user@host tab: that same tab still counts, past the deadline.
sed 's|^procs=/proc poll=10 polls=6$|procs='"$TEST_ROOT"'/proc poll=0.1 polls=3|' "$TEST_ROOT/supervisor-user.sh" > "$TEST_ROOT/watch-user.sh"
not_tabs; proc 120 ssh ssh -tA you@devbox
supervise watch-user.sh
sleep 1.5
kill -0 "$supervisor" 2>/dev/null || { echo 'FAIL: opened from user@host, the watch closed under that tab' >&2; exit 1; }
rm -rf "$TEST_ROOT/proc/120"
ended 5 || { kill "$supervisor"; echo 'FAIL: user@host hold outlived its last client' >&2; exit 1; }
closed || { echo "FAIL: user@host: not closed: $(cat "$TEST_ROOT/watch.log")" >&2; exit 1; }
# A newer opening on the same master while an old hold's cleanup waits (here
# its master check: the newer Ctrl+Alt+P closed the old hold and started its
# own): the cleanup closes only its own hold and cancels nothing, whether the
# hold ended by itself or the watch ended it.
newer() {   # newer SCRIPT [SHIM_HOLD]: run the cleanup race, then check the newer hold
  : > "$TEST_ROOT/watch.log"; : > "$TEST_ROOT/holds"
  PATH="$TEST_ROOT/bin:$PATH" SHIM_LOG="$TEST_ROOT/watch.log" SHIM_PID=73 SHIM_HOLD="${2:-}" \
    SHIM_HOLDS="$TEST_ROOT/holds" SHIM_NEWER=m73.9999-9 sh "$TEST_ROOT/$1" & supervisor=$!
  ended 5 || { kill "$supervisor"; echo "FAIL: $1: the supervisor did not end" >&2; exit 1; }
  ! grep -q ' -O cancel ' "$TEST_ROOT/watch.log" || { echo "FAIL: $1: cleanup cancelled a newer opening's forwards" >&2; exit 1; }
  grep -qx m73.9999-9 "$TEST_ROOT/holds" || { echo "FAIL: $1: cleanup ended a newer opening's hold" >&2; exit 1; }
  grep -q 'forwards close m73\.' "$TEST_ROOT/watch.log" || { echo "FAIL: $1: cleanup did not close its hold by id" >&2; exit 1; }
}
newer supervisor.sh
not_tabs; newer watch.sh 30
# Its own hold still live at cleanup: closed by id, and its forwards cancelled.
: > "$TEST_ROOT/watch.log"; : > "$TEST_ROOT/holds"; not_tabs
PATH="$TEST_ROOT/bin:$PATH" SHIM_LOG="$TEST_ROOT/watch.log" SHIM_PID=73 SHIM_HOLD=30 SHIM_HOLDS="$TEST_ROOT/holds" \
  sh "$TEST_ROOT/watch.sh" & supervisor=$!
ended 5 || { kill "$supervisor"; echo 'FAIL: the watch did not end the hold' >&2; exit 1; }
closed && [[ ! -s "$TEST_ROOT/holds" ]] || { echo "FAIL: its own hold: not closed by id: $(cat "$TEST_ROOT/watch.log")" >&2; exit 1; }
if [[ "${WEZTERM_SKIP_MUTATIONS:-0}" != 1 ]]; then
  python3 "$ROOT/tests/lib/wezterm-forward-mutations.py" "$ROOT" "$TEST_ROOT"
fi
echo 'wezterm-forwards: ok'
