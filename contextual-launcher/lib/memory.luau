--!nonstrict
-- Contextual Launcher - personal Action Memory.
--
-- PRODUCT.md §8: if the user repeatedly runs the same action in the same
-- application or project, that action rises inside the dynamic list. Memory is
-- on device, per app and per project (never a global smear), cannot move pinned
-- shortcuts and is resettable in one action.
--
-- Pure data: the service owns loading, recording and persistence. Only action
-- ids and scope keys are stored - no payload, no clipboard, no selection.

local Context = require("./context.luau")

local M = {}

M.VERSION = 1

-- Bounds keep the file small and the ranking predictable.
M.MAX_SCOPES = 40        -- app/project scopes kept in total
M.MAX_ACTIONS = 12       -- distinct actions remembered per scope
M.PER_SCOPE_CAP = 4      -- bonus contributed by one scope
M.MAX_BONUS = 8          -- bonus ceiling, far below a pinned slot (+1000)

local function fieldValue(fields, name)
  local field = fields and fields[name]
  if Context.available(field) then
    local value = tostring(field.value)
    if value ~= "" then return value end
  end
  return nil
end

-- Memory is scoped: an action learned in VS Code does not leak into a browser.
function M.scopeKeys(snap)
  local fields = snap and snap.fields or {}
  local keys = {}
  local app = fieldValue(fields, "application")
  if app then keys[#keys + 1] = "app:" .. app end
  local project = fieldValue(fields, "project")
  if project then keys[#keys + 1] = "project:" .. project end
  return keys
end

function M.empty()
  return { version = M.VERSION, scopes = {} }
end

local function trimScope(scope, limit)
  local list = {}
  for actionId, entry in pairs(scope or {}) do
    if type(actionId) == "string" and type(entry) == "table" then
      local n = tonumber(entry.n) or 0
      local at = tonumber(entry.at) or 0
      if n > 0 then
        list[#list + 1] = { id = actionId, n = n, at = at }
      end
    end
  end
  if #list > limit then
    table.sort(list, function(a, b)
      if a.at ~= b.at then return a.at > b.at end
      return a.n > b.n
    end)
  end
  local out = {}
  for index, item in ipairs(list) do
    if index > limit then break end
    out[item.id] = { n = item.n, at = item.at }
  end
  return out
end

-- Defensive load: a hand-edited or older file never crashes the service.
function M.sanitize(raw)
  local out = M.empty()
  if type(raw) ~= "table" or type(raw.scopes) ~= "table" then return out end
  for key, scope in pairs(raw.scopes) do
    if type(key) == "string" and type(scope) == "table" then
      local trimmed = trimScope(scope, M.MAX_ACTIONS)
      if next(trimmed) ~= nil then out.scopes[key] = trimmed end
    end
  end
  return M.trim(out)
end

function M.trim(memory)
  local out = { version = M.VERSION, scopes = {} }
  local keys = {}
  for key, scope in pairs(memory.scopes or {}) do
    local newest = 0
    for _, entry in pairs(scope) do
      if (tonumber(entry.at) or 0) > newest then newest = tonumber(entry.at) or 0 end
    end
    keys[#keys + 1] = { key = key, at = newest }
  end
  if #keys > M.MAX_SCOPES then
    table.sort(keys, function(a, b) return a.at > b.at end)
  end
  for index, item in ipairs(keys) do
    if index > M.MAX_SCOPES then break end
    out.scopes[item.key] = memory.scopes[item.key]
  end
  return out
end

function M.record(memory, snap, actionId, now)
  memory = M.sanitize(memory)
  if type(actionId) ~= "string" or actionId == "" then return memory end
  local at = tonumber(now) or 0

  for _, key in ipairs(M.scopeKeys(snap)) do
    local scope = memory.scopes[key] or {}
    local entry = scope[actionId] or { n = 0, at = at }
    entry.n = math.min((tonumber(entry.n) or 0) + 1, 999)
    entry.at = at
    scope[actionId] = entry
    memory.scopes[key] = trimScope(scope, M.MAX_ACTIONS)
  end

  return M.trim(memory)
end

function M.count(memory, snap, actionId)
  local total = 0
  local scopes = (type(memory) == "table" and memory.scopes) or {}
  for _, key in ipairs(M.scopeKeys(snap)) do
    local entry = scopes[key] and scopes[key][actionId]
    if entry then total = total + (tonumber(entry.n) or 0) end
  end
  return total
end

function M.bonus(memory, snap, actionId)
  local total = 0
  local scopes = (type(memory) == "table" and memory.scopes) or {}
  for _, key in ipairs(M.scopeKeys(snap)) do
    local entry = scopes[key] and scopes[key][actionId]
    if entry then
      total = total + math.min(tonumber(entry.n) or 0, M.PER_SCOPE_CAP)
    end
  end
  return math.min(total, M.MAX_BONUS)
end

function M.size(memory)
  local scopes = (type(memory) == "table" and memory.scopes) or {}
  local n = 0
  for _ in pairs(scopes) do n = n + 1 end
  return n
end

-- Maintenance commands are not "actions the user repeats" and are not worth
-- remembering; recording them would only add noise.
function M.trackable(actionId)
  if type(actionId) ~= "string" then return false end
  if actionId:find("^context%.") then return false end
  if actionId:find("^memory%.") then return false end
  if actionId:find("^packs%.") then return false end
  return true
end

return M
