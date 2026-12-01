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

function M.loadLocked()
  local raw = M.read("locked.json", nil)
  if type(raw) ~= "table" then return nil end
  if type(raw.snapshot) ~= "table" or type(raw.snapshot.fields) ~= "table" then
    return nil
  end
  return {
    snapshot = raw.snapshot,
    lockedAt = tonumber(raw.lockedAt) or 0,
    valid = raw.valid ~= false,
    invalidReason = raw.invalidReason,
  }
end

function M.saveLocked(pref)
  return M.write("locked.json", pref)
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