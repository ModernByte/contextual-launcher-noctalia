--!nonstrict
-- Contextual Launcher - action registry and execution.
--
-- Definitions are data. Execution happens only here, called by the service.
-- Risk levels and preview rules follow docs/PRODUCT.md and docs/DATA-CONTRACTS.md.

local Context = require("./context.luau")
local Store = require("./store.luau")
local Inbox = require("./inbox.luau")
local TestRunner = require("./testrunner.luau")

local M = {}

-- Core definitions are fixed data. Packs (M4) are registered on top of them at
-- runtime by the service; `M.defs` is always core + registered packs.
local coreDefs = {
  {
    id = "file.copy-path",
    label = "Copy file path",
    description = "Copy the current file's path",
    icon = "copy",
    category = "file",
    aliases = { "copy path", "path", "copy file path" },
    riskLevel = "safe",
    requiredContext = { "file" },
    supportsPreview = false,
    supportsUndo = true,
    cancellable = false,
    priority = 95,
    app = "editor",
  },
  {
    id = "file.open",
    label = "Open file",
    description = "Open the current file with its default application",
    icon = "file",
    category = "file",
    aliases = { "open", "open file" },
    riskLevel = "local",
    requiredContext = { "file" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 80,
    app = "editor",
  },
  {
    id = "file.reveal",
    label = "Show in folder",
    description = "Open the file's folder",
    icon = "folder",
    category = "file",
    aliases = { "reveal", "folder", "show in folder" },
    riskLevel = "local",
    requiredContext = { "file" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 70,
    app = "editor",
  },
  {
    id = "project.copy-path",
    label = "Copy project path",
    description = "Copy the detected project root",
    icon = "copy",
    category = "project",
    aliases = { "copy project", "project path" },
    riskLevel = "safe",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = true,
    cancellable = false,
    priority = 60,
  },
  {
    id = "git.status",
    label = "Git status",
    description = "Show the working tree status",
    icon = "git-branch",
    category = "git",
    aliases = { "status", "git status", "changes" },
    riskLevel = "local",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 88,
    app = "editor",
  },
  {
    id = "test.run",
    label = "Run tests",
    description = "Run this project's test suite in the detected runner",
    icon = "test-pipe",
    category = "git",
    aliases = { "tests", "test", "run tests", "test suite" },
    riskLevel = "local",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    -- Below git status and open-remote on purpose: whether a project has a test
    -- runner is only known by probing it, so this action cannot claim more
    -- confidence than actions that always work. It still reaches Quick, and the
    -- `tests` query finds it directly.
    priority = 74,
    app = "editor",
  },
  {
    id = "git.diff",
    label = "Show diff",
    description = "Show the unstaged changes in this project",
    icon = "file-diff",
    category = "git",
    aliases = { "diff", "git diff", "unstaged", "show changes" },
    riskLevel = "local",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 86,
  },
  {
    id = "git.log",
    label = "Recent commits",
    description = "Show the last commits on this branch",
    icon = "history",
    category = "git",
    aliases = { "log", "commits", "recent commits", "git log" },
    riskLevel = "local",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 72,
  },
  {
    id = "git.branches",
    label = "Recent branches",
    description = "List local branches, most recently used first",
    icon = "git-branch",
    category = "git",
    aliases = { "branches", "local branches", "branch list" },
    riskLevel = "local",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 64,
  },
  {
    id = "git.open-remote",
    label = "Open on GitHub",
    description = "Open the project's origin remote in the browser",
    icon = "brand-github",
    category = "git",
    aliases = { "github", "open on github", "remote", "repo" },
    riskLevel = "safe",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 84,
  },
  {
    id = "git.push",
    label = "Push",
    description = "Push the current branch to its remote",
    icon = "upload",
    category = "git",
    aliases = { "push", "git push", "publish" },
    riskLevel = "external",
    requiredContext = { "project" },
    supportsPreview = true,
    supportsUndo = false,
    cancellable = false,
    priority = 48,
  },
  {
    id = "url.open",
    label = "Open URL",
    description = "Open the detected URL in the browser",
    icon = "external-link",
    category = "url",
    aliases = { "open url", "browser", "link" },
    riskLevel = "safe",
    requiredContext = { "url" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 92,
    app = "browser",
  },
  {
    id = "url.copy",
    label = "Copy URL",
    description = "Copy the detected URL",
    icon = "copy",
    category = "url",
    aliases = { "copy url", "copy link" },
    riskLevel = "safe",
    requiredContext = { "url" },
    supportsPreview = false,
    supportsUndo = true,
    cancellable = false,
    priority = 82,
    app = "browser",
  },
  {
    id = "terminal.open-project",
    label = "Open terminal here",
    description = "Open a terminal at the project root",
    icon = "terminal-2",
    category = "terminal",
    aliases = { "terminal here", "open terminal here", "cwd" },
    riskLevel = "safe",
    requiredContext = { "project" },
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 78,
    app = "terminal",
  },
  {
    id = "terminal.open",
    label = "Open terminal",
    description = "Open a terminal",
    icon = "terminal-2",
    category = "terminal",
    aliases = { "terminal", "term", "shell", "open terminal" },
    riskLevel = "safe",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 20,
  },
  {
    id = "inbox.capture",
    label = "Capture to Inbox",
    description = "Save this situation to the local Inbox",
    icon = "inbox",
    category = "inbox",
    aliases = { "inbox", "capture", "save", "note" },
    riskLevel = "modify",
    requiredContext = {},
    supportsPreview = true,
    supportsUndo = true,
    cancellable = false,
    priority = 30,
  },
  {
    id = "context.refresh",
    label = "Refresh context",
    description = "Take a new snapshot of the current situation",
    icon = "refresh",
    category = "context",
    aliases = { "refresh", "reload context", "rescan" },
    riskLevel = "safe",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 10,
  },
  {
    id = "context.lock",
    label = "Lock context",
    description = "Keep this snapshot for the next summon",
    icon = "lock",
    category = "context",
    aliases = { "lock", "pin context" },
    riskLevel = "safe",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 8,
  },
  {
    id = "context.unlock",
    label = "Unlock context",
    description = "Return to the live situation",
    icon = "lock-open",
    category = "context",
    aliases = { "unlock", "unpin context" },
    riskLevel = "safe",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 8,
  },
  {
    id = "memory.reset",
    label = "Reset action memory",
    description = "Forget which actions you repeat per app and project",
    icon = "trash",
    category = "memory",
    aliases = { "reset memory", "action memory", "forget usage", "clear memory" },
    riskLevel = "local",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 2,
  },
  {
    id = "packs.reload",
    label = "Reload action packs",
    description = "Re-read packs.json and register its actions and workflows",
    icon = "refresh",
    category = "packs",
    aliases = { "reload packs", "action packs", "packs" },
    riskLevel = "local",
    requiredContext = {},
    supportsPreview = false,
    supportsUndo = false,
    cancellable = false,
    priority = 1,
  },
  {
    id = "agent.explain",
    label = "Prepare handoff: explain",
    description = "Preview and copy a Task Handoff (intent: explain) for your agent",
    icon = "arrow-up-right",
    category = "agent",
    aliases = { "explain", "agent explain", "ask agent", "handoff explain" },
    riskLevel = "external",
    requiredContext = { "project" },
    supportsPreview = true,
    supportsUndo = true,
    cancellable = false,
    priority = 40,
    app = "editor",
  },
  {
    id = "agent.send",
    label = "Prepare handoff: review",
    description = "Preview and copy a Task Handoff (intent: review) for your agent",
    icon = "send",
    category = "agent",
    aliases = { "send", "send to agent", "handoff review", "review file" },
    riskLevel = "external",
    requiredContext = { "file" },
    supportsPreview = true,
    supportsUndo = true,
    cancellable = false,
    priority = 38,
    app = "editor",
  },
}

-- Task Handoff (PRODUCT.md §9): a structured payload, never a raw dump.
-- Only declared snapshot fields that actually exist are included; credentials,
-- environment variables and unrelated buffers are excluded by default.
M.HANDOFF_EXCLUDED = {
  "clipboard text",
  "environment variables",
  "credentials",
  "other open files",
}

local HANDOFF_FIELDS = { "application", "title", "project", "file", "url", "workspace" }

function M.handoff(def, snap)
  local f = (snap and snap.fields) or {}
  local intent = def.id == "agent.explain" and "explain" or "review"
  local out = { "Task Handoff", "Intent: " .. intent, "Snapshot:" }
  local included = {}
  for _, name in ipairs(HANDOFF_FIELDS) do
    if Context.available(f[name]) then
      out[#out + 1] = "  " .. name .. ": " .. tostring(f[name].value)
      included[#included + 1] = name
    end
  end
  if #included == 0 then out[#out + 1] = "  (no declared fields available)" end
  if Context.available(f.selection) then
    out[#out + 1] = "Selection:"
    out[#out + 1] = tostring(f.selection.value)
    included[#included + 1] = "selection"
  end
  out[#out + 1] = "Constraints: " .. table.concat(M.HANDOFF_EXCLUDED, ", ") .. " excluded"
  out[#out + 1] = "Expected result: " .. (intent == "explain" and "explain" or "review")
  return table.concat(out, "\n"), included
end

M.byId = {}
for _, def in ipairs(coreDefs) do
  M.byId[def.id] = def
end
M.defs = coreDefs

-- Pack registration (M4). Definitions come from lib/packs.luau, which has
-- already validated risk floors, argv shape and namespacing. A pack id can
-- never replace a core action: collisions are skipped.
function M.registerPacks(packDefs)
  local all, byId = {}, {}
  for _, def in ipairs(coreDefs) do
    all[#all + 1] = def
    byId[def.id] = def
  end
  for _, def in ipairs(packDefs or {}) do
    if byId[def.id] == nil then
      all[#all + 1] = def
      byId[def.id] = def
    end
  end
  M.defs = all
  M.byId = byId
  return #all - #coreDefs
end

function M.get(id)
  return M.byId[id]
end

function M.reason(def, snap)
  local f = snap.fields
  if def.pack then
    return "From pack: " .. tostring(def.packName or "local")
  end
  if def.category == "file" and Context.available(f.file) then
    return "Detected file: " .. tostring(Context.basename(f.file.value))
  end
  if def.category == "url" and Context.available(f.url) then
    return "Clipboard URL: " .. tostring(Context.domain(f.url.value))
  end
  if def.category == "project" or def.category == "git" or def.category == "terminal" then
    if Context.available(f.project) then
      return "Detected project: " .. tostring(Context.basename(f.project.value))
    end
  end
  if def.category == "agent" then
    if Context.available(f.project) then
      return "Task Handoff for " .. tostring(Context.basename(f.project.value))
    end
    return "Task Handoff"
  end
  return "Universal command"
end

function M.preview(def, snap)
  local lines = {}
  local included = nil
  local excluded = nil

  if def.id == "git.push" then
    local project = Context.available(snap.fields.project)
      and tostring(snap.fields.project.value) or "unknown project"
    lines = {
      "Project    " .. project,
      "Command    git push",
      "Branch     current branch",
      "Remote     origin",
    }
    included = { "project path", "current branch", "commit history" }
    excluded = { "environment variables", "credentials", "other open files" }
  elseif def.id == "inbox.capture" then
    local f = snap.fields
    local function v(name)
      return Context.available(f[name]) and tostring(f[name].value) or "—"
    end
    lines = {
      "Application  " .. v("application"),
      "Project      " .. v("project"),
      "File         " .. v("file"),
      "URL          " .. v("url"),
    }
    included = { "application", "project", "file", "url", "workspace", "timestamp" }
    excluded = { "clipboard text", "selection", "environment variables", "credentials" }
  elseif def.id == "agent.explain" or def.id == "agent.send" then
    local text, includedFields = M.handoff(def, snap)
    lines = Context.splitLines(text)
    included = includedFields
    excluded = M.HANDOFF_EXCLUDED
  elseif def.pack and def.command then
    local present = {}
    for _, name in ipairs(def.requiredContext or {}) do
      if Context.available(snap.fields[name]) then present[#present + 1] = name end
    end
    lines = {
      "Pack       " .. tostring(def.packName or "local"),
      "Command    " .. table.concat(def.command.argv, " "),
      "Runs in    " .. (def.command.terminal and "a terminal" or "the background"),
      "Risk       " .. tostring(def.riskLevel),
    }
    included = present
  else
    lines = { def.description or def.label }
  end

  return {
    actionId = def.id,
    title = def.label,
    riskLevel = def.riskLevel,
    lines = lines,
    included = included,
    excluded = excluded,
    supportsUndo = def.supportsUndo == true,
    confirmLabel = def.id == "git.push" and "Push" or def.label,
  }
end

-- Risk policy: safe/local run immediately unless the user explicitly asks for
-- a preview (Ctrl+Enter). Everything that mutates or leaves the machine always
-- previews. This is pure so the QA harness can check it without the host.
function M.needsPreview(def, forcePreview)
  if forcePreview == true then return true end
  return def.riskLevel == "modify"
    or def.riskLevel == "external"
    or def.riskLevel == "critical"
end

-- A long diff or log is capped so a result never becomes a wall of text, and
-- the tail says how much was cut instead of hiding it.
local MAX_RESULT_LINES = 60

local function capLines(lines, limit)
  limit = limit or MAX_RESULT_LINES
  if #lines <= limit then return lines end
  local out = {}
  for index = 1, limit do out[index] = lines[index] end
  out[#out + 1] = "... " .. tostring(#lines - limit) .. " more lines"
  return out
end

local function finish(done, result)
  if result.lines == nil then result.lines = {} end
  done(result)
end

-- One shape for "run argv, show its output": stdout first, stderr appended, a
-- named message when there is nothing to show, exit code decides `ok`.
--   opts.timeout   - host timeout in ms
--   opts.label     - used in "… timed out" (the argv[1] by default)
--   opts.emptyOk   - message for exit 0 with no output
--   opts.emptyFail - message for a non-zero exit with no output
local function runLines(argv, opts, done)
  local label = opts.label or tostring(argv[1])
  noctalia.runAsync(argv, function(res)
    if res.timedOut then
      finish(done, { ok = false, lines = { label .. " timed out" } })
      return
    end
    local lines = Context.splitLines(res.stdout)
    for _, line in ipairs(Context.splitLines(res.stderr)) do lines[#lines + 1] = line end
    local ok = res.exitCode == 0
    if #lines == 0 then
      -- A killed process may report no exit code at all; do not print "exit nil".
      local failed = res.exitCode ~= nil
        and ("Command failed (exit " .. tostring(res.exitCode) .. ")")
        or "Command failed"
      lines = { ok and (opts.emptyOk or "No output") or (opts.emptyFail or failed) }
    end
    finish(done, { ok = ok, lines = capLines(lines) })
  end, opts.timeout)
end

local function copyText(text, done)
  local previous = noctalia.clipboardText()
  local ok = noctalia.copyToClipboard(text, "text/plain")
  local undo = nil
  if previous ~= nil then
    undo = function()
      noctalia.copyToClipboard(previous, "text/plain")
    end
  end
  finish(done, { ok = ok == true, lines = { tostring(text) }, undo = undo })
end

local function runDetached(argv, done, label)
  local launched = noctalia.runAsync(argv)
  finish(done, {
    ok = launched == true,
    lines = { launched == true and (label or "Launched") or ("Could not launch " .. tostring(argv[1])) },
  })
end

-- Pack commands (M4) are argv arrays validated by lib/packs.luau. `terminal`
-- opens a real terminal; otherwise output is captured like `git status`.
local function runCommand(cmd, done)
  if type(cmd) ~= "table" or type(cmd.argv) ~= "table" or #cmd.argv == 0 then
    finish(done, { ok = false, lines = { "Command is not runnable" } })
    return
  end
  if cmd.terminal then
    local parts = {}
    for _, arg in ipairs(cmd.argv) do parts[#parts + 1] = Context.shellQuote(arg) end
    local launched = noctalia.runInTerminal(table.concat(parts, " "))
    finish(done, {
      ok = launched == true,
      lines = launched == true
        and { "Launched in terminal", table.concat(cmd.argv, " ") }
        or { "Could not open a terminal" },
    })
    return
  end
  noctalia.runAsync(cmd.argv, function(res)
    local lines = Context.splitLines(res.stdout)
    for _, line in ipairs(Context.splitLines(res.stderr)) do lines[#lines + 1] = line end
    if #lines == 0 then
      lines = { res.exitCode == 0 and "Command finished" or "Command failed" }
    end
    finish(done, { ok = res.exitCode == 0, lines = lines })
  end, cmd.timeout or 30000)
end

function M.execute(id, snap, done)
  local def = M.get(id)
  if def == nil then
    finish(done, { ok = false, lines = { "Unknown action: " .. tostring(id) } })
    return
  end

  local fields = snap.fields
  local file = Context.available(fields.file) and tostring(fields.file.value) or nil
  local project = Context.available(fields.project) and tostring(fields.project.value) or nil
  local url = Context.available(fields.url) and tostring(fields.url.value) or nil

  if id == "file.copy-path" then
    copyText(file, done)
    return
  end

  if id == "file.open" then
    runDetached({ "xdg-open", file }, done, "Opening file")
    return
  end

  if id == "file.reveal" then
    runDetached({ "xdg-open", Context.dirname(file) }, done, "Opening folder")
    return
  end

  if id == "project.copy-path" then
    copyText(project, done)
    return
  end

  if id == "git.status" then
    noctalia.runAsync({ "git", "-C", project, "status", "--short", "--branch" }, function(res)
      if res.timedOut then
        finish(done, { ok = false, lines = { "git status timed out" } })
        return
      end
      local lines = Context.splitLines(res.stdout)
      if #lines == 0 then lines = { "Working tree clean" } end
      finish(done, { ok = res.exitCode == 0, lines = lines })
    end, 8000)
    return
  end

  if id == "test.run" then
    -- PRODUCT.md §4: `tests` resolves to "Run tests for this file", risk level
    -- `local` (runs immediately). The runner is detected from the project, not
    -- guessed: no recognised marker means a named reason, never a random
    -- command.
    local runner, reason = TestRunner.detect(project, noctalia.fileExists)
    if runner == nil then
      finish(done, { ok = false, lines = { reason } })
      return
    end
    -- A test suite is the one command here that is expected to take minutes, so
    -- it gets the long timeout; the result names the runner, not the raw argv.
    runLines(runner.argv, {
      timeout = 300000,
      label = runner.label,
      emptyOk = runner.label .. ": passed",
      emptyFail = runner.label .. ": failed",
    }, done)
    return
  end

  if id == "git.diff" then
    runLines({ "git", "-C", project, "diff" },
      { timeout = 12000, label = "git diff", emptyOk = "No unstaged changes" }, done)
    return
  end

  if id == "git.log" then
    runLines({ "git", "-C", project, "log", "--oneline", "-20", "--decorate" },
      { timeout = 8000, label = "git log", emptyOk = "No commits yet" }, done)
    return
  end

  if id == "git.branches" then
    runLines({ "git", "-C", project, "branch", "--sort=-committerdate" },
      { timeout = 8000, label = "git branches", emptyOk = "No branches" }, done)
    return
  end

  if id == "git.open-remote" then
    noctalia.runAsync({ "git", "-C", project, "remote", "get-url", "origin" }, function(res)
      local remote = Context.normalizeRemote(Context.trim(res.stdout))
      if remote == nil then
        finish(done, { ok = false, lines = { "No origin remote in this project" } })
        return
      end
      local launched = noctalia.runAsync({ "xdg-open", remote })
      finish(done, { ok = launched == true, lines = { remote } })
    end, 4000)
    return
  end

  if id == "git.push" then
    noctalia.runAsync({ "git", "-C", project, "push" }, function(res)
      local lines = Context.splitLines(res.stdout)
      for _, line in ipairs(Context.splitLines(res.stderr)) do
        lines[#lines + 1] = line
      end
      if #lines == 0 then
        lines = { res.exitCode == 0 and "Pushed" or "Push failed" }
      end
      finish(done, { ok = res.exitCode == 0, lines = lines })
    end, 60000)
    return
  end

  if id == "url.open" then
    runDetached({ "xdg-open", url }, done, "Opening URL")
    return
  end

  if id == "url.copy" then
    copyText(url, done)
    return
  end

  if id == "terminal.open-project" then
    local command = "cd " .. Context.shellQuote(project) .. " && exec ${SHELL:-bash}"
    local launched = noctalia.runInTerminal(command)
    finish(done, { ok = launched == true, lines = { project } })
    return
  end

  if id == "terminal.open" then
    local launched = noctalia.runInTerminal("exec ${SHELL:-bash}")
    finish(done, { ok = launched == true, lines = { "Opened terminal" } })
    return
  end

  if id == "inbox.capture" then
    local limit = 50
    if noctalia.getConfig then
      limit = math.max(1, math.min(200, noctalia.getConfig("inbox_limit") or 50))
    end
    local item = Inbox.item(snap)
    local inbox = Inbox.push(Store.loadInbox(), item, limit)
    local saved = Store.saveInbox(inbox)
    finish(done, {
      ok = saved == true,
      lines = { "Captured to Inbox", Inbox.label(item) },
      undo = function()
        Store.saveInbox(Inbox.remove(Store.loadInbox(), item.id))
      end,
    })
    return
  end

  if def.pack then
    runCommand(def.command, done)
    return
  end

  if id == "agent.explain" or id == "agent.send" then
    -- Task Handoff: the preview already showed the exact payload. Running the
    -- action copies that payload first - the clipboard is the default provider
    -- and the safety net for the others. `service.sendHandoff` then hands the
    -- same payload to a configured `command`/`http` provider (lib/provider.luau);
    -- this module never sends anything itself.
    local text = M.handoff(def, snap)
    local previous = noctalia.clipboardText()
    local ok = noctalia.copyToClipboard(text, "text/plain")
    local undo = nil
    if previous ~= nil then
      undo = function()
        noctalia.copyToClipboard(previous, "text/plain")
      end
    end
    finish(done, {
      ok = ok == true,
      lines = ok == true
        and { "Task Handoff copied", "Paste it into your agent" }
        or { "Could not copy the Task Handoff" },
      undo = undo,
    })
    return
  end

  finish(done, { ok = false, lines = { "Action has no implementation: " .. tostring(id) } })
end

-- Workflow step execution lives here so the UI never runs side effects.
function M.runWorkflowStep(step, snap, done)
  local project = Context.available(snap.fields.project)
    and tostring(snap.fields.project.value) or nil

  if step.kind == "command" then
    runCommand(step.command, done)
    return
  end

  if step.kind == "inbox-capture" then
    M.execute("inbox.capture", snap, done)
    return
  end

  if project == nil then
    finish(done, { ok = false, lines = { "No project in this snapshot" }, message = "No project context" })
    return
  end

  if step.kind == "git-status" then
    noctalia.runAsync({ "git", "-C", project, "status", "--short", "--branch" }, function(res)
      local lines = Context.splitLines(res.stdout)
      if res.exitCode ~= 0 then
        -- Never claim a clean tree when git itself failed.
        lines = Context.splitLines(res.stderr)
        if #lines == 0 then lines = { "git status failed" } end
      elseif #lines == 0 then
        lines = { "Working tree clean" }
      end
      finish(done, { ok = res.exitCode == 0, lines = lines })
    end, 8000)
    return
  end

  if step.kind == "git-diff-stat" then
    noctalia.runAsync({ "git", "-C", project, "diff", "--stat" }, function(res)
      local lines = Context.splitLines(res.stdout)
      if res.exitCode ~= 0 then
        lines = Context.splitLines(res.stderr)
        if #lines == 0 then lines = { "git diff failed" } end
      elseif #lines == 0 then
        lines = { "No unstaged changes" }
      end
      finish(done, { ok = res.exitCode == 0, lines = lines })
    end, 8000)
    return
  end

  if step.kind == "git-diff" then
    noctalia.runAsync({ "git", "-C", project, "diff" }, function(res)
      local lines = Context.splitLines(res.stdout)
      if res.exitCode ~= 0 then
        lines = Context.splitLines(res.stderr)
        if #lines == 0 then lines = { "git diff failed" } end
      elseif #lines == 0 then
        lines = { "No unstaged changes" }
      elseif #lines > 60 then
        local capped = {}
        for index = 1, 60 do capped[index] = lines[index] end
        capped[#capped + 1] = "… " .. tostring(#lines - 60) .. " more lines"
        lines = capped
      end
      finish(done, { ok = res.exitCode == 0, lines = lines })
    end, 12000)
    return
  end

  finish(done, { ok = false, lines = {}, message = "Unknown workflow step" })
end

return M
