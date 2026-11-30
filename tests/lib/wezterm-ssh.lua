local function main()
local source_file = assert(io.open(arg[1], 'rb'))
local source = source_file:read('*a')
source_file:close()
local original_getenv = os.getenv
local wslenv = 'KEEP/p'
os.getenv = function(name)
  if name == 'TEMP' then return 'C:\\Temp' end
  if name == 'USERPROFILE' then return 'C:\\Users\\you' end
  if name == 'WSLENV' then return wslenv end
  return original_getenv(name)
end
local function eq(a, b) assert(a == b, tostring(a) .. ' ~= ' .. tostring(b)) end
local function has(a, v) for _, x in ipairs(a) do if x == v then return true end end return false end
local calls, toasts, handlers, actions, pasted, config, dead, bad_path, route, die_on_operation
local resolved_path, master_path
local argv = { 'wsl.exe', '-d', 'Ubuntu', '--exec', 'ssh', '-tA', 'dev' }
local window = {
  toast_notification = function(_, _, msg) table.insert(toasts, msg) end,
  perform_action = function(_, action) table.insert(actions, action) end,
}
local pane = {
  get_foreground_process_info = function() return { name = argv[1], argv = argv } end,
  paste = function(_, path) pasted = path end,
}
local function reset(selected, overrides)
  route, calls, toasts, handlers, actions, dead, bad_path, pasted = selected, {}, {}, {}, {}, false, false, nil
  die_on_operation = nil
  resolved_path, master_path = '/home/you/.ssh/cm-tab', '/home/you/.ssh/cm-tab'
  local f = assert(io.open('C:\\Temp\\.wezterm.lua', 'wb')); f:write(source); f:close()
  package.loaded.wezterm = {
    GLOBAL = {}, config_file = 'C:\\Temp\\.wezterm.lua',
    config_builder = function() return {} end,
    action = setmetatable({}, { __index = function(_, name)
      return setmetatable({ name = name }, { __call = function(_, a) return { name = name, arg = a } end })
    end }),
    action_callback = function(fn) return { callback = fn } end,
    on = function(event, fn) handlers[event] = fn end,
    run_child_process = function(a)
      table.insert(calls, a)
      local tool = a[1] == 'wsl.exe' and a[5] or a[1]
      if tool == 'wslpath' then
        if bad_path then return false, '', 'path failure' end
        return true, (a[#a]:gsub('^(%a):', function(d) return '/drives/' .. d:lower() end):gsub('\\', '/')) .. '\r\n', ''
      elseif tool == 'ssh' then
        if has(a, '-G') then return true, 'controlpath ' .. resolved_path .. '\n', '' end
        if has(a, 'check') then
          local live = not dead and has(a, 'ControlPath=' .. master_path)
          return live, '', live and 'Master running (pid=73)' or 'no master'
        end
        if die_on_operation == 'ssh' then dead = true; return false, '', 'master died' end
        if a[#a] == 'bash -lc "dl --wezterm-config"' then return true, 'login banner\n123456abcdef/wezterm.lua\n', '' end
        return true, '/home/you/.cache/wezterm-paste\n', ''
      elseif tool == 'scp' then
        if die_on_operation == 'scp' then dead = true; return false, '', 'master died' end
        if a[#a - 1]:find('wezterm.lua', 1, true) then
          local f = assert(io.open('C:\\Temp\\.wezterm.lua.new', 'wb'))
          f:write(source:gsub("local CONFIG_REVISION = '%x+'", "local CONFIG_REVISION = 'abcdefabcdef'")); f:close()
        end
        return true, '', ''
      elseif tool == 'powershell.exe' then return true, 'report.txt\r\n', '' end
      error('unexpected tool: ' .. table.concat(a, ' '))
    end,
    background_child_process = function() error('unexpected background process') end,
  }
  local customized = source:gsub("local SSH_ROUTE = 'windows'", "local SSH_ROUTE = '" .. route .. "'")
    :gsub('local SSH_WSL_DISTRO = nil', "local SSH_WSL_DISTRO = 'Ubuntu'")
  for name, value in pairs(overrides or {}) do
    customized = customized:gsub('local ' .. name .. ' = nil', function()
      return 'local ' .. name .. ' = ' .. string.format('%q', value)
    end, 1)
  end
  config = assert(loadstring(customized))()
end
local function event(name, value) return handlers['user-var-changed'](window, pane, name, value) end
local function paste()
  for _, k in ipairs(config.keys) do if k.key == 'phys:V' then return k.action.callback(window, pane) end end
  error('no paste binding')
end
local function update() handlers['augment-command-palette']()[2].action.callback(window, pane) end
local function transport_calls()
  local result = {}
  for _, a in ipairs(calls) do
    local tool = a[1] == 'wsl.exe' and a[5] or a[1]
    if tool == 'ssh' or tool == 'scp' then
      table.insert(result, a)
      if route == 'wsl' then
        eq(a[1], 'wsl.exe'); eq(a[2], '-d'); eq(a[3], 'Ubuntu'); eq(a[4], '--exec')
        if not has(a, '-G') then
          assert(has(a, 'ControlMaster=no') and has(a, 'BatchMode=yes') and has(a, 'ProxyCommand=false'))
          assert(has(a, 'ControlPath=/home/you/.ssh/cm-tab'), 'did not pin the tab socket')
        end
      else
        assert(not has(a, 'ControlMaster=no') and not has(a, 'ProxyCommand=false'))
      end
    end
  end
  return result
end

for _, r in ipairs { 'windows', 'wsl' } do
  argv = { 'ssh.exe', 'dev' }
  reset(r)
  event('dl_fetch', '123456abcdef/report.txt')
  local t = transport_calls()
  local a = t[#t]
  eq(a[#a - 1], 'dev:.cache/dl/123456abcdef/report.txt')
  eq(a[#a], r == 'wsl' and '/drives/c/Users/you/Downloads/report.txt' or 'C:\\Users\\you\\Downloads\\report.txt')
  if r == 'windows' then eq(table.concat(a, '|'), 'scp|-q|-o|BatchMode=yes|dev:.cache/dl/123456abcdef/report.txt|C:\\Users\\you\\Downloads\\report.txt') end
  reset(r); paste(); t = transport_calls(); a = t[#t]
  assert(a[#a - 1]:match(r == 'wsl' and '^/drives/c/Temp/clip%-' or '^C:\\Temp\\clip%-'))
  assert(pasted:match('^/home/you/%.cache/wezterm%-paste/clip%-'))
  reset(r); update(); t = transport_calls(); a = t[#t]
  eq(a[#a], r == 'wsl' and '/drives/c/Temp/.wezterm.lua.new' or 'C:\\Temp\\.wezterm.lua.new')
  assert(toasts[1]:find('Updated ', 1, true))
  reset(r); event('dl_config', '123456abcdef/wezterm.lua')
  eq(actions[1].name, 'InputSelector'); transport_calls()
  local f = assert(io.open('C:\\Users\\you\\Downloads\\report.txt', 'wb')); f:write('report'); f:close()
  reset(r); event('up_request', '123456abcdef\nreport.txt\ndev:/tmp/report.txt')
  eq(actions[1].name, 'InputSelector')
  actions[1].arg.action.callback(window, pane, 'yes')
  t = transport_calls(); a = t[#t]
  eq(a[#a], 'dev:.cache/up/123456abcdef/.status')
  assert(has(t[#t - 1], r == 'wsl' and '/drives/c/Users/you/Downloads/report.txt' or 'C:\\Users\\you\\Downloads\\report.txt'))
  reset(r); event('up_request', '123456abcdef\n\ndev:/tmp/')
  actions[1].arg.action.callback(window, pane, 'report.txt')
  transport_calls(); assert(toasts[1]:find('Sent ', 1, true))
  os.remove('C:\\Users\\you\\Downloads\\report.txt')
end

-- WSL foreground parsing: options around ssh, value-taking and bundled ssh flags.
for _, args in ipairs {
  { 'wsl.exe', 'ssh', 'dev' },
  { 'wsl.exe', '-d', 'Ubuntu', 'ssh', '-tA', 'dev' },
  { 'wsl.exe', '--distribution', 'Ubuntu', '-e', 'ssh', '-tA', 'dev' },
  { 'wsl.exe', '-d', 'Ubuntu', '--exec', '/usr/bin/ssh', '-t', 'dev' },
  { 'wsl.exe', '--', 'ssh', '--', 'dev' },
  { 'wsl.exe', '--distribution=Ubuntu', '--cd', '~', 'ssh', 'dev' },
} do
  reset('wsl'); argv = args
  event('dl_fetch', '123456abcdef/report.txt')
  local a = transport_calls(); eq(a[#a][#a[#a] - 1], 'dev:.cache/dl/123456abcdef/report.txt')
end
for _, args in ipairs { { 'wsl.exe', 'bash' }, { 'wsl.exe', '--status' }, { 'wsl.exe', '-d', 'ssh' } } do
  reset('wsl'); argv = args
  event('dl_fetch', '123456abcdef/report.txt')
  eq(#calls, 0); assert(toasts[1]:find('No SSH host', 1, true))
end

-- Connection options belong in an alias, so tools cannot guess another socket.
for _, args in ipairs {
  { 'wsl.exe', 'ssh', '-p22', 'dev' },
  { 'wsl.exe', 'ssh', '-tl', 'you', 'dev' },
  { 'wsl.exe', 'ssh', '-Jjump', 'dev' },
  { 'wsl.exe', 'ssh', '-F', 'other.conf', 'dev' },
  { 'wsl.exe', 'ssh', '-oControlPath=/tmp/other', 'dev' },
  { 'wsl.exe', 'ssh', '-S', '/tmp/other', 'dev' },
  { 'wsl.exe', '--user', 'another', 'ssh', 'dev' },
  { 'wsl.exe', '--user=another', '--exec', 'ssh', 'dev' },
} do
  for _, perform in ipairs {
    paste, update,
    function() event('dl_fetch', '123456abcdef/report.txt') end,
    function() event('dl_config', '123456abcdef/wezterm.lua') end,
    function() event('up_request', '123456abcdef\nreport.txt\ndev:/tmp/') end,
  } do
    reset('wsl', { PASTE_FALLBACK_HOST = 'myhost' }); argv = args; perform()
    eq(#calls, 0); eq(#actions, 0); eq(#toasts, 1)
    assert(toasts[1]:find('start the tab as ssh ALIAS', 1, true))
  end
end

-- The Windows route recognizes only its existing ssh foreground commands.
reset('windows'); argv = { 'wsl.exe', 'ssh', 'dev' }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 0); eq(#toasts, 1); assert(toasts[1]:find('No SSH host', 1, true))

-- Each tool checks before local work, and emits exactly the disconnect toast.
argv = { 'wsl.exe', 'ssh', 'dev' }
for _, perform in ipairs {
  paste, update,
  function() event('dl_fetch', '123456abcdef/report.txt') end,
  function() event('dl_config', '123456abcdef/wezterm.lua') end,
  function() event('up_request', '123456abcdef\nreport.txt\ndev:/tmp/') end,
} do
  reset('wsl'); dead = true; perform()
  eq(#calls, 2); assert(has(calls[1], '-G') and has(calls[2], 'check')); eq(#actions, 0); eq(#toasts, 1)
  eq(toasts[1], 'dev: not connected; reconnect the tab')
end
reset('wsl'); bad_path = true; event('dl_fetch', '123456abcdef/report.txt')
for _, a in ipairs(transport_calls()) do assert(not has(a, 'scp')) end
assert(toasts[1]:find('path failure', 1, true))
eq(config.set_environment_variables.WSLENV, 'KEEP/p:LC_TAFK_WEZTERM')
eq(#config.launch_menu, 1)
reset('wsl', { SSH_LAUNCH_HOST = 'myhost' })
eq(config.launch_menu[2].label, 'SSH through WSL (myhost)')
eq(table.concat(config.launch_menu[2].args, '|'), 'wsl.exe|-d|Ubuntu|--exec|ssh|myhost')
for _, value in ipairs { '', 'KEEP/p:LC_TAFK_WEZTERM' } do
  wslenv = value; reset('wsl')
  eq(config.set_environment_variables.WSLENV, value == '' and 'LC_TAFK_WEZTERM' or value)
end
wslenv = 'KEEP/p'

-- A changed SSH config can be picked up after the old cached socket fails.
reset('wsl'); event('dl_fetch', '123456abcdef/report.txt')
resolved_path, master_path = '/home/you/.ssh/cm-new', '/home/you/.ssh/cm-new'
calls, toasts = {}, {}
event('dl_fetch', '123456abcdef/report.txt')
eq(#toasts, 1); eq(toasts[1], 'dev: not connected; reconnect the tab')
calls, toasts = {}, {}
event('dl_fetch', '123456abcdef/report.txt')
assert(has(calls[1], '-G'), 'failed master check did not invalidate the cached socket')
assert(has(calls[2], 'ControlPath=' .. master_path))
assert(toasts[1]:find('Saved ', 1, true))

-- A master lost between check and action still produces only that one toast.
for _, case in ipairs {
  { 'ssh', paste }, { 'ssh', update },
  { 'scp', function() event('dl_fetch', '123456abcdef/report.txt') end },
  { 'scp', function() event('dl_config', '123456abcdef/wezterm.lua') end },
} do
  reset('wsl'); die_on_operation = case[1]; case[2]()
  eq(#toasts, 1); eq(toasts[1], 'dev: not connected; reconnect the tab')
  transport_calls()
end
reset('wsl'); event('up_request', '123456abcdef\n\ndev:/tmp/')
die_on_operation = 'scp'; actions[1].arg.action.callback(window, pane, 'report.txt')
eq(#toasts, 1); eq(toasts[1], 'dev: not connected; reconnect the tab')
transport_calls()

-- Updating the generic copy keeps this machine's chosen transport.
reset('wsl', { SSH_LAUNCH_HOST = 'myhost', PASTE_FALLBACK_HOST = 'myhost', DL_DEST = 'D:\\Incoming % files', UP_SOURCE = 'E:\\Uploads' }); update()
local f = assert(io.open('C:\\Temp\\.wezterm.lua', 'rb'))
local updated = f:read('*a'); f:close()
local function setting(name)
  return assert(loadstring('return ' .. assert(updated:match('local ' .. name .. ' = ([^\n]+)'))))()
end
eq(setting('SSH_ROUTE'), 'wsl'); eq(setting('SSH_WSL_DISTRO'), 'Ubuntu')
eq(setting('SSH_LAUNCH_HOST'), 'myhost')
eq(setting('PASTE_FALLBACK_HOST'), 'myhost'); eq(setting('DL_DEST'), 'D:\\Incoming % files'); eq(setting('UP_SOURCE'), 'E:\\Uploads')
end
local ok, err = xpcall(main, debug.traceback)
if not ok then io.stderr:write('FAIL: ' .. err .. '\n'); os.exit(1) end
