--!nonstrict
-- Contextual Launcher - local Inbox capture.
--
-- Inbox is the "capture now, triage later" surface (docs/PRODUCT.md §7). An
-- item records the declared snapshot fields only: application, project, file,
-- URL, workspace and timestamp. `selection` is unavailable on this host and
-- `clipboardText` is never persisted, so an inbox item cannot smuggle a secret
-- out of the overlay.
--
-- Pure helpers only: the service owns persistence.

local Context = require("./context.luau")

local M = {}

local seq = 0

local function value(field)
  if Context.available(field) then return tostring(field.value) end
  return nil
end

function M.item(snap)
  seq = seq + 1
  local fields = snap.fields
  local item = {
    id = "inbox-" .. tostring(snap.takenAt) .. "-" .. tostring(seq),
    takenAt = snap.takenAt,
    kind = "capture",
    application = value(fields.application),
    project = value(fields.project),
    file = value(fields.file),
    url = value(fields.url),
    workspace = value(fields.workspace),
  }
  item.key = item.project or item.file or item.url or "global"
  return item
end

function M.label(item)
  if item == nil then return "" end
  local parts = {}
  if item.project then parts[#parts + 1] = Context.basename(item.project) end
  if item.file then parts[#parts + 1] = Context.basename(item.file) end
  if item.url then parts[#parts + 1] = Context.domain(item.url) end
  if #parts == 0 then parts[#parts + 1] = item.application or "No project context" end
  return table.concat(parts, " / ")
end

function M.push(list, item, limit)
  limit = math.max(1, math.floor(limit or 50))
  local out = { item }
  for _, existing in ipairs(list or {}) do
    if #out >= limit then break end
    if existing.id ~= item.id then out[#out + 1] = existing end
  end
  return out
end

function M.remove(list, id)
  local out = {}
  for _, item in ipairs(list or {}) do
    if item.id ~= id then out[#out + 1] = item end
  end
  return out
end

function M.find(list, id)
  for _, item in ipairs(list or {}) do
    if item.id == id then return item end
  end
  return nil
end

return M