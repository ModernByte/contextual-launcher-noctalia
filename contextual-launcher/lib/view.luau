--!nonstrict
-- Contextual Launcher - declarative view for the one overlay.
--
-- Pure rendering: every callback comes from panel.luau, every value from the
-- service state. No host side effects live here.

local M = {}

local FIELD_ORDER = {
  "application", "title", "workspace", "output",
  "project", "file", "url", "selection", "clipboardText",
}

local function text(value, limit)
  local s = value == nil and "" or tostring(value):gsub("\n", " ")
  if limit and #s > limit then return s:sub(1, limit - 1) .. "..." end
  return s
end

local function confColor(state)
  if state == "verified" then return "on_surface/0.55" end
  if state == "inferred" then return "tertiary" end
  return "on_surface/0.45"
end

local function header(ctx)
  local session = ctx.session
  if session == nil then
    return ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "loader", size = 16, color = "primary" }),
      ui.label({ text = "Opening context...", fontWeight = "bold", flexGrow = 1 }),
    })
  end

  local h = session.header or {}
  local children = {
    ui.glyph({ name = "command", size = 16, color = "primary" }),
    ui.label({
      text = h.text or "No project context",
      fontWeight = "bold",
      maxLines = 1,
      flexGrow = 1,
    }),
  }

  if session.locked then
    children[#children + 1] = ui.glyph({ name = "lock", size = 13, color = "primary" })
  end

  local badge = nil
  local badgeColor = "on_surface/0.45"
  if session.status == "stale" then
    badge = "locked context invalid: " .. tostring(session.invalidReason or "unknown")
    badgeColor = "error"
  elseif session.restored then
    badge = "restored from history"
    badgeColor = "primary"
  elseif ctx.status and ctx.status.state == "degraded" then
    badge = "Context limited"
      .. (ctx.status.reason and (": " .. tostring(ctx.status.reason)) or "")
    badgeColor = "tertiary"
  elseif h.confidenceState == "inferred" then
    badge = "inferred · " .. tostring(h.reason or "weak signal")
    badgeColor = "tertiary"
  elseif session.status == "loading" then
    badge = "context loading"
  elseif session.status == "no-context" then
    badge = "universal commands only"
  end

  if badge then
    children[#children + 1] = ui.label({
      text = badge,
      fontSize = 10,
      color = badgeColor,
      maxLines = 1,
    })
  end

  return ui.row({ gap = 8, align = "center" }, children)
end

local function search(ctx)
  return ui.input({
    key = "search-" .. tostring(ctx.inputEpoch),
    value = ctx.query,
    placeholder = "Search actions, aliases, commands",
    focus = ctx.mode ~= "context",
    frameVisible = true,
    onChange = "onSearchChange",
    onSubmit = "onSearchSubmit",
  })
end

local function empty(ctx)
  local session = ctx.session
  local message = "No matching actions"
  if session == nil then
    message = "Context loading..."
  elseif session.status == "no-context" then
    message = "No project context. Type to search universal commands."
  end

  return ui.column({
    flexGrow = 1, align = "center", justify = "center", gap = 6,
  }, {
    ui.glyph({ name = "search", size = 18, color = "on_surface/0.4" }),
    ui.label({ text = message, fontSize = 12, color = "on_surface/0.6", maxLines = 2 }),
  })
end

