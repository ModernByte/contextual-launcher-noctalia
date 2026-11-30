--!nonstrict
-- Contextual Launcher - Inbox triage panel.
--
-- The palette captures items; this panel is where they are triaged: browse,
-- open (URL / file / project), delete, or clear all. It is a pure reader of
-- `contextual/inbox` and writes intents to `contextual/command`: it never
-- touches the filesystem, clipboard, processes, or the compositor.

local INBOX = "contextual/inbox"
local COMMAND = "contextual/command"

local open = false
local items = {}
local selected = 1
local seq = 0
local epoch = 0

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

local function selectedItem()
  return items[selected]
end

local function render()
  if not open then return end

  local rows = {}
  for index, item in ipairs(items) do
    local isSelected = index == selected
    rows[#rows + 1] = ui.row({
      key = "inbox-" .. tostring(item.id),
      gap = 8,
      align = "center",
      padding = 7,
      radius = 8,
      fill = isSelected and "primary/0.15" or nil,
      onClick = function()
        selected = index
        send("inboxOpen", { id = item.id })
      end,
    }, {
      ui.glyph({ name = "inbox", size = 16, color = isSelected and "primary" or "on_surface/0.8" }),
      ui.column({ gap = 1, flexGrow = 1, align = "start" }, {
        ui.label({
          text = item.label or tostring(item.id),
          fontSize = 13,
          fontWeight = isSelected and "bold" or nil,
          maxLines = 1,
        }),
        ui.label({
          text = item.url or item.project or item.application or "",
          fontSize = 10,
          color = "on_surface/0.55",
          maxLines = 1,
        }),
      }),
      ui.label({ text = item.time or "", fontSize = 10, color = "on_surface/0.55" }),
    })
  end

  if #rows == 0 then
    rows[1] = ui.column({ flexGrow = 1, align = "center", justify = "center", gap = 6 }, {
      ui.glyph({ name = "inbox", size = 18, color = "on_surface/0.4" }),
      ui.label({
        text = "Inbox is empty. Capture a situation from the palette.",
        fontSize = 12,
        color = "on_surface/0.6",
        maxLines = 2,
      }),
    })
  end

  local buttons = {
    ui.button({
      text = "Open",
      variant = "secondary",
      controlSize = "sm",
      enabled = selectedItem() ~= nil,
      onClick = function()
        local item = selectedItem()
        if item then send("inboxOpen", { id = item.id }) end
      end,
    }),
    ui.button({
      text = "Delete",
      glyph = "trash",
      variant = "ghost",
      controlSize = "sm",
      enabled = selectedItem() ~= nil,
      onClick = function()
        local item = selectedItem()
        if item then send("inboxRemove", { id = item.id }) end
      end,
    }),
    ui.button({
      text = "Clear all",
      variant = "ghost",
      controlSize = "sm",
      enabled = #items > 0,
      onClick = function() send("inboxClear") end,
    }),
    ui.button({
      text = "Refresh",
      glyph = "refresh",
      variant = "ghost",
      controlSize = "sm",
      onClick = function() send("inboxRefresh") end,
    }),
  }

  panel.render(ui.column({
    fill = "surface_container",
    radius = 12,
    padding = 12,
    gap = 8,
  }, {
    ui.row({ gap = 8, align = "center" }, {
      ui.glyph({ name = "inbox", size = 16, color = "primary" }),
      ui.label({ text = "Inbox", fontWeight = "bold", fontSize = 15, flexGrow = 1 }),
      ui.label({ text = tostring(#items) .. " items", fontSize = 10, color = "on_surface/0.55" }),
    }),
    ui.scroll({
      key = "inbox-list-" .. tostring(epoch),
      flexGrow = 1,
      revealKey = "inbox-" .. tostring(selectedItem() and selectedItem().id or ""),
    }, rows),
    ui.row({ gap = 8, align = "center" }, buttons),
    ui.row({ gap = 10, align = "center" }, {
      ui.label({ text = "↑↓ move", fontSize = 9, color = "on_surface/0.45" }),
      ui.label({ text = "Enter open", fontSize = 9, color = "on_surface/0.45" }),
      ui.label({ text = "Del remove", fontSize = 9, color = "on_surface/0.45" }),
    }),
  }))
end

function onOpen(_context)
  open = true
  selected = 1
  epoch = epoch + 1
  items = (noctalia.state.get(INBOX) or {}).items or {}
  send("inboxRefresh")
  render()
end

function onClose()
  open = false
end

function onKey(chord, pressed)
  if not pressed then return end

  if chord == "Up" then
    selected = math.max(1, selected - 1)
    render()
  elseif chord == "Down" then
    selected = math.min(math.max(1, #items), selected + 1)
    render()
  elseif chord == "Return" then
    local item = selectedItem()
    if item then send("inboxOpen", { id = item.id }) end
  elseif chord == "Delete" or chord == "BackSpace" then
    local item = selectedItem()
    if item then send("inboxRemove", { id = item.id }) end
  elseif chord == "ctrl+r" then
    send("inboxRefresh")
  end
end

noctalia.state.watch(INBOX, function(value)
  items = (value or {}).items or {}
  if selected > #items then selected = math.max(1, #items) end
  render()
end)

render()
