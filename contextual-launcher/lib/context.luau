--!nonstrict
-- Contextual Launcher - shared context model helpers.
--
-- Pure data helpers only: no side effects, no host calls except where noted.
-- Normative shapes live in docs/DATA-CONTRACTS.md.

local M = {}

local CONF_RANK = { verified = 3, inferred = 2, unavailable = 1 }

local APP_NAMES = {
  ["google-chrome"] = "Google Chrome",
  ["google-chrome-beta"] = "Google Chrome",
  ["chromium"] = "Chromium",
  ["firefox"] = "Firefox",
  ["brave-browser"] = "Brave",
  ["microsoft-edge"] = "Edge",
  ["zen"] = "Zen",
  ["vivaldi-stable"] = "Vivaldi",
  ["com.mitchellh.ghostty"] = "Ghostty",
  ["org.wezfurlong.wezterm"] = "WezTerm",
  ["Alacritty"] = "Alacritty",
  ["kitty"] = "Kitty",
  ["foot"] = "foot",
  ["org.gnome.Console"] = "Console",
  ["org.gnome.Terminal"] = "Terminal",
  ["konsole"] = "Konsole",
  ["code"] = "VS Code",
  ["code-oss"] = "VS Code",
  ["com.microsoft.VSCode"] = "VS Code",
  ["codium"] = "VSCodium",
  ["com.vscodium.codium"] = "VSCodium",
  ["cursor"] = "Cursor",
  ["zed"] = "Zed",
  ["dev.zed.Zed"] = "Zed",
  ["neovide"] = "Neovide",
  ["org.gnome.Nautilus"] = "Files",
  ["org.telegram.desktop"] = "Telegram",
  ["discord"] = "Discord",
  ["Slack"] = "Slack",
  ["Spotify"] = "Spotify",
}

local EDITOR_APPS = {
  code = true, ["code-oss"] = true, codium = true, cursor = true,
  ["com.microsoft.VSCode"] = true, ["com.vscodium.codium"] = true,
  zed = true, ["dev.zed.Zed"] = true, neovide = true, neovim = true,
  nvim = true, emacs = true, ["sublime_text"] = true, helix = true,
}

local TERMINAL_APPS = {
  ["com.mitchellh.ghostty"] = true, ["org.wezfurlong.wezterm"] = true,
  Alacritty = true, kitty = true, foot = true, ["org.gnome.Console"] = true,
  ["org.gnome.Terminal"] = true, konsole = true, xterm = true, tilix = true,
  terminator = true, ["dev.warp.Warp"] = true,
}

local BROWSER_APPS = {
  ["google-chrome"] = true, ["google-chrome-beta"] = true, chromium = true,
  firefox = true, ["brave-browser"] = true, ["microsoft-edge"] = true,
  zen = true, ["vivaldi-stable"] = true, ["org.mozilla.firefox"] = true,
}

local PRIVATE_APPS = {
  ["bitwarden"] = true, ["com.bitwarden.desktop"] = true,
  ["keepassxc"] = true, ["1password"] = true, ["com.onepassword"] = true,
  ["org.keepassxc.KeePassXC"] = true,
}

local APP_SUFFIXES = {
  "Visual Studio Code", "VSCodium", "Cursor", "Zed", "Neovide",
  "Sublime Text", "IntelliJ IDEA", "Neovim", "Emacs",
}

function M.field(value, source, confidenceState, reason)
  return { value = value, source = source, confidenceState = confidenceState, reason = reason }
end

function M.unavailable(reason, source)
  return { value = nil, source = source or "compositor", confidenceState = "unavailable", reason = reason }
end

function M.available(f)
  return f ~= nil and f.value ~= nil and f.value ~= "" and f.confidenceState ~= "unavailable"
end

function M.emptyFields()
  return {
    application = M.unavailable("no focused window"),
    title = M.unavailable("no focused window"),
    ["class"] = M.unavailable("no focused window"),
    pid = M.unavailable("no focused window"),
    workspace = M.unavailable("no workspace"),
    output = M.unavailable("no output"),
    project = M.unavailable("not resolved"),
    file = M.unavailable("not resolved"),
    url = M.unavailable("no url"),
    selection = M.unavailable("selection API unavailable"),
    clipboardText = M.unavailable("clipboard empty"),
  }
end

function M.deriveFlags(class)
  local c = class or ""
  return {
    isBrowser = BROWSER_APPS[c] == true,
    isTerminal = TERMINAL_APPS[c] == true,
    isEditor = EDITOR_APPS[c] == true,
    isMedia = c == "mpv" or c == "vlc" or c == "Spotify",
    isPrivate = PRIVATE_APPS[c] == true,
  }
