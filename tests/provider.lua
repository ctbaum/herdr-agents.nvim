local source = debug.getinfo(1, "S").source:sub(2)
vim.opt.runtimepath:prepend(vim.fn.fnamemodify(source, ":p:h:h"))
vim.env.HERDR_NVIM_AGENT_SPLIT_SIDE = nil
vim.env.HERDR_NVIM_AGENT_SPLIT_WIDTH_PERCENTAGE = nil
local herdr = require("herdr-agents.herdr")
assert(vim.deep_equal(assert(herdr.shell_words([[claude '--resume' 'id with spaces' 'it'"'"'s']])),
  { "claude", "--resume", "id with spaces", "it's" }))
assert(vim.deep_equal(assert(herdr.agent_args([[claude '--model' 'sonnet 5']], "claude")), { "--model", "sonnet 5" }))
local invalid, err = herdr.agent_args("wrapper claude", "claude")
assert(not invalid and err and err:find("expected claude executable"))
assert(herdr.bracketed_paste("first\r\nsecond\27[201~") == "\27[200~first\nsecond[201~\27[201~")
assert(herdr.bracketed_paste("\27[200~already wrapped\27[201~") == "\27[200~already wrapped\27[201~")
assert(herdr.agent_name("claude", "W4W:p1") == "nvim-claude-w4w-p1")
assert(vim.deep_equal(
  herdr.resume_args("claude", { "--resume", "old", "--dangerously-skip-permissions", "--resume=older" }, "new"),
  { "--resume", "new", "--dangerously-skip-permissions" }
))
assert(vim.deep_equal(
  herdr.resume_args("codex", { "resume", "old", "--dangerously-bypass-approvals-and-sandbox" }, "new"),
  { "resume", "new", "--dangerously-bypass-approvals-and-sandbox" }
))
assert(vim.deep_equal(
  herdr.resume_args("pi", { "--session=old", "--model", "test", "--session", "older" }, "/tmp/new session.jsonl"),
  { "--session", "/tmp/new session.jsonl", "--model", "test" }
))

assert(vim.deep_equal(
  herdr.resume_args("agy", { "-c", "--resume=older", "-r", "old", "--model", "test" }, "new"),
  { "--conversation", "new", "--model", "test" }
))

