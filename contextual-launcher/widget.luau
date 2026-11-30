--!nonstrict
-- Contextual Launcher - bar indicator.
--
-- Ambient only: shows the detected project and confidence, and summons the
-- overlay. It never executes actions and never touches the compositor.

local PANEL_ID = "ModernByte/contextual-launcher:palette"
local LIVE = "contextual/live"
local STATUS = "contextual/status"
local COMMAND = "contextual/command"

local live = noctalia.state.get(LIVE)
local status = noctalia.state.get(STATUS) or { state = "unknown" }

local function projectName()
  if live == nil or live.fields == nil then return nil end
  local project = live.fields.project
  if project and project.value ~= nil and project.value ~= "" then
    return tostring(project.value):match("([^/]+)$")
  end
  return nil
end

local function render()
  barWidget.setGlyph("command")

  local text = ""
  local tooltip = {
    { key = "Contextual Launcher", value = noctalia.tr("widget.tooltip.open") },
  }

  if live and live.header and live.header.text ~= "No project context" then
    text = projectName() or live.header.text or ""
    tooltip = {
      { key = "Context", value = live.header.text },
      { key = "Confidence", value = live.header.confidenceState or "unknown" },
    }
    if live.header.reason then
      tooltip[#tooltip + 1] = { key = "Why", value = live.header.reason }
    end
  elseif live then
    tooltip[#tooltip + 1] = { key = "Context", value = noctalia.tr("widget.tooltip.empty") }
  end

  if status and status.state == "degraded" then
    tooltip[#tooltip + 1] = { key = "Status", value = "Context limited" }
  end

  barWidget.setText(text)
  barWidget.setTooltip(tooltip)
  barWidget.setVisible(true)
end

function update()
  render()
end

function onClick()
  noctalia.togglePanel(PANEL_ID)
end

function onRightClick()
  noctalia.state.set(COMMAND, {
    action = "refreshLive",
    nonce = tostring(noctalia.nowMs()),
  })
end

noctalia.state.watch(LIVE, function(value)
  live = value
  render()
end)

noctalia.state.watch(STATUS, function(value)
  status = value or { state = "unknown" }
  render()
end)

render()