end

function M.appDisplayName(class)
  if class == nil or class == "" then
    return "Unknown application"
  end
  return APP_NAMES[class] or class
end

function M.weakest(fields, names)
  local worst, worstName = "verified", nil
  for _, name in ipairs(names or {}) do
    local f = fields[name]
    local c = f and f.confidenceState or "unavailable"
    if (CONF_RANK[c] or 0) < (CONF_RANK[worst] or 0) then
      worst, worstName = c, name
    end
  end
  return worst, worstName
end

function M.hasContext(snap)
  local f = snap.fields
  -- "Context" means a target the actions can bind to, not just a focused app.
  return M.available(f.project) or M.available(f.file) or M.available(f.url)
end

function M.basename(path)
  if path == nil then return nil end
  local s = tostring(path):gsub("/+$", "")
  local name = s:match("([^/]+)$")
  return name or s
end

function M.dirname(path)
  if path == nil then return nil end
  local s = tostring(path):gsub("/+$", "")
  local dir = s:match("^(.*)/[^/]*$")
  if dir == nil or dir == "" then return "/" end
  return dir
end

function M.trim(s)
  if s == nil then return "" end
  return (tostring(s):gsub("^%s+", ""):gsub("%s+$", ""))
end

function M.splitLines(s)
  local out = {}
  if s == nil then return out end
  for line in tostring(s):gmatch("[^\r\n]+") do
    if line ~= "" then out[#out + 1] = line end
  end
  return out
end

function M.isAbsolutePath(s)
  if s == nil then return false end
  s = tostring(s)
  return s:sub(1, 1) == "/" or s:sub(1, 2) == "~/"
end

function M.isUrl(s)
  if s == nil then return false end
  return tostring(s):match("^https?://%S+$") ~= nil
end

function M.domain(url)
  if url == nil then return nil end
  local host = tostring(url):match("^https?://([^/]+)")
  return host or url
end

function M.shellQuote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

function M.hash(s)
  local h = 5381
  s = tostring(s or "")
  for i = 1, #s do
    h = ((h * 33) + s:byte(i)) % 4294967296
  end
  return h
end

-- Returns projectName, fileName. Both may be nil. The result is an inference
-- from the window title only; callers must mark it as such.
function M.parseTitle(title)
  if title == nil or title == "" then return nil, nil end
  local t = tostring(title)

  -- An absolute or ~/ path embedded in the title is the strongest signal.
  local abs = t:match("(/[%w%._%-/]+%.[%w]+)")
  if abs and M.isAbsolutePath(abs) then
    return M.basename(M.dirname(abs)), abs
  end

  local separator = " — "
  if not t:find(separator, 1, true) then
    separator = " – "
  end
  if not t:find(separator, 1, true) then
    separator = " - "
  end

  local parts = {}
  if t:find(separator, 1, true) then
    local start = 1
    while true do
      local a, b = t:find(separator, start, true)
      if not a then
        local p = M.trim(t:sub(start))
        if p ~= "" then parts[#parts + 1] = p end
        break
      end
      local p = M.trim(t:sub(start, a - 1))
      if p ~= "" then parts[#parts + 1] = p end
      start = b + 1
    end
  else
    parts = { t }
  end

  -- Drop a trailing application name ("file.cs - project - Visual Studio Code").
  local droppedAppSuffix = false
  if #parts > 1 then
    for _, app in ipairs(APP_SUFFIXES) do
      if parts[#parts] == app then
        table.remove(parts)
        droppedAppSuffix = true
        break
      end
    end
  end

  local function looksFile(s)
    local name, ext = s:match("^(.-)%.([%w]+)$")
    if name == nil or ext == nil then return false end
    if #ext < 1 or #ext > 5 then return false end
    -- A version-like token ("1.148.0") is not a file; an extension has letters.
    if not ext:match("%a") then return false end
    if name:find("[%s:]") then return false end
    return s:find("/", 1, true) == nil
  end

  if #parts >= 2 then
    if looksFile(parts[1]) then
      return parts[2], parts[1]
    end
    if looksFile(parts[#parts]) then
      return parts[1], parts[#parts]
    end
    -- No file in the title. With an app suffix dropped, the project is the
    -- last remaining part ("Release Notes: x - noctalia - Visual Studio Code");
    -- otherwise keep the historical first-part guess.
    return (droppedAppSuffix and parts[#parts] or parts[1]), nil
  end

  local only = parts[1]
  if only and looksFile(only) then return nil, only end
  return nil, nil
end

-- A terminal title usually carries the shell's directory ("~/DEV/app - fish",
-- "user@host: /srv/app"). Return the first path-looking segment; it is only a
-- hint - the caller still has to verify that it exists and is a repository.
-- A file path is returned as-is too: `git -C <file>` fails and the caller falls
-- back to the process tree, so nothing is guessed from it.
function M.parseTitleDir(title)
  if title == nil or title == "" then return nil end
  local t = tostring(title)
  local candidate = t:match("(~/[%w%._%-/]+)") or t:match("(/%w[%w%._%-/]*)")
  if candidate == nil then return nil end
  if not M.isAbsolutePath(candidate) then return nil end
  return candidate
end

function M.normalizeRemote(url)
  if url == nil then return nil end
  local s = M.trim(url)
  if s == "" then return nil end
  local host, path = s:match("^git@([^:]+):(.+)$")
  if host then
    s = "https://" .. host .. "/" .. path
  else
    local h2, p2 = s:match("^ssh://git@([^/]+)/(.+)$")
    if h2 then s = "https://" .. h2 .. "/" .. p2 end
  end
  s = s:gsub("^git://", "https://")
  s = s:gsub("%.git$", "")
  if s:match("^https?://") then return s end
  return nil
end

function M.deepCopyFields(fields)
  local out = {}
  for name, f in pairs(fields or {}) do
    if type(f) == "table" then
      out[name] = {
        value = f.value,
        source = f.source,
        confidenceState = f.confidenceState,
        reason = f.reason,
      }
    else
      out[name] = f
    end
  end
  return out
end

function M.deepCopyFlags(flags)
  local out = {}
  for k, v in pairs(flags or {}) do out[k] = v end
  return out
end

function M.deepCopySnapshot(snap)
  return {
    id = snap.id,
    takenAt = snap.takenAt,
    locked = snap.locked,
    fields = M.deepCopyFields(snap.fields),
    derived = M.deepCopyFlags(snap.derived),
  }
end

-- A snapshot that is stored or restored must not carry the transient fields:
-- they are context for a single summon, not data (docs/PRODUCT.md §12). The
-- input is never mutated, so a caller may still publish what it handed over.
-- One helper for every persistence path (history, lock), so the list of
-- transient fields cannot drift apart.
function M.stripTransient(snap, reason)
  local out = {
    id = snap.id,
    takenAt = snap.takenAt,
    locked = true,
    fields = M.deepCopyFields(snap.fields),
    derived = M.deepCopyFlags(snap.derived),
  }
  out.fields.clipboardText = M.unavailable(reason, "user")
  out.fields.selection = M.unavailable(reason, "user")
  return out
end

-- The same snapshot with the lock flag toggled. `fields` is shared on purpose:
-- a lock is a preference, not a new context (docs/UX-SPEC.md "While the session
-- is open"), and the published session must keep one view of the fields.
function M.withLocked(snap, locked)
  return {
    id = snap.id,
    takenAt = snap.takenAt,
    locked = locked == true,
    fields = snap.fields,
    derived = snap.derived,
  }
end

function M.header(snap)
  local f = snap.fields
  local app = M.available(f.application) and tostring(f.application.value) or nil
  local file = M.available(f.file) and M.basename(f.file.value) or nil
  local proj = M.available(f.project) and M.basename(f.project.value) or nil
  local url = M.available(f.url) and M.domain(f.url.value) or nil

  if not (file or proj or url) then
    return {
      text = "No project context",
      confidenceState = "unavailable",
      reason = "no project, file or url",
    }
  end

  local parts = {}
  if app then parts[#parts + 1] = app end
  if file then parts[#parts + 1] = file elseif url then parts[#parts + 1] = url end
  if proj then parts[#parts + 1] = proj end

  local present = {}
  for _, name in ipairs({ "file", "project", "url" }) do
    if M.available(f[name]) then present[#present + 1] = name end
  end
  local conf = M.weakest(f, present)
  local reason = nil
  if conf == "inferred" then
    for _, name in ipairs(present) do
      local field = f[name]
      if field and field.confidenceState == "inferred" then
        reason = field.reason
        break
      end
    end
  end
  return { text = table.concat(parts, " · "), confidenceState = conf, reason = reason }
end

-- Validate a locked snapshot: project and file must still exist on disk.
-- Returns (valid, reason) where reason is nil when valid.
-- Uses noctalia.fileExists (host API); in tests this is mocked.
function M.validateLocked(snap)
  local f = snap.fields
  if M.available(f.project) then
    if not noctalia.fileExists(tostring(f.project.value)) then
      return false, "project closed"
    end
  end
  if M.available(f.file) then
    if not noctalia.fileExists(tostring(f.file.value)) then
      return false, "file missing"
    end
  end
  return true, nil
end

return M