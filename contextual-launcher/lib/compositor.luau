--!nonstrict
-- Contextual Launcher - compositor event reducer.
--
-- Reduces Noctalia's `noctalia.compositor.subscribe` stream into a focused
-- window / workspace / output view. niri and Hyprland are handled explicitly;
-- the raw event formats are the compositors' own (see docs/API-NOTES.md).

local M = {}

function M.newState()
  return {
    workspaces = {},
    windows = {},
    focusedWorkspaceId = nil,
    focusedWindowId = nil,
    lastFocusedWindowId = nil,
    focusLost = false,
    focusedOutput = nil,
    hypr = { windows = {}, focused = nil, workspace = nil, monitor = nil },
    version = 0,
  }
end

function M.reset(state)
  state.workspaces = {}
  state.windows = {}
  state.focusedWorkspaceId = nil
  state.focusedWindowId = nil
  state.lastFocusedWindowId = nil
  state.focusLost = false
  state.focusedOutput = nil
  state.hypr = { windows = {}, focused = nil, workspace = nil, monitor = nil }
  state.version = state.version + 1
end

local function pickFocusedWorkspace(state)
  for _, ws in pairs(state.workspaces) do
    if ws.is_focused then
      state.focusedWorkspaceId = ws.id
      state.focusedOutput = ws.output
      return
    end
  end
  for _, ws in pairs(state.workspaces) do
    if ws.is_active then
      state.focusedWorkspaceId = ws.id
      state.focusedOutput = ws.output
      return
    end
  end
end

local function niriHandle(state, event, data)
  if event == "WorkspacesChanged" then
    state.workspaces = {}
    for _, ws in ipairs((data and data.workspaces) or {}) do
      state.workspaces[ws.id] = ws
    end
    pickFocusedWorkspace(state)
    return true
  end

  if event == "WindowsChanged" then
    state.windows = {}
    state.focusedWindowId = nil
    for _, win in ipairs((data and data.windows) or {}) do
      state.windows[win.id] = win
      if win.is_focused then state.focusedWindowId = win.id end
    end
    if state.focusedWindowId ~= nil then
      state.lastFocusedWindowId = state.focusedWindowId
      state.focusLost = false
    else
      -- A full snapshot taken while the overlay holds keyboard focus may have
      -- no focused window; keep the retained one for the same reason as below.
      state.focusLost = true
    end
    return true
  end

  if event == "WindowFocusChanged" then
    local id = data and data.id or nil
    state.focusedWindowId = id
    -- Keep the per-window flag in sync: `focusedWindow()` falls back to the
    -- `is_focused` flag when the id is nil, so a stale flag would surface an
    -- unfocused window as the current context.
    for _, win in pairs(state.windows) do
      win.is_focused = (win.id == id)
    end
    if id ~= nil then
      state.lastFocusedWindowId = id
      state.focusLost = false
    else
      -- niri reports `WindowFocusChanged { id = nil }` when a layer-shell
      -- surface (our panel) takes keyboard focus. Remember the last real
      -- window so the snapshot taken as the overlay opens still knows the app.
      state.focusLost = true
    end
    return true
  end

  if event == "WindowOpenedOrChanged" then
    local win = data and data.window
    if win and win.id ~= nil then
      state.windows[win.id] = win
      if win.is_focused then
        state.focusedWindowId = win.id
        state.lastFocusedWindowId = win.id
        state.focusLost = false
      end
      return true
    end
    return false
  end

  if event == "WindowClosed" then
    local id = data and data.id
    if id ~= nil then
      state.windows[id] = nil
      if state.focusedWindowId == id then state.focusedWindowId = nil end
      if state.lastFocusedWindowId == id then state.lastFocusedWindowId = nil end
      return true
    end
    return false
  end

  if event == "WorkspaceActivated" then
    local id = data and data.id
    local focused = data and data.focused
    if id ~= nil then
      for _, ws in pairs(state.workspaces) do
        ws.is_active = (ws.id == id) or ws.is_active
        if ws.id == id then ws.is_active = true end
      end
      if focused then
        state.focusedWorkspaceId = id
        local ws = state.workspaces[id]
        if ws then
          state.focusedOutput = ws.output
          for _, other in pairs(state.workspaces) do
            other.is_focused = (other.id == id)
          end
          if ws.active_window_id ~= nil then
            state.focusedWindowId = ws.active_window_id
            state.lastFocusedWindowId = ws.active_window_id
            state.focusLost = false
          else
            -- An empty workspace is a real loss of context, unlike the overlay
            -- stealing focus: do not retain the previous app here.
            state.focusedWindowId = nil
            state.lastFocusedWindowId = nil
            state.focusLost = true
          end
        end
      end
      return true
    end
    return false
  end

  if event == "WorkspaceActiveWindowChanged" then
    local wsId = data and data.workspace_id
    local winId = data and data.active_window_id
    if wsId ~= nil then
      local ws = state.workspaces[wsId]
      if ws then ws.active_window_id = winId end
      if state.focusedWorkspaceId == wsId then
        state.focusedWindowId = winId
      end
      return true
    end
    return false
  end

  return event == "OutputsChanged"
