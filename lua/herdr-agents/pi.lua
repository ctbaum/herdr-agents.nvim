local M = {}
local lock_dir

local function paste(payload)
  if not M.provider.paste(payload) then
    vim.notify("Open Pi with :Pi before sending context", vim.log.levels.WARN)
    return false
  end
  return true
end

function M.selection(first, last)
  local file = vim.api.nvim_buf_get_name(0)
  local lines = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
  return paste(("%s:%d-%d\n%s"):format(file ~= "" and file or "[unnamed buffer]", first, last, table.concat(lines, "\n")))
end

function M.add_file()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    vim.notify("Pi: current buffer has no file", vim.log.levels.WARN)
    return false
  end
  return paste("Current file: " .. file)
end

local function proposal(buffer)
  return vim.api.nvim_buf_is_valid(buffer)
    and vim.bo[buffer].buftype == "acwrite"
    and vim.api.nvim_buf_get_name(buffer):match(" %[pi%-proposed%]$")
end

function M.review(accept, all, quiet)
  local windows = all and vim.api.nvim_list_wins() or vim.api.nvim_tabpage_list_wins(0)
  local found = false
  for _, window in ipairs(windows) do
    if proposal(vim.api.nvim_win_get_buf(window)) then
      vim.api.nvim_win_call(window, function() vim.cmd(accept and "write" or "close!") end)
      found = true
      if not all then return true end
    end
  end
  if found then return true end
  if not quiet then vim.notify(all and "No open Pi proposals" or "No Pi proposal in the current tab", vim.log.levels.WARN) end
  return false
end

local function auto_accept_enabled()
  local ok, mode = pcall(vim.fn.readfile, lock_dir .. "/review-mode")
  return ok and mode[1] == "auto-accept"
end

local function save_review_mode(enabled)
  vim.fn.writefile({ enabled and "auto-accept" or "review" }, lock_dir .. "/review-mode")
end

local function refresh_file(path)
  local buf = vim.fn.bufnr(path)
  if buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) and not vim.bo[buf].modified then
    vim.cmd("silent! checktime " .. buf)
  end
end

local function set_auto_accept(enabled)
  save_review_mode(enabled)
  if enabled then M.review(true, true, true) end
  vim.notify(enabled and "Pi proposals will be accepted automatically" or "Pi proposals now require review")
end

function M.accept_all()
  set_auto_accept(true)
end

function M.toggle_auto_accept()
  set_auto_accept(not auto_accept_enabled())
end

function M.open(args)
  local ide = require("pi-ide")
  if not ide.state.running then ide.start() end
  if not ide.state.running then return false end
  if ide.state.lockfile_path then vim.fn.setfperm(ide.state.lockfile_path, "rw-------") end
  local command = { "pi" }
  vim.list_extend(command, args or {})
  return M.provider.open(table.concat(vim.tbl_map(vim.fn.shellescape, command), " "), {
    PI_IDE_LOCK_DIR = lock_dir,
    HERDR_PI_IDE_PORT = tostring(ide.state.port),
    PI_IDE_STRICT_REVIEW = "1",
  }, nil, true)
end

function M.setup(opts)
  lock_dir = vim.fn.tempname() .. "-pi-ide"
  assert(vim.uv.fs_mkdir(lock_dir, 448))
  require("pi-ide.lockfile").lock_dir = lock_dir
  save_review_mode(true)
  require("pi-ide").setup(vim.tbl_deep_extend("force", {
    suggestion = { auto_trigger = false, default_keys = false },
  }, opts or {}, { auto_start = false, claude_code_compatibility = false }))

  local diff = require("pi-ide.diff")
  local open_diff = diff.open_blocking
  diff.open_blocking = function(params)
    if not auto_accept_enabled() then return open_diff(params) end

    -- Pi writes after the reply and sends no completion event. Check once more for slow writes.
    local path = params.new_file_path
    local function refresh() refresh_file(path) end
    vim.defer_fn(refresh, 300)
    vim.defer_fn(refresh, 1500)
    return { content = { { type = "text", text = "FILE_SAVED" }, { type = "text", text = params.new_file_contents } } }
  end

  if (vim.env.HERDR_SOCKET_PATH or "") ~= "" then
    M.provider = require("herdr-agents.herdr").provider({
      agent = "pi",
      process = "pi",
      connected = function()
        local status = require("herdr-agents.ide").status("pi")
        return status and status.connected or false
      end,
    })
  else
    M.provider = require("herdr-agents.terminal").provider({
      connected = function()
        local status = require("herdr-agents.ide").status("pi")
        return status and status.connected or false
      end,
    })
  end
  vim.api.nvim_create_user_command("Pi", function(command) M.open(command.fargs) end, { nargs = "*" })
  vim.api.nvim_create_user_command("PiFocus", function()
    if M.provider.pane() then M.provider.focus(M.provider.pane()) else M.open() end
  end, {})
  vim.api.nvim_create_user_command("PiSendSelection", function(command)
    M.selection(command.line1, command.line2)
  end, { range = true })
  vim.api.nvim_create_user_command("PiAdd", M.add_file, {})
  vim.api.nvim_create_user_command("PiDiffAccept", function() M.review(true) end, {})
  vim.api.nvim_create_user_command("PiDiffAcceptAll", M.accept_all, {})
  vim.api.nvim_create_user_command("PiDiffAutoAcceptToggle", M.toggle_auto_accept, {})
  vim.api.nvim_create_user_command("PiDiffDeny", function() M.review(false) end, {})
  require("herdr-agents.diagnostics").register("PiSendDiagnostics", M.provider, "Pi")
  vim.api.nvim_create_autocmd("VimLeavePre", {
    callback = function()
      require("pi-ide").stop()
      vim.fn.delete(lock_dir, "d")
    end,
  })
end

return M
