--!nonstrict
-- Contextual Launcher - context extractors.
--
-- Resolves project roots and files from the focused window. Every extractor is
-- asynchronous, cached, and allowed to fail: a missing value stays unavailable.

local Context = require("./context.luau")

local M = {}

function M.newCache()
  return { project = {}, file = {} }
end

local function resolveGitRoot(dir, cb)
  noctalia.runAsync({ "git", "-C", dir, "rev-parse", "--show-toplevel" }, function(res)
    local root = Context.trim(res.stdout)
    if res.exitCode == 0 and root ~= "" then
      cb(root)
    else
      cb(nil)
    end
  end, 3000)
end

local function resolveProjectByName(name, cache, cb)
  if name == nil or name == "" then
    cb(nil)
    return
  end
  if cache.project[name] ~= nil then
    cb(cache.project[name] or nil)
    return
  end

  if Context.isAbsolutePath(name) then
    local ok = noctalia.fileExists(name .. "/.git")
    cache.project[name] = ok and name or false
    cb(ok and name or nil)
    return
  end

  local roots = {
    "~/DEV", "~/Projects", "~/projects", "~/src", "~/code",
    "~/Documents", "~/work", "~",
  }
  for _, root in ipairs(roots) do
    local expanded = noctalia.expandPath(root)
    if expanded then
      local candidate = expanded .. "/" .. name
      if noctalia.fileExists(candidate .. "/.git") then
        cache.project[name] = candidate
        cb(candidate)
        return
      end
    end
  end

  cache.project[name] = false
  cb(nil)
end

local function resolveFileByName(root, name, cache, cb)
  local key = root .. "|" .. name
  if cache.file[key] ~= nil then
    cb(cache.file[key] or nil)
    return
  end

  noctalia.runAsync({ "git", "-C", root, "ls-files", "--full-name" }, function(res)
    if res.exitCode ~= 0 then
      cache.file[key] = false
      cb(nil)
      return
    end

    local best = nil
    for _, line in ipairs(Context.splitLines(res.stdout)) do
      if Context.basename(line) == name then
        if best == nil or #line < #best then best = line end
      end
    end

    if best ~= nil then
      local path = root .. "/" .. best
      if noctalia.fileExists(path) then
        cache.file[key] = path
        cb(path)
        return
      end
    end

    cache.file[key] = false
    cb(nil)
  end, 5000)
end

-- Resolve a project from the process working directory. This is the fallback
-- for editors whose window title carries no path (a folder window, a title that
-- only names the app), and the primary path for terminals.
local function resolveFromCwd(pid, fileName, fields, cache, finishOnce)
  noctalia.runAsync({ "readlink", "/proc/" .. tostring(pid) .. "/cwd" }, function(res)
    local dir = Context.trim(res.stdout)
    if res.exitCode ~= 0 or dir == "" then
      fields.project = Context.unavailable("process cwd unavailable", "extractor")
      if fileName then fields.file = Context.unavailable("file path unavailable", "extractor") end
      finishOnce()
      return
    end

    resolveGitRoot(dir, function(root)
      if root == nil then
        fields.project = Context.unavailable("not a git repository", "extractor")
        if fileName then fields.file = Context.unavailable("file path unavailable", "extractor") end
        finishOnce()
        return
      end

      fields.project = Context.field(root, "extractor", "verified", "process cwd + git")
      if fileName == nil then
        finishOnce()
        return
      end

      resolveFileByName(root, fileName, cache, function(path)
        if path then
          fields.file = Context.field(path, "extractor", "inferred", "window title + git")
        else
          fields.file = Context.unavailable("file not found in project", "extractor")
        end
        finishOnce()
      end)
    end)
  end, 2500)
end

-- Mutates `fields` in place. `done` is called exactly once.
function M.enrich(fields, cache, done)
  local class = Context.available(fields["class"]) and tostring(fields["class"].value) or nil
  local title = Context.available(fields.title) and tostring(fields.title.value) or nil
  local pid = Context.available(fields.pid) and tonumber(fields.pid.value) or nil
  local derived = Context.deriveFlags(class)

  if derived.isPrivate then
    fields.project = Context.unavailable("app excluded by privacy", "extractor")
    fields.file = Context.unavailable("app excluded by privacy", "extractor")
    done()
    return
  end

  local finished = false
  local function finishOnce()
    if finished then return end
    finished = true
    done()
  end

  if derived.isTerminal and pid then
    resolveFromCwd(pid, nil, fields, cache, finishOnce)
    return
  end

  if derived.isEditor then
    local projectName, fileName = Context.parseTitle(title)

    if fileName and Context.isAbsolutePath(fileName) then
      fields.file = Context.field(fileName, "extractor", "inferred", "window title")
      resolveGitRoot(Context.dirname(fileName), function(root)
        if root then
          fields.project = Context.field(root, "extractor", "verified", "git root of the file")
        else
          fields.project = Context.unavailable("not a git repository", "extractor")
        end
        finishOnce()
      end)
      return
    end

    if projectName then
      resolveProjectByName(projectName, cache, function(root)
        if root == nil then
          -- The title named a project we could not find. The editor's working
          -- directory is a stronger signal than giving up.
          if pid then
            resolveFromCwd(pid, fileName, fields, cache, finishOnce)
          else
            fields.project = Context.unavailable("project not found", "extractor")
            fields.file = Context.unavailable("file path unavailable", "extractor")
            finishOnce()
          end
          return
        end

        fields.project = Context.field(root, "extractor", "verified", "project name + git")
        if fileName == nil then
          finishOnce()
          return
        end

        resolveFileByName(root, fileName, cache, function(path)
          if path then
            fields.file = Context.field(path, "extractor", "inferred", "window title + git")
          else
            fields.file = Context.unavailable("file not found in project", "extractor")
          end
          finishOnce()
        end)
      end)
      return
    end

    -- Folder windows and titles without a path: fall back to the process cwd.
    if pid then
      resolveFromCwd(pid, fileName, fields, cache, finishOnce)
      return
    end
  end

  finishOnce()
end

return M