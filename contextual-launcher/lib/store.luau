--!nonstrict
-- Contextual Launcher - persistent storage.
--
-- Atomic writes only: write to a temp file in the plugin data directory, then
-- rename over the target. Never writes inside noctalia.pluginDir().

local Context = require("./context.luau")

local M = {}

local function dataDir()
  local ok, dir = pcall(noctalia.pluginDataDir)
  if not ok then return nil end
  return dir
end

function M.read(name, fallback)
  local dir = dataDir()
  if not dir then return fallback end
  local path = dir .. "/" .. name
  if not noctalia.fileExists(path) then return fallback end
  local raw = noctalia.readFile(path)
  if not raw or raw == "" then return fallback end
  local value, err = noctalia.json.decode(raw)
  if value == nil then
    noctalia.log("contextual: cannot parse " .. name .. ": " .. tostring(err))
    return fallback
  end
  return value
end

function M.write(name, value)
  local dir = dataDir()
  if not dir then return false end
  local path = dir .. "/" .. name
  local tmp = path .. ".tmp"
  local raw = noctalia.json.encode(value, true)
  if raw == nil then return false end
  if not noctalia.writeFile(tmp, raw .. "\n") then return false end
  if not noctalia.renameFile(tmp, path) then
    -- Rename can fail on some filesystems; fall back to a direct write.
    noctalia.writeFile(path, raw .. "\n")
  end
  return true
end

function M.remove(name)
  local dir = dataDir()
  if not dir then return end
  local path = dir .. "/" .. name
  if noctalia.fileExists(path) then noctalia.removeFile(path) end
end

function M.loadPins()
  local raw = M.read("pins.json", {})
  local pins = {}
  if type(raw) == "table" then
    for actionId, slot in pairs(raw) do
      local n = tonumber(slot)
      if type(actionId) == "string" and n and n >= 1 and n <= 5 then
        pins[actionId] = math.floor(n)
      end
    end
  end
  return pins
end

function M.savePins(pins)
  return M.write("pins.json", pins or {})
end

-- A locked snapshot is the one snapshot that goes to disk, comes back, and is
-- published to the UI. The transient fields are context for a single summon,
-- never a preference, so they are dropped on both sides of the file: a secret
-- must not reach `locked.json`, and a hand-edited file must not smuggle one
-- back in. `Context.stripTransient` is the single definition of "transient", so
-- history and the lock cannot drift apart.

-- Returns a preference whose snapshot is safe to store and to publish, or nil
-- when the record is not a snapshot at all. Unknown keys are carried through
-- as they are, on purpose: a future `schema`/`version` in `locked.json` must
-- not be silently dropped. The value was already in the file, so passing it
-- back does not put anything new on disk.
function M.sanitizeLocked(pref)
  if type(pref) ~= "table" then return nil end
  local snapshot = pref.snapshot
  -- A record without a string id is not a snapshot: refuse it whole rather
  -- than restoring half of it (stricter than the 0.12.0 reader, on purpose).
  if type(snapshot) ~= "table" or type(snapshot.id) ~= "string" then return nil end
  if type(snapshot.fields) ~= "table" then return nil end

  local out = {}
  for key, value in pairs(pref) do out[key] = value end
  out.snapshot = Context.stripTransient(snapshot, "not stored")
  out.lockedAt = tonumber(pref.lockedAt) or 0
  out.valid = pref.valid ~= false
  out.invalidReason = pref.invalidReason
  return out
end

function M.loadLocked()
  local raw = M.read("locked.json", nil)
  if type(raw) ~= "table" then return nil end
  local clean = M.sanitizeLocked(raw)
  if clean == nil then return nil end
  -- A record written by 0.12.0 still carries the clipboard on disk. Clearing it
  -- in memory is not enough: rewrite the file once, so the secret does not
  -- survive until the next lock/unlock.
  local stored = raw.snapshot and raw.snapshot.fields or {}
  -- "Is there text to scrub", not "is the field usable": a record whose value
  -- is present but marked unavailable still has a secret on disk.
  local function hasText(f)
    return type(f) == "table" and type(f.value) == "string" and f.value ~= ""
  end
  local wasDirty = hasText(stored.clipboardText) or hasText(stored.selection)
  if wasDirty then M.saveLocked(clean) end
  return clean
end

function M.saveLocked(pref)
  local clean = M.sanitizeLocked(pref)
  if clean == nil then return false end
  return M.write("locked.json", clean)
end

function M.clearLocked()
  M.remove("locked.json")
end

function M.loadHistory()
  local raw = M.read("history.json", nil)
  if type(raw) ~= "table" then return {} end
  local out = {}
  for _, item in ipairs(raw) do
    if type(item) == "table" and type(item.id) == "string" then
      out[#out + 1] = item
    end
  end
  return out
end

function M.saveHistory(history)
  return M.write("history.json", history or {})
end

function M.clearHistory()
  M.remove("history.json")
end

function M.loadInbox()
  local raw = M.read("inbox.json", nil)
  if type(raw) ~= "table" then return {} end
  local out = {}
  for _, item in ipairs(raw) do
    if type(item) == "table" and type(item.id) == "string" then
      out[#out + 1] = item
    end
  end
  return out
end

function M.saveInbox(inbox)
  return M.write("inbox.json", inbox or {})
end

function M.clearInbox()
  M.remove("inbox.json")
end

function M.loadMemory()
  return M.read("memory.json", nil)
end

function M.saveMemory(memory)
  return M.write("memory.json", memory)
end

function M.clearMemory()
  M.remove("memory.json")
end

function M.loadPacks()
  return M.read("packs.json", nil)
end

function M.savePacks(value)
  return M.write("packs.json", value)
end

return M