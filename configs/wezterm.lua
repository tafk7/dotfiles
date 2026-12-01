-- TAFK WezTerm configuration for Windows.
-- Copy to: %USERPROFILE%\.wezterm.lua
--
-- WezTerm owns top-level tabs, the Windows clipboard, and presentation.
-- Tmux owns remote sessions, windows, panes, layouts, and scrollback.

local wezterm = require 'wezterm'
local act = wezterm.action

local config = wezterm.config_builder()

-- Every dropped file/folder is a shell word in the remote bash prompt.
-- Windows' default quoting loses unquoted backslashes and expands $/backticks.
-- This global option also affects local panes; PowerShell expects its own quoting.
config.quote_dropped_files = 'Posix'

-- Keep machine settings in %USERPROFILE%\.wezterm.local.lua, outside dotfiles.
-- It returns a table; see docs/customization.md. Defaults need no local file:
-- Windows SSH, WSL's default distribution, no main host, and Downloads for dl/up.
-- Table fields also keep older updaters from rewriting this downloaded copy.
local SETTING_NAMES = { 'SSH_ROUTE', 'SSH_WSL_DISTRO', 'MAIN_HOST', 'DL_DEST', 'UP_SOURCE', 'DL_FOLDERS' }
local defaults = { SSH_ROUTE = 'windows' }
local local_path = os.getenv('USERPROFILE') and (os.getenv('USERPROFILE') .. '\\.wezterm.local.lua')
local function file_exists(path)
  if not path then return false end
  local f, _, code = io.open(path, 'rb')
  if f then f:close(); return true end
  return code ~= 2 -- an unreadable file is still present; never replace it
end

local function field_error(name, value)
  if name == 'DL_FOLDERS' then
    if value == nil then return end
    if type(value) ~= 'table' then return 'DL_FOLDERS must be a list of full Windows folder paths' end
    local count = 0
    for key, path in pairs(value) do
      count = count + 1
      if type(key) ~= 'number' or key < 1 or key % 1 ~= 0 or type(path) ~= 'string'
        or not path:match('^%a:[/\\]') or path:find('%c') then
        return 'DL_FOLDERS must be a list of full Windows folder paths'
      end
    end
    if count ~= #value then return 'DL_FOLDERS must be a list without gaps' end
    return
  end
  if value ~= nil and (type(value) ~= 'string' or value == '' or value:find('[\r\n%z]')) then
    return name .. ' must be a nonempty string or nil'
  end
  if name == 'SSH_ROUTE' and value and value ~= 'windows' and value ~= 'wsl' then
    return "SSH_ROUTE must be 'windows' or 'wsl'"
  end
  if name == 'MAIN_HOST' and value and value:sub(1, 1) == '-' then
    return "MAIN_HOST must not start with '-' (an SSH option)"
  end
end

local function validate_settings(values)
  if type(values) ~= 'table' then error('must return a table', 0) end
  local result, known, messages = {}, {}, {}
  for _, name in ipairs(SETTING_NAMES) do known[name] = true end
  local renamed = { PASTE_FALLBACK_HOST = 'MAIN_HOST', SSH_LAUNCH_HOST = 'MAIN_HOST', SSH_DISTRO = 'SSH_WSL_DISTRO' }
  for name in pairs(values) do
    if not known[name] then
      local replacement = renamed[name] or (type(name) == 'string' and known[name:upper()] and name:upper())
      table.insert(messages, 'Ignored ' .. tostring(name) .. (replacement and ('; use ' .. replacement) or ' (unknown setting)'))
    end
  end
  table.sort(messages)
  local invalid = false
  for _, name in ipairs(SETTING_NAMES) do
    local value = values[name]
    local err = field_error(name, value)
    if err then invalid = true; table.insert(messages, err) end
    result[name] = value
  end
  if invalid then error(table.concat(messages, '; '), 0) end
  return result, #messages > 0 and table.concat(messages, '; ') or nil
end

local settings, settings_error, settings_notice, legacy_settings, legacy_details = {}, nil, nil, nil, nil
if local_path then
  wezterm.add_to_config_reload_watch_list(local_path)
  if file_exists(local_path) then
    local ok, value, notice = pcall(function() return validate_settings(dofile(local_path)) end)
    if ok then settings, settings_notice = value, notice
    else settings_error, settings_notice = true, tostring(value) end
  end
end

-- An older config's updater keeps its machine settings in its .bak. Read
-- literal assignments only, without executing the old config or expressions.
local function read_legacy_settings(path)
  local f = path and io.open(path, 'rb')
  if not f then return nil end
  local text = f:read('a'); f:close()
  if not text or not ('\n' .. text):match('\n%s*local%s+MACHINE_SETTINGS%s*=%s*{') then return nil end
  local values, details, found = {}, {}, false
  local function literal(expression)
    if not expression then return nil, false end
    expression = expression:gsub('^%s+', '')
    local quote, finish = expression:sub(1, 1), nil
    if quote == '\'' or quote == '"' then
      local i = 2
      while i <= #expression do
        local char = expression:sub(i, i)
        if char == '\\' then i = i + 2
        elseif char == quote then finish = i; break
        else i = i + 1 end
      end
    elseif expression:sub(1, 3) == 'nil' then finish = 3 end
    if not finish then return nil, false end
    local tail = expression:sub(finish + 1):gsub('^%s+', '')
    if tail ~= '' and tail:sub(1, 2) ~= '--' then return nil, false end
    local chunk = load('return ' .. expression:sub(1, finish), 'old machine setting', 't', {})
    if not chunk then return nil, false end
    local ok, value = pcall(chunk)
    return value, ok
  end
  local names = { 'SSH_ROUTE', 'SSH_WSL_DISTRO', 'MAIN_HOST', 'PASTE_FALLBACK_HOST', 'SSH_LAUNCH_HOST', 'DL_DEST', 'UP_SOURCE' }
  for _, name in ipairs(names) do
    local expression = ('\n' .. text):match('\n%s*local%s+' .. name .. '%s*=%s*([^\r\n]+)')
    -- Lua's %q uses quoted strings; previous handwritten settings also used
    -- single quotes. Permit those literals or nil, with an optional comment.
    if expression then
      found = true
      local value, ok = literal(expression)
      local field = (name == 'PASTE_FALLBACK_HOST' or name == 'SSH_LAUNCH_HOST') and 'MAIN_HOST' or name
      local err
      if ok then err = field_error(field, value) else err = 'not a quoted string or nil' end
      if err then
        table.insert(details, 'Could not read ' .. name .. ': ' .. err .. '; set it in .wezterm.local.lua.')
      else values[name] = value end
    end
  end
  if not found then return nil end
  values.MAIN_HOST = values.MAIN_HOST or values.PASTE_FALLBACK_HOST or values.SSH_LAUNCH_HOST
  for _, name in ipairs { 'PASTE_FALLBACK_HOST', 'SSH_LAUNCH_HOST' } do
    if values[name] and values[name] ~= values.MAIN_HOST then
      table.insert(details, 'Skipped ' .. name .. ' = ' .. string.format('%q', values[name]) .. '; MAIN_HOST uses ' .. string.format('%q', values.MAIN_HOST) .. '.')
    end
  end
  return values, details
end
if local_path and not file_exists(local_path) then
  legacy_settings, legacy_details = read_legacy_settings(wezterm.config_file and (wezterm.config_file .. '.bak'))
  settings = legacy_settings or settings
end
for _, name in ipairs(SETTING_NAMES) do
  if settings[name] == nil then settings[name] = defaults[name] end
end
-- Combined declarations deliberately resist an old updater's line rewrite.
local SSH_ROUTE, SSH_WSL_DISTRO, MAIN_HOST = settings.SSH_ROUTE, settings.SSH_WSL_DISTRO, settings.MAIN_HOST
local DL_DEST, UP_SOURCE, DL_FOLDERS = settings.DL_DEST, settings.UP_SOURCE, settings.DL_FOLDERS

-- Metadata is only read when a question will display it, never on config
-- load. The user checks the date because an old backup may be stale.
local function legacy_question_details()
  local details = {}
  if not legacy_settings then return details end
  for _, text in ipairs(legacy_details or {}) do table.insert(details, text) end
  local path, date = wezterm.config_file .. '.bak', 'unavailable'
  local ran, ok, out = pcall(wezterm.run_child_process, {
    'powershell.exe', '-NoProfile', '-NonInteractive', '-Command',
    "$ErrorActionPreference = 'Stop'; (Get-Item -LiteralPath '" .. path:gsub("'", "''")
      .. "').LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss')",
  })
  if ran and ok then date = (out or ''):match('%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d') or date end
  table.insert(details, 1, 'Source: .wezterm.lua.bak; modified: ' .. date)
  return details
end

local function setting_literal(value)
  if value == nil then return 'nil' end
  if type(value) == 'table' then
    local items = {}; for _, entry in ipairs(value) do table.insert(items, string.format('%q', entry)) end
    return '{ ' .. table.concat(items, ', ') .. ' }'
  end
  return string.format('%q', value)
end

local function settings_text(values)
  local lines = { 'return {' }
  for _, name in ipairs(SETTING_NAMES) do
    local value = values[name]
    table.insert(lines, '  ' .. name .. ' = ' .. setting_literal(value) .. ',')
  end
  table.insert(lines, '}')
  return table.concat(lines, '\n') .. '\n'
end

-- Overlay replacement does not call InputSelector's callback. Own one question
-- per stable window id, and cancel it ourselves before showing another.
local pending_questions = {}
local function input_selector(window, pane, options, answer, cancel)
  local key = window:window_id()
  local previous = pending_questions[key]
  pending_questions[key] = nil
  if previous then previous.cancel() end
  local question = { cancel = cancel }
  pending_questions[key] = question
  options.action = wezterm.action_callback(function(_, _, id)
    if pending_questions[key] ~= question then
      return window:toast_notification('WezTerm', 'That question was replaced or already answered; nothing was saved or sent.', nil, 8000)
    end
    pending_questions[key] = nil
    answer(id)
  end)
  window:perform_action(act.InputSelector(options), pane)
end

