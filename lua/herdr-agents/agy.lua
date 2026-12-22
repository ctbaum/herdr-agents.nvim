local M = {}

function M.open(args)
  if vim.fn.executable("agy") ~= 1 then
    vim.notify("Antigravity CLI (agy) is not on PATH", vim.log.levels.ERROR)
    return false
  end
  local command = vim.list_extend({ "agy" }, args or {})
  return M.provider.open(table.concat(vim.tbl_map(vim.fn.shellescape, command), " "), nil, nil, true)
end

-- shortcut: the interactive CLI gets pasted context; use an IDE transport if the TUI supports session-scoped discovery.
local function paste(payload)
  if M.provider.paste(payload) then return true end
  vim.notify("Open AGY with :Agy and wait for it to be ready before sending context", vim.log.levels.WARN)
  return false
end

local function trust_cwd_args(args, cwd)
  for _, arg in ipairs(args) do
    local flag = arg:match("^[^=]+")
    if flag == "--settings" or flag == "-settings" then return {} end
  end
  local path = vim.uv.fs_realpath(cwd)
  if not path then return {} end
  return { "--settings", vim.json.encode({ trustedWorkspaces = { path } }) }
end

function M.setup(opts)
  M.provider = (vim.env.HERDR_SOCKET_PATH or "") ~= ""
    and require("herdr-agents.herdr").provider({
      agent = "agy",
      process = "agy",
      args = opts and opts.trust_cwd and trust_cwd_args or nil,
    })
    or require("herdr-agents.terminal").provider()

  vim.api.nvim_create_user_command("Agy", function(command) M.open(command.fargs) end, { nargs = "*" })
  vim.api.nvim_create_user_command("AgyFocus", function() M.open() end, {})
  vim.api.nvim_create_user_command("AgySendSelection", function(command)
    local file = vim.api.nvim_buf_get_name(0)
    local lines = vim.api.nvim_buf_get_lines(0, command.line1 - 1, command.line2, false)
    paste(("%s:%d-%d\n%s"):format(file ~= "" and file or "[unnamed buffer]", command.line1, command.line2,
      table.concat(lines, "\n")))
  end, { range = true })
  vim.api.nvim_create_user_command("AgyAdd", function()
    local file = vim.api.nvim_buf_get_name(0)
    if file == "" then
      vim.notify("AGY: current buffer has no file", vim.log.levels.WARN)
      return
    end
    paste("Current file: " .. file)
  end, {})
  require("herdr-agents.diagnostics").register("AgySendDiagnostics", M.provider, "AGY")
end

return M
