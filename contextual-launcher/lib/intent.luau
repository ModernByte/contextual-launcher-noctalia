--!nonstrict
-- Contextual Launcher - intent search (M3).
--
-- PRODUCT.md § "Search understands intent, not only titles": a phrase such as
-- "prepare this file for review" may select a workflow. It must stay
-- predictable - a weak match only shows candidates, nothing runs by itself.
--
-- Pure data + string work. The palette uses this to boost a candidate; the
-- service is the only thing that can execute anything.

local M = {}

-- An intent needs *every* one of its tokens; the order does not matter, so
-- "review my changes" and "changes review" both resolve. Tokens are matched
-- against the query, never against the candidate list.
M.intents = {
  { tokens = { "prepare", "review" }, target = "workflow.review-changes" },
  { tokens = { "prepare", "changes" }, target = "workflow.review-changes" },
  { tokens = { "review", "changes" }, target = "workflow.review-changes" },
  { tokens = { "review", "diff" }, target = "workflow.review-changes" },
  { tokens = { "what", "changed" }, target = "workflow.review-changes" },
  { tokens = { "check", "changes" }, target = "workflow.review-changes" },
  { tokens = { "save", "review" }, target = "workflow.capture-review" },
  { tokens = { "capture", "review" }, target = "workflow.capture-review" },
  { tokens = { "save", "changes" }, target = "workflow.capture-review" },
  { tokens = { "open", "github" }, target = "git.open-remote" },
  { tokens = { "open", "terminal" }, target = "terminal.open-project" },
  { tokens = { "copy", "path" }, target = "file.copy-path" },
  { tokens = { "git", "status" }, target = "git.status" },
}

-- A phrase intent must be stronger than plain fuzzy noise, but weaker than an
-- exact alias match (4000) so the user's own words always win.
M.BOOST = 2500

function M.tokens(query)
  local out = {}
  for word in tostring(query or ""):lower():gmatch("[%w]+") do
    out[#out + 1] = word
  end
  return out
end

local function contains(list, value)
  for _, item in ipairs(list) do
    if item == value then return true end
  end
  return false
end

-- Returns `{ actionId, matched = n }` when exactly one intent matches, or nil
-- when nothing matches (weak query) or when two intents disagree (ambiguous -
-- show candidates, boost nothing).
function M.resolve(query)
  local words = M.tokens(query)
  if #words < 2 then return nil end

  local found = {}
  for _, intent in ipairs(M.intents) do
    local matched = true
    for _, token in ipairs(intent.tokens) do
      if not contains(words, token) then
        matched = false
        break
      end
    end
    if matched then found[#found + 1] = intent end
  end
  if #found == 0 then return nil end

  local target = found[1].target
  for _, intent in ipairs(found) do
    if intent.target ~= target then return nil end
  end

  return { actionId = target, matched = #found }
end

-- Boost map for a candidate list: `{ [actionId] = boost }`. The target is
-- boosted only when it is actually a candidate for this snapshot, so an intent
-- can never resurrect an unavailable action.
function M.boostFor(query, candidates)
  local resolved = M.resolve(query)
  if resolved == nil then return nil end
  for _, candidate in ipairs(candidates or {}) do
    if candidate.actionId == resolved.actionId then
      return { [resolved.actionId] = M.BOOST }
    end
  end
  return nil
end

return M
