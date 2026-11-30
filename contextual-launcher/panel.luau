--!nonstrict
-- Contextual Launcher - the one overlay, rendered as a Noctalia panel.
--
-- Pure UI: renders service state and writes intents to contextual/command.
-- It never touches the compositor, processes, clipboard, or the network.

local Search = require("./lib/search.luau")
local Intent = require("./lib/intent.luau")
local Actions = require("./lib/actions.luau")
local View = require("./lib/view.luau")

local SESSION = "contextual/session"
local ACTIONS = "contextual/actions"
local RUN = "contextual/run"
local STATUS = "contextual/status"
local COMMAND = "contextual/command"

local open = false
local mode = "quick" -- quick | command | context
local query = ""
local selected = 1
local inputEpoch = 0
local seq = 0
local lastActionsSnapshot = nil

local session = noctalia.state.get(SESSION)
local actions = noctalia.state.get(ACTIONS) or { quick = {}, all = {} }
local run = noctalia.state.get(RUN) or { mode = "idle" }
local status = noctalia.state.get(STATUS) or { state = "unknown" }

local function send(action, extra)
  seq = seq + 1
  local cmd = {
    action = action,
    seq = seq,
    nonce = tostring(noctalia.nowMs()) .. ":" .. tostring(seq),
  }
  if extra then
    for key, value in pairs(extra) do cmd[key] = value end
  end
  noctalia.state.set(COMMAND, cmd)
end

