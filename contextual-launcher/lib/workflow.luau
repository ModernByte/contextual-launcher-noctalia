--!nonstrict
-- Contextual Launcher - built-in workflows.
--
-- A workflow is a user-visible sequence, not a hidden macro (PRODUCT.md §5).
-- Definitions are data; the service owns execution, progress and cancellation.
-- Step execution lives in lib/actions.luau so the UI never runs side effects.
--
-- Stages that need an AI agent are M3 and deliberately absent: these built-ins
-- use only local git and Inbox capture.

local M = {}

local RISK_RANK = { safe = 1, ["local"] = 2, modify = 3, external = 4, critical = 5 }

local function maxRisk(steps)
  local worst, rank = "safe", 1
  for _, step in ipairs(steps) do
    local current = RISK_RANK[step.riskLevel] or 1
    if current > rank then worst, rank = step.riskLevel, current end
  end
  return worst
end

local defs = {
  {
    id = "workflow.review-changes",
    label = "Review current changes",
    description = "git status, diff stat and diff for the project",
    icon = "git-branch",
    category = "workflow",
    aliases = { "review", "changes", "diff", "review changes" },
    requiredContext = { "project" },
    priority = 55,
    steps = {
      { id = "status", label = "git status", riskLevel = "local", kind = "git-status" },
      { id = "stat", label = "diff stat", riskLevel = "local", kind = "git-diff-stat" },
      { id = "diff", label = "git diff", riskLevel = "local", kind = "git-diff" },
    },
  },
  {
    id = "workflow.capture-review",
    label = "Capture review",
    description = "git status, then capture the situation to the Inbox",
    icon = "inbox",
    category = "workflow",
    aliases = { "capture review", "save review", "review inbox" },
    requiredContext = { "project" },
    priority = 45,
    steps = {
      { id = "status", label = "git status", riskLevel = "local", kind = "git-status" },
      { id = "capture", label = "capture to Inbox", riskLevel = "modify", kind = "inbox-capture" },
    },
  },
}

for _, def in ipairs(defs) do
  def.riskLevel = maxRisk(def.steps)
  def.stepCount = #def.steps
end

local coreDefs = defs

-- Pack workflows (M4) arrive already validated and risk-computed by
-- lib/packs.luau. Registration never replaces a core workflow.
function M.registerPacks(packWorkflows)
  local all, byId = {}, {}
  for _, def in ipairs(coreDefs) do
    all[#all + 1] = def
    byId[def.id] = def
  end
  for _, def in ipairs(packWorkflows or {}) do
    if byId[def.id] == nil then
      all[#all + 1] = def
      byId[def.id] = def
    end
  end
  M.defs = all
  M.byId = byId
  return #all - #coreDefs
end

M.defs = coreDefs
M.byId = {}
for _, def in ipairs(coreDefs) do M.byId[def.id] = def end

function M.get(id)
  return M.byId[id]
end

function M.newRun(def, snapshotId, runId)
  local steps = {}
  for _, step in ipairs(def.steps) do
    steps[#steps + 1] = {
      id = step.id,
      label = step.label,
      kind = step.kind,
      riskLevel = step.riskLevel,
      command = step.command,
      status = "pending",
      lines = {},
    }
  end
  return {
    runId = runId,
    workflowId = def.id,
    title = def.label,
    snapshotId = snapshotId,
    stepIndex = 0,
    steps = steps,
  }
end

function M.current(run)
  if run == nil then return nil end
  return run.steps[run.stepIndex + 1]
end

function M.isRiskGated(step)
  if step == nil then return false end
  return step.riskLevel == "modify"
    or step.riskLevel == "external"
    or step.riskLevel == "critical"
end

return M