local calls, jobs, panes, deferred, listed_agents = {}, {}, {}, {}, nil
local serial, close_fail, close_keeps_pane = 0, false, false
local split_env
local ide_connected = true
local notifications = {}
---@diagnostic disable: duplicate-set-field
vim.notify = function(message, level) notifications[#notifications + 1] = { message = message, level = level } end
vim.fn.system = function(argv)
  assert(type(argv) == "table", "expected an argument list")
  calls[#calls + 1] = vim.deepcopy(argv)
  return ""
end
vim.fn.jobstart = function(argv, opts)
  jobs[#jobs + 1] = { argv = argv, opts = opts }
  return #jobs
end
vim.fn.jobstop = function() return 1 end
vim.defer_fn = function(callback) deferred[#deferred + 1] = callback end
local function expect_jobs(count)
  assert(vim.wait(100, function() return #jobs == count end))
end
herdr.json = function(argv)
  calls[#calls + 1] = vim.deepcopy(argv)
  if argv[2] == "current" then
    return { result = { pane = { pane_id = "editor", tab_id = "tab", workspace_id = "workspace" } } }
  elseif argv[2] == "get" then
    return panes[argv[3]] and { result = { pane = vim.deepcopy(panes[argv[3]]) } }
  elseif argv[1] == "agent" and argv[2] == "list" then
    return { result = { agents = vim.deepcopy(listed_agents or vim.tbl_values(panes)) } }
  elseif argv[2] == "swap" then
    return { result = {} }
  elseif argv[2] == "close" then
    if close_fail then return nil end
    if not close_keeps_pane then panes[argv[3]] = nil end
    return { result = {} }
  end
end
herdr.socket_json = function(method, params)
  assert(method == "pane.split")
  calls[#calls + 1] = { "pane", "split", vim.deepcopy(params) }
  split_env = vim.deepcopy(params.env)
  serial = serial + 1
  local id = "w4W:p" .. serial
  panes[id] = { pane_id = id, terminal_id = "term_" .. serial, cwd = params.cwd }
  return { result = { pane = vim.deepcopy(panes[id]) } }
end
---@diagnostic enable: duplicate-set-field
for _, agent in ipairs({ "claude", "codex", "pi", "agy" }) do
  panes.other = { agent = agent, pane_id = "other", terminal_id = "unrelated", tab_id = "tab", workspace_id = "workspace" }
  local provider = herdr.provider({ agent = agent, process = agent })
  assert(provider.pane() == nil, "must not adopt an unrelated same-tab agent")
  local stopped = provider.status()
  assert(stopped.state == "stopped" and stopped.herdr_activity == nil and stopped.session_id == nil)
  assert(provider.close())
  assert(panes.other, "must not close an unrelated agent")
end
local opts = { agent = "claude", process = "claude", connected = function() return ide_connected end }
local provider = herdr.provider(opts)
assert(provider.open("claude --resume session-1", { TEST_TOKEN = "private-value" }, { cwd = "/explicit/cwd" }, false))
local first = provider.pane()
local starting = provider.status()
assert(starting.state == "starting" and starting.ide_connected)
assert(starting.working_directory == "/explicit/cwd")
assert(starting.herdr_activity == nil and starting.session_id == nil)
assert(not provider.paste("too early"))
assert(provider.open("claude", {}, nil, false) and #jobs == 0)
assert(vim.iter(calls):any(function(call)
  return call[2] == "split" and call[3].ratio == 0.7 and call[3].cwd == "/explicit/cwd"
end))
assert(not vim.iter(calls):any(function(call) return call[2] == "swap" end))
assert(split_env.TEST_TOKEN == "private-value" and vim.env.TEST_TOKEN == nil)
assert(not vim.iter(calls):any(function(call)
  if call[2] == "split" then return false end
  return vim.iter(call):any(function(arg) return tostring(arg):find("private-value", 1, true) ~= nil end)
end), "environment values must not appear in process arguments")
assert(#deferred == 0, "first launch must not wait on a timer")
expect_jobs(1)
assert(jobs[1].argv[4] == "nvim-claude-editor")
assert(jobs[1].argv[#jobs[1].argv] == "session-1")
panes[first].agent = "claude"
panes[first].name = "nvim-claude-editor"
panes[first].tab_id = "tab"
panes[first].workspace_id = "workspace"
panes[first].agent_status = "working"
panes[first].foreground_cwd = "/foreground/cwd"
panes[first].agent_session = { agent = "claude", kind = "id", value = "session-1" }
jobs[1].opts.on_exit(1, 0)
vim.wait(100, function() return provider.status().state == "ready" end)
local working = provider.status()
assert(working.herdr_activity == "working")
assert(working.working_directory == "/foreground/cwd")
assert(working.session_id == "session-1")
panes[first].agent_status = "idle"
assert(provider.status().herdr_activity == "idle")
assert(provider.paste("first\nsecond", { focus = false }))
assert(calls[#calls][5] == "\27[200~first\nsecond\27[201~")
assert(provider.submit("submit", { focus = false }))
assert(calls[#calls][2] == "agent" and calls[#calls][3] == "prompt")
local recovered = herdr.provider(opts)
assert(recovered.pane() == nil, "must not adopt a named pane based on another IDE client")
panes[first].agent = nil
assert(provider.pane() == nil and not provider.paste("not a shell command"))
assert(provider.open("claude", {}, nil, false))
local second = provider.pane()
assert(second ~= first and panes[first], "leave the old shell alone")
expect_jobs(2)
jobs[1].opts.on_exit(1, 1)
vim.wait(20, function() return false end)
assert(panes[second], "old launch callback must not close replacement")
-- A scheduled busy retry must also be cancelled by reconnect/close.
jobs[2].opts.on_stderr(2, { "agent_pane_busy" })
jobs[2].opts.on_exit(2, 1)
assert(vim.wait(100, function() return #deferred == 1 end))
close_fail = true
assert(not provider.close())
assert(panes[second])
close_fail = false
assert(provider.close())
deferred[1]()
assert(#jobs == 2, "cancelled retry must not start")
assert(provider.open("claude", {}, nil, false))
local third = provider.pane()
expect_jobs(3)
panes[third].terminal_id = "reused-terminal"
assert(provider.pane() == nil)
assert(provider.close() and panes[third], "do not close a reused pane id")
local codex = herdr.provider(vim.tbl_extend("force", opts, { agent = "codex", process = "codex" }))
assert(codex.open("codex", {}, nil, false))
local codex_pane = codex.pane()
expect_jobs(4)
panes[codex_pane].agent = "codex"
jobs[#jobs].opts.on_exit(#jobs, 0)
assert(vim.wait(100, function()
  return vim.iter(calls):any(function(call)
    return call[1] == "agent" and call[2] == "send-keys" and call[3] == codex_pane and call[4] == "ctrl+l"
  end)
end))
assert(codex.close())

local function reset()
  calls, jobs, panes, deferred, listed_agents = {}, {}, {}, {}, nil
  close_fail, close_keeps_pane = false, false
  split_env, ide_connected, notifications = nil, false, {}
end

local function pane(id, name, session)
  return {
    agent = "claude",
    agent_session = session and { agent = "claude", kind = "id", value = session } or nil,
    name = name,
    pane_id = id,
    terminal_id = "term-" .. id,
    tab_id = "tab",
    workspace_id = "workspace",
  }
end

local function count_call(scope, command)
  local count = 0
  for _, call in ipairs(calls) do
    if call[1] == scope and call[2] == command then count = count + 1 end
  end
  return count
end

reset()
vim.env.HERDR_NVIM_AGENT_SPLIT_SIDE = "left"
vim.env.HERDR_NVIM_AGENT_SPLIT_WIDTH_PERCENTAGE = "0.4"
local launcher = herdr.provider(opts)
assert(launcher.open("claude", {}, { split_side = "right", split_width_percentage = 0.3 }, false))
local launcher_pane = launcher.pane()
assert(vim.iter(calls):any(function(call)
  return call[2] == "split" and call[3].ratio == 0.4
end))
assert(vim.iter(calls):any(function(call)
  return call[2] == "swap" and call[4] == "editor" and call[6] == launcher_pane
end))
assert(launcher.close())
vim.env.HERDR_NVIM_AGENT_SPLIT_SIDE = nil
vim.env.HERDR_NVIM_AGENT_SPLIT_WIDTH_PERCENTAGE = nil

reset()
local left = herdr.provider(opts)
assert(left.open("claude", {}, { split_side = "left", split_width_percentage = 0.4 }, false))
local left_pane = left.pane()
assert(vim.iter(calls):any(function(call)
  return call[2] == "split" and call[3].ratio == 0.4
end))
assert(vim.iter(calls):any(function(call)
  return call[2] == "swap" and call[4] == "editor" and call[6] == left_pane
end))
assert(left.close())

reset()
ide_connected = false
panes.old = pane("old", "nvim-claude-editor", "native-session")
local exact = herdr.provider(opts)
exact.recover_once()
assert(exact.open("claude --resume stale --dangerously-skip-permissions", {}, nil, false))
assert(not panes.old and count_call("pane", "close") == 1)
assert(count_call("pane", "split") == 1)
expect_jobs(1)
assert(jobs[1].argv[4] == "nvim-claude-editor")
assert(vim.deep_equal(vim.list_slice(jobs[1].argv, 12), {
  "--resume", "native-session", "--dangerously-skip-permissions",
}))

reset()
ide_connected = true
panes.connected = pane("connected", "nvim-claude-editor", "native-session")
local connected = herdr.provider(opts)
connected.recover_once()
assert(connected.open("claude", {}, nil, false))
assert(not panes.connected and connected.pane() ~= "connected" and count_call("pane", "split") == 1)

reset()
panes.old = pane("old", "nvim-claude-editor", nil)
local missing_session = herdr.provider(opts)
missing_session.recover_once()
assert(not missing_session.open("claude", {}, nil, false))
assert(panes.old and count_call("pane", "close") == 0 and count_call("pane", "split") == 0)
assert(notifications[#notifications].message:find("no usable native session reference", 1, true))

reset()
panes.old = pane("old", "nvim-claude-editor", "native-session")
listed_agents = { vim.tbl_extend("force", {}, panes.old, { terminal_id = "stale-terminal" }) }
local changed = herdr.provider(opts)
changed.recover_once()
assert(not changed.open("claude", {}, nil, false))
assert(panes.old and count_call("pane", "close") == 0 and count_call("pane", "split") == 0)

reset()
panes.old = pane("old", "nvim-claude-editor", "native-session")
close_fail = true
local failed_close = herdr.provider(opts)
failed_close.recover_once()
assert(not failed_close.open("claude", {}, nil, false))
assert(panes.old and count_call("pane", "split") == 1, "replacement shell must exist before closing the old pane")

reset()
panes.old = pane("old", "nvim-claude-editor", "native-session")
close_keeps_pane = true
local incomplete_close = herdr.provider(opts)
incomplete_close.recover_once()
assert(not incomplete_close.open("claude", {}, nil, false))
assert(panes.old and count_call("pane", "split") == 1, "replacement shell must exist before closing the old pane")

reset()
panes.legacy1 = pane("legacy1", "nvim-claude-old-agent-pane", "session-1")
panes.legacy2 = pane("legacy2", "nvim-claude-other-agent-pane", "session-2")
local ambiguous = herdr.provider(opts)
ambiguous.recover_once()
assert(ambiguous.open("claude", {}, nil, false))
assert(panes.legacy1 and panes.legacy2 and count_call("pane", "close") == 0 and count_call("pane", "split") == 1)

reset()
panes.legacy = pane("legacy", "nvim-claude-old-agent-pane", "legacy-session")
panes.unrelated = vim.tbl_extend("force", pane("unrelated", "nvim-claude-other", "wrong"), {
  tab_id = "another-tab",
})
local legacy = herdr.provider(opts)
legacy.recover_once()
assert(legacy.open("claude --dangerously-skip-permissions", {}, nil, false))
assert(panes.legacy and panes.unrelated and count_call("pane", "close") == 0 and count_call("pane", "split") == 1)
expect_jobs(1)
assert(vim.deep_equal(vim.list_slice(jobs[1].argv, 12), {
  "--dangerously-skip-permissions",
}))

reset()
local failed = herdr.provider(opts)
assert(failed.open("claude --model retained", {}, nil, false))
expect_jobs(1)
close_fail = true
jobs[1].opts.on_exit(1, 1)
assert(vim.wait(100, function() return failed.status().state == "stopped" end))
assert(not failed.open("claude --model corrected", {}, nil, false), "failed cleanup must not remain starting")
close_fail = false
assert(failed.open("claude --model corrected", {}, nil, false))
expect_jobs(2)
assert(jobs[2].argv[#jobs[2].argv] == "corrected", "current arguments must replace failed launch arguments")

reset()
local retry = herdr.provider(opts)
assert(retry.open("claude --model retained", {}, nil, false))
expect_jobs(1)
jobs[1].opts.on_exit(1, 1)
assert(vim.wait(100, function() return retry.status().state == "stopped" end))
assert(retry.open("claude", {}, nil, false))
expect_jobs(2)
assert(jobs[2].argv[#jobs[2].argv] == "retained", "an argument-free retry must retain failed launch arguments")

reset()
vim.env.HERDR_SOCKET_PATH = "/mock/herdr.sock"
local agy = require("herdr-agents.agy")
agy.setup({ trust_cwd = true })
local first_dir = vim.uv.fs_realpath(vim.fn.fnamemodify(source, ":p:h"))
local second_dir = vim.fn.fnamemodify(first_dir, ":h")
assert(agy.provider.open("agy --conversation retained", {}, { cwd = first_dir }, false))
expect_jobs(1)
assert(vim.deep_equal(vim.json.decode(jobs[1].argv[15]), { trustedWorkspaces = { first_dir } }))
jobs[1].opts.on_exit(1, 1)
assert(vim.wait(100, function() return agy.provider.status().state == "stopped" end))
assert(agy.provider.open("agy", {}, { cwd = second_dir }, false))
expect_jobs(2)
assert(vim.deep_equal(vim.list_slice(jobs[2].argv, 12), {
  "--conversation", "retained", "--settings", vim.json.encode({ trustedWorkspaces = { second_dir } }),
}), "retry must retain the conversation but trust only the new pane directory")

reset()
local long = herdr.provider(opts)
local arg = ("'"):rep(vim.fn.has("mac") == 1 and 256 or 1024)
assert(long.open("claude " .. vim.fn.shellescape(arg), {}, nil, false))
assert(#deferred == 1 and #jobs == 0, "an oversized encoded command needs the settle delay")
deferred[1]()
assert(jobs[1].argv[#jobs[1].argv] == arg)
print("herdr-agents provider identity, lifecycle, framing, and parsing tests passed")
