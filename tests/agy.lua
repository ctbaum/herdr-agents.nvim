local source = debug.getinfo(1, "S").source:sub(2)
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(source, ":p:h:h"))
vim.env.HERDR_SOCKET_PATH = "/mock/herdr.sock"
vim.env.HERDR_NVIM_AGENT = "agy"
vim.env.HERDR_NVIM_AGENT_ARGS_JSON = vim.json.encode({ "--conversation", "test session's id" })
vim.env.HERDR_NVIM_AGENT_RECOVER = nil

local herdr = require("herdr-agents.herdr")
local argv, pasted, launch_args
herdr.provider = function(opts)
  launch_args = opts.args
  assert(opts.agent == "agy" and opts.process == "agy")
  return {
    open = function(command)
      argv = assert(herdr.agent_args(command, "agy"))
      return true
    end,
    pane = function() return "agent-pane" end,
    status = function() return { pane_id = "agent-pane", state = "ready", ide_connected = false } end,
    paste = function(payload) pasted = payload; return true end,
    submit = function() error("editor context must not submit a prompt") end,
  }
end
vim.fn.executable = function(name) return name == "agy" and 1 or 0 end

local api = require("herdr-agents")
api.setup({ claude = { enabled = false }, codex = { enabled = false }, agy = { enabled = true } })
assert(vim.deep_equal(api.enabled_agents(), { "agy" }))
assert(vim.wait(100, function() return argv ~= nil end))
assert(vim.deep_equal(argv, { "--conversation", "test session's id" }))
assert(launch_args == nil, "auto-trust must be opt-in")
assert(api.pane("agy") == "agent-pane")
local status = api.status("agy")
assert(status.state == "ready" and not status.ide_connected and status.ide_server == nil)

vim.api.nvim_buf_set_name(0, vim.fn.tempname() .. " with spaces")
local file = vim.api.nvim_buf_get_name(0)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "ignored", "unsaved text", "unsaved second line" })
vim.cmd("2,3AgySendSelection")
assert(pasted == file .. ":2-3\nunsaved text\nunsaved second line")
vim.cmd("AgyAdd")
assert(pasted == "Current file: " .. file)
assert(vim.fn.exists(":AgySendDiagnostics") == 2)
assert(vim.deep_equal(require("herdr-agents.status").complete("ag"), { "agy" }))

require("herdr-agents.agy").setup({ trust_cwd = true })
local cwd = vim.uv.fs_realpath(vim.fn.getcwd())
local extra = launch_args({ "--conversation", "id" }, cwd)
assert(extra[1] == "--settings" and #extra == 2)
assert(vim.deep_equal(vim.json.decode(extra[2]), { trustedWorkspaces = { cwd } }))
assert(#launch_args({ "--settings", "/path/to/settings.json" }, cwd) == 0)
assert(#launch_args({ "--settings={}" }, cwd) == 0)

vim.env.HERDR_SOCKET_PATH = nil
local terminal = require("herdr-agents.terminal")
local local_provider = {}
terminal.provider = function() return local_provider end
require("herdr-agents.agy").setup()
assert(require("herdr-agents.agy").provider == local_provider)
print("AGY launch and context commands: passed")
