--!nonstrict
-- Contextual Launcher - command-mode search.
--
-- Deterministic alias + fuzzy matching through the host's native matcher.
-- Pinned actions stay first; results otherwise rank by match, then score.

local M = {}

-- `intent` is an optional `{ [actionId] = boost }` map produced by
-- lib/intent.luau. It only reorders; it never filters and never executes.
function M.filter(cands, query, intent)
  query = (query or ""):lower()
  if query == "" then return cands end

  local out = {}
  for _, c in ipairs(cands or {}) do
    local best = nil
    local label = tostring(c.label or ""):lower()

    if label:find(query, 1, true) == 1 then best = 3000 end
    local fuzzy = noctalia.fuzzyScore(query, label)
    if fuzzy and (best == nil or fuzzy > best) then best = fuzzy end

    for _, alias in ipairs(c.aliases or {}) do
      local a = tostring(alias):lower()
      if a == query then
        best = math.max(best or 0, 4000)
      elseif a:find(query, 1, true) then
        best = math.max(best or 0, 1500)
      end
      local afuzzy = noctalia.fuzzyScore(query, a)
      if afuzzy then best = math.max(best or 0, afuzzy - 100) end
    end

    -- A phrase intent is weaker than an exact alias (4000) and stronger than
    -- fuzzy noise, so the user's own words still win.
    if intent and intent[c.actionId] then
      best = math.max(best or 0, intent[c.actionId])
    end

    if best ~= nil then out[#out + 1] = { c = c, m = best } end
  end

  table.sort(out, function(a, b)
    if a.c.pinned ~= b.c.pinned then return a.c.pinned == true end
    if a.m ~= b.m then return a.m > b.m end
    return (a.c.score or 0) > (b.c.score or 0)
  end)

  local result = {}
  for _, item in ipairs(out) do result[#result + 1] = item.c end
  return result
end

return M