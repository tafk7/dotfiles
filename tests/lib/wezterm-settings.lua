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
local download_mock = dofile(arg[0]:gsub('wezterm%-settings.lua$', 'wezterm-download-mock.lua'))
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
  window_id = function() return 7 end,
  toast_notification = function(_, _, msg) table.insert(toasts, msg) end,
  perform_action = function(_, action) table.insert(actions, action) end,
}
local pane = {
  get_foreground_process_info = function() return { name = argv[1], argv = argv } end,
  get_dimensions = function() return { cols = 80 } end,
}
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
    column_width = function(text) return vim.fn.strdisplaywidth(text) end,
    run_child_process = function(a)
      table.insert(calls, a)
      if a[1] == 'powershell.exe' then
        local script = a[#a]
        if script:find('$staged = @(', 1, true) then
          return download_mock(script, { known = {}, canonical = {}, temp = 'C:\\Temp\\dl.tmp',
            run = package.loaded.wezterm.run_child_process, decode = function(value) return value end })
        end
        if script:find('GetFolderPath', 1, true) then
          return true, 'Downloads\tC:\\Users\\you\\Downloads\r\nDesktop\tC:\\Users\\you\\Desktop\r\nDocuments\tC:\\Users\\you\\Documents\r\n', ''
        end
        if script:find('GetTempFileName', 1, true) or script:find('[IO.FileMode]::CreateNew', 1, true) then return true, 'C:\\Temp\\dl.tmp\r\n', '' end
        if script:find('[IO.File]::Move', 1, true) then return true, 'D:\\Incoming\\report.txt\r\n', '' end
        if script:find('$path = ', 1, true) then return true, assert(script:match("%$path = '([^']*)'")) .. '\r\n', '' end
        return true, '2026-11-30 09:10:11\r\n', ''
      end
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
local function old_copy(host_name)
  return "local MACHINE_SETTINGS = {}\nlocal SSH_ROUTE = 'wsl' -- shared login\nlocal SSH_WSL_DISTRO = 'Ubuntu'\nlocal " .. host_name
    .. " = 'myhost'\nlocal DL_DEST = 'D:\\\\Incoming % files'\nlocal UP_SOURCE = 'E:\\\\Uploads'\n"
end
local function labels(selector)
  local result = {}
  for _, choice in ipairs(selector.choices) do table.insert(result, choice.label) end
  return table.concat(result)
end

-- Each independent review regression runs even if another fails, so the
-- pre-fix log shows the missing behavior for every affected promise.
if os.getenv('WEZTERM_SETTINGS_REVIEW') == '1' then
  local cases = {
    { 'date lookup only for a visible migration question', function()
      reset(nil, old_copy('PASTE_FALLBACK_HOST')); eq(#calls, 0)
      startup(); eq(#calls, 1); eq(calls[1][1], 'powershell.exe')
      assert(labels(actions[1].arg):find('2026-11-30 09:10:11', 1, true))
      choose('no'); calls = {}; reload(); eq(#calls, 0)
      startup(); eq(#calls, 0); eq(#actions, 1)
    end },
    { 'migration question suppresses the missing-file toast', function()
      reset(nil, old_copy('SSH_LAUNCH_HOST')); startup(); startup()
      eq(#actions, 1); eq(#toasts, 0)
      choose('no'); reload(); startup(); eq(#actions, 1); eq(#toasts, 1)
    end },
    { 'empty local table keeps defaults quietly', function()
      reset('return {}'); startup(); reload(); startup()
      eq(#toasts, 0); eq(#actions, 0); eq(#calls, 0); eq(#config.launch_menu, 1)
    end },
    { 'F1: readable 80-column settings rows', function()
      local old = old_copy('PASTE_FALLBACK_HOST') .. 'local MAIN_HOST = nil\n'
      reset(nil, old); startup()
      local selector = actions[1].arg
      assert(not selector.description:find('[\r\n]') and vim.fn.strdisplaywidth(selector.description) <= 74,
        'migration description is not one visible row')
      for _, choice in ipairs(selector.choices) do
        assert(not choice.label:find('[\r\n]') and vim.fn.strdisplaywidth(choice.label) <= 74, 'choice exceeds 80-column display')
      end
      for _, name in ipairs { 'SSH_ROUTE', 'SSH_WSL_DISTRO', 'MAIN_HOST', 'DL_DEST', 'UP_SOURCE' } do
        assert(labels(selector):find(name, 1, true), name .. ' is not in visible choices')
      end
      assert(labels(selector):find('2026-11-30 09:10:11', 1, true), 'backup modification date missing')
      assert(labels(selector):find('.wezterm.lua.bak', 1, true), 'backup source missing')
      reset(); argv = { 'ssh.exe', 'dev' }; update()
      selector = actions[1].arg
      assert(not selector.description:find('[\r\n]') and vim.fn.strdisplaywidth(selector.description) <= 74,
        'update description is not one visible row')
      assert(labels(selector):find('.wezterm.local.lua', 1, true), 'local write not visible')
      assert(labels(selector):find('MAIN_HOST', 1, true), 'update settings not visible')
      -- Long paths still show every character, wrapping over several rows.
      reset("return { DL_DEST = 'D:\\\\" .. string.rep('long-path-', 20) .. "' }")
      write(local_path, nil); argv = { 'ssh.exe', 'dev' }; update(); selector = actions[1].arg
      for _, choice in ipairs(selector.choices) do eq(vim.fn.strdisplaywidth(choice.label) <= 74, true) end
      assert(labels(selector):find(string.rep('long-path-', 20), 1, true), 'long path was truncated')
      choose('detail:1'); eq(read(target), source); eq(read(local_path), nil)
    end },
    { 'F2: missing-file guidance once per start', function()
      reset(); startup(); startup(); reload(); startup()
      eq(#toasts, 1); eq(#actions, 0)
      assert(toasts[1]:find(local_path, 1, true), 'missing-file path not shown')
      assert(toasts[1]:find('palette', 1, true) and toasts[1]:find('.wezterm.lua.bak', 1, true), 'first-move guidance missing')
    end },
    { 'F3: migrate readable fields and disclose unreadable ones', function()
      reset(nil, old_copy('PASTE_FALLBACK_HOST'):gsub(' = ', '=')); startup(); choose('yes')
      eq(local_settings().SSH_ROUTE, 'wsl'); eq(local_settings().MAIN_HOST, 'myhost')
      reset(nil, old_copy('PASTE_FALLBACK_HOST'):gsub("SSH_WSL_DISTRO = 'Ubuntu'", "SSH_WSL_DISTRO = ''"))
      startup(); assert(#actions > 0, 'bad field discarded the whole migration')
      assert(labels(actions[1].arg):find('SSH_WSL_DISTRO', 1, true), 'bad field not disclosed')
      choose('yes'); eq(local_settings().SSH_ROUTE, 'wsl'); eq(local_settings().MAIN_HOST, 'myhost')
      eq(local_settings().SSH_WSL_DISTRO, nil)
      reset(nil, old_copy('PASTE_FALLBACK_HOST'):gsub("local DL_DEST = [^\n]+", "local DL_DEST = os.getenv('USERPROFILE')"))
      startup(); assert(labels(actions[1].arg):find('Could not read DL_DEST', 1, true), 'unreadable expression not disclosed')
      choose('yes'); eq(local_settings().SSH_ROUTE, 'wsl'); eq(local_settings().MAIN_HOST, 'myhost')
      reset(nil, old_copy('SSH_LAUNCH_HOST') .. "local PASTE_FALLBACK_HOST = 'dev'\n")
      startup(); assert(labels(actions[1].arg):find('Skipped SSH_LAUNCH_HOST', 1, true), 'different old launch host not disclosed')
      choose('yes'); eq(local_settings().MAIN_HOST, 'dev')
    end },
    { 'F4: ignore new-format and empty backups', function()
      for _, backup in ipairs { source, 'local MACHINE_SETTINGS = {}\n', '-- local MACHINE_SETTINGS\n' } do
        reset(nil, backup); startup(); eq(#actions, 0)
      end
    end },
    { 'F5: unknown and old local keys are named', function()
      reset("return { SSH_ROUTE = 'wsl', MAIN_HOST = 'dev', SSH_DISTRO = 'Ubuntu', PASTE_FALLBACK_HOST = 'myhost', SSH_LAUNCH_HOST = 'myhost', main_host = 'myhost' }")
      startup(); startup(); reload(); startup(); eq(#toasts, 1)
      for _, name in ipairs { 'SSH_DISTRO', 'SSH_WSL_DISTRO', 'PASTE_FALLBACK_HOST', 'SSH_LAUNCH_HOST', 'main_host', 'MAIN_HOST' } do
        assert(toasts[1]:find(name, 1, true), 'unknown-key diagnostic omitted ' .. name)
      end
      eq(config.launch_menu[2].label, 'SSH through WSL (dev)')
    end },
    { 'F6: local errors have one path and no main-config location', function()
      for _, broken in ipairs { 'return 7', 'return {' } do
        reset(broken); startup(); eq(#toasts, 1)
        assert(not toasts[1]:find('[string ', 1, true), 'main-config location leaked into diagnostic')
        local count, at = 0, 1
        while true do local found = toasts[1]:find(local_path, at, true); if not found then break end; count = count + 1; at = found + #local_path end
        eq(count, 1)
      end
    end },
    { 'F9: refuse an SSH option as MAIN_HOST', function()
      reset("return { MAIN_HOST = '-V' }"); startup(); startup()
      eq(#config.launch_menu, 1); eq(#toasts, 1); eq(#actions, 0)
      assert(toasts[1]:find('MAIN_HOST', 1, true) and toasts[1]:find("'-'", 1, true))
    end },
  }
  local failed = false
  for _, case in ipairs(cases) do
    local ok, err = xpcall(case[2], debug.traceback)
    print(case[1] .. ': ' .. (ok and 'PASS' or ('FAIL: ' .. err)))
    failed = failed or not ok
  end
  assert(not failed, 'review regression failures')
  return
end

-- Missing file keeps the Windows defaults. A local table overrides defaults,
-- watches the file for changes, and supplies both interactive launch actions.
reset(); startup(); eq(#toasts, 1); eq(#actions, 0); eq(#config.launch_menu, 1)
for _, route in ipairs { 'windows', 'wsl' } do
  reset("return { SSH_ROUTE = '" .. route .. "', SSH_WSL_DISTRO = 'Ubuntu', MAIN_HOST = 'myhost', DL_DEST = 'D:\\\\Incoming' }")
  startup(); eq(#toasts, 0); eq(watches[1], local_path)
  local command = route == 'wsl' and 'wsl.exe|-d|Ubuntu|--exec|ssh|myhost' or 'ssh|myhost'
  eq(config.launch_menu[2].label, (route == 'wsl' and 'SSH through WSL (' or 'SSH (') .. 'myhost)')
  eq(table.concat(config.launch_menu[2].args, '|'), command)
  press(); eq(actions[1].name, 'SpawnCommandInNewTab'); eq(actions[1].arg.domain, 'DefaultDomain')
  eq(table.concat(actions[1].arg.args, '|'), command)
  event('dl_fetch', '123456abcdef/report.txt')
  eq(#actions, 1) -- DL_DEST is the user's default download folder; no question.
  local scp = calls[#calls]
  eq(scp[#scp - 1], 'myhost:.cache/dl/123456abcdef/report.txt')
  eq(scp[#scp], route == 'wsl' and '/drives/c/Temp/dl.tmp' or 'C:\\Temp\\dl.tmp')
  local native
  for _, call in ipairs(calls) do if call[1] == 'powershell.exe' then native = call[#call] end end
  assert(native:find("$default = 'D:\\Incoming'", 1, true))
  argv = { 'ssh.exe', 'dev' }; event('dl_fetch', '123456abcdef/report.txt')
  scp = calls[#calls]
  eq(scp[#scp - 1], 'dev:.cache/dl/123456abcdef/report.txt')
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
  assert(labels(actions[1].arg):find('SSH_ROUTE', 1, true))
  assert(labels(actions[1].arg):find('MAIN_HOST', 1, true))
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
for _, name in ipairs { 'PASTE_FALLBACK_HOST', 'SSH_LAUNCH_HOST' } do
  local old = old_copy(name)
  reset(nil, old)
  local rewritten = source
  for key, value in old:gmatch('local ([%w_]+) = ([^\n]+)') do
    rewritten = rewritten:gsub('(\nlocal ' .. key .. ' = )[^\r\n]+', function(prefix) return prefix .. value end, 1)
  end
  eq(rewritten, source)
  startup(); eq(#actions, 1); assert(labels(actions[1].arg):find('myhost', 1, true))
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
