local M = {}

local function binary()
  return (vim.env.HERDR_BIN_PATH and vim.env.HERDR_BIN_PATH ~= "") and vim.env.HERDR_BIN_PATH or "herdr"
end

local function shell_words(command)
  local words, word = {}, {}
  local quote
  local escaped = false
  local started = false

  local function finish()
    if started then
      words[#words + 1] = table.concat(word)
      word = {}
      started = false
    end
  end

  for index = 1, #command do
    local char = command:sub(index, index)
    if escaped then
      word[#word + 1] = char
      escaped = false
      started = true
    elseif quote == "'" then
      if char == "'" then quote = nil else word[#word + 1] = char end
      started = true
    elseif quote == '"' then
      if char == '"' then
        quote = nil
      elseif char == "\\" then
        escaped = true
      else
        word[#word + 1] = char
      end
      started = true
    elseif char == "'" or char == '"' then
      quote = char
      started = true
    elseif char == "\\" then
      escaped = true
      started = true
    elseif char:match("%s") then
      finish()
    else
      word[#word + 1] = char
      started = true
    end
  end

  if quote or escaped then return nil, "unterminated quote or escape" end
  finish()
  return words
end

local function agent_args(command, process)
  local words, err = shell_words(command)
  if not words then return nil, err end
  if #words == 0 then return nil, "empty agent command" end
  local executable = vim.fn.fnamemodify(words[1], ":t")
  if executable ~= process then
    return nil, ("expected %s executable, got %s"):format(process, words[1])
  end
  table.remove(words, 1)
  return words
end

function M.json(args)
  local out = vim.fn.system(vim.list_extend({ binary() }, vim.deepcopy(args)))
  if vim.v.shell_error ~= 0 then return nil end
  local ok, decoded = pcall(vim.json.decode, out)
  return ok and decoded or nil
end

function M.socket_json(method, params)
  local path = vim.env.HERDR_SOCKET_PATH
  if not path or path == "" then return nil end
  local pipe = assert((vim.uv or vim.loop).new_pipe(false))
  local response, done
  local incoming = ""
  pipe:connect(path, function(connect_error)
    if connect_error then done = true; return end
    pipe:read_start(function(read_error, data)
      if read_error or not data then done = true; return end
      incoming = incoming .. data
      local line = incoming:match("([^\n]+)\n")
      if line then
        local ok, decoded = pcall(vim.json.decode, line)
        if ok then response = decoded end
        done = true
      end
    end)
    pipe:write(vim.json.encode({ id = "herdr-agents", method = method, params = params }) .. "\n")
  end)
  vim.wait(5000, function() return done end, 10)
  if not pipe:is_closing() then pipe:close() end
  return response
end

function M.current()
  local id = vim.env.HERDR_PANE_ID
  local result = M.json(id and id ~= "" and { "pane", "current", "--pane", id }
    or { "pane", "current", "--current" })
  return result and result.result and result.result.pane or nil
end

local function pane_info(id)
  local result = id and M.json({ "pane", "get", id })
  return result and result.result and result.result.pane or nil
end

local function pane_suffix(id)
  return id:lower():gsub("[^%l%d_-]", "-")
end

function M.agent_name(agent, editor_pane_id)
  return ("nvim-%s-%s"):format(agent, pane_suffix(editor_pane_id))
end

local function without_session_args(agent, args)
  local result = {}
  local index = 1
  while index <= #args do
    local arg = args[index]
    local flag = arg:match("^[^=]+")
    local agy_resume = agent == "agy" and (flag == "--conversation" or flag == "--resume" or flag == "-r")
    local consumes_value = (agent == "claude" and arg == "--resume")
      or (agent == "codex" and arg == "resume")
      or (agent == "pi" and arg == "--session")
      or (agy_resume and flag == arg)
    local inline = (agent == "claude" and arg:match("^%-%-resume="))
      or (agent == "pi" and arg:match("^%-%-session="))
      or agy_resume or (agent == "agy" and (flag == "--continue" or flag == "-c"))
    if consumes_value then
      index = index + 2
    elseif inline then
      index = index + 1
    else
      result[#result + 1] = arg
      index = index + 1
    end
  end
  return result
end

function M.resume_args(agent, args, session)
  local preserved = without_session_args(agent, args)
  local result
  if agent == "claude" then
    result = { "--resume", session }
  elseif agent == "codex" then
    result = { "resume", session }
  elseif agent == "pi" then
    result = { "--session", session }
  elseif agent == "agy" then
    result = { "--conversation", session }
  else
    return vim.deepcopy(args)
  end
  vim.list_extend(result, preserved)
  return result
end

local function session_reference(pane, agent)
  local session = pane and pane.agent_session
  if type(session) ~= "table" or (session.agent and session.agent ~= agent) then return nil end
  local value = session.value or session.session_id or session.id
  return type(value) == "string" and value ~= "" and value or nil
end


-- All paste paths use one literal block, including review prompts and diagnostics.
function M.bracketed_paste(payload)
  if payload:sub(1, 6) == "\27[200~" and payload:sub(-6) == "\27[201~" then
    payload = payload:sub(7, -7)
  end
  return "\27[200~" .. payload:gsub("\r\n", "\n"):gsub("\r", "\n"):gsub("\27", "") .. "\27[201~"
end

function M.provider(opts)
  local provider = {}
  local owned
  local last_pane
  local suppress_next_focus = false
  local recover_next_open = false
  local retry_args

  local function same_terminal(record, pane)
    return pane
      and type(record.terminal_id) == "string"
      and record.terminal_id ~= ""
      and pane.terminal_id == record.terminal_id
  end

  function provider.pane()
    if owned and not owned.failed then
      local pane = pane_info(owned.pane_id)
      if pane and same_terminal(owned, pane) and (owned.starting or pane.agent == opts.agent) then
        last_pane = pane
        return owned.pane_id
      end
      owned = nil
    end
    last_pane = nil
    return nil
  end

  function provider.status()
    local id = provider.pane()
    local result = {
      pane_id = id,
      state = not id and "stopped" or (owned.starting and "starting" or "ready"),
      ide_connected = opts.connected and opts.connected() or false,
    }
    local pane = id and last_pane
    if pane then
      result.herdr_activity = pane.agent_status
      result.working_directory = pane.foreground_cwd or pane.cwd
      local session = pane.agent_session
      if type(session) == "table" then
        result.session_id = session.value or session.session_id or session.id
      end
    end
    return result
  end

  function provider.focus(id)
    if id then M.json({ "agent", "focus", id }) end
  end

  local function dispatch(scope, command, payload, should_focus)
    local status = provider.status()
    if status.state ~= "ready" then return false end
    vim.fn.system({ binary(), scope, command, status.pane_id, payload })
    local ok = vim.v.shell_error == 0
    if ok and should_focus ~= false then provider.focus(status.pane_id) end
    return ok
  end

  function provider.paste(payload, config)
    return dispatch("pane", "send-text", M.bracketed_paste(payload), (config or {}).focus)
  end

  function provider.submit(payload, config)
    return dispatch("agent", "prompt", payload, (config or {}).focus)
  end

  provider.send = provider.paste
  function provider.setup() end

  local function close(record, require_match)
    record.cancelled = true
    if record.job then pcall(vim.fn.jobstop, record.job) end
    local pane = pane_info(record.pane_id)
    if same_terminal(record, pane) then
      if not M.json({ "pane", "close", record.pane_id }) then return false end
    elseif require_match then
      return false
    end
    if owned == record then owned = nil end
    return true
  end

  local function recovery_candidate(current)
    local result = M.json({ "agent", "list" })
    local agents = result and result.result and result.result.agents
    if type(agents) ~= "table" then return nil, "Herdr could not list agent panes" end
    local exact = {}
    local expected_name = M.agent_name(opts.agent, current.pane_id)
    for _, pane in ipairs(agents) do
      if pane.agent == opts.agent
        and pane.workspace_id == current.workspace_id
        and pane.tab_id == current.tab_id
        and pane.name == expected_name
      then
        exact[#exact + 1] = pane
      end
    end
    if #exact == 1 then return exact[1] end
    if #exact > 1 then return nil, "more than one exact agent pane exists" end
    return nil
  end

  local function recover(current, launch_args)
    local candidate, err = recovery_candidate(current)
    if err then
      vim.notify(("%s: cannot recover this editor: %s"):format(opts.agent, err), vim.log.levels.WARN)
      return nil, false
    end
    if not candidate then return launch_args, true end
    if type(candidate.pane_id) ~= "string" or candidate.pane_id == "" then
      vim.notify(opts.agent .. ": the recovery agent has no usable pane identity", vim.log.levels.WARN)
      return nil, false
    end

    local pane = pane_info(candidate.pane_id)
    if not pane or not same_terminal(candidate, pane) or pane.agent ~= opts.agent then
      vim.notify(opts.agent .. ": the recovery pane changed before it could be verified", vim.log.levels.WARN)
      return nil, false
    end
    local session = session_reference(pane, opts.agent)
    if not session then
      vim.notify(
        opts.agent .. ": the existing agent has no usable native session reference; leaving it untouched",
        vim.log.levels.WARN
      )
      return nil, false
    end
    return M.resume_args(opts.agent, launch_args, session), true, candidate
  end

  function provider.open(cmd, env, config, should_focus)
    local recovering = recover_next_open
    recover_next_open = false
    if suppress_next_focus then should_focus, suppress_next_focus = false, false end
    if owned and owned.failed and not close(owned) then
      vim.notify(opts.agent .. ": Herdr could not clean up the failed agent pane", vim.log.levels.ERROR)
      return false
    end
    local existing = provider.pane()
    if existing then
      if should_focus then provider.focus(existing) end
      return true
    end
    local launch_args, parse_error = agent_args(cmd, opts.process)
    if not launch_args then
      vim.notify(("%s: cannot launch through Herdr: %s"):format(opts.agent, parse_error), vim.log.levels.ERROR)
      return false
    end
    local has_current_args = #launch_args > 0
    if retry_args and not has_current_args then
      launch_args = vim.deepcopy(retry_args)
    elseif has_current_args then
      retry_args = nil
    end
    local current = M.current()
    if not current then return false end
    local recovery_pane
    if recovering then
      local recovered_args, ok, candidate = recover(current, launch_args)
      if not ok then return false end
      launch_args, recovery_pane = assert(recovered_args), candidate
    end
    local final_args = vim.deepcopy(launch_args)
    local terminal = config or {}
    local cwd = terminal.cwd or vim.fn.getcwd()
    if opts.args then vim.list_extend(final_args, opts.args(final_args, cwd)) end
    local width = tonumber(vim.env.HERDR_NVIM_AGENT_SPLIT_WIDTH_PERCENTAGE)
      or tonumber(terminal.split_width_percentage) or 0.3
    local side = vim.env.HERDR_NVIM_AGENT_SPLIT_SIDE or terminal.split_side
    local left = side == "left"
    local result = M.socket_json("pane.split", {
      target_pane_id = current.pane_id,
      direction = "right",
      ratio = left and width or 1 - width,
      cwd = cwd,
      focus = false,
      env = env or vim.empty_dict(),
    })
    local record = result and result.result and result.result.pane
    if not (record and record.pane_id and record.terminal_id) then
      vim.notify(opts.agent .. ": Herdr could not create the agent pane", vim.log.levels.ERROR)
      return false
    end
    if not same_terminal(record, pane_info(record.pane_id)) then
      M.json({ "pane", "close", record.pane_id })
      vim.notify(opts.agent .. ": the new agent pane could not be verified", vim.log.levels.ERROR)
      return false
    end
    if left and not M.json({
      "pane", "swap", "--source-pane", current.pane_id, "--target-pane", record.pane_id,
    }) then
      M.json({ "pane", "close", record.pane_id })
      vim.notify(opts.agent .. ": Herdr could not place the agent pane", vim.log.levels.ERROR)
      return false
    end
    if recovery_pane then
      if not close(recovery_pane, true) or same_terminal(recovery_pane, pane_info(recovery_pane.pane_id)) then
        M.json({ "pane", "close", record.pane_id })
        vim.notify(opts.agent .. ": Herdr could not close the disconnected agent pane", vim.log.levels.ERROR)
        return false
      end
    end
    owned, record.starting = record, true
    local argv = {
      binary(), "agent", "start", M.agent_name(opts.agent, current.pane_id),
      "--kind", opts.agent, "--pane", record.pane_id,
      "--timeout", vim.env.HERDR_NVIM_AGENT_START_TIMEOUT or "30000",
    }
    if #final_args > 0 then
      argv[#argv + 1] = "--"
      vim.list_extend(argv, final_args)
    end
    local attempts = 0
    local function start()
      if owned ~= record or record.cancelled then return false end
      if not same_terminal(record, pane_info(record.pane_id)) then
        retry_args, owned = launch_args, nil
        return false
      end
      attempts = attempts + 1
      local output = {}
      local function collect(_, data)
        if data then output[#output + 1] = table.concat(data, "") end
      end
      record.job = vim.fn.jobstart(argv, {
        detach = true,
        on_stdout = collect,
        on_stderr = collect,
        on_exit = function(_, code)
          vim.schedule(function()
            if owned ~= record or record.cancelled then return end
            record.job = nil
            if code == 0 then
              record.starting, retry_args = false, nil
              -- Codex leaves the injected shell command above its inline TUI.
              if opts.agent == "codex" then M.json({ "agent", "send-keys", record.pane_id, "ctrl+l" }) end
              if should_focus and provider.pane() == record.pane_id then provider.focus(record.pane_id) end
            elseif attempts < 15 and table.concat(output):find("agent_pane_busy", 1, true) then
              vim.defer_fn(start, 300)
            else
              local detail = table.concat(output):gsub("%s+$", "")
              vim.notify(
                ("%s: herdr agent start exited with status %d%s")
                  :format(opts.agent, code, detail ~= "" and (": " .. detail) or ""), vim.log.levels.ERROR
              )
              retry_args = launch_args
              if not close(record) then record.failed, record.starting = true, false end
            end
          end)
        end,
      })
      if record.job <= 0 then
        vim.notify(opts.agent .. ": Herdr could not start the agent", vim.log.levels.ERROR)
        retry_args = launch_args
        if not close(record) then record.failed, record.starting = true, false end
        return false
      end
      return true
    end
    -- shortcut: long commands keep the settle delay until Herdr can wait for the shell's input mode.
    local canonical_limit = vim.fn.has("mac") == 1 and 1024 or 4096
    local bytes = #opts.process + 15 -- executable quotes, bracketed paste, and Enter
    for _, arg in ipairs(final_args) do
      local _, quotes = arg:gsub("'", "")
      bytes = bytes + #arg + 3 + 3 * quotes -- space, enclosing quotes, and escaped single quotes
    end
    if bytes >= canonical_limit then
      vim.defer_fn(start, 500)
    else
      vim.schedule(start)
    end
    return true
  end

  function provider.close()
    provider.pane() -- Recover this editor's connection, never a geometrically adjacent agent.
    return not owned or close(owned)
  end

  function provider.recover_once() recover_next_open = true end
  function provider.cancel_recovery() recover_next_open = false end
  function provider.suppress_focus_once() suppress_next_focus = true end
  function provider.simple_toggle(cmd, env, config) return provider.open(cmd, env, config, true) end
  provider.focus_toggle = provider.simple_toggle
  provider.maximize_toggle = provider.simple_toggle
  function provider.get_active_bufnr() return nil end
  function provider.is_available() return vim.fn.executable(binary()) == 1 end
  function provider._get_terminal_for_test()
    local id = provider.pane()
    return id and { pane_id = id } or nil
  end
  return provider
end

M.shell_words = shell_words
M.agent_args = agent_args
return M