local function visible()
  if run.mode ~= "idle" then return {} end
  if mode == "context" then return {} end

  local base
  if mode == "command" then
    base = actions.all or {}
    if query ~= "" then
      -- Intent search (M3): a phrase can promote a workflow/action, but it only
      -- reorders the list - the user still presses Enter.
      base = Search.filter(base, query, Intent.boostFor(query, base))
    end
  else
    base = actions.quick or {}
  end

  -- Hide agent actions when no agent is configured (PRODUCT.md §9,
  -- UX-SPEC: agent rows hidden when no agent is configured).
  if session and session.agentConfigured ~= true then
    local filtered = {}
    for _, c in ipairs(base) do
      local def = Actions.get(c.actionId)
      if not (def and def.category == "agent") then
        filtered[#filtered + 1] = c
      end
    end
    base = filtered
  end

  return base
end

local function clampSelected()
  local list = visible()
  if selected < 1 then selected = 1 end
  if selected > #list then selected = #list end
  if selected < 1 then selected = 1 end
end

local function activateCandidate(candidate)
  if candidate == nil or session == nil then return end
  if candidate.kind == "workflow" then
    send("workflow", {
      workflowId = candidate.actionId,
      snapshotId = session.snapshotId,
    })
    return
  end
  send("execute", {
    actionId = candidate.actionId,
    snapshotId = session.snapshotId,
  })
end

local function activate(index)
  activateCandidate(visible()[index])
end

local function rerender()
  if not open then return end
  panel.render(View.build({
    session = session,
    actions = actions,
    run = run,
    status = status,
    mode = mode,
    query = query,
    selected = selected,
    inputEpoch = inputEpoch,
    list = visible(),
    onActivate = activate,
    onRefresh = function() send("refresh") end,
    onLockToggle = function()
      if session and session.locked then send("unlock") else send("lock") end
    end,
    onBack = function()
      mode = "quick"
      rerender()
    end,
    onConfirm = function(runId) send("confirm", { runId = runId }) end,
    onCancel = function() send("cancelRun") end,
    onClearRun = function() send("clearRun") end,
    onUndo = function(runId) send("undo", { runId = runId }) end,
    onClearHistory = function() send("clearHistory") end,
    onRestore = function(situationId) send("restoreSituation", { situationId = situationId }) end,
    onCaptureInbox = function()
      if session then
        send("execute", {
          actionId = "inbox.capture",
          snapshotId = session.snapshotId,
        })
      end
    end,
    onOpenInbox = function()
      noctalia.togglePanel("ModernByte/contextual-launcher:inbox")
    end,
    onStepConfirm = function(runId) send("workflowConfirm", { runId = runId }) end,
    onWorkflowCancel = function(runId) send("workflowCancel", { runId = runId }) end,
    onWorkflowRetry = function(runId) send("workflowRetry", { runId = runId }) end,
  }))
end

function onSearchChange(value)
  query = value or ""
  if query == "" then
    if mode ~= "context" then mode = "quick" end
  else
    mode = "command"
  end
  selected = 1
  rerender()
end

-- Defensive fallback: on this host a declared `Return` is captured and reaches
-- `onKey` even while the input is focused (only plain printable keys are typed
-- into the input). Hosts that deliver Enter as the input's `onSubmit` instead
-- run the same activation/confirmation logic through this handler.
function onSearchSubmit(_value)
  if run.mode == "preview" then
    if run.riskLevel ~= "critical" then
      send("confirm", { runId = run.runId })
    end
  elseif run.mode == "workflow-preview" then
    -- A critical step is confirmed with the primary button only.
    if (run.pendingStep and run.pendingStep.riskLevel) ~= "critical" then
      send("workflowConfirm", { runId = run.runId })
    end
  elseif run.mode == "workflow" then
    if run.finished then send("clearRun") end
  elseif run.mode == "result" or run.mode == "error" then
    send("clearRun")
  elseif run.mode == "idle" then
    activate(selected)
  end
end

function onKey(chord, pressed)
  if not pressed then return end

  if run.mode == "preview" or run.mode == "workflow-preview" then
    if chord == "Return" then
      if run.mode == "workflow-preview" then
        if (run.pendingStep and run.pendingStep.riskLevel) ~= "critical" then
          send("workflowConfirm", { runId = run.runId })
        end
      elseif run.riskLevel ~= "critical" then
        -- Critical actions require the primary button (UX-SPEC: preview and confirm).
        send("confirm", { runId = run.runId })
      end
    elseif chord == "Tab" or chord == "ctrl+k" then
      if run.mode == "workflow-preview" then
        send("workflowCancel", { runId = run.runId })
      else
        send("cancelRun")
      end
    end
    return
  end

  if run.mode == "running" then return end

  -- A workflow owns the overlay while it runs: the list is replaced by the step
  -- timeline, so activation chords must not fall through to candidates.
  if run.mode == "workflow" then
    if run.finished then
      if chord == "Return" or chord == "Tab" or chord == "ctrl+r" then send("clearRun") end
    elseif chord == "Tab" then
      send("workflowCancel", { runId = run.runId })
    end
    return
  end

  if run.mode == "result" or run.mode == "error" then
    if chord == "Return" or chord == "Tab" or chord == "ctrl+r" then
      send("clearRun")
    end
    return
  end

  if chord == "Up" then
    selected = math.max(1, selected - 1)
    rerender()
  elseif chord == "Down" then
    selected = math.min(#visible(), selected + 1)
    rerender()
  elseif chord == "Return" then
    activate(selected)
  elseif chord == "Tab" then
    mode = (mode == "context") and "quick" or "context"
    rerender()
  elseif chord == "ctrl+k" then
    mode = "command"
    query = ""
    inputEpoch = inputEpoch + 1
    selected = 1
    rerender()
  elseif chord == "ctrl+r" then
    send("refresh")
  elseif chord == "ctrl+Return" then
    -- Run with preview: safe/local actions get the same preview state as risk-
    -- gated ones, instead of executing immediately. A workflow is already
    -- risk-gated per step, so it starts the normal way.
    local candidate = visible()[selected]
    if candidate and session ~= nil then
      if candidate.kind == "workflow" then
        activateCandidate(candidate)
      else
        send("execute", {
          actionId = candidate.actionId,
          snapshotId = session.snapshotId,
          forcePreview = true,
        })
      end
    end
  elseif chord == "ctrl+l" then
    if session and session.locked then send("unlock") else send("lock") end
  elseif chord == "ctrl+p" then
    local candidate = visible()[selected]
    -- Pin slots address action definitions; a workflow id would never resolve.
    if candidate and candidate.kind ~= "workflow" then
      send("pin", { actionId = candidate.actionId })
    end
  else
    local slotText = chord:match("^ctrl%+(%d)$")
    if slotText then
      local slot = tonumber(slotText)
      for _, candidate in ipairs(actions.all or {}) do
        if candidate.pinned and candidate.stableShortcut == ("Ctrl+" .. tostring(slot)) then
          activateCandidate(candidate)
          return
        end
      end
    end
  end
end

function onOpen(_context)
  open = true
  mode = "quick"
  query = ""
  selected = 1
  inputEpoch = inputEpoch + 1

  session = noctalia.state.get(SESSION)
  actions = noctalia.state.get(ACTIONS) or { quick = {}, all = {} }
  run = noctalia.state.get(RUN) or { mode = "idle" }
  status = noctalia.state.get(STATUS) or { state = "unknown" }
  lastActionsSnapshot = actions.snapshotId

  send("summon")
  rerender()
end

function onClose()
  open = false
  send("dismiss")
end

noctalia.state.watch(SESSION, function(value)
  session = value
  if value == nil then
    actions = { quick = {}, all = {} }
  end
  rerender()
end)

noctalia.state.watch(ACTIONS, function(value)
  actions = value or { quick = {}, all = {} }
  if value and value.snapshotId ~= lastActionsSnapshot then
    lastActionsSnapshot = value.snapshotId
    selected = 1
    if run.mode ~= "idle" then run = { mode = "idle" } end
  end
  clampSelected()
  rerender()
end)

noctalia.state.watch(RUN, function(value)
  run = value or { mode = "idle" }
  if run.mode == "idle" then selected = 1 end
  rerender()
end)

noctalia.state.watch(STATUS, function(value)
  status = value or { state = "unknown" }
  rerender()
end)