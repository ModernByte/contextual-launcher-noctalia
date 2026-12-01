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

-- Terminals need a different path than editors. The focused window belongs to
-- the emulator, not to the shell: its own cwd is the directory the emulator was
-- launched in, so a user who `cd`s inside the window leaves the launcher behind
-- (Ghostty and Kitty are single-process - the shell is a child of a worker
-- thread, not the window process). The shell's cwd is the real context.
local MAX_TREE_CANDIDATES = 10
local MAX_TREE_DEPTH = 4

-- Breadth-first descendants of the window process. The nearest descendant is
-- usually the shell, which beats a helper process the emulator spawned.
local function listDescendants(rootPid, cb)
  noctalia.runAsync({ "ps", "-eo", "pid=,ppid=" }, function(res)
    if res.exitCode ~= 0 then
      cb({})
      return
    end

    local children = {}
    for _, line in ipairs(Context.splitLines(res.stdout)) do
      local pid, ppid = line:match("^%s*(%d+)%s+(%d+)%s*$")
      if pid and ppid then
        local parent = tonumber(ppid)
        children[parent] = children[parent] or {}
        table.insert(children[parent], tonumber(pid))
      end
    end

    local out, seen = {}, { [rootPid] = true }
    local queue, head = { { rootPid, 0 } }, 1
    while head <= #queue and #out < MAX_TREE_CANDIDATES do
      local entry = queue[head]
      head = head + 1
      if entry[2] < MAX_TREE_DEPTH then
        for _, child in ipairs(children[entry[1]] or {}) do
          if not seen[child] and #out < MAX_TREE_CANDIDATES then
            seen[child] = true
            out[#out + 1] = child
            queue[#queue + 1] = { child, entry[2] + 1 }
          end
        end
      end
    end
    cb(out)
  end, 2000)
end

local function resolveTerminal(pid, title, fields, cache, finishOnce)
  local function useProject(root, reason)
    fields.project = Context.field(root, "extractor", "verified", reason)
    finishOnce()
  end

  local function fromPids(pids, index)
    if index > #pids then
      -- Nothing in the tree resolved. Fall back to the emulator's own cwd, which
      -- is still right when the terminal was started inside a repository.
      resolveFromCwd(pid, nil, fields, cache, finishOnce)
      return
    end

    noctalia.runAsync({ "readlink", "/proc/" .. tostring(pids[index]) .. "/cwd" }, function(res)
      local dir = Context.trim(res.stdout)
      if res.exitCode ~= 0 or dir == "" then
        fromPids(pids, index + 1)
        return
      end
      resolveGitRoot(dir, function(root)
        if root then
          useProject(root, "shell cwd + git")
        else
          fromPids(pids, index + 1)
        end
      end)
    end, 2500)
  end

  -- A title that carries a directory is per-window, which is the only precise
  -- signal for single-instance emulators (one process, many windows).
  local titleDir = Context.parseTitleDir(title)
  local expanded = nil
  if titleDir ~= nil then
    expanded = titleDir:sub(1, 2) == "~/" and noctalia.expandPath(titleDir) or titleDir
  end

  if expanded ~= nil then
    resolveGitRoot(expanded, function(root)
      if root then
        useProject(root, "terminal title + git")
      else
        listDescendants(pid, function(pids) fromPids(pids, 1) end)
      end
    end)
    return
  end

  listDescendants(pid, function(pids) fromPids(pids, 1) end)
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
    resolveTerminal(pid, title, fields, cache, finishOnce)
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