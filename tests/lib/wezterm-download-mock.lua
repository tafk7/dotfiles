-- Native download planning/saving is not executable on Linux. Supply folder
-- lookup results and run the script's literal transport argv through the same
-- SSH mock, so transport failures and process counts remain observable.
return function(script, context)
  local function literals(text)
    local result, position = {}, 1
    while position <= #text do
      local start = text:find("'", position, true)
      if not start then break end
      local value, index = '', start + 1
      while index <= #text do
        if text:sub(index, index) == "'" then
          if text:sub(index + 1, index + 1) == "'" then value = value .. "'"; index = index + 2
          else break end
        else value = value .. text:sub(index, index); index = index + 1 end
      end
      table.insert(result, value); position = index + 1
    end
    return result
  end
  local function assigned(name)
    return literals(assert(script:match('%$' .. name .. ' = (.-);')))[1]
  end
  local function array(name)
    return literals(assert(script:match('%$' .. name .. ' = @%((.-)%);')))
  end
  local function canonical(path)
    return (context.canonical[path] or path):gsub('\\+$', '')
  end
  if context.folder_failure then return false, '', context.folder_failure end
  local default = assigned('default')
  if default == '' then default = context.known.Downloads or 'C:\\Users\\you\\Downloads' end
  default = canonical(default)
  local dir = assigned('requested'); dir = dir ~= '' and canonical(dir) or default
  local function within(path, root)
    path, root = path:lower(), root:lower()
    return path == root or path:sub(1, #root + 1) == root .. '\\'
  end
  if script:find('$approved = $false', 1, true) and not within(dir, default) and not (script:find('Test-DownloadWithin $dir $downloads', 1, true) and within(dir, canonical(context.known.Downloads or 'C:\\Users\\you\\Downloads'))) then
    local rows = {}
    for _, label in ipairs { 'Desktop', 'Documents', 'Pictures', 'Videos', 'Music' } do
      local path = context.known[label] or ('C:\\Users\\you\\' .. label)
      if path ~= '' then table.insert(rows, label .. '\t' .. canonical(path)) end
    end
    for index, root in ipairs(array('roots')) do table.insert(rows, 'Root' .. index .. '\t' .. canonical(root)) end
    table.insert(rows, 'ASK\t' .. dir)
    return true, table.concat(rows, '\r\n'), ''
  end
  local commands = {}
  for tool, prefix, suffix in script:gmatch("Invoke%-DownloadTool '([^']*)' %(@%((.-)%) %+ @%((.-)%)%)") do
    local command = { tool }; for _, value in ipairs(literals(prefix)) do table.insert(command, value) end
    commands[suffix] = command
  end
  local staged, names, output = array('staged'), array('names'), {}
  if script:find('\"DIRECT`t$dir\"', 1, true) then table.insert(output, 'DIRECT\t' .. dir) end
  local remote = literals(assert(script:match('%$remote = (.-) %+ %$staged%[%$index%]')))[1]
  for index, path in ipairs(staged) do
    local temp = context.temp
    local f = assert(io.open(temp, 'wb')); f:close()
    local function fail(error_text)
      os.remove(temp)
      if script:find('\"FAILED`t$index\"', 1, true) then table.insert(output, 'FAILED\t' .. (index - 1)) end
      return false, table.concat(output, '\r\n'), error_text
    end
    local local_path = temp
    if commands['$temp'] then
      local command = {}; for _, value in ipairs(commands['$temp']) do table.insert(command, value) end
      table.insert(command, temp)
      local ok, out, err = context.run(command)
      if not ok then return fail(context.decode(err ~= '' and err or out)) end
      local_path = out:gsub('[\r\n]+$', '')
      if local_path:sub(1, 1) ~= '/' then return fail('WSL path conversion failed') end
    end
    local command = assert(commands['$remote, $local'], 'missing literal scp argv')
    local argv = {}; for _, value in ipairs(command) do table.insert(argv, value) end
    table.insert(argv, remote .. path); table.insert(argv, local_path)
    local ok, out, err = context.run(argv)
    if not ok then return fail(context.decode(err ~= '' and err or out)) end
    if context.move_failure then return fail(context.move_failure) end
    os.remove(temp)
    table.insert(output, 'SAVED\t' .. dir .. '\\' .. names[index])
  end
  return true, table.concat(output, '\r\n'), ''
end
