--!nonstrict
-- Contextual Launcher - local Action Packs (M4).
--
-- PRODUCT.md §10: a pack is data - rules, actions, aliases and workflows - not
-- another application. Installing a pack registers those definitions with the
-- Action Registry.
--
-- Safety rules enforced here, before anything reaches the registry:
--   * a pack command runs a process, so its risk is at least `modify`; a pack
--     can declare a higher risk but can never under-declare one;
--   * workflow risk is the max of its steps, computed, never declared;
--   * ids are namespaced `pack.<pack>.<local>` so a pack cannot shadow a core
--     action or another pack;
--   * commands are argv arrays, never shell strings (no interpolation), and
--     every size is bounded.
--
-- This module is pure: the service owns reading `packs.json` and registration.

local M = {}

M.VERSION = 1

M.MAX_PACKS = 8
M.MAX_ACTIONS = 40
M.MAX_WORKFLOWS = 10
M.MAX_STEPS = 8
M.MAX_ALIASES = 8
M.MAX_ARGS = 16
M.MAX_ARG_LEN = 1024
M.MIN_TIMEOUT = 1000
M.MAX_TIMEOUT = 600000
M.DEFAULT_TIMEOUT = 30000
M.PRIORITY_CAP = 60
M.WORKFLOW_PRIORITY_CAP = 50

local RISK_RANK = { safe = 1, ["local"] = 2, modify = 3, external = 4, critical = 5 }
local CATEGORIES = {
  file = true, url = true, project = true, git = true, terminal = true,
  browser = true, inbox = true, pack = true,
}
local CONTEXT_FIELDS = {
  application = true, title = true, project = true, file = true, url = true,
  workspace = true, selection = true, clipboardText = true,
}
local STEP_KINDS = {
  command = true,
  ["git-status"] = true,
  ["git-diff-stat"] = true,
  ["git-diff"] = true,
  ["inbox-capture"] = true,
}

local function trim(value)
  return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function text(value, limit)
  if type(value) ~= "string" then return nil end
  local v = trim(value)
  if v == "" or #v > limit then return nil end
  return v
end

local function validId(value, limit)
  if type(value) ~= "string" or #value > limit then return nil end
  if not value:match("^[a-z0-9][a-z0-9_.-]*$") then return nil end
  return value
end

local function validRisk(value)
  if type(value) ~= "string" then return nil end
  return RISK_RANK[value] ~= nil and value or nil
end

local function maxRisk(a, b)
  local ra, rb = RISK_RANK[a] or 1, RISK_RANK[b] or 1
  return ra >= rb and a or b
end

