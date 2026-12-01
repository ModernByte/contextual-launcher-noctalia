--!nonstrict
-- Contextual Launcher - persistent storage.
--
-- Atomic writes only: write to a temp file in the plugin data directory, then
-- rename over the target. Never writes inside noctalia.pluginDir().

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
-- back in. Mirrors `History.snapshotForRestore`.
local function cleanSnapshot(snapshot, reason)
  local out = {
    id = snapshot.id,
    takenAt = snapshot.takenAt,
    locked = true,
    fields = {},
    derived = snapshot.derived,
  }
  local unavailable = function(what)
    return { value = nil, source = "user", confidenceState = "unavailable", reason = what }
  end
  for name, f in pairs(snapshot.fields or {}) do
    if type(f) == "table" then
      out.fields[name] = {
        value = f.value,
        source = f.source,
        confidenceState = f.confidenceState,
        reason = f.reason,
      }
    else
      out.fields[name] = f
    end
  end
  out.fields.clipboardText = unavailable(reason)
  out.fields.selection = unavailable(reason)
  return out
end

-- Returns a preference whose snapshot is safe to store and to publish, or nil
-- when the record is not a snapshot at all.
function M.sanitizeLocked(pref)
  if type(pref) ~= "table" then return nil end
  local snapshot = pref.snapshot
  if type(snapshot) ~= "table" or type(snapshot.id) ~= "string" then return nil end
  if type(snapshot.fields) ~= "table" then return nil end
  return {
    snapshot = cleanSnapshot(snapshot, "not stored"),
    lockedAt = tonumber(pref.lockedAt) or 0,
    valid = pref.valid ~= false,
    invalidReason = pref.invalidReason,
  }
end

function M.loadLocked()
  local raw = M.read("locked.json", nil)
  if type(raw) ~= "table" then return nil end
  return M.sanitizeLocked(raw)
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