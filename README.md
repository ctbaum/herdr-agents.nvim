# herdr-agents.nvim

Run Claude Code, Codex, Pi, and Antigravity CLI as editor-integrated agents in real
[Herdr](https://herdr.dev) sibling panes without losing their connection to
Neovim.

herdr-agents.nvim bridges claudecode.nvim and codex.nvim into Herdr. Those
plugins keep ownership of their IDE/MCP servers, selections, diagnostics, file
mentions, and native diff review, while herdr-agents.nvim creates and controls
the external panes, forwards connection details, and associates each agent with
the correct Neovim process.

It is a standalone Neovim plugin. It requires no workspace picker or companion
binary, installs no mappings, and reserves no leader namespace.

## Supported agents

- Claude Code via [`coder/claudecode.nvim`](https://github.com/coder/claudecode.nvim)
- Codex via [`ishiooon/codex.nvim`](https://github.com/ishiooon/codex.nvim)
- Pi via [`ldelossa/pi-ide.nvim`](https://github.com/ldelossa/pi-ide.nvim)
  and its [`pi-ide` extension](https://github.com/ldelossa/pi-ide)
- Antigravity CLI (`agy`), with no separate Neovim dependency

## Requirements

- Neovim 0.10+
- Herdr 0.7.5+ and its `herdr` CLI
- The upstream plugin for each enabled Claude, Codex, or Pi adapter
- [`folke/snacks.nvim`](https://github.com/folke/snacks.nvim), required by the
  upstream plugins

Enable the Claude and Codex adapters only inside Herdr. Outside Herdr,
configure those upstream plugins normally. The Pi and AGY adapters also work
outside Herdr using a native Neovim terminal.

## Install with lazy.nvim

```lua
local inside_herdr = (vim.env.HERDR_SOCKET_PATH or "") ~= ""

return {
  {
    "ctbaum/herdr-agents.nvim",
    cond = inside_herdr,
    lazy = false,
    dependencies = {
      { "coder/claudecode.nvim", dependencies = { "folke/snacks.nvim" } },
      { "ishiooon/codex.nvim", dependencies = { "folke/snacks.nvim" } },
    },
    opts = {},
  },
}
```

If the upstream plugins already appear elsewhere in your Lazy specification,
keep one spec for each and suppress their normal `setup()` while inside Herdr.
Lazy reuses their existing checkouts; herdr-agents.nvim does not clone, pin,
replace, or duplicate dependencies.

For another plugin manager, install the same dependencies and call:

```lua
require("herdr-agents").setup()
```

Run `:checkhealth herdr-agents` to check the local executables and Lua
dependencies.

## Configuration

Claude and Codex are enabled by default; Pi and AGY are opt-in. Claude, Codex,
and Pi pass their `opts` tables to the upstream plugin setup.

```lua
require("herdr-agents").setup({
  claude = {
    enabled = true,
    opts = {
      diff_opts = { layout = "vertical" },
      terminal = { split_side = "right", split_width_percentage = 0.3 },
    },
  },
  codex = {
    enabled = true,
    opts = { focus_after_send = false },
  },
  review = {
    enabled = false,
    opts = { clear_after_submit = true, snippet_lines = 5 },
  },
})
```

Claude and Codex pane placement follows their upstream `terminal.split_side`
and `terminal.split_width_percentage` settings, including their defaults.

## Pi IDE integration

Install `ldelossa/pi-ide.nvim` with your plugin manager and install the matching
Pi extension with `pi install npm:@ldelossa/pi-ide`. Let this adapter perform
the Neovim plugin setup, rather than configuring it twice:

```lua
require("herdr-agents").setup({
  claude = { enabled = false },
  codex = { enabled = false },
  pi = { enabled = true },
  review = { enabled = true },
})
```

`:Pi [arguments...]` launches the interactive CLI after starting the IDE server.
`:PiFocus` focuses that editor's Pi pane (or terminal outside Herdr). A private
per-editor lock directory is passed as `PI_IDE_LOCK_DIR`, so two editors in the
same project cannot accidentally connect to each other. Herdr pane identity
uses `HERDR_PI_IDE_PORT`; the Pi provider does not adopt unrelated existing
panes by their position. Existing sessions are left alone.

| Command                          | Action                                                              |
| -------------------------------- | ------------------------------------------------------------------- |
| `:[range]PiSendSelection`        | Paste selected buffer lines, including unsaved text                 |
| `:PiAdd`                         | Paste the current file's path                                       |
| `:PiSendDiagnostics`             | Paste current-buffer LSP diagnostics                                |
| `:PiDiffAccept` / `:PiDiffDeny`  | Accept or reject the proposal in the current tab                     |
| `:PiDiffAcceptAll`               | Accept open proposals and enable automatic acceptance                |
| `:PiDiffAutoAcceptToggle`        | Toggle between automatic acceptance and per-proposal review           |
| `:PiStatus`                      | Show IDE connection status                                           |
| `:PiSuggest` / `:PiSuggestModel` | Request an inline suggestion or choose its model                    |

Context commands paste without submitting, giving you a chance to edit the
prompt. The extension also receives live cursor/selection context, provides
editor diagnostics and open tabs, and accepts `write`/`edit` proposals without
opening a diff tab by default. Use `:PiDiffAutoAcceptToggle` to review each
proposal in an interactive diff. Edit and save it to accept, or close a diff
window to reject it.

Automatic suggestions and their default mappings are disabled. Opt in with
`pi.opts.suggestion`, or map `require("pi-ide.suggestion").trigger()` and
`.accept_all()` yourself. Suggestions make model calls through the connected
Pi session. Claude compatibility is disabled, so this adapter never creates
Claude lockfiles. Review comments also work through the shared
`:HerdrReviewComment` and `:HerdrReviewPaste` commands.

IDE review is not a sandbox: it covers the extension's connected `write`/`edit`
path, not arbitrary shell writes. The upstream extension can fall back to
normal tool execution when disconnected or when a preview fails. Check
`:PiStatus` before relying on interactive review.

The plugin adds `:ClaudeHerdrSendSelection`,
`:ClaudeHerdrSendDiagnostics`, and `:CodexHerdrSendDiagnostics`. Codex visual
selections intentionally remain upstream-owned: use `:CodexSend` so
codex.nvim retains its native selection tracking and file/range mention
semantics. All other commands come from claudecode.nvim and codex.nvim.

Both diagnostics commands proactively send the current buffer's diagnostics
to the corresponding Herdr pane. This complements codex.nvim's `getDiagnostics`
MCP tool, which lets Codex request diagnostics on demand rather than pushing
them at the user's request.

## Antigravity CLI

Install `agy`, sign in, and set `agy = { enabled = true }` in your setup.
Inside Herdr, use a release that supports `herdr agent start --kind agy`
(verified on 0.9.5). Herdr's managed launch expects an interactive prompt, not a sign-in or trust dialog.
Run `agy` directly to confirm trust in a new checkout, or set `agy = { enabled = true, trust_cwd = true }`
to trust the pane's working directory for that launch only. This does not change AGY's saved settings.
Explicit `--settings` arguments take precedence. Only enable `trust_cwd` if you trust the checkouts you open.
Install Herdr's `antigravity-cli` integration for conversation recovery. Outside Herdr, AGY runs in a Neovim terminal.

- `:Agy [arguments...]` opens or focuses AGY. Use `:Agy --conversation <id>`
  to resume a saved conversation when starting a new pane.
- `:AgyFocus` focuses the pane, opening it if needed.
- `:AgyAdd`, `:[range]AgySendSelection`, and `:AgySendDiagnostics` paste the
  file path, selected lines (including unsaved text), or LSP diagnostics
  into the prompt without submitting it.

AGY uses the managed terminal for context handoff, not a native IDE/MCP
connection. It does not get live cursor updates or editor diff review.

## Lua API

The public API is launcher-neutral:

```lua
local agents = require("herdr-agents")

agents.open("claude")
agents.open("claude", { "--resume", session_id })
agents.open("codex", { "resume", session_id })
agents.focus("codex")
local pane_id = agents.pane("claude")
local status = agents.status("codex")
agents.reconnect("claude", { "--resume", session_id })
agents.paste("claude", "Please review the current diagnostics")
agents.submit("codex", "Run the tests and fix any failures")
```

`open()` creates the sibling pane or focuses the already-connected pane. The
argument list is encoded safely by the adapter rather than interpreted as a
shell command. `pane()` returns the currently associated Herdr pane ID.
`reconnect()` closes that pane and creates a replacement using the supplied
arguments without stealing editor focus. It resets the agent pane; it does not
preserve or restore Neovim state. Automatic recovery uses the same replacement
mechanics when Neovim starts after an editor relaunch or Herdr restore, but
obtains resume arguments from Herdr's native session metadata. The public
`reconnect()` API is unchanged.
`paste()` inserts text without submitting it; `submit()` sends an atomic prompt
through Herdr. `send()` remains as a compatibility alias for `paste()`.

## Agent status

`:HerdrAgentStatus {agent}` shows an on-demand snapshot for `claude`, `codex`,
`pi`, or `agy` in a centered, read-only float. Press `q` or Escape to close it. The
command installs no mapping and works when Neovim is outside Herdr. In that
case, a separately configured codex.nvim server is still inspected, so a
running IDE server and an authenticated Codex connection remain distinct.

`agents.status(agent)` retains its existing `pane_id`, `state`, and
`ide_connected` fields. When available, it also returns:

```lua
{
  herdr_activity = "working",
  working_directory = "/workspace", -- complete, untruncated value
  session_id = "session-id",
  ide_server = {
    running = true,
    port = 12345,
    client_count = 1,
    in_flight_requests = 0,
    deferred_review_requests = 0,
  },
}
```

Unavailable fields are omitted. The float truncates long display values to fit
the editor, while the Lua API always returns their complete values. `state`
describes the managed pane lifecycle (`stopped`, `starting`, or `ready`), while
`herdr_activity` reports Herdr's independent `working` or `idle` activity.

The current Neovim bridge does not identify the active model or expose richer
Codex thread state. Those belong to the separate
[Codex app-server protocol](https://learn.chatgpt.com/docs/app-server), which
is intentionally outside this plugin's IDE-server integration.

## Optional review queue

Enable `review.enabled` to queue comments on several code ranges before sending
one structured review prompt. The feature adds no mappings. It registers:

| command                      | action                                                   |
| ---------------------------- | -------------------------------------------------------- |
| `:HerdrReviewComment`        | comment the current line or visual/ranged lines          |
| `:HerdrReviewList`           | list queued comments and jump to one                     |
| `:HerdrReviewPaste [agent]`  | paste the review prompt without clearing it              |
| `:HerdrReviewSubmit [agent]` | submit the review prompt, clearing on success by default |
| `:HerdrReviewClear`          | discard all queued comments                              |

The Lua module `require("herdr-agents.review")` exposes `add()`, `get()`,
`list()`, `edit()`, `delete()`, `clear()`, `prompt()`, `paste()`, `submit()`,
and `statusline()`. Comments are kept in memory and track buffer edits with
extmarks. `paste()` and `submit()` may open an asynchronous agent picker and do
not return delivery status; failures are reported through Neovim notifications.

## Automatic launch contract

Any launcher can request an agent when Neovim starts by setting:

| variable                           | purpose                                                                               |
| ---------------------------------- | ------------------------------------------------------------------------------------- |
| `HERDR_NVIM_AGENT`                 | `claude`, `codex`, `pi`, or `agy`                                                     |
| `HERDR_NVIM_AGENT_ARGS_JSON`       | JSON array of individual CLI arguments; defaults to `[]`                              |
| `HERDR_NVIM_AGENT_SPLIT_SIDE`       | optional launcher-owned `left` or `right` pane placement                              |
| `HERDR_NVIM_AGENT_SPLIT_WIDTH_PERCENTAGE` | optional launcher-owned agent pane width                                        |
| `HERDR_NVIM_AGENT_RECOVER`         | set to `1` to recover this editor's existing agent before starting a new one          |
| `HERDR_NVIM_AGENT_RECOVER_WAIT_MS` | optional delay before recovery, giving a restoring Herdr server time to resume agents |
| `HERDR_BIN_PATH`                   | optional alternative Herdr executable                                                 |
| `HERDR_NVIM_AGENT_START_TIMEOUT`   | optional `herdr agent start` timeout in milliseconds; defaults to `30000`             |

For example:

```sh
HERDR_NVIM_AGENT=claude \
HERDR_NVIM_AGENT_ARGS_JSON='["--resume","session-id"]' \
nvim
```

The provider uses `herdr agent start` to wait for the new pane's interactive
shell, launch the supported agent, and verify that Herdr detects it. IDE/MCP
environment values are sent in the local socket request that creates the pane,
not exposed in Herdr process arguments. Herdr's stable agent name, derived from
the editor pane ID, provides cross-platform pane identity without scanning the
host process table.

On a later automatic startup, including a fresh editor launched after a Herdr
server restart, a stable name identifies the previous agent in the same tab
and workspace for recovery, but global IDE connectivity alone never causes
that pane to be adopted. The provider verifies its pane and
terminal identity, reads `agent_session`, creates and verifies a replacement
shell, then closes the old pane and starts the replacement. Claude uses
`--resume ID`, Codex uses `resume ID`, and Pi uses `--session PATH_OR_ID`;
other launch flags are preserved and stale resume arguments are replaced.
Legacy names are never adopted. If the pane changes, closure fails, or no
usable native session reference exists, the existing pane is left alone.
Native references come from supported Herdr integrations; see [Herdr session
restore](https://raw.githubusercontent.com/herdrdev/herdr/v0.9.0/docs/next/website/src/content/docs/session-state.mdx).

## Optional integrations

[herdr-deck](https://github.com/ctbaum/herdr-deck) uses the automatic launch
contract to recreate its opinionated editor/agent/terminal workspaces. It is an
optional consumer, not a dependency of this plugin.

## Test

Run Lua unit tests with `nvim --headless -u NONE -l tests/<name>.lua`.
The optional `pi-ide.lua` and `pi-launch.lua` tests require
`PI_IDE_NVIM_PATH` pointing to the upstream Neovim plugin and
`PI_IDE_EXTENSION_PATH` pointing to the installed extension (including its
Node dependencies). They exercise the real authenticated protocol and an
ephemeral Pi launch without model calls. Node 22.19+ is required.

The Docker test starts from an isolated Neovim configuration, exercises both
providers against a deterministic Herdr stub, and then verifies sibling-pane
creation with a real Herdr server:

```sh
docker build -f tests/docker/Dockerfile -t herdr-agents-nvim-e2e .
docker run --rm herdr-agents-nvim-e2e
```

## Adding another agent

Contributions are welcome but keep the following in mind:
`herdr-agents.nvim` is a thin bridge. The upstream Neovim plugin owns its IDE/MCP
server, context, commands, and review workflow; Herdr owns panes, processes,
activity, and native session metadata. An agent harness belongs here only when both
sides provide enough integration to preserve that ownership.

A conforming adapter should:

- reuse the upstream plugin rather than reimplementing selections, diagnostics,
  mentions, or diffs;
- implement the existing `open`, `pane`, `focus`, `status`, `reconnect`,
  `paste`, and `submit` behavior through the shared providers;
- derive a stable recovery name from the editor pane ID and verify terminal
  identity; never infer connected-pane ownership from a name or layout;
- leave panes and sessions untouched when identity or recovery is ambiguous,
  and implement the agent's native resume syntax before enabling recovery;
- preserve upstream options while forcing only transport and security
  invariants, with new dependencies disabled by default;
- pass launch arguments as individual values, use the shared literal paste
  path, isolate per-editor credentials, and report pane, activity, server, and
  connection state separately;
- add the agent explicitly to setup, IDE status, health, and status completion,
  then document its requirements and add one focused adapter test plus coverage
  for any new lifecycle behavior.

Do not add global mappings, a workspace picker, an opinionated layout, or a
generic abstraction for one adapter. If an agent harness has no upstream editor
integration or no connection-true identity marker, it is not yet a safe fit.

## License

MIT