end

local function splitN(s, n)
  local out = {}
  local rest = tostring(s or "")
  for _ = 1, n - 1 do
    local a, b = rest:match("^([^,]*),(.*)$")
    if not a then break end
    out[#out + 1] = a
    rest = b
  end
  out[#out + 1] = rest
  return out
end

local function hyprFocusMatching(state)
  local f = state.hypr.focused
  if not f then return end
  for _, win in pairs(state.hypr.windows) do
    if win.app_id == f.app_id and (f.title == nil or win.title == f.title) then
      win.is_focused = true
      state.hypr.focused = win
      return
    end
  end
end

local function hyprHandle(state, event, data)
  if event == "activewindow" then
    local parts = splitN(data, 2)
    state.hypr.focused = {
      id = "active",
      app_id = parts[1] or "",
      title = parts[2] or "",
      workspace_id = state.hypr.workspace,
      is_focused = true,
    }
    hyprFocusMatching(state)
    return true
  end

  if event == "activewindowv2" then
    local address = tostring(data or "")
    local win = state.hypr.windows[address]
    if win then
      for _, other in pairs(state.hypr.windows) do other.is_focused = false end
      win.is_focused = true
      state.hypr.focused = win
    end
    return true
  end

  if event == "openwindow" then
    local parts = splitN(data, 4)
    local address = parts[1]
    if address and address ~= "" then
      state.hypr.windows[address] = {
        id = address,
        app_id = parts[3] or "",
        title = parts[4] or "",
        workspace_id = parts[2],
        is_focused = false,
      }
      hyprFocusMatching(state)
      return true
    end
    return false
  end

  if event == "closewindow" then
    local address = tostring(data or "")
    state.hypr.windows[address] = nil
    if state.hypr.focused and state.hypr.focused.id == address then
      state.hypr.focused = nil
    end
    return true
  end

  if event == "workspace" then
    state.hypr.workspace = tostring(data or "")
    return true
  end

  if event == "focusedmon" then
    local parts = splitN(data, 2)
    state.hypr.monitor = parts[1]
    state.hypr.workspace = parts[2]
    return true
  end

  if event == "movewindow" then
    local parts = splitN(data, 2)
    local win = state.hypr.windows[parts[1] or ""]
    if win then win.workspace_id = parts[2] end
    return true
  end

  return false
end

function M.handle(state, compositor, event, data)
  if event == "reset" then
    M.reset(state)
    return true
  end
  if compositor == "niri" then
    return niriHandle(state, event, data)
  end
  if compositor == "hyprland" then
    return hyprHandle(state, event, data)
  end
  return false
end

function M.focusedWindow(state)
  local win = state.windows[state.focusedWindowId]
  if win then return win end
  -- Transient focus loss (the overlay took keyboard focus): keep the last real
  -- window so summon still sees the application the user was in.
  if state.focusLost and state.lastFocusedWindowId ~= nil then
    win = state.windows[state.lastFocusedWindowId]
    if win then return win end
  end
  for _, candidate in pairs(state.windows) do
    if candidate.is_focused then return candidate end
  end
  return state.hypr.focused
end

function M.focusedWorkspace(state)
  local ws = state.workspaces[state.focusedWorkspaceId]
  if ws then return ws end
  for _, candidate in pairs(state.workspaces) do
    if candidate.is_focused or candidate.is_active then return candidate end
  end
  if state.hypr.workspace then
    return { name = state.hypr.workspace, output = state.hypr.monitor }
  end
  return nil
end

return M