local function row(ctx, candidate, index)
  local selected = index == ctx.selected
  local children = {
    ui.glyph({
      name = candidate.icon or "point",
      size = 16,
      color = selected and "primary" or "on_surface/0.8",
    }),
    ui.column({ gap = 1, flexGrow = 1, align = "start" }, {
      ui.label({
        text = candidate.label or candidate.actionId,
        fontSize = 13,
        -- Unset means the host default weight; "regular" is not a valid token.
        fontWeight = selected and "bold" or nil,
        maxLines = 1,
      }),
      ui.label({
        text = candidate.matchReason or candidate.description or "",
        fontSize = 10,
        color = "on_surface/0.55",
        maxLines = 1,
      }),
    }),
  }

  if candidate.riskLevel == "external" or candidate.riskLevel == "critical" then
    children[#children + 1] = ui.glyph({ name = "alert-triangle", size = 12, color = "error" })
  elseif candidate.pinned then
    children[#children + 1] = ui.glyph({ name = "pin", size = 12, color = "primary" })
  end

  if candidate.stableShortcut then
    children[#children + 1] = ui.label({
      text = candidate.stableShortcut,
      fontSize = 10,
      color = "primary",
    })
  end

  return ui.row({
    key = "row-" .. tostring(index),
    gap = 8,
    align = "center",
    padding = 7,
    radius = 8,
    -- Absent fill resets to the default (transparent): theme-token only.
    fill = selected and "primary/0.15" or nil,
    onClick = function() ctx.onActivate(index) end,
  }, children)
end

local function list(ctx)
  local rows = {}
  for index, candidate in ipairs(ctx.list or {}) do
    rows[#rows + 1] = row(ctx, candidate, index)
  end
  if #rows == 0 then return empty(ctx) end

  return ui.scroll({
    key = "action-list",
    flexGrow = 1,
    revealKey = "row-" .. tostring(ctx.selected),
  }, rows)
end

local function diffBlock(ctx)
  local diff = ctx.session and ctx.session.diff
  if diff == nil then return nil end

  local rows = {
    ui.label({ text = "Diff", fontSize = 11, color = "on_surface/0.6" }),
    ui.row({ gap = 6, align = "center", paddingV = 2 }, {
      ui.label({ text = "Previous", fontSize = 10, color = "on_surface/0.55", width = 72 }),
      ui.label({ text = diff.previous or "—", fontSize = 11, maxLines = 1, flexGrow = 1 }),
    }),
    ui.row({ gap = 6, align = "center", paddingV = 2 }, {
      ui.label({ text = "Current", fontSize = 10, color = "on_surface/0.55", width = 72 }),
      ui.label({ text = diff.current or "—", fontSize = 11, maxLines = 1, flexGrow = 1 }),
    }),
  }

  for _, change in ipairs(diff.changes or {}) do
    rows[#rows + 1] = ui.label({
      text = change,
      fontSize = 10,
      color = "on_surface/0.7",
      maxLines = 1,
    })
  end

  return ui.column({ gap = 3 }, rows)
end

local function historyBlock(ctx)
  local items = ctx.session and ctx.session.history or {}
  if #items == 0 then return nil end

  local currentId = ctx.session and ctx.session.snapshotId
  local rows = {
    ui.row({ align = "center", justify = "space_between" }, {
      ui.label({ text = "History", fontSize = 11, color = "on_surface/0.6" }),
      ui.label({ text = "click to restore", fontSize = 9, color = "on_surface/0.45" }),
    }),
  }
  for _, item in ipairs(items) do
    local isCurrent = currentId ~= nil and item.id == currentId
    local children = {
      ui.label({ text = item.time or "", fontSize = 10, color = "on_surface/0.55", width = 44 }),
      ui.label({ text = item.label or "", fontSize = 11, maxLines = 1, flexGrow = 1 }),
    }
    if isCurrent then
      children[#children + 1] = ui.label({ text = "current", fontSize = 9, color = "primary" })
    end
    rows[#rows + 1] = ui.row({
      gap = 6,
      align = "center",
      paddingV = 2,
      paddingH = 4,
      radius = 6,
      fill = isCurrent and "primary/0.10" or nil,
      onClick = (not isCurrent) and function() ctx.onRestore(item.id) end or nil,
    }, children)
  end
  rows[#rows + 1] = ui.button({
    text = "Clear history",
    variant = "ghost",
    controlSize = "sm",
    onClick = function() ctx.onClearHistory() end,
  })

  return ui.column({ gap = 3 }, rows)
end

