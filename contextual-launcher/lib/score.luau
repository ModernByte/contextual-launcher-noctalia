--!nonstrict
-- Contextual Launcher - action scoring and Quick selection.
--
-- Ranking only. Execution lives in lib/actions.luau; the service owns state.

local Context = require("./context.luau")
local Actions = require("./actions.luau")
local Workflow = require("./workflow.luau")
local Memory = require("./memory.luau")

local M = {}

local CONF_RANK = { verified = 3, inferred = 2, unavailable = 1 }

local function appMatches(def, derived)
  if def.app == "editor" then return derived.isEditor end
  if def.app == "terminal" then return derived.isTerminal end
  if def.app == "browser" then return derived.isBrowser end
  return false
end

function M.candidates(snap, pins, memory)
  local out = {}
  pins = pins or {}

  for _, def in ipairs(Actions.defs) do
    local required = def.requiredContext or {}
    local available = true
    for _, name in ipairs(required) do
      if not Context.available(snap.fields[name]) then
        available = false
        break
      end
    end

    if available then
      local confidence = Context.weakest(snap.fields, required)
      local score = def.priority or 50
      if appMatches(def, snap.derived) then score = score + 25 end
      if confidence == "inferred" then score = score - 10 end

      -- Action Memory: a small, scoped nudge that never touches pins (+1000).
      local bonus = Memory.bonus(memory, snap, def.id)
      if bonus > 0 then score = score + bonus end

      local slot = pins[def.id]
      if slot then score = score + 1000 end

      out[#out + 1] = {
        actionId = def.id,
        label = def.label,
        description = def.description,
        icon = def.icon,
        category = def.category,
        aliases = def.aliases,
        riskLevel = def.riskLevel,
        score = score,
        contextConfidence = confidence,
        matchReason = bonus > 0 and (Actions.reason(def, snap) .. " · used often here")
          or Actions.reason(def, snap),
        pinned = slot ~= nil,
        stableShortcut = slot and ("Ctrl+" .. tostring(slot)) or nil,
        remembered = bonus > 0,
      }
    end
  end

  -- Workflows are candidates too, but the row advertises the step count rather
  -- than pretending to be a single action (UX-SPEC "Command Mode").
  for _, def in ipairs(Workflow.defs) do
    local available = true
    for _, name in ipairs(def.requiredContext or {}) do
      if not Context.available(snap.fields[name]) then
        available = false
        break
      end
    end

    if available then
      local confidence = Context.weakest(snap.fields, def.requiredContext)
      local score = def.priority or 50
      if confidence == "inferred" then score = score - 10 end
      out[#out + 1] = {
        actionId = def.id,
        label = def.label,
        description = def.description,
        icon = def.icon,
        category = "workflow",
        aliases = def.aliases,
        riskLevel = def.riskLevel,
        score = score,
        contextConfidence = confidence,
        matchReason = "Workflow · " .. tostring(#def.steps) .. " steps",
        pinned = false,
        kind = "workflow",
        stepCount = #def.steps,
      }
    end
  end

  table.sort(out, function(a, b)
    if a.pinned ~= b.pinned then return a.pinned == true end
    if a.pinned and b.pinned and a.stableShortcut ~= b.stableShortcut then
      return a.stableShortcut < b.stableShortcut
    end
    if a.score ~= b.score then return a.score > b.score end
    return (CONF_RANK[a.contextConfidence] or 0) > (CONF_RANK[b.contextConfidence] or 0)
  end)

  return out
end

function M.quick(cands, limit)
  local out = {}
  for _, candidate in ipairs(cands) do
    if #out >= limit then break end
    -- Workflows live in Command Mode (UX-SPEC "Command Mode": actions,
    -- workflows, pinned, then universal commands). Quick stays ≤ 5 actions.
    -- Maintenance commands (Action Memory reset) are search-only as well.
    if candidate.contextConfidence ~= "unavailable"
      and candidate.kind ~= "workflow"
      and candidate.category ~= "memory"
      and candidate.category ~= "packs" then
      out[#out + 1] = candidate
    end
  end
  return out
end

return M