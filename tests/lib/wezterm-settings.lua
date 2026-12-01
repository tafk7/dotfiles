local function main()
local function read(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local value = f:read('*a'); f:close(); return value
end
local function write(path, value)
  if value == nil then os.remove(path); return end
  local f = assert(io.open(path, 'wb')); assert(f:write(value)); assert(f:close())
end
local source = assert(read(arg[1]))
local target, local_path = 'C:\\Users\\you\\.wezterm.lua', 'C:\\Users\\you\\.wezterm.local.lua'
local getenv = os.getenv
os.getenv = function(name)
  if name == 'USERPROFILE' then return 'C:\\Users\\you' end
  if name == 'TEMP' then return 'C:\\Temp' end
  return getenv(name)
end
local function eq(a, b) assert(a == b, tostring(a) .. ' ~= ' .. tostring(b)) end
local config, handlers, actions, toasts, calls, watches, argv, downloaded
local window = {
  toast_notification = function(_, _, msg) table.insert(toasts, msg) end,
  perform_action = function(_, action) table.insert(actions, action) end,
}
local pane = { get_foreground_process_info = function() return { name = argv[1], argv = argv } end }
local function reload()
  handlers = {}
  config = assert(loadstring(assert(read(target))))()
end
local function reset(local_text, old)
  handlers, actions, toasts, calls, watches = {}, {}, {}, {}, {}
  argv = { 'powershell.exe' }
  write(target, source); write(target .. '.bak', old); write(local_path, local_text)
  downloaded = source:gsub("local CONFIG_REVISION = '%x+'", "local CONFIG_REVISION = 'abcdefabcdef'")
  package.loaded.wezterm = {
    GLOBAL = {}, config_file = target,
    config_builder = function() return {} end,
    action = setmetatable({}, { __index = function(_, name)
      return setmetatable({ name = name }, { __call = function(_, arg) return { name = name, arg = arg } end })
    end }),
    action_callback = function(fn) return { callback = fn } end,
    on = function(event, fn) handlers[event] = fn end,
    add_to_config_reload_watch_list = function(path) table.insert(watches, path) end,
    run_child_process = function(a)
      table.insert(calls, a)
      for i, value in ipairs(a) do
        if value == 'wslpath' then return true, a[#a]:gsub('^D:', '/drives/d'):gsub('^C:', '/drives/c'):gsub('\\', '/') .. '\n', '' end
      end
      if a[#a] == 'bash -lc "dl --wezterm-config"' then return true, '123456abcdef/wezterm.lua\n', '' end
      if a[#a - 1]:find('wezterm.lua', 1, true) then write(target .. '.new', downloaded) end
      if a[#a - 1] == '-G' then return true, 'controlpath /tmp/test-ssh/cm-tab\n', '' end
      return true, '', 'Master running (pid=73)'
    end,
  }
  reload()
end
local function startup() if handlers['window-config-reloaded'] then handlers['window-config-reloaded'](window, pane) end end
local function event(name, value) handlers['user-var-changed'](window, pane, name, value) end
local function update() handlers['augment-command-palette']()[2].action.callback(window, pane) end
local function choose(id) actions[#actions].arg.action.callback(window, pane, id) end
local function press()
  for _, key in ipairs(config.keys) do
    if key.key == 'phys:T' and key.mods == 'CTRL|ALT' then return key.action.callback(window, pane) end
  end
  error('no MAIN_HOST key')
end
local function local_settings() return assert(loadstring(assert(read(local_path))))() end

-- Missing file keeps the Windows defaults. A local table overrides defaults,
-- watches the file for changes, and supplies both interactive launch actions.
reset(); startup(); eq(#toasts, 0); eq(#actions, 0); eq(#config.launch_menu, 1)
for _, route in ipairs { 'windows', 'wsl' } do
  reset("return { SSH_ROUTE = '" .. route .. "', SSH_WSL_DISTRO = 'Ubuntu', MAIN_HOST = 'myhost', DL_DEST = 'D:\\\\Incoming' }")
  startup(); eq(#toasts, 0); eq(watches[1], local_path)
  local command = route == 'wsl' and 'wsl.exe|-d|Ubuntu|--exec|ssh|myhost' or 'ssh|myhost'
  eq(config.launch_menu[2].label, (route == 'wsl' and 'SSH through WSL (' or 'SSH (') .. 'myhost)')
  eq(table.concat(config.launch_menu[2].args, '|'), command)
  press(); eq(actions[1].name, 'SpawnCommandInNewTab'); eq(actions[1].arg.domain, 'DefaultDomain')
  eq(table.concat(actions[1].arg.args, '|'), command)
  event('dl_fetch', '123456abcdef/report.txt')
  eq(calls[#calls][#calls[#calls] - 1], 'myhost:.cache/dl/123456abcdef/report.txt')
  eq(calls[#calls][#calls[#calls]], route == 'wsl' and '/drives/d/Incoming/report.txt' or 'D:\\Incoming\\report.txt')
  argv = { 'ssh.exe', 'dev' }; event('dl_fetch', '123456abcdef/report.txt')
  eq(calls[#calls][#calls[#calls] - 1], 'dev:.cache/dl/123456abcdef/report.txt')
end
reset("return { SSH_ROUTE = 'wsl', MAIN_HOST = 'dev' }")
press(); eq(table.concat(actions[1].arg.args, '|'), 'wsl.exe|--exec|ssh|dev')
reset(); press(); eq(#actions, 0); eq(#toasts, 1); assert(toasts[1]:find('MAIN_HOST', 1, true))

-- Syntax, runtime, return-type and value errors all fall back as a unit, and
-- one bad file produces one toast across windows and repeated config reloads.
for _, broken in ipairs { 'return {', "error('broken settings')", 'return 7',
  "return { SSH_ROUTE = 'invalid', MAIN_HOST = 'dev' }", 'return { MAIN_HOST = false }' } do
  reset(broken); startup(); startup(); reload(); startup()
  eq(#config.launch_menu, 1); eq(#toasts, 1); eq(#actions, 0)
  assert(toasts[1]:find('.wezterm.local.lua', 1, true))
  write(local_path, "return { MAIN_HOST = 'dev' }"); reload(); startup(); eq(#config.launch_menu, 2)
  write(local_path, broken); reload(); startup(); eq(#toasts, 2)
end

-- A first update shows all settings before saving; cancellation saves nothing.
for _, via_dl in ipairs { false, true } do
  reset(); argv = { 'ssh.exe', 'dev' }
  if via_dl then event('dl_config', '123456abcdef/wezterm.lua') else update() end
  eq(actions[1].name, 'InputSelector')
  assert(actions[1].arg.description:find('SSH_ROUTE', 1, true))
  assert(actions[1].arg.description:find('MAIN_HOST', 1, true))
  choose('no'); eq(read(target), source); eq(read(local_path), nil); eq(read(target .. '.new'), nil)
  if via_dl then event('dl_config', '123456abcdef/wezterm.lua') else update() end
  choose('yes'); eq(read(target), downloaded); eq(read(target .. '.bak'), source)
  eq(local_settings().SSH_ROUTE, 'windows'); eq(local_settings().MAIN_HOST, nil)
end

-- Existing local files, including broken ones, are never rewritten by either
-- update route. Config bytes match the host's file exactly.
for _, local_text in ipairs { "return { MAIN_HOST = 'myhost', SSH_ROUTE = 'windows' }", 'return {' } do
  for _, via_dl in ipairs { false, true } do
    reset(local_text); argv = { 'ssh.exe', 'dev' }
    if via_dl then event('dl_config', '123456abcdef/wezterm.lua'); choose('yes') else update() end
    eq(read(local_path), local_text); eq(read(target), downloaded); eq(read(target .. '.bak'), source)
  end
end
reset(); argv = { 'ssh.exe', 'dev' }; update()
write(local_path, "return { MAIN_HOST = 'myhost' }"); choose('yes')
eq(read(local_path), "return { MAIN_HOST = 'myhost' }")

-- The old updater rewrites declarations before swapping the config. The new
-- file must resist that rewrite and recover settings from the saved old copy.
local function old_copy(host_name)
  return "local MACHINE_SETTINGS = {}\nlocal SSH_ROUTE = 'wsl' -- shared login\nlocal SSH_WSL_DISTRO = 'Ubuntu'\nlocal " .. host_name
    .. " = 'myhost'\nlocal DL_DEST = 'D:\\\\Incoming % files'\nlocal UP_SOURCE = 'E:\\\\Uploads'\n"
end
for _, name in ipairs { 'PASTE_FALLBACK_HOST', 'SSH_LAUNCH_HOST' } do
  local old = old_copy(name)
  reset(nil, old)
  local rewritten = source
  for key, value in old:gmatch('local ([%w_]+) = ([^\n]+)') do
    rewritten = rewritten:gsub('(\nlocal ' .. key .. ' = )[^\r\n]+', function(prefix) return prefix .. value end, 1)
  end
  eq(rewritten, source)
  startup(); eq(#actions, 1); assert(actions[1].arg.description:find('myhost', 1, true))
  choose('yes'); eq(read(target), source); eq(read(target .. '.bak'), old)
  local saved = local_settings()
  eq(saved.MAIN_HOST, 'myhost'); eq(saved.SSH_ROUTE, 'wsl'); eq(saved.SSH_WSL_DISTRO, 'Ubuntu')
  eq(saved.DL_DEST, 'D:\\Incoming % files'); eq(saved.UP_SOURCE, 'E:\\Uploads')
  eq(saved.PASTE_FALLBACK_HOST, nil); eq(saved.SSH_LAUNCH_HOST, nil)
  reload(); startup(); eq(config.launch_menu[2].label, 'SSH through WSL (myhost)')
  argv = { 'ssh.exe', 'dev' }; update(); eq(read(target), downloaded)
  eq(local_settings().MAIN_HOST, 'myhost')
end
reset(nil, old_copy('PASTE_FALLBACK_HOST')); startup(); choose('no'); reload(); startup()
eq(read(local_path), nil); eq(#actions, 1)
reset("return { MAIN_HOST = 'dev' }", old_copy('SSH_LAUNCH_HOST')); startup()
eq(#actions, 0); eq(config.launch_menu[2].label, 'SSH (dev)')

-- When both old names were set, the fallback wins; an explicit MAIN_HOST wins
-- over both. Expressions in the saved copy are never run during migration.
reset(nil, old_copy('SSH_LAUNCH_HOST') .. "local PASTE_FALLBACK_HOST = 'dev'\n")
startup(); choose('yes'); eq(local_settings().MAIN_HOST, 'dev')
reset(nil, old_copy('PASTE_FALLBACK_HOST') .. "local MAIN_HOST = 'dev' -- chosen host\n")
startup(); choose('yes'); eq(local_settings().MAIN_HOST, 'dev')
reset(nil, old_copy('SSH_LAUNCH_HOST') .. "local PASTE_FALLBACK_HOST = 'dev' .. (function() error('must not execute') end)()\n")
startup(); choose('yes'); eq(local_settings().MAIN_HOST, 'myhost')

-- If writing the local file fails, the config stays in place. An unreadable
-- existing local file still counts as present and is never replaced.
reset(); argv = { 'ssh.exe', 'dev' }; update()
local open = io.open
io.open = function(path, mode)
  if path == local_path .. '.new' then return nil, 'permission denied', 13 end
  return open(path, mode)
end
choose('yes'); io.open = open
eq(read(target), source); eq(read(local_path), nil); eq(read(target .. '.new'), nil)
assert(toasts[#toasts]:find('Could not write', 1, true))
reset("return { MAIN_HOST = 'myhost' }")
io.open = function(path, mode)
  if path == local_path then return nil, 'permission denied', 13 end
  return open(path, mode)
end
reload(); startup(); argv = { 'ssh.exe', 'dev' }; update(); io.open = open
eq(#actions, 0); eq(read(local_path), "return { MAIN_HOST = 'myhost' }"); eq(read(target), downloaded)
end
local ok, err = xpcall(main, debug.traceback)
if not ok then io.stderr:write('FAIL: ' .. err .. '\n'); os.exit(1) end
