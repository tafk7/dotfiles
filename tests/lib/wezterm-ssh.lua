local function main()
local source_file = assert(io.open(arg[1], 'rb'))
local source = source_file:read('*a')
source_file:close()
-- Instrument only the length helper, retaining its original behavior. This
-- counts both calls and bytes measured, independently of wall-clock timing.
if os.getenv('WEZTERM_TRANSFER_ROUND4') == '1' then
  source = source:gsub('local function powershell_length%(script%)',
    'local function powershell_length(script) wezterm._measure_download_command(script);', 1)
end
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
local resolved_path, master_path, configured_distro, default_distro, child_failure
local download_mock = dofile(arg[0]:gsub('wezterm%-ssh.lua$', 'wezterm-download-mock.lua'))
local folder_failure, move_failure, fail_file
local temp_path, canonical_paths, known_paths, status_payloads
local foreground, procs, lookups   -- a reported foreground other than argv; pid -> process info
local measurements, measured_bytes
local argv = { 'wsl.exe', '-d', 'Ubuntu', '--exec', 'ssh', '-tA', 'dev' }
local window = {
  window_id = function() return 7 end,
  toast_notification = function(_, _, msg) table.insert(toasts, msg) end,
  perform_action = function(_, action) table.insert(actions, action) end,
}
local pane = {
  get_foreground_process_info = function() return foreground or { name = argv[1], argv = argv } end,
  paste = function(_, path) pasted = path end,
}
local function executable(a)
  if a[1] ~= 'wsl.exe' then return a[1] end
  for i, value in ipairs(a) do if value == '--exec' then return a[i + 1] end end
