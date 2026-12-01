--!nonstrict
-- Contextual Launcher - headless service.
--
-- The only entry that touches the compositor, clipboard, processes, storage,
-- and execution. UI entries read published state and send commands.

local Context = require("./lib/context.luau")
local Compositor = require("./lib/compositor.luau")
local Actions = require("./lib/actions.luau")
local Store = require("./lib/store.luau")
local Score = require("./lib/score.luau")
local Enrich = require("./lib/enrich.luau")
local History = require("./lib/history.luau")
local Inbox = require("./lib/inbox.luau")
local Workflow = require("./lib/workflow.luau")
local Memory = require("./lib/memory.luau")
local Packs = require("./lib/packs.luau")
local Provider = require("./lib/provider.luau")

local PANEL_ID = "ModernByte/contextual-launcher:palette"

local SESSION = "contextual/session"
local ACTIONS = "contextual/actions"
local RUN = "contextual/run"
local STATUS = "contextual/status"
local LIVE = "contextual/live"
local INBOX = "contextual/inbox"
local COMMAND = "contextual/command"

local settings = {
  quick_limit = 5,
  enable_clipboard = true,
  debug = false,
  history_limit = 20,
  agent_configured = false,
  -- Provider preferences are read from plugin.toml, never from a snapshot
  -- (DATA-CONTRACTS "Integration API"). The default is the clipboard backend.
  provider = Provider.normalize(nil),
}

local function readSettings()
  settings.quick_limit = math.max(1, math.min(5, noctalia.getConfig("quick_limit") or 5))
  settings.enable_clipboard = noctalia.getConfig("enable_clipboard") ~= false
  settings.debug = noctalia.getConfig("debug") == true
  settings.history_limit = math.max(1, math.min(50, noctalia.getConfig("history_limit") or 20))
  settings.agent_configured = noctalia.getConfig("agent_configured") == true

  local decode = nil
  if noctalia.json and noctalia.json.decode then decode = noctalia.json.decode end
  settings.provider = Provider.normalize({
    kind = noctalia.getConfig("agent_provider"),
    command = noctalia.getConfig("agent_command"),
    endpoint = noctalia.getConfig("agent_endpoint"),
    headers = noctalia.getConfig("agent_headers"),
  }, decode)
  if settings.provider.reason then
    -- Never silent: an unusable provider falls back to the clipboard and says
    -- why in the log, while the result line repeats it to the user.
    noctalia.log("contextual: agent provider: " .. tostring(settings.provider.reason))
  end
end

readSettings()
noctalia.setUpdateInterval(1000)

local seq = 0
local lastCommandNonce = nil

local live = {
  fields = Context.emptyFields(),
  derived = Context.deriveFlags(nil),
  updatedAt = 0,
}
local liveKey = nil
local enrichAt = 0
local enrichCache = Enrich.newCache()

local comp = Compositor.newState()
local compositorName = "unknown"
local subId = nil

local session = nil
local pendingRun = nil
local lastUndo = nil
local workflow = nil

local pins = Store.loadPins()
local lockedPref = Store.loadLocked()
local history = Store.loadHistory()
local memory = Memory.sanitize(Store.loadMemory())

local function nextSeq()
  seq = seq + 1
  return seq
end

local function log(message)
  if settings.debug then
    noctalia.log("contextual: " .. tostring(message))
  end
end

-- Local Action Packs (M4): packs.json in the plugin data dir. Pure validation
-- lives in lib/packs.luau; this is the only writer that registers the result.
local packs = {}
local function reloadPacks()
  local sanitized = Packs.sanitize(Store.loadPacks())
  local actions = Actions.registerPacks(Packs.actions(sanitized))
  local workflows = Workflow.registerPacks(Packs.workflows(sanitized))
  packs = sanitized
  local summary = Packs.summary(packs)
  log(string.format("packs: %d packs, %d actions, %d workflows",
    summary.packs, summary.actions, summary.workflows))
  return {
    ok = true,
    lines = {
      string.format("%d pack(s) loaded", summary.packs),
      string.format("%d action(s), %d workflow(s) registered", actions, workflows),
    },
  }
end

reloadPacks()

local function publishStatus(state, reason)
  noctalia.state.set(STATUS, { seq = nextSeq(), state = state, reason = reason })