local function stringList(value, maxItems, maxLen)
  if type(value) ~= "table" then return {} end
  local out = {}
  for _, item in ipairs(value) do
    if #out >= maxItems then break end
    local v = text(item, maxLen)
    if v then out[#out + 1] = v end
  end
  return out
end

local function contextList(value)
  local out = {}
  if type(value) ~= "table" then return out end
  for _, name in ipairs(value) do
    if type(name) == "string" and CONTEXT_FIELDS[name] then out[#out + 1] = name end
  end
  return out
end

-- A pack command is an argv array. `terminal = true` runs it in a terminal;
-- otherwise it is captured like `git status`. No shell string is accepted.
function M.command(raw)
  if type(raw) ~= "table" or type(raw.argv) ~= "table" then return nil end
  local argv = {}
  for _, arg in ipairs(raw.argv) do
    if #argv >= M.MAX_ARGS then return nil end
    if type(arg) ~= "string" or arg == "" or #arg > M.MAX_ARG_LEN then return nil end
    argv[#argv + 1] = arg
  end
  if #argv == 0 then return nil end
  local timeout = tonumber(raw.timeout) or M.DEFAULT_TIMEOUT
  timeout = math.max(M.MIN_TIMEOUT, math.min(M.MAX_TIMEOUT, math.floor(timeout)))
  return { argv = argv, terminal = raw.terminal == true, timeout = timeout }
end

local function sanitizeAction(packId, packName, raw)
  if type(raw) ~= "table" then return nil end
  local localId = validId(raw.id, 48)
  local label = text(raw.label, 80)
  local command = M.command(raw.command)
  if not localId or not label or not command then return nil end

  local category = raw.category
  if not (type(category) == "string" and CATEGORIES[category]) then category = "pack" end

  local priority = tonumber(raw.priority) or 40
  priority = math.max(1, math.min(M.PRIORITY_CAP, math.floor(priority)))

  return {
    id = "pack." .. packId .. "." .. localId,
    label = label,
    description = text(raw.description, 160) or ("Pack action from " .. packName),
    icon = text(raw.icon, 40) or "terminal-2",
    category = category,
    aliases = stringList(raw.aliases, M.MAX_ALIASES, 40),
    -- A pack command always previews at least; it can never be `safe`.
    riskLevel = maxRisk(validRisk(raw.riskLevel) or "modify", "modify"),
    requiredContext = contextList(raw.requiredContext),
    supportsPreview = true,
    supportsUndo = false,
    cancellable = false,
    priority = priority,
    app = raw.app,
    pack = true,
    packName = packName,
    command = command,
  }
end

local function sanitizeStep(raw)
  if type(raw) ~= "table" then return nil end
  local kind = raw.kind
  if not (type(kind) == "string" and STEP_KINDS[kind]) then return nil end

  local declared = validRisk(raw.riskLevel)
    or (kind == "inbox-capture" and "modify" or "local")
  local step = {
    id = validId(raw.id, 40) or kind,
    label = text(raw.label, 60) or kind,
    kind = kind,
    riskLevel = declared,
  }

  if kind == "command" then
    local command = M.command(raw.command)
    if not command then return nil end
    step.command = command
    step.riskLevel = maxRisk(declared, "modify")
  elseif kind == "inbox-capture" then
    step.riskLevel = maxRisk(declared, "modify")
  end

  return step
end

local function sanitizeWorkflow(packId, packName, raw)
  if type(raw) ~= "table" then return nil end
  local localId = validId(raw.id, 48)
  local label = text(raw.label, 80)
  if not localId or not label or type(raw.steps) ~= "table" then return nil end

  local steps = {}
  for _, entry in ipairs(raw.steps) do
    if #steps >= M.MAX_STEPS then break end
    local step = sanitizeStep(entry)
    if step then steps[#steps + 1] = step end
  end
  if #steps == 0 then return nil end

  local riskLevel = "safe"
  for _, step in ipairs(steps) do riskLevel = maxRisk(riskLevel, step.riskLevel) end

  local priority = tonumber(raw.priority) or 40
  priority = math.max(1, math.min(M.WORKFLOW_PRIORITY_CAP, math.floor(priority)))

  return {
    id = "pack." .. packId .. "." .. localId,
    label = label,
    description = text(raw.description, 160) or ("Pack workflow from " .. packName),
    icon = text(raw.icon, 40) or "git-branch",
    category = "workflow",
    aliases = stringList(raw.aliases, M.MAX_ALIASES, 40),
    requiredContext = contextList(raw.requiredContext),
    priority = priority,
    riskLevel = riskLevel,
    steps = steps,
    stepCount = #steps,
    pack = true,
    packName = packName,
  }
end

local function sanitizePack(raw, seen)
  if type(raw) ~= "table" then return nil end
  local packId = validId(raw.id, 32)
  if not packId or seen[packId] then return nil end
  local name = text(raw.name, 60) or packId

  local actions, actionIds = {}, {}
  if type(raw.actions) == "table" then
    for _, entry in ipairs(raw.actions) do
      if #actions >= M.MAX_ACTIONS then break end
      local action = sanitizeAction(packId, name, entry)
      if action and not actionIds[action.id] then
        actionIds[action.id] = true
        actions[#actions + 1] = action
      end
    end
  end

  local workflows, workflowIds = {}, {}
  if type(raw.workflows) == "table" then
    for _, entry in ipairs(raw.workflows) do
      if #workflows >= M.MAX_WORKFLOWS then break end
      local workflow = sanitizeWorkflow(packId, name, entry)
      if workflow and not workflowIds[workflow.id] then
        workflowIds[workflow.id] = true
        workflows[#workflows + 1] = workflow
      end
    end
  end

  if #actions == 0 and #workflows == 0 then return nil end
  return { id = packId, name = name, actions = actions, workflows = workflows }
end

-- Accepts `{ version, packs = {...} }`, a bare array, or a single pack object.
function M.sanitize(raw)
  local out = {}
  local source = raw
  if type(source) == "table" and type(source.packs) == "table" then source = source.packs end
  if type(source) ~= "table" then return out end

  if source[1] == nil then
    local pack = sanitizePack(source, {})
    if pack then out[1] = pack end
    return out
  end

  local seen = {}
  for _, entry in ipairs(source) do
    if #out >= M.MAX_PACKS then break end
    local pack = sanitizePack(entry, seen)
    if pack then
      seen[pack.id] = true
      out[#out + 1] = pack
    end
  end
  return out
end

function M.actions(packs)
  local out = {}
  for _, pack in ipairs(packs or {}) do
    for _, action in ipairs(pack.actions or {}) do out[#out + 1] = action end
  end
  return out
end

function M.workflows(packs)
  local out = {}
  for _, pack in ipairs(packs or {}) do
    for _, workflow in ipairs(pack.workflows or {}) do out[#out + 1] = workflow end
  end
  return out
end

function M.summary(packs)
  local actions, workflows = 0, 0
  for _, pack in ipairs(packs or {}) do
    actions = actions + #(pack.actions or {})
    workflows = workflows + #(pack.workflows or {})
  end
  return { packs = #(packs or {}), actions = actions, workflows = workflows }
end

return M