local function context(ctx)
  local session = ctx.session
  local fields = session and session.fields or {}
  local rows = {}

  for _, name in ipairs(FIELD_ORDER) do
    local field = fields[name]
    if field then
      local value = "—"
      if field.value ~= nil and field.value ~= "" and field.confidenceState ~= "unavailable" then
        value = text(field.value, 140)
      end

      rows[#rows + 1] = ui.row({ gap = 6, align = "center", paddingV = 3 }, {
        ui.label({ text = name, fontSize = 10, color = "on_surface/0.55", width = 96 }),
        ui.label({ text = value, fontSize = 11, maxLines = 2, flexGrow = 1 }),
        ui.label({
          text = field.confidenceState or "unavailable",
          fontSize = 9,
          color = confColor(field.confidenceState),
        }),
      })
    end
  end

  if session and session.invalidReason then
    rows[#rows + 1] = ui.label({
      text = "Invalid lock: " .. tostring(session.invalidReason),
      fontSize = 11,
      color = "error",
      maxLines = 2,
    })
  end

  local locked = session and session.locked
  local buttons = {
    ui.button({
      text = "Refresh", glyph = "refresh", variant = "secondary", controlSize = "sm",
      onClick = function() ctx.onRefresh() end,
    }),
    ui.button({
      text = locked and "Unlock" or "Lock",
      glyph = locked and "lock-open" or "lock",
      variant = "secondary",
      controlSize = "sm",
      onClick = function() ctx.onLockToggle() end,
    }),
    ui.button({
      text = "Back", variant = "ghost", controlSize = "sm",
      onClick = function() ctx.onBack() end,
    }),
  }

  local children = {
    ui.label({ text = "Context", fontSize = 11, color = "on_surface/0.6" }),
    ui.scroll({ flexGrow = 1 }, rows),
    ui.row({ gap = 8, align = "center" }, buttons),
  }
  local diff = diffBlock(ctx)
  if diff then children[#children + 1] = diff end
  local recent = historyBlock(ctx)
  if recent then children[#children + 1] = recent end

  if ctx.session then
    children[#children + 1] = ui.row({ gap = 8, align = "center" }, {
      ui.button({
        text = "Capture to Inbox",
        glyph = "inbox",
        variant = "secondary",
        controlSize = "sm",
        onClick = function() ctx.onCaptureInbox() end,
      }),
      ui.button({
        text = "Open Inbox",
        glyph = "inbox",
        variant = "ghost",
        controlSize = "sm",
        onClick = function() ctx.onOpenInbox() end,
      }),
    })
  end

  return ui.column({ flexGrow = 1, gap = 8 }, children)
end

local function runBlock(ctx)
  local run = ctx.run
  local rows = {
    ui.label({ text = run.title or "Confirm", fontWeight = "bold", fontSize = 15 }),
  }

  if run.mode == "running" then
    rows[#rows + 1] = ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "loader", size = 14, color = "primary" }),
      ui.label({ text = "Running...", fontSize = 11, color = "on_surface/0.7" }),
    })
    return ui.column({ flexGrow = 1, gap = 6 }, rows)
  end

  if run.mode == "preview" and (run.riskLevel == "external" or run.riskLevel == "critical") then
    rows[#rows + 1] = ui.label({
      text = (run.riskLevel == "critical" and "Critical" or "External")
        .. " action — review the payload",
      fontSize = 10,
      color = "error",
    })
  end

  for _, line in ipairs(run.lines or {}) do
    rows[#rows + 1] = ui.label({
      text = line,
      fontSize = 11,
      color = run.mode == "error" and "error" or "on_surface/0.8",
      maxLines = 3,
    })
  end

  if run.included then
    rows[#rows + 1] = ui.label({
      text = "Included: " .. table.concat(run.included, " · "),
      fontSize = 10,
      color = "on_surface/0.6",
      maxLines = 2,
    })
  end

  if run.excluded then
    rows[#rows + 1] = ui.label({
      text = "Excluded: " .. table.concat(run.excluded, " · "),
      fontSize = 10,
      color = "on_surface/0.6",
      maxLines = 2,
    })
  end

  if run.mode == "preview" and run.supportsUndo == false then
    rows[#rows + 1] = ui.label({
      text = "Cannot undo",
      fontSize = 10,
      color = "on_surface/0.55",
    })
  end

  local buttons = {}
  if run.mode == "preview" then
    buttons[#buttons + 1] = ui.button({
      text = run.confirmLabel or "Confirm",
      variant = "primary",
      controlSize = "sm",
      onClick = function() ctx.onConfirm(run.runId) end,
    })
    buttons[#buttons + 1] = ui.button({
      text = "Cancel", variant = "ghost", controlSize = "sm",
      onClick = function() ctx.onCancel() end,
    })
  else
    buttons[#buttons + 1] = ui.button({
      text = "Back", variant = "secondary", controlSize = "sm",
      onClick = function() ctx.onClearRun() end,
    })
    if run.canUndo then
      buttons[#buttons + 1] = ui.button({
        text = "Undo", glyph = "arrow-back-up", variant = "ghost", controlSize = "sm",
        onClick = function() ctx.onUndo(run.runId) end,
      })
    end
  end

  rows[#rows + 1] = ui.row({ gap = 8, align = "center", paddingV = 6 }, buttons)
  return ui.column({ flexGrow = 1, gap = 6 }, rows)
end

local function footer()
  local hints = {
    "↑↓ move", "Enter run", "Ctrl+Enter preview", "Tab context",
    "Ctrl+K search", "Ctrl+R refresh", "Ctrl+L lock", "Ctrl+P pin/unpin",
  }
  local children = {}
  for _, hint in ipairs(hints) do
    children[#children + 1] = ui.label({
      text = hint,
      fontSize = 9,
      color = "on_surface/0.45",
    })
  end
  return ui.row({ gap = 10, align = "center" }, children)
end

local function stepMarker(status)
  if status == "done" then return "✓" end
  if status == "running" then return "●" end
  if status == "failed" then return "!" end
  if status == "cancelled" then return "×" end
  return "○"
end