end

local function publishRun(run)
  run.seq = nextSeq()
  noctalia.state.set(RUN, run)
end

local function formatInboxItem(item)
  return {
    id = item.id,
    takenAt = item.takenAt,
    time = noctalia.formatTime("%H:%M", math.floor((tonumber(item.takenAt) or 0) / 1000)),
    label = Inbox.label(item),
    application = item.application,
    project = item.project,
    file = item.file,
    url = item.url,
  }
end

local function publishInbox()
  local items = {}
  for _, item in ipairs(Store.loadInbox()) do
    items[#items + 1] = formatInboxItem(item)
  end
  noctalia.state.set(INBOX, { seq = nextSeq(), items = items })
end

local function inboxRemove(id)
  Store.saveInbox(Inbox.remove(Store.loadInbox(), id))
  publishInbox()
end

local function inboxClear()
  Store.clearInbox()
  publishInbox()
end

local function inboxOpen(id)
  local item = Inbox.find(Store.loadInbox(), id)
  if item == nil then return end
  if item.url and item.url ~= "" then
    noctalia.runAsync({ "xdg-open", item.url })
  elseif item.file and item.file ~= "" and noctalia.fileExists(item.file) then
    noctalia.openPath(item.file)
  elseif item.project and item.project ~= "" and noctalia.fileExists(item.project) then
    noctalia.openPath(item.project)
  end
end

local function publishLive()
  noctalia.state.set(LIVE, {
    seq = nextSeq(),
    takenAt = live.updatedAt,
    header = Context.header({ fields = live.fields, derived = live.derived }),
    fields = live.fields,
    derived = live.derived,
  })
end

-- Forward declarations: the command watcher below refers to all of these.
local summon, dismiss, refreshSnapshot, lockSnapshot, unlockSnapshot
local executeAction, confirmRun, cancelRun, undoRun, togglePin, rememberRun
local publishSession, publishActions

-- A situation is recorded once per project/file/url group; re-summoning the
-- same situation refreshes the head instead of pushing a duplicate. The diff is
-- computed against the previous situation in the same group (PRODUCT.md §3).
local function rememberSnapshot(snap)
  if snap.locked then return nil end
  local record = History.record(snap)
  if History.key(record) == "global" then return nil end
  local previous = History.previous(history, record)
  history = History.push(history, record, settings.history_limit)
  Store.saveHistory(history)
  return History.diff(previous, record)
end

local function clearHistory()
  history = {}
  Store.clearHistory()
  log("history cleared")
end

-- Recent situations in the same project/file/url group, newest first, for the
-- Context Mode history section. Formatted in the service so the view stays a
-- pure reader of state.
local function historyFor(snap)
  if snap == nil then return {} end
  local key = History.keyForSnapshot(snap)
  if key == "global" then return {} end

  local out = {}
  for _, item in ipairs(history) do
    if History.key(item) == key then
      out[#out + 1] = {
        id = item.id,
        takenAt = item.takenAt,
        time = noctalia.formatTime("%H:%M", math.floor((tonumber(item.takenAt) or 0) / 1000)),
        label = History.label(item),
      }
      if #out >= 8 then break end
    end
  end
  return out
end

-- Timeline jump-back: make a past situation the frozen session snapshot. The
-- stored snapshot has no clipboard text or selection, so a restore cannot
-- resurrect a secret. It is locked for this session; the next summon returns to
-- live context.
local function restoreSituation(situationId)
  local record = History.find(history, situationId)
  if record == nil or type(record.snapshot) ~= "table" then
    publishRun({
      mode = "error",
      title = "Situation unavailable",
      lines = { "That situation is no longer in history." },
    })
    return
  end

  local snap = Context.deepCopySnapshot(record.snapshot)
  snap.locked = true
  local valid, reason = validateLocked(snap)

  session = {
    snapshot = snap,
    status = valid and "ready" or "stale",
    invalidReason = (not valid) and reason or nil,
    diff = nil,
    restored = true,
  }
  pendingRun = nil
  lastUndo = nil
  publishSession()
  publishActions()
  publishRun({ mode = "idle" })
end

local function applyCompositorContext()
  local win = Compositor.focusedWindow(comp)
  local ws = Compositor.focusedWorkspace(comp)
  local fields = Context.emptyFields()

  local class = win and win.app_id or nil
  local title = win and win.title or nil
  local pid = win and win.pid or nil

  if win then
    fields.application = Context.field(
      Context.appDisplayName(class), "compositor", "verified", "focused window"
    )
    fields["class"] = Context.field(class, "compositor", "verified", "focused window")
    fields.title = Context.field(title, "compositor", "verified", "focused window")
    if pid ~= nil then
      fields.pid = Context.field(pid, "compositor", "verified", "focused window")
    end
  end

  if ws then
    local name = ws.name or ("workspace " .. tostring(ws.idx or ws.id or "?"))
    fields.workspace = Context.field(name, "compositor", "verified", "focused workspace")
  end

  local output = noctalia.focusedOutputName() or (ws and ws.output) or nil
  if output then
    fields.output = Context.field(output, "compositor", "verified", "focused output")
  end

  if settings.enable_clipboard then
    local text = noctalia.clipboardText()
    if text and text ~= "" then
      fields.clipboardText = Context.field(text, "clipboard", "verified", "clipboard")
    end
  end

  if Context.available(fields.clipboardText) and Context.isUrl(fields.clipboardText.value) then
    fields.url = Context.field(fields.clipboardText.value, "clipboard", "inferred", "clipboard")
  end

  live.fields = fields
  live.derived = Context.deriveFlags(class)
  live.updatedAt = noctalia.nowMs()

  local key = tostring(class or "") .. "|" .. tostring(pid or "") .. "|" .. tostring(title or "")
  if key ~= liveKey then
    liveKey = key
    enrichAt = noctalia.nowMs() + 300
  end

  publishLive()
end

local function startCompositor()
  local name = "unknown"
  if noctalia.compositor and noctalia.compositor.name then
    local ok, detected = pcall(noctalia.compositor.name)
    if ok and detected then name = detected end
  end
  compositorName = name

  local options = nil
  if name == "umbriel" then
    options = { events = { "windows", "workspaces", "outputs" } }
  end

  local ok, id = pcall(noctalia.compositor.subscribe, options, function(event, data)
    if event == "error" then
      publishStatus("degraded", "compositor: " .. tostring(data))
      return
    end
    if event == "reset" then
      Compositor.reset(comp)
      publishStatus("degraded", "compositor stream reset")
      return
    end
    if Compositor.handle(comp, compositorName, event, data) then
      applyCompositorContext()
      publishStatus("healthy", nil)
    end
  end)

  if ok and id ~= nil then
    subId = id
    publishStatus("healthy", nil)
  else
    publishStatus("degraded", "no compositor event stream on " .. tostring(name))
  end
end

publishSession = function()
  if session == nil then
    noctalia.state.set(SESSION, nil)
    return
  end
  local snap = session.snapshot
  noctalia.state.set(SESSION, {
    seq = nextSeq(),
    snapshotId = snap.id,
    takenAt = snap.takenAt,
    status = session.status,
    locked = snap.locked,
    invalidReason = session.invalidReason,
    header = Context.header(snap),
    fields = snap.fields,
    derived = snap.derived,
    diff = session.diff,
    history = historyFor(snap),
    restored = session.restored,
    agentConfigured = settings.agent_configured,
  })
end

publishActions = function()
  if session == nil then
    noctalia.state.set(ACTIONS, nil)
    return
  end

  local candidates = Score.candidates(session.snapshot, pins, memory)

  -- Show only the lock action that applies to the current lock state.
  local filtered = {}
  for _, candidate in ipairs(candidates) do
    local hidden = (candidate.actionId == "context.lock" and session.snapshot.locked)
      or (candidate.actionId == "context.unlock" and not session.snapshot.locked)
    if not hidden then filtered[#filtered + 1] = candidate end
  end
  candidates = filtered

  if session.status == "stale" then
    local universal = {}
    for _, candidate in ipairs(candidates) do
      local def = Actions.get(candidate.actionId)
      if def and #(def.requiredContext or {}) == 0 then
        universal[#universal + 1] = candidate
      end
    end
    candidates = universal
  end

  noctalia.state.set(ACTIONS, {
    seq = nextSeq(),
    snapshotId = session.snapshot.id,
    quick = Score.quick(candidates, settings.quick_limit),
    all = candidates,
  })
end

summon = function()
  local snap
  local status = "loading"
  local invalidReason = nil

  if lockedPref and lockedPref.snapshot then
    snap = Context.deepCopySnapshot(lockedPref.snapshot)
    snap.locked = true
    local valid, reason = Context.validateLocked(snap)
    if valid then
      status = "ready"
    else
      status = "stale"
      invalidReason = reason
    end
  else
    snap = {
      id = "snap-" .. tostring(noctalia.nowMs()) .. "-" .. tostring(nextSeq()),
      takenAt = noctalia.nowMs(),
      locked = false,
      fields = Context.deepCopyFields(live.fields),
      derived = Context.deepCopyFlags(live.derived),
    }
  end

  session = { snapshot = snap, status = status, invalidReason = invalidReason }
  pendingRun = nil
  lastUndo = nil
  workflow = nil

  publishSession()
  publishActions()
  publishRun({ mode = "idle" })

  if status == "loading" then
    Enrich.enrich(snap.fields, enrichCache, function()
      if session == nil or session.snapshot.id ~= snap.id then return end
      session.status = Context.hasContext(snap) and "ready" or "no-context"
      session.diff = rememberSnapshot(snap)
      publishSession()
      publishActions()
    end)
  end
end

dismiss = function()
  session = nil
  pendingRun = nil
  lastUndo = nil
  workflow = nil
  noctalia.state.set(SESSION, nil)
  noctalia.state.set(ACTIONS, nil)
  publishRun({ mode = "idle" })
end

refreshSnapshot = function()
  if session == nil then
    -- The service was restarted mid-session (or the panel opened early).
    -- Rebuild a session from live context instead of leaving the UI stuck.
    summon()
    return
  end

  if session.snapshot.locked then
    local valid, reason = Context.validateLocked(session.snapshot)
    if valid then
      session.status = "ready"
      session.invalidReason = nil
    else
      session.status = "stale"
      session.invalidReason = reason
    end
    publishSession()
    publishActions()
    return
  end

  local snap = {
    id = "snap-" .. tostring(noctalia.nowMs()) .. "-" .. tostring(nextSeq()),
    takenAt = noctalia.nowMs(),
    locked = false,
    fields = Context.deepCopyFields(live.fields),
    derived = Context.deepCopyFlags(live.derived),
  }

  session = { snapshot = snap, status = "loading", invalidReason = nil }
  pendingRun = nil
  workflow = nil
  publishSession()
  publishActions()

  Enrich.enrich(snap.fields, enrichCache, function()
    if session == nil or session.snapshot.id ~= snap.id then return end
    session.status = Context.hasContext(snap) and "ready" or "no-context"
    session.diff = rememberSnapshot(snap)
    publishSession()
    publishActions()
  end)
end

-- Replace the snapshot object but keep the very same `fields` table, so
-- `contextual/session.fields` and `session.snapshot.fields` stay one view and
-- toggling the lock never rewrites the context.
local function setLocked(locked)
  session.snapshot = Context.withLocked(session.snapshot, locked)
end

lockSnapshot = function()
  if session == nil then return end
  -- The lock is a preference, not a new context (UX-SPEC: "Lock writes a
  -- persistent preference; it does not rewrite the current session snapshot
  -- mid-flight"). So the preference is sanitized before it is stored, and the
  -- live session only gets the flag.
  local pref = Store.sanitizeLocked({
    snapshot = session.snapshot,
    lockedAt = noctalia.nowMs(),
    valid = session.status ~= "stale",
    invalidReason = session.invalidReason,
  })
  if pref == nil then return end
  lockedPref = pref
  Store.saveLocked(pref)
  setLocked(true)
  publishSession()
  publishActions()
end

unlockSnapshot = function()
  lockedPref = nil
  Store.clearLocked()
  if session ~= nil then
    setLocked(false)
  end
  publishSession()
  publishActions()
end

-- Task Handoff dispatch (DATA-CONTRACTS "Integration API") ------------------
-- `sendHandoff` is the only place that calls a provider. The order is
-- deliberate: the payload is copied to the clipboard first, which *is* the
-- clipboard backend and the safety net for every other backend. A configured
-- `command`/`http` provider then receives exactly the previewed payload through
-- `lib/provider.luau`; a failure is reported as "Kept on clipboard: ..." and the
-- payload is never silently dropped.
local function handoffPath()
  local ok, dir = pcall(noctalia.pluginDataDir)
  if not ok or type(dir) ~= "string" or dir == "" then return nil end
  -- Fixed name, replaced in place: the provider reads one declared payload and
  -- nothing else accumulates on disk.
  return dir .. "/handoff.md"
end

local function sendHandoff(def, snap, done)
  Actions.execute(def.id, snap, function(copied)
    if copied.ok ~= true then
      done(copied)
      return
    end

    local provider = settings.provider or Provider.normalize(nil)
    if provider.kind == "clipboard" then
      -- An unset provider is the default and needs no explanation; a rejected
      -- configuration is named in the result instead of failing silently.
      if provider.reason ~= nil and provider.requested ~= nil then
        local lines = {}
        for _, line in ipairs(copied.lines or {}) do lines[#lines + 1] = line end
        lines[#lines + 1] = "Kept on clipboard: " .. tostring(provider.reason)
        copied.lines = lines
      end
      done(copied)
      return
    end

    local path = handoffPath()
    local text = Actions.handoff(def, snap)
    if path == nil or Provider.writePayload(path, text) ~= true then
      done({
        ok = false,
        lines = { "Kept on clipboard: could not write the payload file" },
        message = "Could not write the handoff payload",
        undo = copied.undo,
      })
      return
    end

    Provider.dispatch(provider, path, noctalia.runAsync, function(result)
      done({
        ok = result.ok,
        lines = { result.message },
        message = result.ok and nil or result.message,
        undo = copied.undo,
      })
    end)
  end)
end

-- The action router: agent actions go through the provider path, everything
-- else keeps the existing execution contract.
local function runAction(def, snap, done)
  if Provider.routes(def) == "handoff" then
    sendHandoff(def, snap, done)
  else
    Actions.execute(def.id, snap, done)
  end
end

local function runNow(def, snap, runId)
  if def.id == "context.refresh" then
    refreshSnapshot()
    publishRun({ mode = "idle" })
    return
  end
  if def.id == "context.lock" then
    lockSnapshot()
    publishRun({ mode = "idle" })
    return
  end
  if def.id == "context.unlock" then
    unlockSnapshot()
    publishRun({ mode = "idle" })
    return
  end
  if def.id == "memory.reset" then
    memory = Memory.empty()
    Store.clearMemory()
    publishActions()
    publishRun({
      mode = "result",
      runId = runId,
      actionId = def.id,
      title = def.label,
      ok = true,
      lines = { "Action memory cleared" },
      canUndo = false,
    })
    return
  end
  if def.id == "packs.reload" then
    local result = reloadPacks()
    publishActions()
    publishRun({
      mode = "result",
      runId = runId,
      actionId = def.id,
      title = def.label,
      ok = result.ok,
      lines = result.lines,
      canUndo = false,
    })
    return
  end

  publishRun({
    mode = "running",
    runId = runId,
    actionId = def.id,
    title = def.label,
  })

  runAction(def, snap, function(result)
    if result.ok then
      lastUndo = result.undo
      rememberRun(def.id, snap)
      publishRun({
        mode = "result",
        runId = runId,
        actionId = def.id,
        title = def.label,
        ok = true,
        lines = result.lines or {},
        canUndo = result.undo ~= nil,
      })
    else
      -- A failed send may still have copied the payload first, so an existing
      -- undo (restore the previous clipboard) is kept rather than hidden.
      if result.undo ~= nil then lastUndo = result.undo end
      publishRun({
        mode = "error",
        runId = runId,
        actionId = def.id,
        title = def.label,
        lines = result.lines or {},
        message = result.message,
        canUndo = result.undo ~= nil,
      })
    end
    publishInbox()
  end)
end

-- Action Memory is recorded only for actions that actually ran and succeeded.
-- It never records meta commands, and it never stores payloads.
rememberRun = function(actionId, snap)
  if not Memory.trackable(actionId) then return end
  memory = Memory.record(memory, snap, actionId, noctalia.nowMs())
  if not Store.saveMemory(memory) then
    log("could not persist action memory")
  end
  publishActions()
end

executeAction = function(actionId, snapshotId, forcePreview)
  if session == nil then
    publishRun({
      mode = "error",
      actionId = actionId,
      title = "Context not ready",
      lines = { "Press Ctrl+R or reopen the palette to take a snapshot." },
    })
    return
  end
  if snapshotId ~= session.snapshot.id then
    publishRun({
      mode = "error",
      actionId = actionId,
      title = "Context changed",
      lines = { "This action was bound to an older snapshot. Refresh and try again." },
    })
    return
  end

  local def = Actions.get(actionId)
  if def == nil then
    publishRun({ mode = "error", actionId = actionId, title = "Unknown action", lines = {} })
    return
  end

  if session.status == "stale" and #(def.requiredContext or {}) > 0 then
    publishRun({
      mode = "error",
      actionId = actionId,
      title = def.label,
      lines = { session.invalidReason or "The locked context is no longer valid." },
    })
    return
  end

  local missing = nil
  for _, name in ipairs(def.requiredContext or {}) do
    if not Context.available(session.snapshot.fields[name]) then
      missing = name
      break
    end
  end
  if missing ~= nil then
    publishRun({
      mode = "error",
      actionId = actionId,
      title = def.label,
      lines = { "Missing context: " .. missing },
    })
    return
  end

  local runId = "run-" .. tostring(noctalia.nowMs()) .. "-" .. tostring(nextSeq())

  if Actions.needsPreview(def, forcePreview) then
    local preview = Actions.preview(def, session.snapshot)
    pendingRun = { runId = runId, actionId = def.id, def = def, snap = session.snapshot }
    publishRun({
      mode = "preview",
      runId = runId,
      actionId = def.id,
      title = preview.title,
      riskLevel = preview.riskLevel,
      lines = preview.lines,
      included = preview.included,
      excluded = preview.excluded,
      supportsUndo = preview.supportsUndo,
      confirmLabel = preview.confirmLabel,
    })
    return
  end

  runNow(def, session.snapshot, runId)
end

-- Workflow engine -----------------------------------------------------------
-- Built-in workflows run step by step. A risk-gated step stops for an explicit
-- confirmation before crossing Modify/External/Critical. Cancel stops before
-- the next step; retry re-runs only the failed step.

local finalizeWorkflow, runNextWorkflowStep

local function workflowPayload(mode)
  local steps = {}
  for _, step in ipairs(workflow.steps) do
    steps[#steps + 1] = {
      id = step.id,
      label = step.label,
      riskLevel = step.riskLevel,
      status = step.status,
      lines = step.lines,
      error = step.error,
    }
  end
  local current = Workflow.current(workflow)
  return {
    mode = mode,
    runId = workflow.runId,
    workflowId = workflow.workflowId,
    title = workflow.title,
    stepIndex = workflow.stepIndex,
    stepCount = #workflow.steps,
    steps = steps,
    finished = workflow.finished == true,
    cancelled = workflow.cancelled == true,
    canRetry = current ~= nil and current.status == "failed",
    pendingStep = (mode == "workflow-preview" and current ~= nil) and {
      id = current.id,
      label = current.label,
      riskLevel = current.riskLevel,
    } or nil,
  }
end

local function publishWorkflow(mode)
  publishRun(workflowPayload(mode))
end

finalizeWorkflow = function(cancelled)
  if workflow == nil then return end
  if cancelled then
    -- Cancel stops before the next step; completed steps are reported as they
    -- actually finished, never rolled back (UX-SPEC "Workflow run").
    for _, step in ipairs(workflow.steps) do
      if step.status == "pending" then step.status = "cancelled" end
    end
    workflow.cancelled = true
  end
  workflow.finished = true
  publishWorkflow("workflow")
  workflow = nil
end

local function executeWorkflowStep(step)
  step.status = "running"
  publishWorkflow("workflow")
  local runId = workflow.runId
  Actions.runWorkflowStep(step, workflow.snapshot, function(result)
    -- A newer workflow (or a dismissed session) owns the state now.
    if workflow == nil or workflow.runId ~= runId then return end
    step.lines = result.lines or {}
    if workflow.cancelled then
      step.status = "cancelled"
      finalizeWorkflow(true)
      return
    end
    if result.ok then
      step.status = "done"
      workflow.stepIndex = workflow.stepIndex + 1
      runNextWorkflowStep()
    else
      step.status = "failed"
      step.error = result.message
      publishWorkflow("workflow")
    end
  end)
end

runNextWorkflowStep = function()
  if workflow == nil then return end
  local step = Workflow.current(workflow)
  if step == nil then
    finalizeWorkflow(false)
    return
  end
  if Workflow.isRiskGated(step) and not step.confirmed then
    publishWorkflow("workflow-preview")
    return
  end
  executeWorkflowStep(step)
end

local function startWorkflow(workflowId, snapshotId)
  if session == nil then
    publishRun({
      mode = "error",
      title = "Context not ready",
      lines = { "Reopen the palette and try again." },
    })
    return
  end
  if snapshotId ~= session.snapshot.id then
    publishRun({
      mode = "error",
      title = "Context changed",
      lines = { "Refresh and try again." },
    })
    return
  end
  local def = Workflow.get(workflowId)
  if def == nil then
    publishRun({ mode = "error", title = "Unknown workflow", lines = {} })
    return
  end
  for _, name in ipairs(def.requiredContext or {}) do
    if not Context.available(session.snapshot.fields[name]) then
      publishRun({
        mode = "error",
        title = def.label,
        lines = { "Missing context: " .. name },
      })
      return
    end
  end

  workflow = Workflow.newRun(
    def,
    session.snapshot.id,
    "wf-" .. tostring(noctalia.nowMs()) .. "-" .. tostring(nextSeq())
  )
  workflow.snapshot = session.snapshot
  pendingRun = nil
  runNextWorkflowStep()
end

local function confirmWorkflowStep(runId)
  if workflow == nil then return end
  if runId ~= nil and workflow.runId ~= runId then return end
  local step = Workflow.current(workflow)
  if step == nil or not Workflow.isRiskGated(step) then return end
  step.confirmed = true
  executeWorkflowStep(step)
end

local function cancelWorkflow(runId)
  if workflow == nil then return end
  if runId ~= nil and workflow.runId ~= runId then return end
  local step = Workflow.current(workflow)
  if step ~= nil and step.status == "running" then
    workflow.cancelled = true
  else
    finalizeWorkflow(true)
  end
end

local function retryWorkflowStep(runId)
  if workflow == nil then return end
  if runId ~= nil and workflow.runId ~= runId then return end
  local step = Workflow.current(workflow)
  if step == nil or step.status ~= "failed" then return end
  step.status = "pending"
  step.error = nil
  executeWorkflowStep(step)
end

confirmRun = function(runId)
  if pendingRun == nil or pendingRun.runId ~= runId then return end
  local pending = pendingRun
  pendingRun = nil
  runNow(pending.def, pending.snap, pending.runId)
end

cancelRun = function()
  pendingRun = nil
  publishRun({ mode = "idle" })
end

undoRun = function(runId)
  if lastUndo == nil then
    publishRun({ mode = "idle" })
    return
  end
  lastUndo()
  lastUndo = nil
  publishRun({
    mode = "result",
    runId = runId,
    title = "Undo",
    ok = true,
    lines = { "Restored the previous state." },
    canUndo = false,
  })
  publishInbox()
end

togglePin = function(actionId)
  if pins[actionId] ~= nil then
    pins[actionId] = nil
  else
    local used = {}
    for _, slot in pairs(pins) do used[slot] = true end
    local free = nil
    for slot = 1, 5 do
      if not used[slot] then free = slot; break end
    end
    if free == nil then
      log("pin slots are full")
      return
    end
    pins[actionId] = free
  end
  Store.savePins(pins)
  publishActions()
end

local function refreshLive()
  enrichAt = 0
  local fields = live.fields
  Enrich.enrich(fields, enrichCache, function()
    if live.fields == fields then
      live.updatedAt = noctalia.nowMs()
      publishLive()
    end
  end)
end

-- Command channel: UI writes intents here; only the service acts on them.
noctalia.state.watch(COMMAND, function(cmd)
  if type(cmd) ~= "table" then return end
  if cmd.nonce ~= nil then
    if cmd.nonce == lastCommandNonce then return end
    lastCommandNonce = cmd.nonce
  end

  local action = cmd.action
  if action == "summon" then
    summon()
  elseif action == "dismiss" then
    dismiss()
  elseif action == "refresh" then
    refreshSnapshot()
  elseif action == "lock" then
    lockSnapshot()
  elseif action == "unlock" then
    unlockSnapshot()
  elseif action == "execute" then
    executeAction(cmd.actionId, cmd.snapshotId, cmd.forcePreview)
  elseif action == "confirm" then
    confirmRun(cmd.runId)
  elseif action == "cancelRun" then
    cancelRun()
  elseif action == "undo" then
    undoRun(cmd.runId)
  elseif action == "clearRun" then
    workflow = nil
    publishRun({ mode = "idle" })
  elseif action == "pin" then
    togglePin(cmd.actionId)
  elseif action == "refreshLive" then
    refreshLive()
  elseif action == "clearHistory" then
    clearHistory()
  elseif action == "restoreSituation" then
    restoreSituation(cmd.situationId)
  elseif action == "inboxRefresh" then
    publishInbox()
  elseif action == "inboxOpen" then
    inboxOpen(cmd.id)
  elseif action == "inboxRemove" then
    inboxRemove(cmd.id)
  elseif action == "inboxClear" then
    inboxClear()
  elseif action == "workflow" then
    startWorkflow(cmd.workflowId, cmd.snapshotId)
  elseif action == "workflowConfirm" then
    confirmWorkflowStep(cmd.runId)
  elseif action == "workflowCancel" then
    cancelWorkflow(cmd.runId)
  elseif action == "workflowRetry" then
    retryWorkflowStep(cmd.runId)
  end
end)

function update()
  if enrichAt > 0 and noctalia.nowMs() >= enrichAt then
    enrichAt = 0
    local fields = live.fields
    Enrich.enrich(fields, enrichCache, function()
      if live.fields == fields then
        live.updatedAt = noctalia.nowMs()
        publishLive()
      end
    end)
  end
end

function onConfigChanged()
  readSettings()
  publishLive()
  publishActions()
end

function onEnable()
  refreshLive()
end

function onExit(_signal, reason)
  if subId ~= nil and noctalia.compositor and noctalia.compositor.unsubscribe then
    pcall(noctalia.compositor.unsubscribe, subId)
    subId = nil
  end
  log("exit " .. tostring(reason))
end

function onIpc(event, payload)
  if event == "summon" or event == "open" then
    noctalia.togglePanel(PANEL_ID)
  elseif event == "refresh" then
    refreshSnapshot()
  elseif event == "lock" then
    lockSnapshot()
  elseif event == "unlock" then
    unlockSnapshot()
  elseif event == "refreshLive" then
    refreshLive()
  elseif event == "clearHistory" then
    clearHistory()
  elseif event == "restoreSituation" and payload ~= nil and payload ~= "" then
    restoreSituation(payload)
  elseif event == "inboxRefresh" then
    publishInbox()
  elseif event == "inboxRemove" and payload ~= nil and payload ~= "" then
    inboxRemove(payload)
  elseif event == "inboxClear" then
    inboxClear()
  elseif event == "inboxPanel" then
    noctalia.togglePanel("ModernByte/contextual-launcher:inbox")
  elseif event == "workflow" and payload ~= nil and payload ~= "" and session ~= nil then
    startWorkflow(payload, session.snapshot.id)
  elseif event == "workflowConfirm" then
    confirmWorkflowStep(nil)
  elseif event == "workflowCancel" then
    cancelWorkflow(nil)
  elseif event == "workflowRetry" then
    retryWorkflowStep(nil)
  elseif event == "execute" and session ~= nil and payload ~= nil and payload ~= "" then
    executeAction(payload, session.snapshot.id)
  end
end

-- A service restart must not leave stale UI state behind. The panel keeps
-- rendering; the next summon (or Ctrl+R) builds a fresh session.
noctalia.state.set(SESSION, nil)
noctalia.state.set(ACTIONS, nil)
publishRun({ mode = "idle" })
publishInbox()

startCompositor()
applyCompositorContext()