end
local function reset(selected, overrides, distro)
  route, calls, toasts, handlers, actions, dead, bad_path, pasted = selected, {}, {}, {}, {}, false, false, nil
  die_on_operation, child_failure = nil, nil
  folder_failure, move_failure, fail_file = nil, nil, nil
  temp_path, canonical_paths, known_paths, status_payloads = 'C:\\Temp\\dl.tmp', {}, {}, {}
  foreground, procs, lookups = nil, {}, 0
  measurements, measured_bytes = 0, 0
  configured_distro, default_distro = distro, 'Ubuntu'
  if distro == nil then configured_distro = 'Ubuntu' end
  resolved_path, master_path = '/home/you/.ssh/cm-tab', '/home/you/.ssh/cm-tab'
  os.remove('C:\\Temp\\.wezterm.lua.bak')
  local f = assert(io.open('C:\\Temp\\.wezterm.lua', 'wb')); f:write(source); f:close()
  package.loaded.wezterm = {
    GLOBAL = {}, config_file = 'C:\\Temp\\.wezterm.lua',
    config_builder = function() return {} end,
    add_to_config_reload_watch_list = function() end,
    column_width = function(text) return vim.fn.strdisplaywidth(text) end,
    _measure_download_command = function(script)
      measurements = measurements + 1; measured_bytes = measured_bytes + #script
    end,
    action = setmetatable({}, { __index = function(_, name)
      return setmetatable({ name = name }, { __call = function(_, a) return { name = name, arg = a } end })
    end }),
    action_callback = function(fn) return { callback = fn } end,
    on = function(event, fn) handlers[event] = fn end,
    run_child_process = function(a)
      table.insert(calls, a)
      local tool = executable(a)
      if child_failure and (child_failure[1] == tool or child_failure[1] == 'check' and has(a, 'check')) then
        return false, child_failure[2], child_failure[3]
      end
      if tool == 'printenv' then return true, default_distro .. '\n', '' end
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
        if fail_file and a[#a - 1]:sub(-#fail_file - 1) == '/' .. fail_file then return false, '', 'Access denied' end
        if a[#a]:find('/.status', 1, true) then
          local native = a[#a - 1]:gsub('^/drives/(%a)/', function(drive) return drive:upper() .. ':/' end):gsub('/', '\\')
          local file = assert(io.open(native, 'rb')); table.insert(status_payloads, file:read('*a')); file:close()
        end
        if die_on_operation == 'scp' then dead = true; return false, '', 'master died' end
        if a[#a - 1]:find('wezterm.lua', 1, true) then
          local f = assert(io.open('C:\\Temp\\.wezterm.lua.new', 'wb'))
          f:write((source:gsub("local CONFIG_REVISION = '%x+'", "local CONFIG_REVISION = 'abcdefabcdef'"))); f:close()
        end
        return true, '', ''
      elseif tool == 'powershell.exe' then
        local script = a[#a]
        if script:find('$staged = @(', 1, true) then
          return download_mock(script, { known = known_paths, canonical = canonical_paths, temp = temp_path,
            folder_failure = folder_failure, move_failure = move_failure,
            run = package.loaded.wezterm.run_child_process,
            decode = function(value)
              if value:find('%z') or value:sub(1, 2) == '\255\254' or value:sub(1, 2) == '\254\255' then
                local be = value:sub(1, 2) == '\254\255' or value:byte(1) == 0
                if value:sub(1, 2) == '\255\254' or value:sub(1, 2) == '\254\255' then value = value:sub(3) end
                local output = {}
                local function unit(index)
                  local a, b = value:byte(index, index + 1)
                  return be and a * 256 + b or b * 256 + a
                end
                local index = 1
                while index < #value do
                  local n = unit(index); index = index + 2
                  if n >= 0xd800 and n <= 0xdbff then
                    n = 0x10000 + (n - 0xd800) * 1024 + unit(index) - 0xdc00; index = index + 2
                  end
                  table.insert(output, vim.fn.nr2char(n))
                end
                return table.concat(output)
              end
              return value
            end,
          })
        end
        if script:find('GetFolderPath', 1, true) then
          local rows = {}
          for _, label in ipairs { 'Downloads', 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music' } do
            table.insert(rows, label .. '\t' .. (known_paths[label] or ('C:\\Users\\you\\' .. label)))
          end
          return true, table.concat(rows, '\r\n') .. '\r\n', ''
        end
        if script:find('GetTempFileName', 1, true) or script:find('[IO.FileMode]::CreateNew', 1, true) then
          local f = assert(io.open(temp_path, 'wb')); f:close()
          return true, temp_path .. '\r\n', ''
        end
        if script:find('[IO.File]::Move', 1, true) then
          if move_failure then return false, '', move_failure end
          return true, 'C:\\Users\\you\\Downloads\\report.txt\r\n', ''
        end
        if script:find('$path = ', 1, true) then
          if folder_failure then return false, '', folder_failure end
          local path = assert(script:match("%$path = '([^']*)'"))
          return true, (canonical_paths[path] or path) .. '\r\n', ''
        end
        return true, 'report.txt\r\n', ''
      end
      error('unexpected tool: ' .. table.concat(a, ' '))
    end,
    background_child_process = function() error('unexpected background process') end,
    procinfo = { get_info_for_pid = function(pid) lookups = lookups + 1; return procs[pid] end },
  }
  local values = { SSH_ROUTE = route, SSH_WSL_DISTRO = configured_distro or nil }
  for name, value in pairs(overrides or {}) do values[name] = value end
  local lines = { 'return {' }
  for name, value in pairs(values) do
    if type(value) == 'table' then
      local entries = {}; for _, entry in ipairs(value) do table.insert(entries, string.format('%q', entry)) end
      table.insert(lines, name .. ' = {' .. table.concat(entries, ',') .. '},')
    else table.insert(lines, name .. ' = ' .. string.format('%q', value) .. ',') end
  end
  table.insert(lines, '}')
  local f = assert(io.open('C:\\Users\\you\\.wezterm.local.lua', 'wb'))
  f:write(table.concat(lines, '\n')); f:close()
  config = assert(loadstring(source))()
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
    local tool = executable(a)
    if tool == 'ssh' or tool == 'scp' then
      table.insert(result, a)
      if route == 'wsl' then
        eq(a[1], 'wsl.exe')
        if configured_distro then eq(a[2], '-d'); eq(a[3], configured_distro); eq(a[4], '--exec')
        else eq(a[2], '--exec') end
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

if os.getenv('WEZTERM_TRANSFER_ROUND4') == '1' then
  local failures = {}
  local function check(label, fn)
    local ok, why = pcall(fn)
    print(label .. ': ' .. (ok and 'PASS' or ('FAIL: ' .. tostring(why))))
    if not ok then table.insert(failures, label) end
  end
  local function batch(count, dest)
    local rows = { 'batch', dest or '' }
    for index = 1, count do table.insert(rows, ('123456abcdef/%04d-abcdefghijklmnopqrstuv.txt'):format(index)) end
    event('dl_fetch', table.concat(rows, '\n'))
    if dest and dest ~= '' then eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'yes') end
  end
  local function scp_count()
    local count = 0; for _, call in ipairs(calls) do if executable(call) == 'scp' then count = count + 1 end end
    return count
  end
  -- Filled from the actual f3a114b commands. Every entry is a chunk's last
  -- source index; sequential argv checks below also establish identical content.
  local cases = {
    { label = 'plain', route = 'windows', boundaries = { 212,440,668,896,1124,1352,1580,1808,2036,2264,2492,2720,2948,3000 } },
    { label = 'Desktop', route = 'windows', dest = 'C:/Users/you/Desktop', boundaries = { 228,456,684,912,1140,1368,1596,1824,2052,2280,2508,2736,2964,3000 } },
    { label = 'WSL Desktop', route = 'wsl', dest = 'C:/Users/you/Desktop', boundaries = { 224,448,672,896,1120,1344,1568,1792,2016,2240,2464,2688,2912,3000 } },
    { label = 'Unicode DL_DEST', route = 'windows', overrides = { DL_DEST = 'D:/résumé' }, boundaries = { 212,440,668,896,1124,1352,1580,1808,2036,2264,2492,2720,2948,3000 } },
  }
  for _, case in ipairs(cases) do
    check('3000 files identical chunks and bounded measurement ' .. case.label, function()
      argv = case.route == 'wsl' and { 'wsl.exe', '-d', 'Ubuntu', 'ssh', 'dev' } or { 'ssh.exe', 'dev' }
      reset(case.route, case.overrides)
      local start = os.clock(); batch(3000, case.dest)
      print(('3000-file Lua/mock CPU time %s: %.3fs'):format(case.label, os.clock() - start))
      eq(scp_count(), 3000)
      local boundaries, index, commands = {}, 0, 0
      for _, call in ipairs(calls) do
        if executable(call) == 'scp' then
          index = index + 1
          eq(call[#call - 1], ('dev:.cache/dl/123456abcdef/%04d-abcdefghijklmnopqrstuv.txt'):format(index))
        elseif executable(call) == 'powershell.exe' then
          if index > 0 then table.insert(boundaries, index) end
          commands = commands + 1
          local length = #call - 1
          for _, value in ipairs(call) do length = length + #value:gsub('(\\*)"', '%1%1\\"'):gsub('(\\+)$', '%1%1') + 2 end
          assert(length <= 24000, 'oversized command: ' .. length)
        end
      end
      table.insert(boundaries, index)
      print('boundaries ' .. case.label .. ': ' .. table.concat(boundaries, ','))
      eq(table.concat(boundaries, ','), table.concat(case.boundaries, ','))
      print('measurements ' .. case.label .. ': ' .. measurements .. ' calls, ' .. measured_bytes .. ' bytes, ' .. commands .. ' commands')
      assert(measurements <= commands + 1, 're-measured a growing script: ' .. measurements)
      assert(measured_bytes <= (commands + 1) * 24000, 'too many measured bytes: ' .. measured_bytes)
    end)
  end
  argv = { 'ssh.exe', 'dev' }
  for _, count in ipairs { 1, 2, 3, 4, 1000 } do
    check('saved toast count for ' .. count .. ' files', function()
      reset('windows'); batch(count)
      eq(scp_count(), count); eq(#toasts, count <= 3 and count or 1)
      if count > 3 then eq(toasts[1], 'Saved ' .. count .. ' files to C:\\Users\\you\\Downloads') end
    end)
  end
  for _, count in ipairs { 1, 2, 3, 4, 1000 } do
    check('partial failure wording and saved summary for ' .. count .. ' files', function()
      reset('windows')
      -- Single-file failure leaves zero; the other batches fail on file two.
      fail_file = ('%04d-abcdefghijklmnopqrstuv.txt'):format(count == 1 and 1 or 2)
      batch(count)
      eq(scp_count(), count == 1 and 1 or 2)
      eq(#toasts, count == 1 and 1 or 2)
      if count > 3 then eq(toasts[1], 'Saved 1 file to C:\\Users\\you\\Downloads') end
      local text = toasts[#toasts]; assert(text:find(fail_file, 1, true), text)
      local remaining = count == 1 and 0 or count - 2
      if remaining == 0 then assert(not text:find('not attempted', 1, true), text)
      else assert(text:find(remaining .. (remaining == 1 and ' file' or ' files') .. ' not attempted.', 1, true), text) end
    end)
  end
  check('document batch has one canonical-folder summary', function()
    reset('windows'); batch(4, 'C:/Users/you/Desktop')
    eq(#toasts, 1); eq(toasts[1], 'Saved 4 files to C:\\Users\\you\\Desktop')
  end)
  check('large batch with no successful saves reports zero once', function()
    reset('windows'); fail_file = '0001-abcdefghijklmnopqrstuv.txt'; batch(4)
    eq(#toasts, 2); eq(toasts[1], 'Saved 0 files to C:\\Users\\you\\Downloads')
    assert(toasts[2]:find('3 files not attempted.', 1, true))
  end)
  check('failure before last chunk uses singular skipped count', function()
    reset('windows')
    local original_run = package.loaded.wezterm.run_child_process
    local chunks = 0
    package.loaded.wezterm.run_child_process = function(call)
      if executable(call) == 'powershell.exe' then
        chunks = chunks + 1
        if chunks == 2 then return false, '', 'Destination unavailable' end
      end
      return original_run(call)
    end
    batch(213)
    assert(toasts[#toasts]:find('1 file not attempted.', 1, true), toasts[#toasts])
    eq(#toasts, 2); eq(toasts[1], 'Saved 212 files to C:\\Users\\you\\Downloads')
  end)
  check('later-chunk failure summarizes all earlier saves once', function()
    reset('windows'); fail_file = '0700-abcdefghijklmnopqrstuv.txt'; batch(1000)
    eq(scp_count(), 700); eq(#toasts, 2)
    eq(toasts[1], 'Saved 699 files to C:\\Users\\you\\Downloads')
    assert(toasts[2]:find(fail_file, 1, true)); assert(toasts[2]:find('300 files not attempted.', 1, true))
  end)
  assert(#failures == 0, table.concat(failures, '\n')); return
end

if os.getenv('WEZTERM_TRANSFER_ROUND3') == '1' then
  local failures = {}
  local function check(label, fn)
    local ok, why = pcall(fn)
    print(label .. ': ' .. (ok and 'PASS' or ('FAIL: ' .. tostring(why))))
    if not ok then table.insert(failures, label) end
  end
  local function scps()
    local result = {}; for _, call in ipairs(calls) do if executable(call) == 'scp' then table.insert(result, call) end end
    return result
  end
  local function large_batch(dest)
    local rows = { 'batch', dest or '' }
    for index = 1, 1000 do table.insert(rows, ('123456abcdef/%04d-abcdefghijklmnopqrstuv.txt'):format(index)) end
    event('dl_fetch', table.concat(rows, '\n'))
  end
  local function command_length(call)
    local n = #call - 1
    for _, value in ipairs(call) do
      n = n + #value:gsub('(\\*)"', '%1%1\\"'):gsub('(\\+)$', '%1%1') + 2
    end
    return n
  end
  argv = { 'ssh.exe', 'dev' }
  for _, dest in ipairs { '', 'C:/Users/you/Desktop' } do
    check('1000 files bounded commands, one batch question ' .. dest, function()
      reset('windows'); large_batch(dest)
      if dest ~= '' then eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'yes') else eq(#actions, 0) end
      local seen = {}; for _, call in ipairs(scps()) do seen[call[#call - 1]] = true end
      eq(#scps(), 1000)
      local saved = 0; for _, toast in ipairs(toasts) do if toast:find('Saved ', 1, true) then saved = saved + 1 end end
      eq(saved, 1)
      assert(toasts[1]:find('Saved 1000 files to ', 1, true), toasts[1])
      for index = 1, 1000 do assert(seen[('dev:.cache/dl/123456abcdef/%04d-abcdefghijklmnopqrstuv.txt'):format(index)]) end
      local count = 0
      for _, call in ipairs(calls) do if executable(call) == 'powershell.exe' then
        count = count + 1; assert(command_length(call) <= 24000, 'oversized native command: ' .. command_length(call))
      end end
      assert(count > 1 and count < 10)
    end)
  end
  check('upload picker cancel first', function()
    reset('windows'); event('up_request', '123456abcdef\n\ndev:/tmp/')
    eq(actions[1].arg.choices[1].label, 'Cancel')
    actions[1].arg.action.callback(window, pane, actions[1].arg.choices[1].id)
    eq(status_payloads[1], 'cancel'); eq(#scps(), 1)
  end)
  check('up confirmation cancel first', function()
    reset('windows'); event('up_request', '123456abcdef\n\ndev:/tmp/')
    -- Named paths show a confirmation; the picker is separately consented.
    local path = 'C:\\Users\\you\\Downloads\\report.txt'; local file = assert(io.open(path, 'wb')); file:write('x'); file:close()
    event('up_request', '123456abcdee\n' .. path .. '\ndev:/tmp/')
    eq(actions[#actions].arg.choices[1].id, 'no'); os.remove(path)
  end)
  check('host config replacement cancel first', function()
    reset('windows'); event('dl_config', '123456abcdef/wezterm.lua')
    eq(actions[1].arg.choices[1].id, 'no')
  end)
  check('download confirmation cancel first retained', function()
    reset('windows'); event('dl_fetch', '123456abcdef/a.txt\nC:/Users/you/Desktop')
    eq(actions[1].arg.choices[1].id, 'no')
  end)
  check('replaced question stale answer explains no action', function()
    reset('windows'); event('dl_fetch', '123456abcdef/a.txt\nC:/Users/you/Desktop')
    local old = actions[1].arg.action.callback
    event('dl_fetch', '123456abcdef/b.txt\nC:/Users/you/Desktop')
    local before = #toasts
    old(window, setmetatable({}, { __index = pane }), 'yes')
    eq(#toasts, before + 1); assert(toasts[#toasts]:find('nothing', 1, true)); eq(#scps(), 0)
  end)
  for _, name in ipairs { 'run.ps1', '.hidden', 'desktop.ini' } do
    check('Downloads also trusted with DL_DEST ' .. name, function()
      reset('windows', { DL_DEST = 'D:/Incoming' })
      event('dl_fetch', '123456abcdef/' .. name .. '\nC:/Users/you/Downloads/sub')
      eq(#actions, 0); eq(#scps(), 1); assert(toasts[1]:find('Saved', 1, true))
    end)
  end
  check('partial batch failure identifies file and skipped count', function()
    reset('windows'); fail_file = 'b.txt'
    event('dl_fetch', 'batch\n\n123456abcdef/a.txt\n123456abcdef/b.txt\n123456abcdef/c.txt\n123456abcdef/d.txt')
    eq(#scps(), 2); assert(toasts[1]:find('Saved', 1, true))
    local error_text = toasts[#toasts]
    assert(error_text:find('b.txt', 1, true), error_text)
    assert(error_text:find('2 files not attempted', 1, true), error_text)
  end)
  check('failure in first chunk leaves later chunks unattempted', function()
    reset('windows'); fail_file = '0002-abcdefghijklmnopqrstuv.txt'; large_batch()
    eq(#scps(), 2); assert(toasts[#toasts]:find('998 files not attempted', 1, true))
  end)
  assert(#failures == 0, table.concat(failures, '\n')); return
end

if os.getenv('WEZTERM_LEGACY_UPDATE') == '1' then
  local new = assert(io.open(arg[2], 'rb')); local expected = new:read('*a'); new:close()
  local original_run
  local function prepare()
    reset('windows')
    original_run = package.loaded.wezterm.run_child_process
    package.loaded.wezterm.run_child_process = function(call)
      local ok, out, err = original_run(call)
      if executable(call) == 'scp' and call[#call - 1]:find('wezterm.lua', 1, true) then
        local f = assert(io.open('C:\\Temp\\.wezterm.lua.new', 'wb')); f:write(expected); f:close()
      end
      return ok, out, err
    end
  end
  local function installed()
    local f = assert(io.open('C:\\Temp\\.wezterm.lua', 'rb')); local actual = f:read('*a'); f:close()
    eq(actual, expected)
  end
  argv = { 'ssh.exe', 'dev' }
  prepare(); event('dl_config', os.getenv('DOTFILES_LEGACY_CONFIG_REQUEST') or '123456abcdef/wezterm.lua')
  eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'yes'); installed()
  print('old config receives dl --wezterm single request: PASS')
  prepare(); update(); installed()
  print('old config palette fetches new config: PASS'); return
end

if os.getenv('WEZTERM_TRANSFER_ROUND2') == '1' then
  local failures = {}
  local function check(label, fn)
    local ok, why = pcall(fn)
    print(label .. ': ' .. (ok and 'PASS' or ('FAIL: ' .. tostring(why))))
    if not ok then table.insert(failures, label) end
  end
  local function count(tool)
    local n = 0; for _, a in ipairs(calls) do if executable(a) == tool then n = n + 1 end end; return n
  end
  local function download(name, dest, object)
    handlers['user-var-changed'](object or window, pane, 'dl_fetch', '123456abcdef/' .. name .. (dest and ('\n' .. dest) or ''))
  end
  local function batch(dest)
    event('dl_fetch', 'batch\n' .. (dest or '') .. '\n123456abcdef/a.txt\n123456abcdee/b.txt')
  end
  local function upload()
    local path = 'C:\\Users\\you\\Downloads\\report.txt'
    local file = assert(io.open(path, 'wb')); file:write('test'); file:close()
    event('up_request', '123456abcdef\n' .. path .. '\ndev:/tmp/')
    os.remove(path)
  end
  argv = { 'ssh.exe', 'dev' }
  check('one question for a batch, both files saved', function()
    reset('windows'); batch('C:/Users/you/Desktop'); eq(#actions, 1)
    local rows = ''; for _, choice in ipairs(actions[1].arg.choices) do rows = rows .. choice.label end
    assert(rows:find('a.txt', 1, true) and rows:find('b.txt', 1, true))
    actions[1].arg.action.callback(window, pane, 'yes'); eq(count('scp'), 2)
  end)
  check('dl over dl cancels without old callback', function()
    reset('windows'); download('a.txt', 'C:/Users/you/Desktop')
    local old = actions[1].arg.action.callback
    download('b.txt', 'C:/Users/you/Desktop', setmetatable({}, { __index = window }))
    eq(#actions, 2); assert(toasts[1]:find('Not saved: a.txt', 1, true))
    old(window, pane, 'yes'); eq(count('scp'), 0)
    actions[2].arg.action.callback(window, pane, 'yes'); eq(count('scp'), 1)
  end)
  check('dl over up writes cancel immediately', function()
    reset('windows'); upload(); local old = actions[1].arg.action.callback
    download('a.txt', 'C:/Users/you/Desktop'); eq(#actions, 2); eq(count('scp'), 1)
    eq(status_payloads[1], 'cancel')
    old(window, pane, 'yes'); eq(count('scp'), 1)
    assert(calls[#calls][#calls[#calls]]:find('/.status', 1, true))
  end)
  check('up over dl names unsaved batch', function()
    reset('windows'); batch('C:/Users/you/Desktop'); local old = actions[1].arg.action.callback
    upload(); eq(#actions, 2); assert(toasts[1]:find('a.txt', 1, true) and toasts[1]:find('b.txt', 1, true))
    old(window, pane, 'yes'); eq(count('scp'), 0)
  end)
  check('plain single file process budget', function()
    reset('windows'); download('a.txt'); eq(count('scp'), 1); eq(count('powershell.exe'), 1)
  end)
  check('single document file preflight budget with local roots', function()
    reset('windows', { DL_FOLDERS = { 'E:/Reports', 'F:/Reports' } })
    download('a.txt', 'C:/Users/you/Desktop'); eq(#actions, 1); eq(count('powershell.exe'), 1)
    actions[1].arg.action.callback(window, pane, 'yes'); eq(count('powershell.exe'), 2)
  end)
  check('batch cancel saves neither file', function()
    reset('windows'); batch('C:/Users/you/Desktop'); eq(#actions, 1)
    actions[1].arg.action.callback(window, pane, 'no'); eq(count('scp'), 0)
    assert(toasts[1]:find('a.txt', 1, true) and toasts[1]:find('b.txt', 1, true))
  end)
  check('questions in different windows remain independent', function()
    reset('windows'); download('a.txt', 'C:/Users/you/Desktop')
    local other = setmetatable({ window_id = function() return 8 end }, { __index = window })
    download('b.txt', 'C:/Users/you/Desktop', other); eq(#actions, 2); eq(#toasts, 0)
    actions[1].arg.action.callback(window, pane, 'yes'); actions[2].arg.action.callback(other, pane, 'yes'); eq(count('scp'), 2)
  end)
  for _, overrides in ipairs { {}, { DL_DEST = 'D:/Incoming' } } do
    check('UNC Documents does not stop plain dl ' .. tostring(overrides.DL_DEST), function()
      reset('windows', overrides); known_paths.Documents = '\\\\server\\share\\Documents'
      download('a.txt'); eq(count('scp'), 1); eq(#actions, 0)
    end)
  end
  check('UNC Documents is skipped for Desktop approval', function()
    reset('windows'); known_paths.Documents = '\\\\server\\share\\Documents'
    download('a.txt', 'C:/Users/you/Desktop'); eq(#actions, 1)
    actions[1].arg.action.callback(window, pane, 'yes'); eq(count('scp'), 1)
  end)
  for _, overrides in ipairs { {}, { DL_DEST = 'D:/Incoming' } } do
    check('plain batch one PowerShell, no native compile ' .. tostring(overrides.DL_DEST), function()
      reset('windows', overrides); batch(); eq(count('scp'), 2); eq(count('powershell.exe'), 1)
      for _, a in ipairs(calls) do if executable(a) == 'powershell.exe' then
        assert(a[#a]:find("if ($path.Contains('~'))", 1, true), 'native compilation is not conditional')
      end end
    end)
  end
  check('Desktop batch one preflight and one save process', function()
    reset('windows', { DL_FOLDERS = { 'E:/Reports', 'F:/Reports' } })
    batch('C:/Users/you/Desktop'); eq(count('powershell.exe'), 1); eq(#actions, 1)
    actions[1].arg.action.callback(window, pane, 'yes'); eq(count('powershell.exe'), 2); eq(count('scp'), 2)
  end)
  check('non-ASCII cleanup belongs to PowerShell finally', function()
    reset('windows', { DL_DEST = 'D:/résumé' }); move_failure = 'Access denied'; download('a.txt')
    local script = ''; for _, a in ipairs(calls) do if executable(a) == 'powershell.exe' then script = script .. a[#a] end end
    assert(script:find('finally', 1, true) and script:find('[IO.File]::Delete($temp)', 1, true))
    assert(not source:find('os.remove(temp)', 1, true))
  end)
  for _, ext in ipairs { 'scf', 'library-ms', 'searchConnector-ms', 'pif', 'appref-ms', 'jar', 'chm', 'msc',
      'settingcontent-ms', 'application', 'gadget', 'ins', 'isp', 'job', 'mde', 'mst', 'psc1', 'sct', 'shb', 'shs', 'ws' } do
    check('additional active extension ' .. ext, function()
      reset('windows'); download('a.' .. ext:upper(), 'C:/Users/you/Desktop'); eq(#actions, 0); eq(count('scp'), 0)
      assert(#toasts > 0)
    end)
  end
  check('desktop.ini is refused outside Downloads', function()
    reset('windows'); download('DESKTOP.INI', 'C:/Users/you/Desktop/sub'); eq(#actions, 0); eq(count('scp'), 0)
  end)
  for _, dest in ipairs { '', 'C:/Users/you/Desktop' } do
    for _, name in ipairs { '../secret', 'a b', 'é.txt', 'a;cmd', 'a$var', 'a\\b', 'a:stream' } do
      check('strict staging grammar ' .. dest .. ' ' .. name, function()
        reset('windows'); event('dl_fetch', 'batch\n' .. dest .. '\n123456abcdef/good.txt\n123456abcdee/' .. name)
        eq(#calls, 0); eq(#actions, 0)
        event('dl_fetch', '123456abcdef/' .. name .. (dest ~= '' and ('\n' .. dest) or ''))
        eq(#calls, 0); eq(#actions, 0)
      end)
    end
  end
  assert(#failures == 0, table.concat(failures, '\n')); return
end

if os.getenv('WEZTERM_TRANSFER_REVIEW') == '1' then
  local failures = {}
  local function check(label, fn)
    local ok, why = pcall(fn)
    print(label .. ': ' .. (ok and 'PASS' or ('FAIL: ' .. tostring(why))))
    if not ok then table.insert(failures, label) end
  end
  local function scps()
    local result = {}; for _, a in ipairs(calls) do if executable(a) == 'scp' then table.insert(result, a) end end
    return result
  end
  local function request(name, dest, object, id)
    return handlers['user-var-changed'](object or window, pane, 'dl_fetch', (id or '123456abcdef') .. '/' .. name .. (dest and ('\n' .. dest) or ''))
  end
  argv = { 'ssh.exe', 'dev' }
  for _, bad in ipairs {
    { '.wezterm.local.lua', 'C:/Users/you' }, { 'profile.ps1', 'C:/Users/you/Documents/WindowsPowerShell' },
    { 'profile.PS1', 'C:/Users/you/Documents/PowerShell' }, { 'link.lnk', 'C:/Users/you/Start Menu' },
    { 'report.txt', 'C:/Users/you/AppData' }, { 'report.txt', 'C:/Users/you/Desktop/.config' },
    { '.secret', 'C:/Users/you/Desktop' }, { 'report.txt', 'C:/Users/you/DesktopExtra' },
  } do
    check('allowlist refusal ' .. bad[1] .. ' ' .. bad[2], function()
      reset('windows'); request(bad[1], bad[2]); eq(#actions, 0); eq(#scps(), 0); assert(#toasts > 0)
    end)
  end
  for _, ext in ipairs { 'lua', 'ps1', 'psm1', 'psd1', 'bat', 'cmd', 'com', 'exe', 'dll', 'scr', 'lnk',
    'url', 'vbs', 'vbe', 'js', 'jse', 'wsf', 'wsh', 'hta', 'msi', 'msp', 'reg', 'cpl' } do
    check('active extension ' .. ext, function()
      reset('windows'); request('report.' .. ext:upper(), 'C:/Users/you/Desktop')
      eq(#actions, 0); eq(#scps(), 0)
    end)
  end
  check('allowed Desktop subfolder and cancel default', function()
    reset('windows'); request('report.txt', 'C:/Users/you/Desktop/sub')
    eq(#actions, 1); eq(actions[1].arg.choices[1].id, 'no')
    assert(actions[1].arg.description:find('program on the host', 1, true))
    actions[1].arg.action.callback(window, pane, 'yes'); eq(#scps(), 1)
  end)
  check('configured roots and roundtrip list setting', function()
    reset('windows', { DL_FOLDERS = { 'E:\\Reports' } })
    handlers['window-config-reloaded'](window, pane); eq(#toasts, 0)
    request('report.txt', 'E:/Reports/sub')
    eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'yes'); eq(#scps(), 1)
    local values = dofile('C:\\Users\\you\\.wezterm.local.lua'); eq(values.DL_FOLDERS[1], 'E:\\Reports')
  end)
  check('local list validation', function()
    reset('windows', { DL_FOLDERS = 'E:\\Reports' }); handlers['window-config-reloaded'](window, pane)
    assert(toasts[1]:find('DL_FOLDERS must be a list', 1, true))
    request('report.txt', 'E:/Reports'); eq(#actions, 0)
  end)
  check('list survives settings save during config update', function()
    reset('windows', { DL_FOLDERS = { 'E:\\Reports', 'D:\\Photos' } })
    os.remove('C:\\Users\\you\\.wezterm.local.lua'); update()
    eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'yes')
    local values = dofile('C:\\Users\\you\\.wezterm.local.lua')
    eq(values.DL_FOLDERS[1], 'E:\\Reports'); eq(values.DL_FOLDERS[2], 'D:\\Photos')
  end)
  check('OneDrive known-folder Desktop', function()
    reset('windows'); known_paths.Desktop = 'C:\\Users\\you\\OneDrive\\Desktop'
    request('report.txt', 'C:/Users/you/OneDrive/Desktop/sub'); eq(#actions, 1)
    actions[1].arg.action.callback(window, pane, 'yes'); eq(#scps(), 1)
  end)
  check('8.3 laptop temp path is accepted and cleaned', function()
    reset('windows'); temp_path = 'C:\\Users\\ADMINI~1\\AppData\\Local\\Temp\\dl.tmp'
    request('report.txt'); eq(#scps(), 1); eq(scps()[1][#scps()[1]], temp_path)
    assert(not io.open(temp_path, 'rb'), 'temp file leaked')
  end)
  check('temporary reservation in destination, same-volume move', function()
    reset('windows'); request('report.txt')
    local reserve
    for _, a in ipairs(calls) do
      if a[#a]:find('[IO.FileMode]::CreateNew', 1, true) then reserve = a[#a] end
    end
    assert(reserve and reserve:find("Namespace('shell:Downloads')", 1, true))
    assert(reserve:find('[Guid]::NewGuid()', 1, true))
  end)
  check('fresh window wrappers replace one owned question', function()
    reset('windows')
    local a, b = setmetatable({}, { __index = window }), setmetatable({}, { __index = window })
    request('a.txt', 'C:/Users/you/Desktop', a); request('b.txt', 'C:/Users/you/Desktop', b, '123456abcdee')
    eq(#actions, 2); actions[1].arg.action.callback(a, pane, 'yes'); eq(#scps(), 0)
    actions[2].arg.action.callback(b, pane, 'yes'); eq(#scps(), 1)
  end)
  check('plain download bypasses unanswered question', function()
    reset('windows'); request('a.txt', 'C:/Users/you/Desktop'); request('b.txt')
    eq(#actions, 1); eq(#scps(), 1)
  end)
  check('Esc and replacement discard owned questions and stale answers', function()
    reset('windows'); request('a.txt', 'C:/Users/you/Desktop'); request('b.txt', 'C:/Users/you/Desktop', nil, '123456abcdee')
    local callback = actions[2].arg.action.callback
    callback(window, pane, nil); eq(#actions, 2); eq(#scps(), 0); assert(#toasts >= 2)
    callback(window, pane, 'yes'); eq(#scps(), 0)
    request('c.txt', 'C:/Users/you/Desktop'); eq(#actions, 3)
  end)
  check('canonical DL_DEST fetches directly', function()
    reset('windows', { DL_DEST = 'D:/Incoming/' }); canonical_paths['D:\\Incoming\\'] = 'D:\\Incoming'
    request('report.txt', 'd:/INCOMING'); eq(#actions, 0); eq(#scps(), 1)
  end)
  check('OneDrive attributes do not equal junctions', function()
    reset('windows'); request('report.txt')
    local script
    for _, a in ipairs(calls) do if a[#a]:find('Resolve-DownloadDirectory', 1, true) then script = a[#a] end end
    assert(script:find('.LinkType', 1, true) and script:find('Junction', 1, true) and script:find('SymbolicLink', 1, true))
    assert(not script:find('if ($parent.Attributes -band', 1, true))
  end)
  for _, name in ipairs { 'NUL .txt', 'COM1 .log', 'COM0', 'LPT0.txt', 'CONIN$', 'CONOUT$', 'COM¹', 'NUL   ' } do
    check('device refusal ' .. name, function()
      reset('windows'); event('up_request', '123456abcdef\nC:/x/' .. name .. '\ndev:/tmp/')
      eq(#actions, 0); assert(toasts[1]:find('Unsafe', 1, true), toasts[1])
    end)
  end
  for _, name in ipairs { 'Report~1.docx', 'Backup~2020\\a.txt' } do
    check('ordinary tilde-digit name ' .. name, function()
      reset('windows'); local path = 'C:\\x\\' .. name
      local f = assert(io.open(path, 'wb')); f:write('file'); f:close()
      event('up_request', '123456abcdef\n' .. path .. '\ndev:/tmp/'); eq(#actions, 1); os.remove(path)
    end)
  end
  check('folder error toast is one line', function()
    reset('windows'); folder_failure = 'Access denied\r\nAt line:1 char:22\r\n+ CategoryInfo: error'
    request('report.txt'); eq(toasts[1], 'Download failed: Access denied')
    assert(calls[1][#calls[1]]:find('.Exception.Message', 1, true))
  end)
  check('failed fetch cleans reserved temporary file', function()
    reset('windows'); die_on_operation = 'scp'; request('report.txt')
    assert(not io.open(temp_path, 'rb'), 'temp file leaked')
  end)
  check('failed move cleans reserved temporary file', function()
    reset('windows'); move_failure = 'Move denied'; request('report.txt')
    assert(not io.open(temp_path, 'rb'), 'temp file leaked'); assert(toasts[1]:find('Move denied', 1, true))
  end)
  assert(#failures == 0, 'review regression failures: ' .. table.concat(failures, ', '))
  return
end

for _, r in ipairs { 'windows', 'wsl' } do
  argv = { 'ssh.exe', 'dev' }
  reset(r)
  event('dl_fetch', '123456abcdef/report.txt')
  local t = transport_calls()
  local a = t[#t]
  eq(a[#a - 1], 'dev:.cache/dl/123456abcdef/report.txt')
  eq(a[#a], r == 'wsl' and '/drives/c/Temp/dl.tmp' or 'C:\\Temp\\dl.tmp')
  if r == 'windows' then eq(table.concat(a, '|'), 'scp|-q|-o|BatchMode=yes|dev:.cache/dl/123456abcdef/report.txt|C:\\Temp\\dl.tmp') end
  reset(r); paste(); t = transport_calls(); a = t[#t]
  assert(a[#a - 1]:match(r == 'wsl' and '^/drives/c/Temp/clip%-' or '^C:\\Temp\\clip%-'))
  assert(pasted:match('^/home/you/%.cache/wezterm%-paste/clip%-'))
  reset(r); update(); t = transport_calls(); a = t[#t]
  eq(a[#a], r == 'wsl' and '/drives/c/Temp/.wezterm.lua.new' or 'C:\\Temp\\.wezterm.lua.new')
  assert(toasts[1]:find('Updated ', 1, true))
  reset(r); event('dl_config', '123456abcdef/wezterm.lua')
  eq(actions[1].name, 'InputSelector'); transport_calls()
  local f = assert(io.open('C:\\Users\\you\\Downloads\\report.txt', 'wb')); f:write('report'); f:close()
  reset(r); event('up_request', '123456abcdef\nC:/Users/you/Downloads/report.txt\ndev:/tmp/report.txt')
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

-- Transfer input and laptop consent are separate: paths never select a file
-- in Downloads implicitly, and a supplied download folder requires approval.
local failures = {}
local function check(label, fn)
  local ok, why = pcall(fn)
  if not ok then table.insert(failures, label .. ': ' .. tostring(why)) end
end
check('POSIX drop quoting', function() reset('windows'); eq(config.quote_dropped_files, 'Posix') end)
local transfer_file = assert(io.open('C:\\Users\\you\\Downloads\\report.txt', 'wb'))
transfer_file:write('report'); transfer_file:close()
for _, r in ipairs { 'windows', 'wsl' } do
  for _, src in ipairs { 'C:\\Users\\you\\Downloads\\report.txt', 'C:/Users/you/Downloads/report.txt',
    '/C:/Users/you/Downloads/report.txt', 'file:///C:/Users/you/Downloads/report.txt' } do
    check('upload ' .. r .. ' ' .. src, function()
      reset(r); event('up_request', '123456abcdef\n' .. src .. '\ndev:/tmp/')
      eq(#actions, 1); eq(actions[1].name, 'InputSelector')
      local t = transport_calls(); for _, a in ipairs(t) do assert(executable(a) ~= 'scp') end
      actions[1].arg.action.callback(window, pane, 'no')
      t = transport_calls(); eq(t[#t][#t[#t]], 'dev:.cache/up/123456abcdef/.status')
    end)
  end
  for _, src in ipairs { 'report.txt', '~/Desktop/report.txt', '/home/you/report.txt',
    '\\\\server\\share\\report.txt', '\\\\?\\C:\\report.txt', 'C:/a/../b', 'file:///C:/a%0Ab',
    'C:/a:stream', 'C:/a/CON', 'C:/a/trailing. ' } do
    check('refuse upload ' .. r .. ' ' .. src, function()
      reset(r); event('up_request', '123456abcdef\n' .. src .. '\ndev:/tmp/')
      eq(#actions, 0)
      for _, a in ipairs(transport_calls()) do
        if executable(a) == 'scp' then eq(a[#a], 'dev:.cache/up/123456abcdef/.status') end
      end
    end)
  end
  for _, dest in ipairs { 'C:\\Users\\you\\Desktop', 'C:/Users/you/Desktop',
    '/C:/Users/you/Desktop', 'file:///C:/Users/you/Desktop/My%20files' } do
    check('download consent ' .. r .. ' ' .. dest, function()
      reset(r); event('dl_fetch', '123456abcdef/report.txt\n' .. dest)
      eq(#actions, 1); eq(actions[1].name, 'InputSelector')
      for _, a in ipairs(transport_calls()) do assert(executable(a) ~= 'scp') end
      actions[1].arg.action.callback(window, pane, 'yes')
      local t = transport_calls(); local a = t[#t]
      eq(a[#a - 1], 'dev:.cache/dl/123456abcdef/report.txt')
      eq(a[#a], r == 'wsl' and '/drives/c/Temp/dl.tmp' or 'C:\\Temp\\dl.tmp')
    end)
  end
  check('cancel download ' .. r, function()
    reset(r); event('dl_fetch', '123456abcdef/report.txt\nC:/Users/you/Desktop')
    eq(#actions, 1); actions[1].arg.action.callback(window, pane, 'no')
    for _, a in ipairs(transport_calls()) do assert(executable(a) ~= 'scp') end
  end)
  check('replacement download questions ' .. r, function()
    reset(r); event('dl_fetch', '123456abcdef/report.txt\nC:/Users/you/Desktop')
    event('dl_fetch', '123456abcdee/other.txt\nC:/Users/you/Desktop')
    eq(#actions, 2)
    actions[1].arg.action.callback(window, pane, 'yes')
    actions[2].arg.action.callback(window, pane, 'path'); eq(#actions, 3)
    actions[3].arg.action.callback(window, pane, 'yes')
    local t = transport_calls(); eq(t[#t][#t[#t] - 1], 'dev:.cache/dl/123456abcdee/other.txt')
  end)
  for _, dest in ipairs { '\\\\server\\share', '\\\\?\\C:\\Users\\you', 'C:/a/../Windows',
    'C:/a:stream', 'file:///C:/bad%0Afolder', 'C:/trailing.', 'file:///C:/bad%GGfolder' } do
    check('refuse download path ' .. r .. ' ' .. dest, function()
      reset(r); event('dl_fetch', '123456abcdef/report.txt\n' .. dest)
      eq(#actions, 0)
      for _, a in ipairs(transport_calls()) do assert(executable(a) ~= 'scp') end
      assert(#toasts > 0)
    end)
  end
  for _, reason in ipairs { 'System and startup folders are refused', 'Reparse-point folders are refused',
    'The destination is not a directory', 'Access denied' } do
    check('folder refusal ' .. r .. ' ' .. reason, function()
      reset(r); folder_failure = reason
      event('dl_fetch', '123456abcdef/report.txt\nC:/Users/you/Desktop')
      eq(#actions, 0)
      for _, a in ipairs(transport_calls()) do assert(executable(a) ~= 'scp') end
      assert(toasts[1]:find(reason, 1, true))
    end)
  end
  check('move failure ' .. r, function()
    reset(r); move_failure = 'Access denied'; event('dl_fetch', '123456abcdef/report.txt')
    assert(toasts[1]:find('Access denied', 1, true))
  end)
  check('staging traversal ' .. r, function()
    reset(r); event('dl_fetch', '123456abcdef/../secret\nC:/Users/you/Desktop')
    eq(#calls, 0); eq(#actions, 0)
  end)
  for _, name in ipairs { 'CON', 'report.', 'LPT1.txt' } do
    check('unsafe staged name ' .. r .. ' ' .. name, function()
      reset(r); event('dl_fetch', '123456abcdef/' .. name)
      eq(#actions, 0)
      for _, a in ipairs(transport_calls()) do assert(executable(a) ~= 'scp') end
      assert(#toasts > 0)
    end)
  end
end
assert(#failures == 0, table.concat(failures, '\n'))
os.remove('C:\\Users\\you\\Downloads\\report.txt')

-- WSL foreground parsing: options around ssh, value-taking and bundled ssh flags.
for _, args in ipairs {
  { 'wsl.exe', 'ssh', 'dev' },
  { 'wsl.exe', '-d', 'Ubuntu', 'ssh', '-tA', 'dev' },
  { 'wsl.exe', '--distribution', 'Ubuntu', '-e', 'ssh', '-tA', 'dev' },
  { 'wsl.exe', '-d', 'Ubuntu', '--exec', '/usr/bin/ssh', '-t', 'dev' },
  { 'wsl.exe', '--', 'ssh', '--', 'dev' },
  { 'wsl.exe', '--distribution=Ubuntu', '--cd', '~', 'ssh', 'dev' },
  { 'wsl.exe', 'ssh', 'dev', '-tA' },
  { 'wsl.exe', 'ssh', 'dev', 'tmux', 'new', '-A', '-s', 'main' },
  { 'wsl.exe', 'ssh', 'dev', '-tA', 'tmux', 'new', '-A', '-s', 'main' },
  { 'wsl.exe', 'ssh', 'dev', '--', 'tmux', 'new', '-A', '-s', 'main' },
  { 'wsl.exe', 'ssh', '--', 'dev', '-p2222' },
  { 'wsl.exe', 'ssh', 'dev', '--', '-p2222' },
  { 'wsl.exe', 'ssh', 'dev', '-', '-lroot' },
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

-- WezTerm on Windows reports a WSL tab's foreground process as wslhost.exe,
-- or the conhost.exe below it; the wsl.exe that carries the ssh command line
-- is wslhost's parent. Only that shape is followed.
local function wsl_parent(...)
  local a = { 'C:\\Windows\\system32\\wsl.exe', ... }
  return { name = 'wsl.exe', executable = 'C:\\Program Files\\WSL\\wsl.exe', argv = a }
end
local function wslhost(ppid)
  return { name = 'wslhost.exe', executable = 'C:\\Program Files\\WSL\\wslhost.exe', ppid = ppid,
    argv = { '', '--distro-id', '{0}', '--vm-id', '{1}', '--handle', '728', '--event', '792', '--parent', '796' } }
end
local function conhost(ppid) return { name = 'conhost.exe', argv = { 'conhost.exe', '0x8' }, ppid = ppid } end
for _, case in ipairs {
  { wslhost(47928), { [47928] = wsl_parent('-d', 'Ubuntu', 'ssh', 'dev') } },
  { conhost(46616), { [46616] = wslhost(47928), [47928] = wsl_parent('-d', 'Ubuntu', 'ssh', 'dev') } },
  { wslhost(47928), { [47928] = wsl_parent('ssh', '-tA', 'dev') } },
} do
  reset('wsl'); foreground, procs = case[1], case[2]
  event('dl_fetch', '123456abcdef/report.txt')
  local a = transport_calls()
  assert(#a > 0, 'no host found under ' .. case[1].name .. ': ' .. tostring(toasts[1]))
  eq(a[#a][#a[#a] - 1], 'dev:.cache/dl/123456abcdef/report.txt')
end
reset('wsl', nil, 'Another'); foreground, procs = wslhost(47928), { [47928] = wsl_parent('-d', 'Ubuntu', 'ssh', 'dev') }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 0); eq(#toasts, 1); assert(toasts[1]:find('tab uses Ubuntu', 1, true), toasts[1])
for _, case in ipairs {
  { wslhost(47928), { [47928] = { name = 'explorer.exe', argv = { 'explorer.exe' }, ppid = 1 } } },
  { wslhost(47928), {} },
  { wslhost(nil), {} },
  { conhost(47928), { [47928] = wsl_parent('-d', 'Ubuntu', 'ssh', 'dev') } },
  { conhost(46616), { [46616] = { name = 'explorer.exe', argv = { 'explorer.exe' } } } },
  { wslhost(2), { [2] = wslhost(47928), [47928] = wsl_parent('ssh', 'dev') } },
  { wslhost(47928), { [47928] = wsl_parent('bash') } },
} do
  reset('wsl'); foreground, procs = case[1], case[2]
  event('dl_fetch', '123456abcdef/report.txt')
  eq(#calls, 0); eq(#toasts, 1); assert(toasts[1]:find('No SSH host', 1, true), toasts[1])
  assert(lookups <= 2, 'looked up more than two parents')
end
reset('wsl'); foreground, procs = wslhost(47928), { [47928] = wsl_parent('-d', 'Ubuntu', 'ssh', '-p', '22', 'dev') }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 0); eq(#toasts, 1); assert(toasts[1]:find('start the tab as ssh ALIAS', 1, true), toasts[1])
reset('windows'); foreground, procs = wslhost(47928), { [47928] = wsl_parent('ssh', 'dev') }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 0); eq(lookups, 0); assert(toasts[1]:find('No SSH host', 1, true))

-- Connection options belong in an alias, so tools cannot guess another socket.
for _, args in ipairs {
  { 'wsl.exe', 'ssh', '-p22', 'dev' },
  { 'wsl.exe', 'ssh', '-tl', 'you', 'dev' },
  { 'wsl.exe', 'ssh', '-Jjump', 'dev' },
  { 'wsl.exe', 'ssh', '-F', 'other.conf', 'dev' },
  { 'wsl.exe', 'ssh', '-oControlPath=/tmp/other', 'dev' },
  { 'wsl.exe', 'ssh', '-S', '/tmp/other', 'dev' },
  { 'wsl.exe', 'ssh', 'dev', '-l', 'root' },
  { 'wsl.exe', 'ssh', 'dev', '-p', '2222' },
  { 'wsl.exe', 'ssh', 'dev', '-oUser=root' },
  { 'wsl.exe', 'ssh', 'dev', '-tA', '-Jjump' },
  { 'wsl.exe', '--user', 'another', 'ssh', 'dev' },
  { 'wsl.exe', '--user=another', '--exec', 'ssh', 'dev' },
} do
  for _, perform in ipairs {
    paste, update,
    function() event('dl_fetch', '123456abcdef/report.txt') end,
    function() event('dl_config', '123456abcdef/wezterm.lua') end,
    function() event('up_request', '123456abcdef\nreport.txt\ndev:/tmp/') end,
  } do
    reset('wsl', { MAIN_HOST = 'myhost' }); argv = args; perform()
    eq(#calls, 0); eq(#actions, 0); eq(#toasts, 1)
    assert(toasts[1]:find('start the tab as ssh ALIAS', 1, true))
  end
end

-- A tab in another distribution must never address this machine's master.
for _, case in ipairs {
  { 'Ubuntu', 'Another', 'Ubuntu', 0 },
  { false, 'Another', 'Ubuntu', 1 },
  { 'Another', false, 'Ubuntu', 1 },
} do
  reset('wsl', nil, case[1]); default_distro = case[3]
  argv = case[2] and { 'wsl.exe', '--distribution=' .. case[2], 'ssh', 'dev' }
    or { 'wsl.exe', 'ssh', 'dev' }
  event('dl_fetch', '123456abcdef/report.txt')
  eq(#calls, case[4]); eq(#toasts, 1)
  assert(toasts[1]:find('WSL distribution mismatch', 1, true))
  assert(toasts[1]:find('SSH_WSL_DISTRO', 1, true))
end
for _, case in ipairs {
  { 'Ubuntu', 'ubuntu' }, { false, 'Ubuntu' }, { 'Ubuntu', false }, { false, false },
} do
  reset('wsl', nil, case[1])
  argv = case[2] and { 'wsl.exe', '-d', case[2], '--exec', 'ssh', 'dev' }
    or { 'wsl.exe', 'ssh', 'dev' }
  event('dl_fetch', '123456abcdef/report.txt'); transport_calls()
  assert(toasts[1]:find('Saved ', 1, true))
end

-- WSL itself reports launch errors as UTF-16, sometimes on stdout.
local function utf16(units, be, bom)
  local result = bom and (be and '\254\255' or '\255\254') or ''
  for _, unit in ipairs(units) do
    local lo, hi = unit % 256, math.floor(unit / 256)
    result = result .. (be and string.char(hi, lo) or string.char(lo, hi))
  end
  return result
end
local units = { 87, 83, 76, 58, 32, 233, 32, 0xd83d, 0xde00, 13, 10 }
for _, be in ipairs { false, true } do
  for _, bom in ipairs { false, true } do
    for _, failure in ipairs { 'ssh', 'check', 'printenv', 'wslpath' } do
      reset('wsl')
      argv = failure == 'printenv' and { 'wsl.exe', 'ssh', 'dev' }
        or { 'wsl.exe', '-d', 'Ubuntu', 'ssh', 'dev' }
      child_failure = { failure, utf16(units, be, bom), '' }
      event('dl_fetch', '123456abcdef/report.txt')
      eq(#toasts, 1)
      assert(toasts[1]:find('WSL: é 😀', 1, true), 'lost the decoded WSL error: ' .. toasts[1])
      assert(not toasts[1]:find('%z'), 'NUL bytes reached the toast')
    end
  end
end
reset('wsl'); argv = { 'wsl.exe', '-d', 'Ubuntu', 'ssh', 'dev' }
child_failure = { 'ssh', '', 'bad SSH configuration' }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 1); eq(#toasts, 1); assert(toasts[1]:find('bad SSH configuration', 1, true))

-- The Windows route recognizes only its existing ssh foreground commands.
reset('windows'); argv = { 'wsl.exe', 'ssh', 'dev' }
event('dl_fetch', '123456abcdef/report.txt')
eq(#calls, 0); eq(#toasts, 1); assert(toasts[1]:find('No SSH host', 1, true))

-- Each tool checks before local work, and emits exactly the disconnect toast.
argv = { 'wsl.exe', '-d', 'Ubuntu', 'ssh', 'dev' }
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
reset('wsl', { MAIN_HOST = 'myhost' })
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

-- Updating replaces the generic copy verbatim and leaves local settings alone.
reset('wsl', { MAIN_HOST = 'myhost', DL_DEST = 'D:\\Incoming % files', UP_SOURCE = 'E:\\Uploads' }); update()
local f = assert(io.open('C:\\Temp\\.wezterm.lua', 'rb'))
local updated = f:read('*a'); f:close()
assert(updated == (source:gsub("local CONFIG_REVISION = '%x+'", "local CONFIG_REVISION = 'abcdefabcdef'")), 'config update changed the downloaded bytes')
local saved = dofile('C:\\Users\\you\\.wezterm.local.lua')
eq(saved.SSH_ROUTE, 'wsl'); eq(saved.SSH_WSL_DISTRO, 'Ubuntu'); eq(saved.MAIN_HOST, 'myhost')
eq(saved.DL_DEST, 'D:\\Incoming % files'); eq(saved.UP_SOURCE, 'E:\\Uploads')
end
local ok, err = xpcall(main, debug.traceback)
if not ok then io.stderr:write('FAIL: ' .. err .. '\n'); os.exit(1) end