local function workflowBlock(ctx)
  local run = ctx.run
  local rows = {
    ui.row({ gap = 8, align = "center" }, {
      ui.label({ text = run.title or "Workflow", fontWeight = "bold", fontSize = 15, flexGrow = 1 }),
      ui.label({
        text = tostring(run.stepIndex or 0) .. "/" .. tostring(run.stepCount or 0),
        fontSize = 10,
        color = "on_surface/0.55",
      }),
    }),
  }

  local lastWithLines = nil
  for _, step in ipairs(run.steps or {}) do
    local color = "on_surface/0.45"
    if step.status == "done" then color = "primary"
    elseif step.status == "running" then color = "primary"
    elseif step.status == "failed" then color = "error"
    end
    rows[#rows + 1] = ui.row({ gap = 6, align = "center", paddingV = 2 }, {
      ui.label({ text = stepMarker(step.status), fontSize = 12, color = color, width = 14 }),
      ui.label({ text = step.label or step.id, fontSize = 11, flexGrow = 1, maxLines = 1 }),
      ui.label({ text = step.status or "", fontSize = 9, color = color }),
    })
    if #(step.lines or {}) > 0 then lastWithLines = step end
    if step.status == "failed" then
      for _, line in ipairs(step.lines or {}) do
        rows[#rows + 1] = ui.label({ text = line, fontSize = 10, color = "error", maxLines = 2 })
      end
      if step.error then
        rows[#rows + 1] = ui.label({ text = step.error, fontSize = 10, color = "error", maxLines = 2 })
      end
    end
  end

  -- Keep the newest step output visible: a workflow is only useful if the user
  -- can read what the last step actually returned.
  if lastWithLines and lastWithLines.status ~= "failed" then
    for index, line in ipairs(lastWithLines.lines) do
      if index > 4 then
        rows[#rows + 1] = ui.label({
          text = "… " .. tostring(#lastWithLines.lines - 4) .. " more lines",
          fontSize = 10,
          color = "on_surface/0.45",
        })
        break
      end
      rows[#rows + 1] = ui.label({ text = line, fontSize = 10, color = "on_surface/0.7", maxLines = 1 })
    end
  end

  if run.mode == "workflow-preview" and run.pendingStep then
    local level = run.pendingStep.riskLevel or "modify"
    rows[#rows + 1] = ui.label({
      text = (level == "critical" and "Critical" or (level == "external" and "External" or "Modify"))
        .. " step — review before running",
      fontSize = 10,
      color = "error",
    })
  end

  if run.finished then
    rows[#rows + 1] = ui.label({
      text = run.cancelled and "Workflow cancelled. Completed steps above already ran."
        or "Workflow finished.",
      fontSize = 10,
      color = run.cancelled and "tertiary" or "primary",
    })
  end

  local buttons = {}
  if run.mode == "workflow-preview" then
    buttons[#buttons + 1] = ui.button({
      text = "Run step",
      variant = "primary",
      controlSize = "sm",
      onClick = function() ctx.onStepConfirm(run.runId) end,
    })
    buttons[#buttons + 1] = ui.button({
      text = "Cancel",
      variant = "ghost",
      controlSize = "sm",
      onClick = function() ctx.onWorkflowCancel(run.runId) end,
    })
  elseif run.finished then
    buttons[#buttons + 1] = ui.button({
      text = "Back",
      variant = "secondary",
      controlSize = "sm",
      onClick = function() ctx.onClearRun() end,
    })
  else
    if run.canRetry then
      buttons[#buttons + 1] = ui.button({
        text = "Retry step",
        glyph = "refresh",
        variant = "secondary",
        controlSize = "sm",
        onClick = function() ctx.onWorkflowRetry(run.runId) end,
      })
    end
    buttons[#buttons + 1] = ui.button({
      text = "Cancel",
      variant = "ghost",
      controlSize = "sm",
      onClick = function() ctx.onWorkflowCancel(run.runId) end,
    })
  end

  rows[#rows + 1] = ui.row({ gap = 8, align = "center", paddingV = 6 }, buttons)
  return ui.column({ flexGrow = 1, gap = 6 }, rows)
end

function M.build(ctx)
  local children = { header(ctx), search(ctx) }

  if ctx.run.mode == "workflow" or ctx.run.mode == "workflow-preview" then
    children[#children + 1] = workflowBlock(ctx)
  elseif ctx.run.mode ~= "idle" then
    children[#children + 1] = runBlock(ctx)
  elseif ctx.mode == "context" then
    children[#children + 1] = context(ctx)
  else
    children[#children + 1] = list(ctx)
    children[#children + 1] = footer()
  end

  return ui.column({
    fill = "surface_container",
    radius = 12,
    padding = 12,
    gap = 8,
  }, children)
end

return M