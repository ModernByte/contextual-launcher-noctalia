--!nonstrict
-- Contextual Launcher - situation history and Context Diff.
--
-- A "situation" is a compact record of a snapshot, not a command log
-- (docs/PRODUCT.md §6). History is a local ring buffer; Context Diff compares
-- the current snapshot with the previous situation in the same project/file/url
-- group (docs/PRODUCT.md §3, docs/UX-SPEC.md "Context Mode").
--
-- Pure helpers only: persistence and the host stay in the service.

local Context = require("./context.luau")

local M = {}

-- The fields the diff and the situation identity care about. `title` and
-- `workspace` change too often to define a "situation", so they are not part
-- of the identity key.
local TRACKED = { "project", "file", "url", "application" }

local function value(field)
  if Context.available(field) then return tostring(field.value) end
  return nil
end

-- A full snapshot kept for Timeline jump-back. Clipboard text and selection are
-- deliberately erased: they are transient and may hold secrets, and the spec
-- never persists them.
function M.snapshotForRestore(snap)
  local copy = Context.deepCopySnapshot(snap)
  copy.locked = true
  copy.fields.clipboardText = Context.unavailable("not stored in history", "user")
  copy.fields.selection = Context.unavailable("not stored in history", "user")
  return copy
end

function M.record(snap)
  local fields = snap.fields
  local record = {
    id = snap.id,
    takenAt = snap.takenAt,
    application = value(fields.application),
    project = value(fields.project),
    file = value(fields.file),
    url = value(fields.url),
    workspace = value(fields.workspace),
    snapshot = M.snapshotForRestore(snap),
  }
  record.key = record.project or record.file or record.url or "global"
  return record
end

function M.find(list, id)
  for _, item in ipairs(list or {}) do
    if item.id == id then return item end
  end
  return nil
end

function M.key(record)
  return record.key or record.project or record.file or record.url or "global"
end

function M.keyForSnapshot(snap)
  local fields = snap.fields or {}
  return value(fields.project) or value(fields.file) or value(fields.url) or "global"
end

function M.same(a, b)
  if a == nil or b == nil then return false end
  for _, name in ipairs(TRACKED) do
    if a[name] ~= b[name] then return false end
  end
  return true
end

-- Newest-first ring buffer. Re-summoning the same situation refreshes the head
-- instead of pushing a duplicate, so history stays a list of situations rather
-- than a scroll of every open.
function M.push(list, record, limit)
  limit = math.max(1, math.floor(limit or 20))
  local out = { record }
  local source = list or {}
  local start = (source[1] and M.same(source[1], record)) and 2 or 1
  for index = start, #source do
    if #out >= limit then break end
    out[#out + 1] = source[index]
  end
  return out
end

function M.previous(list, record)
  local key = M.key(record)
  for _, item in ipairs(list or {}) do
    if item.id ~= record.id and M.key(item) == key then
      return item
    end
  end
  return nil
end

function M.label(record)
  if record == nil then return nil end
  local parts = {}
  if record.project then
    parts[#parts + 1] = Context.basename(record.project)
  end
  if record.file then
    parts[#parts + 1] = Context.basename(record.file)
  end
  if record.url then
    parts[#parts + 1] = Context.domain(record.url)
  end
  if #parts == 0 then
    parts[#parts + 1] = record.application or "No project context"
  end
  return table.concat(parts, " / ")
end

local function short(name, value)
  if value == nil then return "none" end
  if name == "project" or name == "file" then return Context.basename(value) end
  if name == "url" then return Context.domain(value) end
  return value
end

function M.diff(previous, current)
  if previous == nil or current == nil then return nil end

  local changes = {}
  for _, name in ipairs({ "project", "file", "url", "application", "workspace" }) do
    local before, after = previous[name], current[name]
    if before ~= after then
      changes[#changes + 1] = name .. ": "
        .. short(name, before) .. " → " .. short(name, after)
    end
  end

  -- The identity key is the same by construction; no field change means the
  -- situations differ only in volatile data (title), so there is nothing to show.
  if #changes == 0 then return nil end

  return {
    previous = M.label(previous),
    current = M.label(current),
    changes = changes,
  }
end

return M