-- InputSelector renders the description as one truncated row. Give every
-- setting its own visible row, wrapping long paths to the window's columns.
local function confirm_settings(window, pane, description, yes, no, values, details, answer, cancel_first)
  local columns = pane and pane.get_dimensions and pane:get_dimensions().cols or 80
  local width = math.max(1, columns - 6)
  local choices = { { id = 'yes', label = yes }, { id = 'no', label = no } }
  if cancel_first then choices[1], choices[2] = choices[2], choices[1] end
  local function add(text)
    local row = ''
    local function emit()
      table.insert(choices, { id = 'detail:' .. #choices, label = row })
    end
    for char in text:gsub('[\r\n]', ' '):gmatch('.[\128-\191]*') do
      if row ~= '' and wezterm.column_width(row .. char) > width then emit(); row = '' end
      row = row .. char
    end
    if row ~= '' then emit() end
  end
  for _, text in ipairs(details or {}) do add(text) end
  if values then
    for _, name in ipairs(SETTING_NAMES) do
      local value = values[name]
      add(name .. ' = ' .. setting_literal(value))
    end
  end
  local show
  show = function()
    input_selector(window, pane, {
      title = 'WezTerm configuration', description = description, choices = choices,
    }, function(id)
      if id and id:match('^detail:') then return show() end
      answer(id == 'yes')
    end, function() answer(false) end)
  end
  show()
end

-- Never overwrite a local file, even one that appeared while the user chose.
local function save_local_settings(values)
  if not local_path then return 'USERPROFILE is unavailable; kept the current config.' end
  if file_exists(local_path) then return nil end
  local new = local_path .. '.new'
  local f = io.open(new, 'wb')
  local written = f and f:write(settings_text(values))
  local closed = f and f:close()
  if not written or not closed then
    os.remove(new)
    return 'Could not write ' .. local_path .. '; kept the current config.'
  end
  if file_exists(local_path) then os.remove(new); return nil end
  if not os.rename(new, local_path) then
    os.remove(new)
    return 'Could not put ' .. local_path .. ' in place; kept the current config.'
  end
end

wezterm.on('window-config-reloaded', function(window, pane)
  local missing = local_path and not file_exists(local_path)
  local offer_migration = missing and legacy_settings and not wezterm.GLOBAL.local_settings_migration
  if missing and not offer_migration and not wezterm.GLOBAL.local_settings_migration_pending
    and not wezterm.GLOBAL.local_settings_missing then
    wezterm.GLOBAL.local_settings_missing = true
    window:toast_notification('WezTerm settings', local_path .. ' is missing. Use a palette config update, rename the old config to .wezterm.lua.bak before copying, or write the local settings file.', nil, 10000)
  end
  if settings_notice then
    if wezterm.GLOBAL.local_settings_error ~= settings_notice then
      wezterm.GLOBAL.local_settings_error = settings_notice
      local message = settings_notice:find(local_path, 1, true) and settings_notice or (local_path .. ': ' .. settings_notice)
      window:toast_notification('WezTerm settings', message .. (settings_error and '; using defaults.' or ''), nil, 8000)
    end
    if settings_error then return end
  else wezterm.GLOBAL.local_settings_error = nil end
  if not offer_migration then return end
  wezterm.GLOBAL.local_settings_migration = true
  wezterm.GLOBAL.local_settings_migration_pending = true
  confirm_settings(window, pane, 'Save these settings to .wezterm.local.lua?',
    'Yes: save .wezterm.local.lua', 'No: keep using backup settings', settings, legacy_question_details(),
    function(yes)
      wezterm.GLOBAL.local_settings_migration_pending = nil
      if not yes then return end
      local err = save_local_settings(settings)
      if err then
        wezterm.GLOBAL.local_settings_migration = nil
        window:toast_notification('WezTerm settings', err, nil, 8000)
      else
        window:perform_action(act.ReloadConfiguration, pane)
      end
    end)
end)

-- This file's revision. With `SendEnv LC_TAFK_WEZTERM` in the Windows ssh
-- config's Host block, `dotfiles verify` on the host says when this copy is
-- out of date and needs copying again.
local CONFIG_REVISION = '49b789df60d5'
config.set_environment_variables = { LC_TAFK_WEZTERM = CONFIG_REVISION }
if SSH_ROUTE == 'wsl' then
  local wslenv = os.getenv('WSLENV') or ''
  local found = false
  for entry in wslenv:gmatch('[^:]+') do
    found = found or entry:match('^[^/]+') == 'LC_TAFK_WEZTERM'
  end
  config.set_environment_variables.WSLENV = found and wslenv
    or (wslenv == '' and 'LC_TAFK_WEZTERM' or wslenv .. ':LC_TAFK_WEZTERM')
elseif SSH_ROUTE ~= 'windows' then
  error("SSH_ROUTE must be 'windows' or 'wsl'")
end

-- All SSH tools use this transport. ProxyCommand=false prevents a mux client
-- from falling back to a new login if the master dies after the readiness check.
local function wsl_argv(args)
  local argv = { 'wsl.exe' }
  if SSH_WSL_DISTRO then
    table.insert(argv, '-d'); table.insert(argv, SSH_WSL_DISTRO)
  end
  table.insert(argv, '--exec')
  for _, arg in ipairs(args) do table.insert(argv, arg) end
  return argv
end

-- wsl.exe's own diagnostics can be UTF-16 even when Linux output is UTF-8.
local function child_text(value)
  value = value or ''
  local bom = value:sub(1, 2)
  local encoded = bom == '\255\254' or bom == '\254\255' or value:find('%z') ~= nil
  if not encoded then return value, false end
  local be = bom == '\254\255' or (bom ~= '\255\254' and value:byte(1) == 0)
  local i = (bom == '\255\254' or bom == '\254\255') and 3 or 1
  local function unit(at)
    local a, b = value:byte(at, at + 1)
    if not b then return nil end
    return be and a * 256 + b or b * 256 + a
  end
  local function utf8(n)
    if n < 128 then return string.char(n) end
    if n < 2048 then return string.char(192 + math.floor(n / 64), 128 + n % 64) end
    if n < 65536 then
      return string.char(224 + math.floor(n / 4096), 128 + math.floor(n / 64) % 64, 128 + n % 64)
    end
    return string.char(240 + math.floor(n / 262144), 128 + math.floor(n / 4096) % 64,
      128 + math.floor(n / 64) % 64, 128 + n % 64)
  end
  local result = {}
  while i < #value do
    local n = unit(i); i = i + 2
    if n >= 0xd800 and n <= 0xdbff then
      local low = unit(i)
      if low and low >= 0xdc00 and low <= 0xdfff then
        n = 0x10000 + (n - 0xd800) * 1024 + low - 0xdc00; i = i + 2
      else n = 0xfffd end
    elseif n >= 0xdc00 and n <= 0xdfff then n = 0xfffd end
    if n ~= 0 then table.insert(result, utf8(n)) end
  end
  return table.concat(result), true
end

local function run_wsl(argv)
  local ok, out, err = wezterm.run_child_process(argv)
  local out_encoded, err_encoded
  out, out_encoded = child_text(out)
  err, err_encoded = child_text(err)
  if not ok and err == '' then err = out end
  return ok, out, err, out_encoded or err_encoded
end

-- wezterm.GLOBAL outlives config reloads. It stores a copy of any table
-- assigned to it, so an object is created only when absent and read afresh
-- after anything that waits; and a key set to nil stays listed by pairs, with
-- a value that is not nil, so readers index each key (set_keys).
local function global(name)
  if not wezterm.GLOBAL[name] then wezterm.GLOBAL[name] = {} end
  return wezterm.GLOBAL[name]
end

local function set_keys(object)
  local keys = {}
  for key in pairs(object or {}) do
    if object[key] ~= nil then table.insert(keys, key) end
  end
  return keys
end

local control_paths = {}
local function transport_argv(tool, opts, host)
  local argv = { tool }
  if SSH_ROUTE == 'wsl' then
    for _, arg in ipairs { '-o', 'ControlMaster=no', '-o', 'BatchMode=yes', '-o', 'ProxyCommand=false' } do
      table.insert(argv, arg)
    end
    -- %C includes ProxyJump. Pin the tab's expanded socket path before
    -- disabling the fallback proxy, which would otherwise change that hash.
    if control_paths[host] then
      table.insert(argv, '-o'); table.insert(argv, 'ControlPath=' .. control_paths[host])
    end
  end
  for _, arg in ipairs(opts or {}) do table.insert(argv, arg) end
  return argv
end

local function ssh_argv(host, opts, command)
  local argv = transport_argv('ssh', opts or { '-o', 'BatchMode=yes', '-o', 'ClearAllForwardings=yes' }, host)
  table.insert(argv, host)
  if command then table.insert(argv, command) end
  return argv
end

local function host_ssh(host, opts, command)
  local argv = ssh_argv(host, opts, command)
  if SSH_ROUTE == 'wsl' then return run_wsl(wsl_argv(argv)) end
  return wezterm.run_child_process(argv)
end

-- Every child Ctrl+Alt+P and the last-tab close wait on has a time limit, so
-- each of their operations ends (BUSY_SECONDS adds them up). A command on the
-- host runs under `timeout REMOTE_SECONDS` (QUERY_SECONDS for the forwards
-- query), its login shell included. In WSL each ssh runs under a timeout
-- LOCAL_MARGIN longer, as a whole. Windows' ssh, which has no timer here, gets
-- a connect timeout and keepalives instead: it gives up on a host that
-- doesn't answer within 10 s or goes silent for 45 s.
-- The query starts what each tool serves: viz waits for a new server through
-- a first 2 s ping and 30 more of 0.1 s + 2 s, 65 s; QUERY_SECONDS leaves the
-- login shell 25 s more.
local REMOTE_SECONDS, QUERY_SECONDS, LOCAL_MARGIN = 15, 90, 5
local LOCAL_SECONDS = REMOTE_SECONDS + LOCAL_MARGIN

local function bounded_wsl(args, seconds)
  local argv = { 'timeout', tostring(seconds or LOCAL_SECONDS) }
  for _, arg in ipairs(args) do table.insert(argv, arg) end
  return wsl_argv(argv)
end

local function bounded_ssh(host, opts, command, seconds)
  seconds = seconds or REMOTE_SECONDS
  local argv = ssh_argv(host, opts or {
    '-o', 'BatchMode=yes', '-o', 'ClearAllForwardings=yes', '-o', 'ConnectTimeout=10',
    '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3',
  }, command and ('timeout ' .. seconds .. ' ' .. command))
  if SSH_ROUTE == 'wsl' then return run_wsl(bounded_wsl(argv, command and seconds + LOCAL_MARGIN)) end
  return wezterm.run_child_process(argv)
end

-- End the hold that opening ID started and no other (`forwards close ID`;
-- without an id, every hold, as before ids). Returns whether the command ran,
-- whether that opening's shared forwards may be cancelled (its hold was the
-- one closed, or no newer hold of the same owner lives; a host whose
-- `forwards` predates ids says nothing and closes every hold), and the error.
local function close_hold(host, id)
  local ok, out, err = bounded_ssh(host, nil, 'bash -lc "forwards close' .. (id and (' ' .. id) or '') .. '"')
  local answer = (out or ''):match('(%a+)%s*$')
  if not id then return ok, true, err end
  return ok, answer ~= 'held' and (ok or answer == 'closed' or answer == 'none'), err
end

-- Ask whether the host's WSL master is up: ok, its pid, the error, and what
-- failed ('config' for the ssh config, 'wsl' for WSL itself). It changes no
-- shared state: whoever asked records the answer (master_apply).
local function master_query(host, bounded)
  local function argv(args) return bounded and bounded_wsl(args) or wsl_argv(args) end
  if not control_paths[host] then
    local config_ok, out, err = run_wsl(argv { 'ssh', '-G', host })
    if not config_ok then return false, nil, err, 'config' end
    local path = ('\n' .. (out or '')):match('\ncontrolpath ([^\r\n]+)')
    if path and path ~= 'none' then control_paths[host] = path end
  end
  local ok, _, err, wsl_error = run_wsl(argv(ssh_argv(host, { '-O', 'check' })))
  if not ok then control_paths[host] = nil end
  return ok, ok and (err or ''):match('%(pid=(%d+)%)') or nil, err, wsl_error and 'wsl' or nil
end

-- Record a master_query answer. A new master must not inherit the previous
-- connection's browser allowlist.
local function master_apply(host, ok, pid, failed)
  if failed == 'config' then return end
  local previous = global('ssh_masters')[host]
  global('ssh_masters')[host] = pid
  if ok and (not previous or previous == pid) then return end
  if wezterm.GLOBAL.forwarded_ports then wezterm.GLOBAL.forwarded_ports[host] = nil end
  if wezterm.GLOBAL.shared_forwards then wezterm.GLOBAL.shared_forwards[host] = nil end
end

local function master_toast(window, host, err, failed)
  err = (err or ''):gsub('%s+$', '')
  if failed == 'config' then return window:toast_notification('SSH', host .. ': ' .. err, nil, 8000) end
  window:toast_notification('SSH', failed == 'wsl' and (host .. ': ' .. err)
    or (host .. ': not connected; reconnect the tab'), nil, 5000)
end

local function host_ready(window, host)
  if SSH_ROUTE ~= 'wsl' then return true end
  local ok, pid, err, failed = master_query(host)
  master_apply(host, ok, pid, failed)
  if not ok then master_toast(window, host, err, failed) end
  return ok
end

local function wsl_path(path)
  local ok, out, err = run_wsl(wsl_argv { 'wslpath', '-a', '-u', path })
  out = (out or ''):gsub('[\r\n]+$', '')
  if not ok or out:sub(1, 1) ~= '/' or out:find('[\r\n%z]') then
    return nil, 'WSL path conversion failed: ' .. (err or ''):gsub('%s+$', '')
  end
  return out
end

local function host_scp(src, dst)
  local remote = src:find(':', 1, true) and not src:match('^%a:[/\\]') and src or dst
  local host = remote:match('^([^%[]*%b[]):') or remote:match('^([^:]+):')
  if SSH_ROUTE == 'wsl' then
    local err
    -- A Windows drive path is local; the other argument names the SSH host.
    if src:find(':', 1, true) and not src:match('^%a:[/\\]') then dst, err = wsl_path(dst)
    else src, err = wsl_path(src) end
    if err then return false, '', err end
  end
  local argv = transport_argv('scp', { '-q', '-o', 'BatchMode=yes' }, host)
  table.insert(argv, src); table.insert(argv, dst)
  if SSH_ROUTE == 'wsl' then return run_wsl(wsl_argv(argv)) end
  return wezterm.run_child_process(argv)
end

-- ssh options that consume the following argument.
local SSH_VALUE_OPTS = 'BbcDEeFIiJLlmOoPpQRSWw'

local function shell_quote(value) return "'" .. value:gsub("'", "'\\''") .. "'" end

-- The host part of an ssh destination, to tell which tabs are on a host:
-- user@ and letter case are not part of it.
local function bare_host(host) return (host:match('@([^@]*)$') or host):lower() end

-- A shared hold is a channel on the master. When it ends (including a remote
-- `forwards close`), its supervisor closes that hold by its id and, unless the
-- host answers that a newer hold of this master lives, cancels exactly the
-- forwards it added; only while the master it opened on is still the one up.
-- Each of these is bounded, as the operations' children are.
-- It also ends the hold, as Ctrl+Alt+P's close does, once WSL has had no
-- interactive ssh to the host for a minute (six more polls ten seconds apart
-- after the first that found none), so
-- forwards close with the last tab even when WezTerm itself has exited. An
-- interactive client is a process of this user named ssh whose destination
-- is the host (user@ and case aside); the master (its title), every ssh this
-- file runs (ControlMaster=no), subsystems such as scp's sftp (-s) and control
-- commands (-O) are not. Another command ssh runs to the host, such as git's,
-- counts while it runs. A tab reconnecting within the minute keeps them.
local CLIENT_WATCH = [=[
procs=/proc poll=10 polls=6
clients() {
  for d in "$procs"/[0-9]*; do
    [ -O "$d" ] && read -r comm < "$d/comm" && [ "$comm" = ssh ] || continue
    tr '\0' '\n' < "$d/cmdline" | awk -v host="$host" -v opts=']=] .. SSH_VALUE_OPTS .. [=[' '
      NR == 1 { ok = $0 ~ "(^|/)ssh$"; next }
      /ControlMaster=no/ { ok = 0 }
      !ok || dest != "" { next }
      skip { skip = 0; next }
      ended { dest = $0; next }
      $0 == "--" { ended = 1; next }
      /^-./ {
        for (j = 2; j <= length($0); j++) {
          c = substr($0, j, 1)
          if (c == "s") ok = 0
          if (index(opts, c)) { if (c == "O") ok = 0; skip = (j == length($0)); break }
        }
        next
      }
      { dest = $0 }
      END { sub(/^.*@/, "", dest); exit !(ok && tolower(dest) == host) }' && return 0
  done
  return 1
}
empty=0
while sleep "$poll" && kill -0 "$supervisor" 2>/dev/null; do
  if clients; then empty=0; else empty=$((empty + 1)); [ "$empty" -le "$polls" ] || { kill "$supervisor"; exit 0; }; fi
done
]=]

local function host_ssh_background(host, opts, command, forwards, id)
  local argv = ssh_argv(host, opts, command)
  if SSH_ROUTE == 'windows' then
    return wezterm.background_child_process {
      'cmd.exe', '/d', '/s', '/c', table.concat(argv, ' ') .. ' >NUL 2>&1',
    }
  end
  local function bounded(args, seconds)
    local quoted = { 'timeout', tostring(seconds or LOCAL_SECONDS) }
    for _, arg in ipairs(args) do table.insert(quoted, shell_quote(arg)) end
    return table.concat(quoted, ' ')
  end
  local cleanup = {}
  for _, f in ipairs(forwards) do
    table.insert(cleanup, bounded(ssh_argv(host, { '-O', 'cancel', '-L', f })) .. ' || :')
  end
  local expected = (wezterm.GLOBAL.ssh_masters or {})[host]
  -- Closing a mux client can leave its remote command alive until it next
  -- writes, so the hold is closed explicitly, by its id: a newer opening's
  -- hold and forwards on this master stay.
  local close = bounded(ssh_argv(host, nil, 'timeout ' .. REMOTE_SECONDS .. ' bash -lc "forwards close ' .. id .. '"'))
  local cancel_script = 'case "$(' .. close .. ' 2>/dev/null)" in *closed|*none) '
    .. table.concat(cleanup, '; ') .. ' ;; esac'
  if expected then
    cancel_script = 'case "$(' .. bounded(ssh_argv(host, { '-O', 'check' })) .. ' 2>&1)" in *"(pid=' .. expected .. ')"*) '
      .. cancel_script .. ' ;; esac'
  end
  for i, arg in ipairs(argv) do argv[i] = shell_quote(arg) end
  local script = 'exec >/dev/null 2>&1\nclient= watch= supervisor=$$ host=' .. shell_quote(bare_host(host)) .. '\n'
    .. 'cleanup() { [ -z "$watch" ] || kill "$watch" 2>/dev/null; [ -z "$client" ] || kill "$client" 2>/dev/null; '
    .. cancel_script .. '; }\n'
    .. "trap cleanup EXIT\ntrap 'exit 0' HUP INT TERM\n"
    .. table.concat(argv, ' ') .. ' &\nclient=$!\n(\n' .. CLIENT_WATCH .. ') &\nwatch=$!\n'
    .. 'wait "$client"\nstatus=$?\nclient=\nexit "$status"'
  wezterm.background_child_process(wsl_argv { 'sh', '-c', script })
end

-- ---------------------------------------------------------------------------
-- Rendering and terminal behavior
-- ---------------------------------------------------------------------------

config.term = 'xterm-256color'
config.default_prog = { 'powershell.exe', '-NoLogo' } -- instead of cmd.exe
-- The new-tab menu (right-click +) lists domains, where a tab runs (local,
-- WSL, SSH hosts); PowerShell is what the local one starts, so it gets an
-- entry of its own there.
config.launch_menu = {
  { label = 'PowerShell', args = { 'powershell.exe', '-NoLogo' } },
}
local function main_host_argv()
  if SSH_ROUTE == 'wsl' then return wsl_argv { 'ssh', MAIN_HOST } end
  return { 'ssh', MAIN_HOST }
end
if MAIN_HOST then
  table.insert(config.launch_menu, { label = (SSH_ROUTE == 'wsl' and 'SSH through WSL (' or 'SSH (') .. MAIN_HOST .. ')',
    args = main_host_argv() })
end
config.automatically_reload_config = true
config.scrollback_lines = 5000 -- tmux keeps the long 50k-line history
config.enable_scroll_bar = false
config.audible_bell = 'Disabled'
config.window_close_confirmation = 'AlwaysPrompt'

-- Preserve a simple client tab layer; tmux handles all pane splitting.
config.enable_tab_bar = true
config.hide_tab_bar_if_only_one_tab = true
config.use_fancy_tab_bar = false
config.tab_max_width = 32

-- Shift bypasses application/tmux mouse reporting and invokes WezTerm's
-- default native-selection bindings. Those bindings copy completed selections
-- to ClipboardAndPrimarySelection, including words on double-click and lines
-- on triple-click. Alt remains available to tmux for its selection gestures.
config.bypass_mouse_reporting_modifiers = 'SHIFT'

-- Deliberately leave colors unset. WezTerm supplies its normal client palette,
-- while remote shells, tmux, editors, and other applications emit their own
-- ANSI/truecolor styling.

-- ---------------------------------------------------------------------------
-- Image paste over SSH
-- ---------------------------------------------------------------------------

-- An SSH session carries only text, and remote TUIs (Claude Code's Ctrl+V)
-- read the server's clipboard, so a Windows clipboard image never arrives.
-- Ctrl+Alt+V bridges it (Alt+V is tmux's compose pane): save the clipboard
-- image to a temp PNG, copy it to the tab's SSH host, and paste the remote
-- path, which Claude Code attaches as an image. The host is read from the
-- tab's foreground `ssh` command line; MAIN_HOST covers tabs where
-- that fails. Uploads run with BatchMode, so plain `ssh <host>` must already
-- authenticate without a prompt.
local PASTE_REMOTE_DIR = '.cache/wezterm-paste' -- relative to remote $HOME
local PASTE_KEEP_DAYS = 7

local function process_name(info)
  return ((info and (info.name or info.executable)) or ''):lower():match('[^/\\]+$')
end

-- WezTerm on Windows may report a tab started through WSL as wslhost.exe, or
-- the conhost.exe below it; the wsl.exe that carries the command line is
-- wslhost's parent. Only that shape is followed, at most two levels up.
local function wsl_foreground(info)
  local name = process_name(info)
  if SSH_ROUTE ~= 'wsl' or (name ~= 'wslhost.exe' and name ~= 'conhost.exe') then return info end
  local lookup = wezterm.procinfo and wezterm.procinfo.get_info_for_pid
  local function parent(child) return lookup and child.ppid and lookup(child.ppid) or nil end
  if name == 'conhost.exe' then
    info = parent(info)
    if process_name(info) ~= 'wslhost.exe' then return nil end
  end
  info = parent(info)
  if process_name(info) ~= 'wsl.exe' then return nil end
  return info
end

-- Passive (only which host a tab is on) accepts the options and WSL users
-- that the tools refuse.
local function ssh_host_of(pane, passive)
  local info = wsl_foreground(pane:get_foreground_process_info())
  if not info or not info.argv then
    return nil
  end
  local name = process_name(info)
  local argv, i = info.argv, 2
  local context = {}
  if name == 'wsl.exe' or name == 'wsl' then
    if SSH_ROUTE ~= 'wsl' then return nil end
    context.wsl = true
    while i <= #argv do
      local arg = argv[i]
      if arg == '-d' or arg == '--distribution' then
        context.distro = argv[i + 1]; i = i + 2
      elseif arg:match('^%-%-distribution=') then
        context.distro = arg:match('^%-%-distribution=(.*)'); i = i + 1
      elseif passive and (arg == '-u' or arg == '--user') then
        i = i + 2
      elseif passive and arg:match('^%-%-user=') then
        i = i + 1
      elseif arg == '-u' or arg == '--user' or arg:match('^%-%-user=') then
        return nil, { refuse_options = true }
      elseif arg == '--cd' then
        i = i + 2
      elseif arg == '-e' or arg == '--exec' or arg == '--' or arg:match('^%-%-cd=') then
        i = i + 1
      else break end
    end
    name = (argv[i] or ''):lower():match('[^/\\]+$')
    i = i + 1
  end
  if name ~= 'ssh.exe' and name ~= 'ssh' then return nil end
  local host
  while i <= #argv do
    local arg = argv[i]
    if arg == '--' then
      return host or argv[i + 1], context
    elseif arg:sub(1, 1) == '-' and (#arg > 1 or SSH_ROUTE == 'windows') then
      -- Flags may be bundled (-tA). A value-taking flag consumes the rest of
      -- the word, or the next argument when it ends the word (-p 22).
      for j = 2, #arg do
        if SSH_VALUE_OPTS:find(arg:sub(j, j), 1, true) then
          if SSH_ROUTE == 'wsl' and not passive then return nil, { refuse_options = true } end
          if j == #arg then
            i = i + 1
          end
          break
        end
      end
    else
      -- OpenSSH also reads options after the destination, until a remote
      -- command begins. Keep Windows' existing first-host parsing unchanged.
      if host then return host, context end
      host = arg
      if SSH_ROUTE ~= 'wsl' then return host, context end
    end
    i = i + 1
  end
  return host, context
end

-- Shared tools resolve the alias in the selected WSL user's SSH config.
-- Refuse command-line options instead of silently targeting a different master.
local function tool_host(window, pane)
  local host, context = ssh_host_of(pane)
  if context and context.refuse_options then
    window:toast_notification('SSH',
      "For shared SSH tools, start the tab as ssh ALIAS; put connection options in WSL's SSH config.", nil, 8000)
    return nil, true
  end
  if host and context and context.wsl and context.distro ~= SSH_WSL_DISTRO then
    local tab_distro, tool_distro = context.distro, SSH_WSL_DISTRO
    if not tab_distro or not tool_distro then
      -- Resolve the current default only when one side explicitly names a distro.
      local ok, out, err = run_wsl { 'wsl.exe', '--exec', 'printenv', 'WSL_DISTRO_NAME' }
      local default = (out or ''):gsub('%s+$', '')
      if not ok or default == '' then
        window:toast_notification('SSH', 'Could not resolve the default WSL distribution: '
          .. (err or ''):gsub('%s+$', ''), nil, 8000)
        return nil, true
      end
      tab_distro, tool_distro = tab_distro or default, tool_distro or default
    end
    if tab_distro:lower() ~= tool_distro:lower() then
      window:toast_notification('SSH', 'WSL distribution mismatch: tab uses ' .. tab_distro
        .. ', tools use ' .. tool_distro .. '; set SSH_WSL_DISTRO to match the tab.', nil, 8000)
      return nil, true
    end
  end
  return host or MAIN_HOST, false
end

local function paste_clipboard_image(window, pane)
  local function fail(msg)
    window:toast_notification('Image paste', msg, nil, 5000)
  end

  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then
    return fail('No SSH host for this tab (set MAIN_HOST).')
  end
  if not host_ready(window, host) then return end

  local name = os.date('clip-%Y%m%d-%H%M%S-') .. math.random(1000, 9999) .. '.png'
  local local_path = os.getenv('TEMP') .. '\\' .. name
  local save = table.concat({
    'Add-Type -AssemblyName System.Windows.Forms, System.Drawing',
    '$img = [System.Windows.Forms.Clipboard]::GetImage()',
    'if ($null -eq $img) { exit 3 }',
    "$img.Save('" .. local_path:gsub("'", "''") .. "', [System.Drawing.Imaging.ImageFormat]::Png)",
  }, '; ')
  if not wezterm.run_child_process {
    'powershell.exe', '-NoProfile', '-NonInteractive', '-STA', '-Command', save,
  } then
    return fail('Clipboard has no image.')
  end

  -- Private upload dir; prune old pastes; print the absolute path to paste.
  -- ClearAllForwardings: forwards in the ssh config belong to the tab's
  -- session, not to this command (scp clears forwards by itself).
  local ok, remote_dir, err = host_ssh(host, nil,
    string.format(
      'umask 077 && mkdir -p %s && find %s -type f -mtime +%d -delete && cd %s && pwd',
      PASTE_REMOTE_DIR, PASTE_REMOTE_DIR, PASTE_KEEP_DAYS, PASTE_REMOTE_DIR
    )
  )
  remote_dir = (remote_dir or ''):gsub('%s+$', '')
  if ok and remote_dir ~= '' then
    local remote_path = remote_dir .. '/' .. name
    ok, _, err = host_scp(local_path, host .. ':' .. remote_path)
    if ok then
      pane:paste(remote_path)
    end
  end
  os.remove(local_path)
  if not ok then
    if not host_ready(window, host) then return end
    fail('Upload to ' .. host .. ' failed: ' .. (err or ''):gsub('%s+$', ''))
  end
end

-- ---------------------------------------------------------------------------
-- Downloads from the SSH host
-- ---------------------------------------------------------------------------

-- `dl FILE` on the host (bin/dl) stages a copy as ~/.cache/dl/<id>/<name> and
-- sets the user variable dl_fetch to "<id>/<name>"; this fetches it with scp
-- from the tab's SSH host into DL_DEST, never overwriting a file there. Only
-- that staging folder is fetched from, so output that sets the variable can't
-- reach any other file. Like the image paste, plain `ssh <host>` must
-- authenticate without a prompt.
local DL_REMOTE_DIR = '.cache/dl' -- relative to remote $HOME; bin/dl's STAGE_REL

-- Accept full drive paths and the file-URL forms pasted by Windows tools.
-- UNC/device paths are recognised by bin/dl but refused before any local I/O.
local function windows_local_path(src)
  local p = src
  if p:match('^file:///') then
    p = p:sub(9)
    if p:gsub('%%(%x%x)', ''):find('%%') then
      return nil, 'Invalid file URL: ' .. src
    end
    p = p:gsub('%%(%x%x)', function(hex) return string.char(tonumber(hex, 16)) end)
  elseif p:match('^/%a:/') then p = p:sub(2) end
  p = p:gsub('/', '\\')
  if p:match('^\\\\') then return nil, 'Network and device paths are refused: ' .. src end
  if not p:match('^%a:\\') then return nil, 'Give a full Windows path, like C:\\Users\\you\\file: ' .. src end
  if p:find('%c') or p:sub(3):find('[:*?"<>|]') then return nil, 'Invalid Windows path: ' .. src end
  p = p:gsub('\\+', '\\')
  for seg in p:sub(4):gmatch('[^\\]+') do
    local stem = (seg:match('^[^.]+') or seg):gsub(' +$', ''):upper()
    stem = stem:gsub('¹', '1'):gsub('²', '2'):gsub('³', '3')
    if seg == '.' or seg == '..' or seg:find('[%. ]$') or
      stem:upper():match('^CON$') or stem:upper():match('^PRN$') or stem:upper():match('^AUX$') or
      stem == 'NUL' or stem == 'CONIN$' or stem == 'CONOUT$' or stem:match('^COM[0-9]$') or stem:match('^LPT[0-9]$') then
      return nil, 'Unsafe Windows path component: ' .. src
    end
  end
  return p
end

local function ps_literal(value) return "'" .. value:gsub("'", "''") .. "'" end
local function plain_error(text) return (text or ''):match('[^\r\n]+') or 'Windows operation failed' end
local function powershell_argv(script)
  return {
    'powershell.exe', '-NoProfile', '-NonInteractive', '-Command',
    "[Console]::OutputEncoding = [Text.Encoding]::UTF8; $ErrorActionPreference = 'Stop'; try { " .. script
      .. ' } catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }',
  }
end
local function powershell(script)
  local ran, ok, out, err = pcall(wezterm.run_child_process, powershell_argv(script))
  if not ran then return false, '', plain_error(ok) end
  return ok, (out or ''):gsub('[\r\n]+$', ''), plain_error(err)
end

-- Count the quoted Windows argv, conservatively using UTF-8 byte lengths
-- (never fewer than UTF-16 units). Leave room below CreateProcess's limit.
local function powershell_length(script)
  local argv = powershell_argv(script)
  local size = #argv - 1
  for _, value in ipairs(argv) do
    size = size + #value:gsub('(\\*)"', '%1%1\\"'):gsub('(\\+)$', '%1%1') + 2
  end
  return size
end

-- All native checks share the same process with a direct save. A document
-- destination returns a plan for confirmation, then saves in bounded chunks.
local DOWNLOAD_DIRECTORY_SCRIPT = [=[
function Resolve-DownloadDirectory([string] $path) {
  if ($path -notmatch '^[A-Za-z]:[\\/]') { throw 'Network and device paths are refused' };
  $item = Get-Item -Force -LiteralPath $path;
  if (!$item.PSIsContainer) { throw 'The destination is not a directory' };
  $path = $item.FullName;
  if ($path.Contains('~')) {
    if (!('DownloadPath' -as [type])) {
      Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
public static class DownloadPath {
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)]
  public static extern uint GetLongPathName(string path, StringBuilder result, uint size);
}
'@
    };
    $buffer = New-Object Text.StringBuilder 32768;
    if (![DownloadPath]::GetLongPathName($path, $buffer, $buffer.Capacity)) { throw 'Could not resolve the destination folder' };
    $path = $buffer.ToString(); $item = Get-Item -Force -LiteralPath $path
  };
  $path = $path.TrimEnd('\');
  if ($path -match '^[A-Za-z]:$') { throw 'Drive roots are refused' };
  foreach ($base in @($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) {
    if ($base -and (Test-DownloadWithin $path $base)) { throw 'System and startup folders are refused' }
  };
  if ($path -match '(?i)^[A-Z]:\\(Windows|Program Files( \(x86\))?|ProgramData)(\\|$)|\\(Startup|System Volume Information|\$Recycle\.Bin)(\\|$)') {
    throw 'System and startup folders are refused'
  };
  $parent = $item;
  while ($parent) {
    if ($parent.LinkType -in 'Junction','SymbolicLink','MountPoint') { throw 'Junction, symbolic-link and mount-point folders are refused' };
    $parent = $parent.Parent
  };
  $path
};
function Test-DownloadWithin([string] $path, [string] $root) {
  $root = $root.TrimEnd('\');
  $path.Equals($root, [StringComparison]::OrdinalIgnoreCase) -or $path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)
};
]=]

-- Run a native tool with literal argv and capture bytes rather than the
-- PowerShell native-error record. WSL launch errors can be UTF-16 without BOM.
local DOWNLOAD_TOOL_SCRIPT = [=[
function Read-DownloadOutput($bytes) {
  if ($bytes.Length -ge 2 -and ($bytes[0] -eq 255 -and $bytes[1] -eq 254)) { return [Text.Encoding]::Unicode.GetString($bytes, 2, $bytes.Length - 2) };
  if ($bytes.Length -ge 2 -and ($bytes[0] -eq 254 -and $bytes[1] -eq 255)) { return [Text.Encoding]::BigEndianUnicode.GetString($bytes, 2, $bytes.Length - 2) };
  if ($bytes -contains 0) {
    if ($bytes[0] -eq 0) { return [Text.Encoding]::BigEndianUnicode.GetString($bytes) };
    return [Text.Encoding]::Unicode.GetString($bytes)
  };
  [Text.Encoding]::UTF8.GetString($bytes)
};
function Invoke-DownloadTool([string] $tool, [string[]] $arguments) {
  $quoted = foreach ($argument in $arguments) {
    '"' + [regex]::Replace([regex]::Replace($argument, '(\\*)"', '$1$1\"'), '(\\+)$', '$1$1') + '"'
  };
  $info = New-Object Diagnostics.ProcessStartInfo;
  $info.FileName = $tool; $info.Arguments = $quoted -join ' ';
  $info.UseShellExecute = $false; $info.CreateNoWindow = $true;
  $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true;
  $process = New-Object Diagnostics.Process; $process.StartInfo = $info;
  $stdout = New-Object IO.MemoryStream; $stderr = New-Object IO.MemoryStream;
  try {
    if (!$process.Start()) { throw 'Could not start the download tool' };
    $readOut = $process.StandardOutput.BaseStream.CopyToAsync($stdout);
    $readErr = $process.StandardError.BaseStream.CopyToAsync($stderr);
    $process.WaitForExit(); $readOut.GetAwaiter().GetResult(); $readErr.GetAwaiter().GetResult();
    [string] $output = Read-DownloadOutput $stdout.ToArray(); [string] $errorText = Read-DownloadOutput $stderr.ToArray();
    if ($process.ExitCode -ne 0) {
      if (!$errorText) { $errorText = $output };
      if (!$errorText) { $errorText = 'Download tool exited with status ' + $process.ExitCode };
      throw (($errorText -split '[\r\n]')[0])
    };
    $output.TrimEnd("`r", "`n")
  } finally { $stdout.Dispose(); $stderr.Dispose(); $process.Dispose() }
};
]=]

local ACTIVE_EXTENSION_WORDS = 'lua ps1 psm1 psd1 bat cmd com exe dll scr lnk url vbs vbe js jse wsf wsh hta msi msp reg cpl '
  .. 'scf library-ms searchConnector-ms pif appref-ms jar chm msc settingcontent-ms application gadget ins isp job mde mst psc1 sct shb shs ws'
local ACTIVE_EXTENSIONS = {}
for ext in ACTIVE_EXTENSION_WORDS:gmatch('%S+') do ACTIVE_EXTENSIONS[ext:lower()] = true end
local function within(path, root)
  path, root = path:lower():gsub('\\+$', ''), root:lower():gsub('\\+$', '')
  return path == root or path:sub(1, #root + 1) == root .. '\\'
end
local function document_save_allowed(dest, names, folders)
  local allowed = false
  for _, root in pairs(folders) do if within(dest, root) then allowed = true end end
  if not allowed then return nil, 'The destination is outside the allowed document folders' end
  for part in dest:gmatch('[^\\]+') do
    if part:sub(1, 1) == '.' then return nil, 'Dot names are refused outside Downloads' end
  end
  if folders.Documents and (within(dest, folders.Documents .. '\\WindowsPowerShell') or within(dest, folders.Documents .. '\\PowerShell')) then
    return nil, 'PowerShell profile folders are refused'
  end
  for _, name in ipairs(names) do
    if name:sub(1, 1) == '.' then return nil, 'Dot names are refused outside Downloads' end
    local clean = name:gsub('[%. ]+$', '')
    local ext = clean:match('%.([^.]+)$')
    if clean:lower() == 'desktop.ini' or ext and ACTIVE_EXTENSIONS[ext:lower()] then
      return nil, 'Executable and script files are refused outside Downloads'
    end
  end
  return true
end

local function ps_array(values)
  local quoted = {}; for _, value in ipairs(values) do table.insert(quoted, ps_literal(value)) end
  return '@(' .. table.concat(quoted, ',') .. ')'
end

local function staged_name(value)
  local id, name = (value or ''):match('^([A-Za-z0-9]+)/([A-Za-z0-9._-]+)$')
  if not id or name:match('^%.+$') then
    return nil
  end
  return id .. '/' .. name, name
end

local function scp_staged(host, staged, dest)
  return host_scp(host .. ':' .. DL_REMOTE_DIR .. '/' .. staged, dest)
end

-- A batch carries one destination and only staging-folder names. Keep the
-- single-file format for commands from an older host checkout.
local function download_batch(value)
  local requested, entries
  if (value or ''):sub(1, 6) == 'batch\n' then
    local rest
    requested, rest = value:match('^batch\n([^\n]*)\n(.+)$')
    if not rest or rest:sub(-1) == '\n' then return end
    entries = {}; for entry in rest:gmatch('[^\n]+') do table.insert(entries, entry) end
    if table.concat(entries, '\n') ~= rest then return end
    if requested == '' then requested = nil end
  else
    local staged_value
    staged_value, requested = (value or ''):match('^([^\n]+)\n([^\n]+)$')
    entries = { staged_value or value }
  end
  local staged, names = {}, {}
  for _, entry in ipairs(entries) do
    local path, name = staged_name(entry)
    if not path then return end
    table.insert(staged, path); table.insert(names, name)
  end
  if #staged == 0 then return end
  return staged, names, requested
end

local function download_staged(window, pane, value)
  local staged, names, requested = download_batch(value)
  if not staged then return end
  local function say(msg) window:toast_notification('dl', plain_error(msg), nil, 8000) end
  local default, why
  if DL_DEST then default, why = windows_local_path(DL_DEST); if not default then return say(why) end end
  if requested then requested, why = windows_local_path(requested); if not requested then return say(why) end end
  for _, name in ipairs(names) do
    local valid; valid, why = windows_local_path((requested or default or 'C:\\Downloads') .. '\\' .. name)
    if not valid then return say(why) end
  end
  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then return say('No SSH host for this tab (set MAIN_HOST).') end
  if not host_ready(window, host) then return end

  local scp = transport_argv('scp', { '-q', '-o', 'BatchMode=yes' }, host)
  local path_tool
  if SSH_ROUTE == 'wsl' then
    scp = wsl_argv(scp); path_tool = wsl_argv { 'wslpath', '-a', '-u' }
  end
  local function tool_call(argv, suffix)
    local arguments = {}; for i = 2, #argv do table.insert(arguments, argv[i]) end
    return 'Invoke-DownloadTool ' .. ps_literal(argv[1]) .. ' (' .. ps_array(arguments) .. ' + ' .. suffix .. ')'
  end
  local function script(dest, approved, chunk_staged, chunk_names)
    local text = DOWNLOAD_DIRECTORY_SCRIPT .. DOWNLOAD_TOOL_SCRIPT
      .. '$default = ' .. ps_literal(default or '') .. '; $requested = ' .. ps_literal(dest or '')
      .. '; $approved = ' .. (approved and '$true' or '$false') .. '; $staged = ' .. ps_array(chunk_staged)
      .. '; $names = ' .. ps_array(chunk_names) .. '; $roots = ' .. ps_array(DL_FOLDERS or {}) .. '; '
    if not approved then text = text .. [=[
if (!$default) {
  $shell = New-Object -ComObject Shell.Application;
  $default = $shell.Namespace('shell:Downloads').Self.Path;
  if (!$default) { throw 'Could not resolve the Downloads folder' }
};
$default = Resolve-DownloadDirectory $default;
$dir = $default;
if ($requested) { $dir = Resolve-DownloadDirectory $requested };
$direct = Test-DownloadWithin $dir $default;
if (!$direct) {
  try {
    $shell = New-Object -ComObject Shell.Application;
    $downloads = Resolve-DownloadDirectory ($shell.Namespace('shell:Downloads').Self.Path);
    $direct = Test-DownloadWithin $dir $downloads
  } catch { $direct = $false }
};
if (!$direct) {
  $folders = @{};
  foreach ($entry in @(@('Desktop','DesktopDirectory'), @('Documents','MyDocuments'),
                      @('Pictures','MyPictures'), @('Videos','MyVideos'), @('Music','MyMusic'))) {
    try {
      $folder = [Environment]::GetFolderPath($entry[1]);
      if ($folder) { $folders[$entry[0]] = Resolve-DownloadDirectory $folder }
    } catch { continue }
  };
  foreach ($label in $folders.Keys) { $label + "`t" + $folders[$label] };
  $rootIndex = 0;
  foreach ($root in $roots) {
    try { $folder = Resolve-DownloadDirectory $root; "Root$rootIndex`t$folder"; $rootIndex++ } catch { continue }
  };
  "ASK`t$dir"; return
};
]=]
    else text = text .. '$dir = Resolve-DownloadDirectory $requested; ' end
    return text .. [=[
"DIRECT`t$dir";
for ($index = 0; $index -lt $staged.Count; $index++) {
  $temp = $null;
  try {
    while ($true) {
      $candidateTemp = Join-Path $dir ('wezterm-dl-' + [Guid]::NewGuid().ToString('N') + '.tmp');
      try { $file = [IO.File]::Open($candidateTemp, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None) }
      catch { if ([IO.File]::Exists($candidateTemp)) { continue } else { throw } };
      $temp = $candidateTemp; $file.Dispose(); break
    };
]=] .. (path_tool and ('$local = ' .. tool_call(path_tool, '@($temp)') .. [=[; if (!$local.StartsWith('/') -or $local -match '[\r\n\x00]') { throw 'WSL path conversion failed' }; ]=]) or '$local = $temp; ')
      .. '$remote = ' .. ps_literal(host .. ':' .. DL_REMOTE_DIR .. '/') .. ' + $staged[$index]; '
      .. '$null = ' .. tool_call(scp, '@($remote, $local)') .. '; ' .. [=[
    $name = $names[$index];
    $stem = [IO.Path]::GetFileNameWithoutExtension($name); $ext = [IO.Path]::GetExtension($name);
    $candidate = Join-Path $dir $name; $n = 1;
    while ($true) {
      try { [IO.File]::Move($temp, $candidate); "SAVED`t$candidate"; break }
      catch {
        if (![IO.File]::Exists($candidate) -and ![IO.Directory]::Exists($candidate)) { throw };
        $candidate = Join-Path $dir ($stem + ' (' + $n + ')' + $ext); $n++
      }
    }
  } catch { "FAILED`t$index"; throw }
  finally { if ($temp -and [IO.File]::Exists($temp)) { [IO.File]::Delete($temp) } }
}
]=]
  end
  local saved_count, saved_dir, summarized = 0, nil, false
  local function file_count(count) return count .. (count == 1 and ' file' or ' files') end
  local function summarize()
    if #names > 3 and saved_dir and not summarized then
      say('Saved ' .. file_count(saved_count) .. ' to ' .. saved_dir); summarized = true
    end
  end
  local function not_attempted(count)
    return count > 0 and ('; ' .. file_count(count) .. ' not attempted.') or ''
  end
  local function run_chunk(first, dest, approved)
    local chunk_staged, chunk_names, last = {}, {}, first - 1
    local length = powershell_length(script(dest, approved, {}, {}))
    for index = first, #names do
      -- The staging grammar excludes quotes/backslashes and non-ASCII. Each
      -- entry adds its two single-quoted values and, after the first, commas.
      local cost = #staged[index] + #names[index] + (index == first and 4 or 6)
      if length + cost > 24000 then break end
      table.insert(chunk_staged, staged[index]); table.insert(chunk_names, names[index])
      length, last = length + cost, index
    end
    if last < first then summarize(); say('Download command is too long for ' .. names[first]); return end
    if not host_ready(window, host) then summarize(); return end
    local ok, out, err = powershell(script(dest, approved, chunk_staged, chunk_names))
    saved_dir = out:match('DIRECT\t([^\r\n]+)') or saved_dir
    -- Successful earlier files remain saved when a later file fails.
    for saved in out:gmatch('SAVED\t([^\r\n]+)') do
      saved_count = saved_count + 1
      if #names <= 3 then say('Saved ' .. saved) end
    end
    if not ok then
      summarize()
      if host_ready(window, host) then
        local failed = tonumber(out:match('FAILED\t(%d+)'))
        if failed then
          local index = first + failed
          say('Download failed for ' .. names[index] .. ': ' .. err .. not_attempted(#names - index))
        elseif first > 1 then
          say('Download failed before ' .. names[first] .. ': ' .. err .. not_attempted(#names - first + 1))
        else say('Download failed: ' .. err) end
      end
      return
    end
    return { last = last, plan = out:match('ASK\t') and out,
      dest = out:match('DIRECT\t([^\r\n]+)') }
  end
  local function save_chunks(first, dest)
    while first <= #names do
      local result = run_chunk(first, dest, true)
      if not result then return end
      first = result.last + 1
    end
    summarize()
  end
  local result = run_chunk(1, requested, false)
  if not result then return end
  if not result.plan then return save_chunks(result.last + 1, result.dest) end
  local plan = result.plan
  local dest = plan:match('ASK\t([^\r\n]+)')
  dest, why = windows_local_path(dest or '')
  if not dest then return say(why) end
  local folders = {}
  for label, path in plan:gmatch('([^\r\n\t]+)\t([^\r\n]+)') do
    if label ~= 'ASK' then
      local valid = windows_local_path(path)
      if valid then folders[label] = valid end
    end
  end
  local allowed; allowed, why = document_save_allowed(dest, names, folders)
  if not allowed then return say(why) end
  local function cancel() say('Not saved: ' .. table.concat(names, ', ') .. ' to ' .. dest) end
  local show
  show = function()
    local choices = { { id = 'no', label = 'Cancel' }, { id = 'yes', label = 'Save them' }, { id = 'path', label = dest } }
    for _, name in ipairs(names) do table.insert(choices, { id = 'file', label = name }) end
    input_selector(window, pane, {
      title = 'Download from ' .. host,
      description = 'A program on the host asked to save these files here. Save them?', choices = choices,
    }, function(answer)
      if answer == 'path' or answer == 'file' then return show() end
      if answer == 'yes' then save_chunks(1, dest) else cancel() end
    end, cancel)
  end
  show()
end

-- Replacing this file with the SSH host's configs/wezterm.lua: from the
-- command palette, or `dl --wezterm` on the host, which stages it and sets the
-- user variable dl_config. A config is code that runs here, and any program
-- in a pane can set a user variable, so that way asks first. The previous
-- copy is kept as .bak, and WezTerm reloads the new one by itself.

-- Fetch the staged config to <config>.new; return its path and revision, or
-- nil and why not.
local function fetch_config(host, staged)
  local new = wezterm.config_file .. '.new'
  local ok, _, err = scp_staged(host, staged, new)
  local f = ok and io.open(new, 'rb')
  local text = f and f:read('a') or ''
  if f then
    f:close()
  end
  local revision = text:match("\nlocal CONFIG_REVISION = '(%x+)'\n")
  if revision then
    return new, revision
  end
  os.remove(new)
  if not ok then
    return nil, 'Download from ' .. host .. ' failed: ' .. (err or ''):gsub('%s+$', '')
  end
  return nil, 'The file from ' .. host .. ' has no CONFIG_REVISION stamp; kept the current one.'
end

-- Put NEW in place of the config, keeping the old one as .bak.
local function swap_config(new, revision)
  local target = wezterm.config_file
  local bak = target .. '.bak'
  os.remove(bak)
  if not os.rename(target, bak) then
    os.remove(new)
    return 'Could not move the current config aside to ' .. bak .. '.'
  end
  if not os.rename(new, target) then
    os.rename(bak, target)
    return 'Could not put the new config in place; kept the current one.'
  end
  return 'Updated ' .. CONFIG_REVISION .. ' -> ' .. revision .. '; the previous copy is ' .. bak .. '.'
end

local function install_config(window, pane, host, staged, ask)
  local function say(msg)
    window:toast_notification('WezTerm config', msg, nil, 8000)
  end
  local new, revision = fetch_config(host, staged)
  if not new then
    if not host_ready(window, host) then return end
    return say(revision)
  end
  if revision == CONFIG_REVISION then
    os.remove(new)
    return say('Already current (' .. revision .. ').')
  end
  local needs_local = not file_exists(local_path)
  if not ask and not needs_local then
    return say(swap_config(new, revision))
  end
  local details = {
    'SSH host: ' .. host, 'Config: ' .. wezterm.config_file,
    'Revisions: ' .. CONFIG_REVISION .. ' -> ' .. revision,
    'Previous copy: .wezterm.lua.bak',
  }
  if needs_local then
    table.insert(details, 'Save settings: ' .. (local_path or '.wezterm.local.lua'))
    for _, text in ipairs(legacy_question_details()) do table.insert(details, text) end
  else table.insert(details, 'Keep existing .wezterm.local.lua') end
  confirm_settings(window, pane,
    needs_local and 'Replace config and save settings? Review the rows below.' or 'Replace config? Review the rows below.',
    needs_local and 'Yes: replace config and save .wezterm.local.lua' or 'Yes: replace config (keep .bak)',
    'Cancel: keep current config', needs_local and settings or nil, details,
    function(yes)
      if yes then
        local err = needs_local and save_local_settings(settings)
        if err then os.remove(new); return say(err) end
        say(swap_config(new, revision))
      else
        os.remove(new)
        say('Kept the current config (' .. CONFIG_REVISION .. ').')
      end
    end, true)
end

-- `dl --wezterm` on the host: dl_config names the staged configs/wezterm.lua.
local function offer_config(window, pane, value)
  local staged, name = staged_name(value)
  if not staged or name ~= 'wezterm.lua' then
    return
  end
  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then
    return window:toast_notification('WezTerm config', 'No SSH host for this tab (set MAIN_HOST).', nil, 8000)
  end
  if not host_ready(window, host) then return end
  install_config(window, pane, host, staged, true)
end

-- The palette confirms replacement; saving machine settings still asks.
-- `dl --wezterm-config` on the host stages the file and prints its name.
local function update_config_from_host(window, pane)
  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then
    return window:toast_notification('WezTerm config', 'No SSH host for this tab (set MAIN_HOST).', nil, 8000)
  end
  if not host_ready(window, host) then return end
  local ok, out, err = host_ssh(host, nil, 'bash -lc "dl --wezterm-config"')
  -- A login shell may print first; the staged name is the last line.
  local staged = staged_name((out or ''):match('([^\r\n]+)[\r\n]*$'))
  if not ok or not staged then
    if not host_ready(window, host) then return end
    return window:toast_notification('WezTerm config',
      'Could not stage it on ' .. host .. ': ' .. (err or ''):gsub('%s+$', ''), nil, 8000)
  end
  install_config(window, pane, host, staged, false)
end

-- ---------------------------------------------------------------------------
-- Uploads to the SSH host
-- ---------------------------------------------------------------------------

-- `up WINFILE... [DEST]` on the host (bin/up) makes one private slot per file
-- ~/.cache/up/<id> and sets the user variable up_request to
-- "<id>\n<WINPATH>\n<host:DEST>". Any program in a pane can set it, so nothing
-- leaves this computer unless you confirm the file shown, or pick one. Then
-- this scps it into the slot, and last a .status file (ok, cancel or
-- "fail: why") that up waits for before moving the file to DEST.
local UP_REMOTE_DIR = '.cache/up' -- relative to remote $HOME; bin/dl's UP_REL

local function up_source_dir()
  return UP_SOURCE or (os.getenv('USERPROFILE') .. '\\Downloads')
end

-- Explicit full Windows paths only. No host-home or Downloads shorthand.
local function up_resolve(src)
  return windows_local_path(src)
end

local function file_size(path)
  local f = io.open(path, 'rb')
  local size = f and f:seek('end')
  if f then
    f:close()
  end
  return size
end

local function human_size(n)
  for _, unit in ipairs { 'B', 'KB', 'MB', 'GB' } do
    if n < 1024 or unit == 'GB' then
      return (unit == 'B' and '%d %s' or '%.1f %s'):format(n, unit)
    end
    n = n / 1024
  end
end

-- What up reads last: TEXT as <slot>/.status on HOST.
local function up_status(host, id, text)
  local tmp = (os.getenv('TEMP') or os.getenv('USERPROFILE')) .. '\\wezterm-up-' .. id .. '.status'
  local f = io.open(tmp, 'wb')
  if not f then
    return
  end
  f:write(text)
  f:close()
  local ok = host_scp(tmp, host .. ':' .. UP_REMOTE_DIR .. '/' .. id .. '/.status')
  os.remove(tmp)
  return ok
end

-- Up to 200 file names in DIR, newest first.
local function newest_files(dir)
  local ok, out = wezterm.run_child_process {
    'powershell.exe', '-NoProfile', '-NonInteractive', '-Command',
    '[Console]::OutputEncoding = [Text.Encoding]::UTF8; Get-ChildItem -File -LiteralPath '
      .. "'" .. dir:gsub("'", "''") .. "'"
      .. ' | Sort-Object LastWriteTime -Descending | Select-Object -First 200 -ExpandProperty Name',
  }
  local names = {}
  for line in ((ok and out) or ''):gmatch('[^\r\n]+') do
    table.insert(names, line)
  end
  return names
end

local function upload_requested(window, pane, value)
  local id, src, dest = (value or ''):match('^(%w+)\n([^\n]*)\n([^\n]*)$')
  if not id or #id ~= 12 then
    return
  end
  local function say(msg)
    window:toast_notification('up', msg, nil, 8000)
  end
  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then
    return say('No SSH host for this tab (set MAIN_HOST); up times out.')
  end
  if not host_ready(window, host) then return end
  dest = dest:gsub('%c', ''):sub(1, 200)
  local function fail(why)
    if not host_ready(window, host) then return end
    up_status(host, id, 'fail: ' .. why)
    say(why)
  end
  local function send(path)
    if not host_ready(window, host) then return end
    local name = (path:match('([^\\]+)$') or ''):gsub('[^%w%._%-]', '_'):gsub('%.+$', '')
    local ok, _, err = host_scp(path,
      host .. ':' .. UP_REMOTE_DIR .. '/' .. id .. '/' .. (name ~= '' and name or 'file'))
    if not ok then
      return fail('Upload to ' .. host .. ' failed: ' .. (err or ''):gsub('%s+$', ''))
    end
    if not up_status(host, id, 'ok') and not host_ready(window, host) then return end
    say('Sent ' .. path .. ' to ' .. dest)
  end
  local function cancel()
    if not host_ready(window, host) then return end
    up_status(host, id, 'cancel')
  end

  if src == '' then
    local dir = up_source_dir()
    local choices = {}
    for _, name in ipairs(newest_files(dir)) do
      table.insert(choices, { id = name, label = name })
    end
    if #choices == 0 then
      return fail('No files in ' .. dir .. '.')
    end
    table.insert(choices, 1, { id = 'cancel:', label = 'Cancel' })
    return input_selector(window, pane, {
      title = 'Upload to ' .. dest,
      description = 'Pick a file from ' .. dir .. ' to send to ' .. dest .. '. Esc cancels.',
      fuzzy = true,
      choices = choices,
    }, function(picked)
      if picked and picked ~= 'cancel:' then send(dir .. '\\' .. picked) else cancel() end
    end, cancel)
  end

  local path, why = up_resolve(src)
  local size = path and file_size(path)
  if not size then
    return fail(why or ('No such file: ' .. path))
  end
  input_selector(window, pane, {
    title = 'Upload to ' .. host,
    description = ('Send %s (%s) to %s?'):format(path, human_size(size), dest),
    choices = {
      { id = 'no', label = 'Cancel' },
      { id = 'yes', label = 'Send it' },
    },
  }, function(answer)
    if answer == 'yes' then send(path) else cancel() end
  end, cancel)
end

-- ---------------------------------------------------------------------------
-- Port forwards for the remote shell tools
-- ---------------------------------------------------------------------------

-- Ctrl+Alt+P (P for ports) toggles a tunnel to the tab's SSH host for the
-- ports its shell tools serve (`forwards` on the host lists them; viz
-- today). tmux's ⇅ is lit while it is open, and `viz open` on the host opens
-- pages through it (below). The tunnel runs in the background, without a
-- console. It closes with the host's last tab (close_with_last_tab, below);
-- in the Windows route it outlives WezTerm itself. A LocalForward for the
-- same port in the Windows ssh config stops it from starting. The host comes
-- from the tab, as for image paste, with the same MAIN_HOST.
local FORWARD_WAIT_SECONDS = 8

-- The client ports Ctrl+Alt+P's tunnels forward, by host: the only ports a
-- page may be opened on. Kept across config reloads.
local function forwarded_ports() return global('forwarded_ports') end

-- The panes on each host with open forwards, by pane id: the one that opened
-- them, and any other found running ssh to the host. Kept across reloads.
local function forward_panes() return global('forward_panes') end

-- A host whose forwards are opening or closing, by the time it started: Ctrl+Alt+P
-- and the last-tab close wait for each other, whatever user@ the tabs name.
-- Every child they wait on is bounded (bounded_ssh), so an operation still
-- running is never older than its longest path: in WSL, an opening with four
-- forwards whose port check fails waits on the query (QUERY_SECONDS +
-- LOCAL_MARGIN, 95 s) and 14 more children (the master check's two, four
-- forwards, the hold check, the port check, the close, four cancels, the
-- master check again) of at most LOCAL_SECONDS each, 280 s: 375 s in all; in
-- Windows, the query (10 + 45 + QUERY_SECONDS s), the port check and a close
-- (10 + 45 + REMOTE_SECONDS s), 223 s. An older mark was left by an operation
-- that a reload or crash cut short, and is reclaimed. Each operation also
-- takes a new generation, and only the latest may change anything: one that
-- returns after a newer one started (possible only after a reclaim) leaves the
-- host alone. And a close names the hold it ends (close_hold), so even a close
-- that outlives the mark cannot end a newer opening's hold.
local BUSY_SECONDS = 420
local function forwards_key(host) return bare_host(host) end

local function forwards_busy(host)
  local since = (wezterm.GLOBAL.forward_busy or {})[forwards_key(host)]
  return since ~= nil and os.time() - since < BUSY_SECONDS
end

local function begin_forwards_op(host)
  local key = forwards_key(host)
  local generation = ((wezterm.GLOBAL.forward_generation or {})[key] or 0) + 1
  global('forward_generation')[key] = generation
  global('forward_busy')[key] = os.time()
  return generation
end

local function latest_forwards_op(host, generation)
  return (wezterm.GLOBAL.forward_generation or {})[forwards_key(host)] == generation
end

local function end_forwards_op(host, generation)
  if latest_forwards_op(host, generation) then global('forward_busy')[forwards_key(host)] = nil end
end

-- Readiness for an operation that owns the host: bounded, and recorded only
-- while it still does. Returns whether the master is up, or nil when a newer
-- operation took the host meanwhile.
local function owned_ready(window, host, generation)
  if SSH_ROUTE ~= 'wsl' then return true end
  local ok, pid, err, failed = master_query(host, true)
  if not latest_forwards_op(host, generation) then return nil end
  master_apply(host, ok, pid, failed)
  if not ok and window then master_toast(window, host, err, failed) end
  return ok
end

-- The shared forwards an operation found open, to cancel those and no others.
local function shared_specs(host)
  local specs = {}
  for _, spec in ipairs((wezterm.GLOBAL.shared_forwards or {})[host] or {}) do table.insert(specs, spec) end
  return specs
end

-- Cancel SPECS on the shared master while the operation owns the host; false
-- once it doesn't.
local function cancel_owned(host, generation, specs)
  for _, spec in ipairs(specs) do
    if not latest_forwards_op(host, generation) then return false end
    bounded_ssh(host, { '-O', 'cancel', '-L', spec })
  end
  return latest_forwards_op(host, generation)
end

-- The id of an opening's hold: OWNER.N. In WSL the owner is the master the
-- hold shares, so a close can tell a newer hold of that master from another
-- machine's; N is unique to the opening.
local function new_hold_id(host, generation)
  local owner = SSH_ROUTE == 'wsl' and ('m' .. ((wezterm.GLOBAL.ssh_masters or {})[host] or 0)) or 'w'
  return owner .. '.' .. os.time() .. '-' .. generation
end

-- After the host's holds are closed and the operation's forwards cancelled,
-- by the operation that owns the host: forget them.
local function forget_forwards(host)
  if wezterm.GLOBAL.shared_forwards then wezterm.GLOBAL.shared_forwards[host] = nil end
  if wezterm.GLOBAL.forward_holds then wezterm.GLOBAL.forward_holds[host] = nil end
  forwarded_ports()[host] = nil
  forward_panes()[host] = nil
end

-- Ctrl+Alt+P's work, owning the host as GENERATION: after each wait it goes
-- on only while it still owns it.
local function toggle_forwards(window, pane, host, fail, generation)
  local function owned() return latest_forwards_op(host, generation) end
  local function ready() return owned_ready(window, host, generation) end
  if not ready() then return end

  -- A login shell puts the dotfiles' bin on PATH. toggle closes open forwards
  -- and prints "closed", or lists them.
  local found = shared_specs(host)
  local ok, out, err = bounded_ssh(host, nil, 'bash -lc "forwards toggle"', QUERY_SECONDS)
  if not owned() then return end
  if ok and (out or ''):match('^closed') then
    if SSH_ROUTE == 'wsl' and not cancel_owned(host, generation, found) then return end
    forget_forwards(host)
    return window:toast_notification('Forward ports', host .. ': closed', nil, 3000)
  end
  local forwards = {}
  for line in (out or ''):gmatch('[^\r\n]+') do
    local name, port, target = line:match('^([%w%-]+)\t(%d+)\t([%w%._%-/:]+)\t[^\t]+$')
    if name then
      table.insert(forwards, { name = name, port = port, target = target })
    end
  end
  if #forwards == 0 then
    if not ready() then return end
    return fail('No forwards from ' .. host .. ': ' .. (err or ''):gsub('%s+$', ''))
  end

  local tunnel_opts = {
    '-n', '-T', '-o', 'BatchMode=yes', '-o', 'ExitOnForwardFailure=yes',
    '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=3',
  }
  local ports, names, held, specs = {}, {}, {}, {}
  local id = new_hold_id(host, generation)
  for _, f in ipairs(forwards) do
    local spec = '127.0.0.1:' .. f.port .. ':' .. f.target
    table.insert(tunnel_opts, '-L'); table.insert(tunnel_opts, spec)
    table.insert(specs, spec)
    table.insert(ports, f.port)
    table.insert(names, f.name .. ' ' .. f.port)
    table.insert(held, f.name)
  end
  -- Undo a failed opening in WSL, while it still owns the host: end its hold
  -- if it was started (CLOSE), cancel what was added unless a newer hold of
  -- this master lives, forget the specs.
  local function undo(added, close)
    if close and owned() and not select(2, close_hold(host, id)) then added = {} end
    if not cancel_owned(host, generation, added) then return false end
    if wezterm.GLOBAL.shared_forwards then wezterm.GLOBAL.shared_forwards[host] = nil end
    return true
  end
  -- ssh joins the words after the host into the remote command. No double
  -- quotes: Windows quotes this argument for cmd.exe in a way cmd doesn't read.
  if SSH_ROUTE == 'wsl' then
    local added = {}
    for _, spec in ipairs(specs) do
      local added_ok, _, add_err = bounded_ssh(host, { '-O', 'forward', '-L', spec })
      if not owned() then return end
      if not added_ok then
        if not undo(added, false) or not ready() then return end
        return fail('Could not forward ports on ' .. host .. ': ' .. (add_err or ''):gsub('%s+$', ''))
      end
      table.insert(added, spec)
    end
    global('shared_forwards')[host] = specs
    host_ssh_background(host, { '-n', '-T', '-o', 'ClearAllForwardings=yes' },
      "bash -lc 'forwards hold --shared --id " .. id .. ' ' .. table.concat(held, ' ') .. "'", specs, id)
    -- The listener is bound before the background WSL process starts. Wait
    -- for its hold too, so a failed hold cannot be reported as an open tunnel.
    local hold_ok = bounded_ssh(host, nil,
      "bash -lc 'for i in {1..40}; do forwards status >/dev/null && exit 0; sleep 0.2; done; exit 1'")
    if not owned() then return end
    if not hold_ok then
      if not undo(specs, true) or not ready() then return end
      return fail('The forward hold on ' .. host .. ' did not start.')
    end
  else
    host_ssh_background(host, tunnel_opts, "bash -lc 'forwards hold --id " .. id .. ' ' .. table.concat(held, ' ') .. "'")
  end

  -- Report once every port answers (within FORWARD_WAIT_SECONDS: bounded too).
  local wait = table.concat({
    '$deadline = (Get-Date).AddSeconds(' .. FORWARD_WAIT_SECONDS .. ')',
    'foreach ($p in @(' .. table.concat(ports, ',') .. ')) { while ($true) {',
    '$c = New-Object Net.Sockets.TcpClient',
    "try { if ($c.ConnectAsync('127.0.0.1', $p).Wait(250)) { break } } catch {} finally { $c.Close() }",
    'if ((Get-Date) -gt $deadline) { exit 1 }',
    'Start-Sleep -Milliseconds 200 } }',
  }, '; ')
  local answered = wezterm.run_child_process { 'powershell.exe', '-NoProfile', '-NonInteractive', '-Command', wait }
  if not owned() then return end
  if not answered then
    if SSH_ROUTE == 'wsl' and not undo(specs, true) then return end
    if not ready() then return end
    return fail('The tunnel to ' .. host .. ' did not come up within ' .. FORWARD_WAIT_SECONDS .. ' s.')
  end
  forwarded_ports()[host] = ports
  global('forward_holds')[host] = id
  forward_panes()[host] = { [tostring(pane:pane_id())] = true }
  if (wezterm.GLOBAL.forward_lost or {})[host] then wezterm.GLOBAL.forward_lost[host] = nil end
  local note = ok and '' or ('; ' .. (err or ''):gsub('%s+$', ''))
  window:toast_notification('Forward ports', host .. ': ' .. table.concat(names, ', ') .. note, nil, 4000)
end

local function forward_shell_tools(window, pane)
  local function fail(msg)
    window:toast_notification('Forward ports', msg, nil, 5000)
  end

  local host, refused = tool_host(window, pane)
  if refused then return end
  if not host then
    return fail('No SSH host for this tab (set MAIN_HOST).')
  end
  -- The tunnel's command line goes through cmd.exe, so every part of it is
  -- checked against cmd's metacharacters.
  if not host:match('^[%w%.%-_@]+$') then
    return fail('Unexpected characters in the SSH host: ' .. host)
  end
  if forwards_busy(host) then
    return fail(host .. ': its forwards are opening or closing; press again in a moment.')
  end
  local generation = begin_forwards_op(host)
  toggle_forwards(window, pane, host, fail, generation)
  end_forwards_op(host, generation)
end

-- Forwards close with the last tab on their host. WezTerm has no event for a
-- closed tab, so each status update (about once a second, per window) checks
-- the panes that hold a host's forwards against the panes that still exist.
-- That reads no process, and with no forwards open it lists no panes either.
-- Once a host's known panes are all gone, the remaining panes' foreground
-- processes are read: one running ssh to the host (however started, user@ and
-- options aside) holds the forwards instead. With none for a minute, they
-- close; a tab whose ssh is reconnecting, here or another window, keeps them
-- by coming back within the minute. A tab switched away from is still open.
-- WezTerm itself exiting runs nothing here; in the WSL route the hold's
-- supervisor ends the hold then (host_ssh_background).
local RECONNECT_GRACE = 60

-- Close as Ctrl+Alt+P does. The host is marked busy, so Ctrl+Alt+P waits
-- until this is done, and what is cancelled is what was open when it began;
-- if a newer opening took the host meanwhile, the rest is left to it.
local function close_forwards(window, host)
  local generation = begin_forwards_op(host)
  forward_panes()[host] = nil
  global('forward_lost')[host] = nil
  local specs, id = shared_specs(host), (wezterm.GLOBAL.forward_holds or {})[host]
  -- A WSL master already gone or replaced took its forwards and hold with it
  -- (recording that forgets the ports).
  local up = owned_ready(nil, host, generation)
  if up == nil then return end
  local open = up and forwarded_ports()[host] ~= nil
  local closed, cancel, err = true, false, nil
  if open then
    closed, cancel, err = close_hold(host, id)
    if SSH_ROUTE == 'wsl' and cancel then cancel_owned(host, generation, specs) end
  end
  if not latest_forwards_op(host, generation) then return end
  if wezterm.GLOBAL.shared_forwards then wezterm.GLOBAL.shared_forwards[host] = nil end
  if wezterm.GLOBAL.forward_holds then wezterm.GLOBAL.forward_holds[host] = nil end
  forwarded_ports()[host] = nil
  end_forwards_op(host, generation)
  if open then
    window:toast_notification('Forward ports', closed and (host .. ': closed with its last tab')
      or (host .. ': could not close the forwards: ' .. (err or ''):gsub('%s+$', '')), nil, 3000)
  end
end

local function close_with_last_tab(window)
  local holders = wezterm.GLOBAL.forward_panes
  if not holders then return end
  local ports = wezterm.GLOBAL.forwarded_ports or {}
  local hosts, dead = {}, false
  for host in pairs(holders) do
    if holders[host] ~= nil and ports[host] ~= nil then table.insert(hosts, host) else dead = true end
  end
  -- Closed hosts stay listed until the object is rewritten without them.
  if dead then
    local current = {}
    for _, host in ipairs(hosts) do
      current[host] = {}
      for _, id in ipairs(set_keys(holders[host])) do current[host][id] = true end
    end
    wezterm.GLOBAL.forward_panes = current
  end
  if #hosts == 0 then return end
  local function live_panes()
    local live = {}
    for _, mux_window in ipairs(wezterm.mux.all_windows()) do
      for _, tab in ipairs(mux_window:tabs()) do
        for _, p in ipairs(tab:panes()) do live[tostring(p:pane_id())] = p end
      end
    end
    return live
  end
  local live = live_panes()
  for _, host in ipairs(hosts) do
    -- Read afresh: closing an earlier host waited on child processes.
    local panes = forward_panes()[host]
    if panes ~= nil and forwarded_ports()[host] ~= nil and not forwards_busy(host) then
      local kept, changed = {}, false
      for _, id in ipairs(set_keys(panes)) do
        if live[id] then kept[id] = true else changed = true end
      end
      if not next(kept) then
        for id, p in pairs(live) do
          local ok, on = pcall(ssh_host_of, p, true)
          if ok and on and bare_host(on) == bare_host(host) then kept[id] = true end
        end
      end
      local lost = (wezterm.GLOBAL.forward_lost or {})[host]
      if next(kept) then
        if changed then forward_panes()[host] = kept end
        if lost then wezterm.GLOBAL.forward_lost[host] = nil end
      elseif not lost then
        global('forward_lost')[host] = os.time()
      elseif os.time() - lost >= RECONNECT_GRACE then
        close_forwards(window, host)
        live = live_panes() -- tabs may have come or gone while it waited
      end
    end
  end
end

wezterm.on('update-status', close_with_last_tab)

-- `viz open` on the host sets the user variable viz_open to "PORT PATH" (a
-- sign-in path that lands on the page). Any program in a visible pane can
-- set one, so WezTerm builds the URL itself, from a port Ctrl+Alt+P forwards
-- and a path of URL characters only.
wezterm.on('user-var-changed', function(window, pane, name, value)
  if name == 'dl_fetch' then
    return download_staged(window, pane, value)
  end
  if name == 'dl_config' then
    return offer_config(window, pane, value)
  end
  if name == 'up_request' then
    return upload_requested(window, pane, value)
  end
  if name ~= 'viz_open' then
    return
  end
  local port, path = (value or ''):match('^(%d+) (/[%w%-%._~/%%?=&+:@!$,;]*)$')
  if path and path:sub(2, 2) == '/' then
    port = nil
  end
  local known = false
  local candidates = forwarded_ports()
  if SSH_ROUTE == 'wsl' and port then
    local host, refused = tool_host(window, pane)
    if refused then return end
    if host and not host_ready(window, host) then return end
    candidates = host and { forwarded_ports()[host] or {} } or {}
  end
  for _, key in ipairs(set_keys(candidates)) do
    for _, p in ipairs(candidates[key]) do
      known = known or p == port
    end
  end
  if not known then
    return window:toast_notification('viz', 'Port ' .. tostring(port) .. ' is not forwarded: press Ctrl+Alt+P.', nil, 5000)
  end
  wezterm.open_with('http://127.0.0.1:' .. port .. path)
end)

wezterm.on('augment-command-palette', function()
  return {
    { brief = 'Toggle the port forwards for shell tools (Ctrl+Alt+P)', action = wezterm.action_callback(forward_shell_tools) },
    { brief = "Update this WezTerm config from the tab's SSH host", action = wezterm.action_callback(update_config_from_host) },
  }
end)

-- ---------------------------------------------------------------------------
-- Keyboard
-- ---------------------------------------------------------------------------

-- Start from an explicit small client keymap. In particular, this prevents
-- WezTerm pane shortcuts and Ctrl+C/Ctrl+V from competing with tmux and TUIs.
config.disable_default_key_bindings = true

config.keys = {
  {
    key = 'phys:T',
    mods = 'CTRL|ALT',
    action = wezterm.action_callback(function(window, pane)
      if not MAIN_HOST then
        return window:toast_notification('SSH', 'Set MAIN_HOST in .wezterm.local.lua to open its SSH tab.', nil, 5000)
      end
      window:perform_action(act.SpawnCommandInNewTab { domain = 'DefaultDomain', args = main_host_argv() }, pane)
    end),
  },
  -- Top-level tabs: usually one per SSH machine, rarely more than a few, so
  -- one key cycles them (with two, it toggles); Ctrl+Shift+1..9, after this
  -- table, go to one by number. Alt is tmux's.
  {
    key = 'a',
    mods = 'CTRL|SHIFT',
    action = act.ActivateTabRelative(1),
  },
  {
    key = 'PageUp',
    mods = 'CTRL|SHIFT',
    action = act.MoveTabRelative(-1),
  },
  {
    key = 'PageDown',
    mods = 'CTRL|SHIFT',
    action = act.MoveTabRelative(1),
  },
  {
    key = 't',
    mods = 'CTRL|SHIFT',
    -- Always a local PowerShell tab, even from a tab opened on an SSH domain.
    action = act.SpawnTab 'DefaultDomain',
  },
  {
    key = 'n',
    mods = 'CTRL|SHIFT',
    action = act.SpawnWindow,
  },

  -- Native Windows clipboard. Ctrl+C/Ctrl+V remain available to applications.
  -- Mouse selections already copy on release, so the Copy key only copies a
  -- WezTerm selection made otherwise. With none, it goes to tmux, which copies
  -- its copy-mode selection or hands the key to Claude.
  {
    key = 'Insert',
    mods = 'CTRL',
    action = wezterm.action_callback(function(window, pane)
      if window:get_selection_text_for_pane(pane) ~= '' then
        window:perform_action(act.CopyTo 'Clipboard', pane)
      else
        window:perform_action(act.SendKey { key = 'Insert', mods = 'CTRL' }, pane)
      end
    end),
  },
  {
    key = 'Insert',
    mods = 'SHIFT',
    action = act.PasteFrom 'Clipboard',
  },
  {
    key = 'c',
    mods = 'CTRL|SHIFT',
    action = act.CopyTo 'Clipboard',
  },
  {
    key = 'v',
    mods = 'CTRL|SHIFT',
    action = act.PasteFrom 'Clipboard',
  },
  -- Clipboard image -> upload to the tab's SSH host -> paste its remote path.
  -- Ctrl+Alt chords match the physical key, whatever the layout maps it to.
  {
    key = 'phys:V',
    mods = 'CTRL|ALT',
    action = wezterm.action_callback(paste_clipboard_image),
  },
  -- Toggle the tunnel for the tab's SSH host's shell tool ports.
  {
    key = 'phys:P',
    mods = 'CTRL|ALT',
    action = wezterm.action_callback(forward_shell_tools),
  },

  -- Ctrl+Shift+S as an extended key (xterm modifyOtherKeys), so it reaches
  -- applications apart from Ctrl+S: the compose pane stages a prompt with it.
  {
    key = 's',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[27;6;83~',
  },
  -- Ctrl+Shift+E/D/F likewise: in tmux review, Ctrl+Shift+E/S/D/F extend the
  -- selection by a prompt or a word.
  {
    key = 'e',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[27;6;69~',
  },
  {
    key = 'd',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[27;6;68~',
  },
  {
    key = 'f',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[27;6;70~',
  },
  -- Ctrl+Shift+Tab likewise, for the program in the pane (OpenCode's previous
  -- session tab), not WezTerm's tabs.
  {
    key = 'Tab',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[27;6;9~',
  },

  -- Shift + Copy: tmux copies the agent's last reply (prefix+y).
  {
    key = 'Insert',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[2;6~',
  },

  -- Alt + the keyboard's physical Copy/Paste macros belongs to tmux.
  {
    key = 'Insert',
    mods = 'CTRL|ALT',
    action = act.SendString '\x1b[2;7~',
  },
  {
    key = 'Insert',
    mods = 'ALT|SHIFT',
    action = act.SendString '\x1b[2;4~',
  },

  -- Shift-cut transport. Bash/zsh map these virtual F13-F16 sequences to
  -- word/line cuts that publish the removed text to the tmux buffer.
  {
    key = 'Backspace',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[1;2P',
  },
  {
    key = 'Delete',
    mods = 'CTRL|SHIFT',
    action = act.SendString '\x1b[1;2Q',
  },
  {
    key = 'Backspace',
    mods = 'ALT|SHIFT',
    action = act.SendString '\x1b[1;2R',
  },
  {
    key = 'Delete',
    mods = 'ALT|SHIFT',
    action = act.SendString '\x1b[1;2S',
  },

  -- ScrollLock and Pause, by Windows key code (WezTerm has no names for them).
  -- ScrollLock is tmux's review key (Shift+F5; with Shift, Shift+F7), off for
  -- now (configs/tmux-review.conf); Pause, the Break key, stops whatever runs
  -- (Shift+F9).
  -- Shift+F keys, clear of the Shift+F1-F4 cut transport above.
  {
    key = 'raw:145',
    mods = 'NONE',
    action = act.SendString '\x1b[15;2~',
  },
  {
    key = 'raw:145',
    mods = 'SHIFT',
    action = act.SendString '\x1b[18;2~',
  },
  {
    key = 'raw:19',
    mods = 'NONE',
    action = act.SendString '\x1b[20;2~',
  },

  -- Client utilities: the command palette, fullscreen and font size.
  {
    key = 'p',
    mods = 'CTRL|SHIFT',
    action = act.ActivateCommandPalette,
  },
  {
    key = 'F11',
    mods = 'NONE',
    action = act.ToggleFullScreen,
  },
  -- Fullscreen and font size on Ctrl+Shift, WezTerm's modifier, so Alt+Enter,
  -- Ctrl+- and Ctrl+0 reach the programs. Physical keys, so Shift keeps the
  -- digit and the punctuation from turning into ) _ +.
  {
    key = 'Enter',
    mods = 'CTRL|SHIFT',
    action = act.ToggleFullScreen,
  },
  {
    key = 'phys:Equal',
    mods = 'CTRL|SHIFT',
    action = act.IncreaseFontSize,
  },
  {
    key = 'phys:Minus',
    mods = 'CTRL|SHIFT',
    action = act.DecreaseFontSize,
  },
  {
    key = 'phys:0',
    mods = 'CTRL|SHIFT',
    action = act.ResetFontSize,
  },
}

-- Ctrl+Shift+1..9 go straight to tab 1..9, by physical key like Ctrl+Shift+0
-- above. Ctrl+Shift+A still cycles.
for i = 1, 9 do
  table.insert(config.keys, {
    key = 'phys:' .. i,
    mods = 'CTRL|SHIFT',
    action = act.ActivateTab(i - 1),
  })
end

return config
