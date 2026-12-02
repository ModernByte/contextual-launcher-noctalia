-- Headless pure-logic harness for Contextual Launcher (Noctalia).
--
-- Run from the repository root:
--   lua tests/logic_test.lua
--
-- It mocks only the host surface the pure modules touch, so the ranking,
-- context parsing and compositor reducer can be checked without a live shell.
-- Stock Lua 5.4+ is enough; the modules under test are plain Luau data code.

local root = os.getenv("CL_PLUGIN_DIR") or "contextual-launcher"

-- --- host mock -------------------------------------------------------------
local fakeFuzzy = function(q, t)
  q, t = q:lower(), t:lower()
  if q == "" then return 0 end
  local qi, score, streak = 1, 0, 0
  for i = 1, #t do
    if t:sub(i, i) == q:sub(qi, qi) then
      qi = qi + 1; streak = streak + 1; score = score + streak
      if qi > #q then return score end
    else
      streak = 0
    end
  end
  return nil
end

_G.noctalia = {
  fuzzyScore = fakeFuzzy,
  log = function() end,
  tr = function(key) return key end,
  fileExists = function(path)
    local handle = io.open(path, "rb")
    if handle then handle:close(); return true end
    return false
  end,
  clipboardText = function() return nil end,
  copyToClipboard = function() return true end,
  expandPath = function(path)
    if path == nil then return nil end
    return (tostring(path):gsub("^~", "/home/me"))
  end,
}

-- --- require shim ----------------------------------------------------------
local cache = {}
local function fileExists(path)
  local handle = io.open(path, "rb")
  if handle then handle:close(); return true end
  return false
end

local function dirname(path)
  return path:match("^(.*)/[^/]*$") or "."
end

-- Relative paths resolve against the requiring file's directory, like Luau.
local baseStack = { root }

function require(path)
  local base = baseStack[#baseStack]
  local candidates = {}
  if path:sub(1, 2) == "./" then
    candidates[#candidates + 1] = base .. "/" .. path:sub(3)
  else
    candidates[#candidates + 1] = base .. "/" .. path
  end
  candidates[#candidates + 1] = root .. "/" .. path
  candidates[#candidates + 1] = root .. "/lib/" .. path:gsub("^%./", "")

  local chosen = nil
  for _, candidate in ipairs(candidates) do
    if fileExists(candidate) then chosen = candidate; break end
  end
  assert(chosen, "cannot resolve require: " .. path)
  if cache[chosen] ~= nil then return cache[chosen] end

  local chunk, err = loadfile(chosen)
  assert(chunk, err)
  baseStack[#baseStack + 1] = dirname(chosen)
  local mod = chunk()
  baseStack[#baseStack] = nil
  cache[chosen] = mod
  return mod
end

local Context = require("./lib/context.luau")
local Compositor = require("./lib/compositor.luau")
local Actions = require("./lib/actions.luau")
local Score = require("./lib/score.luau")
local Search = require("./lib/search.luau")
local History = require("./lib/history.luau")
local Inbox = require("./lib/inbox.luau")

-- --- assertions ------------------------------------------------------------
local pass, fail = 0, 0
local function check(name, cond, got)
  if cond then
    pass = pass + 1
  else
    fail = fail + 1
    print(("FAIL %-46s got=%s"):format(name, tostring(got)))
  end
end
local function eq(name, a, b) check(name, a == b, a) end

-- context: title parsing
local project, file = Context.parseTitle("AuthService.cs — ModernByte — Visual Studio Code")
eq("title: project", project, "ModernByte")
eq("title: file", file, "AuthService.cs")
project, file = Context.parseTitle("main.luau - myproj")
eq("title: project (file first)", project, "myproj")
eq("title: file (file first)", file, "main.luau")
project, file = Context.parseTitle("/home/me/src/app/index.ts")
eq("title: absolute project", project, "app")
eq("title: absolute file", file, "/home/me/src/app/index.ts")

-- VS Code release-notes tab: the version is not a file, the project is last.
project, file = Context.parseTitle("Release Notes: 1.148.0 - noctalia - Visual Studio Code")
eq("title: app suffix release notes project", project, "noctalia")
eq("title: app suffix release notes file", file, nil)
eq("app: wayland VS Code name", Context.appDisplayName("com.microsoft.VSCode"), "VS Code")
eq("app: wayland VS Code is editor", Context.deriveFlags("com.microsoft.VSCode").isEditor, true)

-- Terminal titles carry the shell's directory, not a file name.
eq("terminal title: home path", Context.parseTitleDir("~/DEV/app - fish"), "~/DEV/app")
eq("terminal title: absolute path", Context.parseTitleDir("user@host: /srv/app"), "/srv/app")
eq("terminal title: bare app name", Context.parseTitleDir("Ghostty"), nil)
eq("terminal title: empty", Context.parseTitleDir(nil), nil)
eq("terminal title: prose is not a path", Context.parseTitleDir("PR / review needed"), nil)

-- context: remotes and urls
eq("remote: scp form", Context.normalizeRemote("git@github.com:ModernByte/contextual-launcher.git"),
   "https://github.com/ModernByte/contextual-launcher")
eq("remote: https form", Context.normalizeRemote("https://gitlab.com/a/b.git"),
   "https://gitlab.com/a/b")
eq("remote: garbage is nil", Context.normalizeRemote("not a remote"), nil)
eq("url: valid", Context.isUrl("https://noctalia.dev/x"), true)
eq("url: invalid", Context.isUrl("noctalia.dev"), false)

-- context: header and confidence
local fields = Context.emptyFields()
fields.project = Context.field("/home/me/src/ModernByte", "extractor", "verified", "git")
fields.file = Context.field("/home/me/src/ModernByte/src/AuthService.cs", "extractor", "inferred", "window title")
fields.application = Context.field("VS Code", "compositor", "verified", "focused window")
local header = Context.header({ fields = fields })
eq("header: app+file+project", header.text, "VS Code · AuthService.cs · ModernByte")
eq("header: weakest field wins", header.confidenceState, "inferred")
eq("header: empty", Context.header({ fields = Context.emptyFields() }).text, "No project context")

-- compositor: niri reducer
local state = Compositor.newState()
Compositor.handle(state, "niri", "WorkspacesChanged", { workspaces = {
  { id = 1, idx = 1, name = "web", output = "DP-1", is_active = true, is_focused = true },
  { id = 2, idx = 2, name = "empty", output = "DP-1", is_active = false, is_focused = false },
} })
Compositor.handle(state, "niri", "WindowsChanged", { windows = {
  { id = 10, title = "t", app_id = "code", pid = 42, is_focused = true },
} })
eq("niri: focused window", Compositor.focusedWindow(state).app_id, "code")
eq("niri: focused workspace", Compositor.focusedWorkspace(state).name, "web")
Compositor.handle(state, "niri", "WindowFocusChanged", { id = nil })
-- The overlay takes keyboard focus; niri reports id=nil and the app must survive.
eq("niri: focus loss retains app", Compositor.focusedWindow(state).app_id, "code")
-- Switching to an empty workspace is a real loss, not the overlay.
Compositor.handle(state, "niri", "WorkspaceActivated", { id = 2, focused = true })
eq("niri: empty workspace clears", Compositor.focusedWindow(state), nil)
Compositor.handle(state, "niri", "WindowFocusChanged", { id = 10 })
eq("niri: focus regained", Compositor.focusedWindow(state).pid, 42)
Compositor.reset(state)
eq("niri: reset clears", Compositor.focusedWindow(state), nil)

-- enrich: an editor whose title has no path falls back to the process cwd
noctalia.runAsync = function(argv, cb)
  if argv[1] == "readlink" then
    cb({ exitCode = 0, stdout = "/home/me/DEV/contextual-launcher\n", stderr = "" })
  elseif argv[1] == "git" and argv[4] == "rev-parse" then
    cb({ exitCode = 0, stdout = "/home/me/DEV/contextual-launcher\n", stderr = "" })
  else
    cb({ exitCode = 1, stdout = "", stderr = "" })
  end
end
local Enrich = require("./lib/enrich.luau")
local editorFields = Context.emptyFields()
editorFields.class = Context.field("code", "compositor", "verified", "focused window")
editorFields.title = Context.field("contextual-launcher", "compositor", "verified", "focused window")
editorFields.pid = Context.field(4242, "compositor", "verified", "focused window")
local enrichDone = false
Enrich.enrich(editorFields, Enrich.newCache(), function() enrichDone = true end)
eq("enrich: done", enrichDone, true)
eq("enrich: cwd project", editorFields.project.value, "/home/me/DEV/contextual-launcher")
eq("enrich: cwd verified", editorFields.project.confidenceState, "verified")
eq("enrich: cwd reason", editorFields.project.reason, "process cwd + git")

-- An editor with no usable title still resolves through its cwd.
local untitledEditor = Context.emptyFields()
untitledEditor.class = Context.field("com.microsoft.VSCode", "compositor", "verified", "focused window")
untitledEditor.pid = Context.field(4243, "compositor", "verified", "focused window")
local untitledDone = false
Enrich.enrich(untitledEditor, Enrich.newCache(), function() untitledDone = true end)
eq("enrich: untitled done", untitledDone, true)
eq("enrich: untitled project", untitledEditor.project.value, "/home/me/DEV/contextual-launcher")

-- Terminals: the emulator's cwd is not the shell's cwd. Ghostty/Kitty are
-- single-process and the shell is a child of a worker thread, so the window
-- pid's own cwd stays on the launch directory.
local REPO = "/home/me/DEV/contextual-launcher"
local REPO2 = "/home/me/src/other"
local gitRoots = { [REPO] = REPO, [REPO2] = REPO2, [REPO .. "/noctalia"] = REPO }
local tree = { ["295233"] = "/home/me", ["295270"] = REPO }
local psOutput = " 295233 937\n 295270 295233\n"
local psCalls = 0

local function mockTerminal()
  noctalia.runAsync = function(argv, cb)
    if argv[1] == "ps" then
      psCalls = psCalls + 1
      cb({ exitCode = 0, stdout = psOutput, stderr = "" })
    elseif argv[1] == "readlink" then
      local pid = argv[2]:match("/proc/(%d+)/cwd")
      local cwd = tree[pid]
      cb({ exitCode = cwd and 0 or 1, stdout = (cwd or "") .. "\n", stderr = "" })
    elseif argv[1] == "git" and argv[4] == "rev-parse" then
      local root = gitRoots[argv[3]]
      cb({ exitCode = root and 0 or 1, stdout = root and (root .. "\n") or "", stderr = "" })
    else
      cb({ exitCode = 1, stdout = "", stderr = "" })
    end
  end
end

local function terminalFields(class, title, pid)
  local f = Context.emptyFields()
  f.class = Context.field(class, "compositor", "verified", "focused window")
  if title ~= nil then
    f.title = Context.field(title, "compositor", "verified", "focused window")
  end
  f.pid = Context.field(pid, "compositor", "verified", "focused window")
  return f
end

mockTerminal()
psCalls = 0
local ghostty = terminalFields("com.mitchellh.ghostty", "Ghostty", 295233)
local ghosttyDone = false
Enrich.enrich(ghostty, Enrich.newCache(), function() ghosttyDone = true end)
eq("terminal: done", ghosttyDone, true)
eq("terminal: shell cwd beats emulator cwd", ghostty.project.value, REPO)
eq("terminal: shell reason", ghostty.project.reason, "shell cwd + git")
eq("terminal: tree walked", psCalls, 1)

-- A title that carries the directory is per-window: the only precise signal
-- when one process hosts several windows.
psCalls = 0
local titled = terminalFields("kitty", "~/DEV/contextual-launcher/noctalia - fish", 4244)
Enrich.enrich(titled, Enrich.newCache(), function() end)
eq("terminal: title path", titled.project.value, REPO)
eq("terminal: title reason", titled.project.reason, "terminal title + git")
eq("terminal: title skips ps", psCalls, 0)

-- A title path that is not a repository falls back to the shell tree.
psCalls = 0
local notRepo = terminalFields("kitty", "~/tmp - fish", 295233)
Enrich.enrich(notRepo, Enrich.newCache(), function() end)
eq("terminal: non-repo title falls back", notRepo.project.value, REPO)
eq("terminal: non-repo title reason", notRepo.project.reason, "shell cwd + git")

-- A file in the title is not a directory: `git -C <file>` fails, no guessing.
local fileTitle = terminalFields("Alacritty", "~/DEV/contextual-launcher/README.md - nvim", 295233)
Enrich.enrich(fileTitle, Enrich.newCache(), function() end)
eq("terminal: file title falls back", fileTitle.project.value, REPO)

-- The shell wins even when the emulator's own cwd is a repository.
tree["295233"] = REPO
tree["295270"] = REPO2
local moved = terminalFields("com.mitchellh.ghostty", "Ghostty", 295233)
Enrich.enrich(moved, Enrich.newCache(), function() end)
eq("terminal: user cd wins", moved.project.value, REPO2)

-- No descendants: keep the emulator cwd fallback (terminal started in a repo).
tree["295233"] = REPO
psOutput = ""
local noTree = terminalFields("com.mitchellh.ghostty", "Ghostty", 295233)
Enrich.enrich(noTree, Enrich.newCache(), function() end)
eq("terminal: emulator cwd fallback", noTree.project.value, REPO)
eq("terminal: emulator reason", noTree.project.reason, "process cwd + git")
psOutput = " 295233 937\n 295270 295233\n"

-- score: ranking, inferred vs verified, pins, Quick cap
local snapshot = { fields = Context.deepCopyFields(fields), derived = Context.deriveFlags("code") }
local candidates = Score.candidates(snapshot, {})
check("score: has candidates", #candidates > 0, #candidates)
-- An inferred file target sorts below verified-context peers (DATA-CONTRACTS).
eq("score: verified peer first", candidates[1].actionId, "git.status")
local hasFileCandidate = false
for _, candidate in ipairs(candidates) do
  if candidate.actionId == "file.copy-path" then
    hasFileCandidate = true
    eq("score: file is inferred", candidate.contextConfidence, "inferred")
  end
end
check("score: file candidate present", hasFileCandidate, hasFileCandidate)

local pinned = Score.candidates(snapshot, { ["terminal.open"] = 2 })
eq("score: pin first", pinned[1].actionId, "terminal.open")
eq("score: pin shortcut", pinned[1].stableShortcut, "Ctrl+2")
check("score: quick <= 5", #Score.quick(candidates, 5) <= 5, #Score.quick(candidates, 5))

-- Quick Mode is actions only; workflows are Command Mode results (UX-SPEC).
local quickHasWorkflow = false
for _, candidate in ipairs(Score.quick(candidates, 5)) do
  if candidate.kind == "workflow" then quickHasWorkflow = true end
end
eq("score: quick excludes workflows", quickHasWorkflow, false)

-- universal commands survive an empty context (invariant 10)
local emptyCandidates = Score.candidates(
  { fields = Context.emptyFields(), derived = Context.deriveFlags(nil) }, {})
local universal = false
for _, candidate in ipairs(emptyCandidates) do
  if candidate.actionId == "terminal.open" then universal = true end
end
check("score: universal on empty context", universal, universal)

-- actions: risk policy and preview/undo contract
eq("risk: external previews", Actions.needsPreview(Actions.get("git.push"), false), true)
eq("risk: safe runs immediately", Actions.needsPreview(Actions.get("terminal.open"), false), false)
eq("risk: Ctrl+Enter forces preview", Actions.needsPreview(Actions.get("terminal.open"), true), true)
eq("preview: push cannot undo",
   Actions.preview(Actions.get("git.push"), snapshot).supportsUndo, false)
eq("preview: copy path can undo",
   Actions.preview(Actions.get("file.copy-path"), snapshot).supportsUndo, true)

-- history / Context Diff
local recordA = History.record(snapshot)
eq("history: identity key", recordA.key, "/home/me/src/ModernByte")
eq("history: keeps file", recordA.file,
   "/home/me/src/ModernByte/src/AuthService.cs")

local historyList = History.push({}, recordA, 2)
eq("history: push head", historyList[1].id, recordA.id)

local duplicate = {
  id = "snap-b", takenAt = 2,
  project = recordA.project, file = recordA.file, url = recordA.url,
  application = recordA.application, workspace = recordA.workspace,
  key = recordA.key,
}
local deduped = History.push(historyList, duplicate, 2)
eq("history: dedupe head", deduped[1].id, "snap-b")
eq("history: dedupe length", #deduped, 1)

local changed = {
  id = "snap-c", takenAt = 3,
  project = recordA.project,
  file = "/home/me/src/ModernByte/src/Main.cs",
  url = recordA.url, application = recordA.application,
  workspace = recordA.workspace, key = recordA.key,
}
local previous = History.previous(historyList, changed)
eq("history: previous same project", previous.id, recordA.id)
local delta = History.diff(previous, changed)
check("diff: present", delta ~= nil, delta)
eq("diff: previous label", delta.previous, "ModernByte / AuthService.cs")
eq("diff: current label", delta.current, "ModernByte / Main.cs")
check("diff: file change line",
  delta.changes[1]:find("file: AuthService.cs", 1, true) ~= nil, delta.changes[1])
eq("diff: identical is nil", History.diff(recordA, recordA), nil)

local capped = {}
for i = 1, 5 do
  capped = History.push(capped, { id = "r" .. i, takenAt = i, project = "/p" .. i, key = "/p" .. i }, 3)
end
eq("history: ring limit", #capped, 3)
eq("history: newest first", capped[1].id, "r5")

-- Timeline jump-back: full snapshots are stored, but never clipboard/selection.
local snapWithSecrets = Context.deepCopySnapshot(snapshot)
snapWithSecrets.fields.clipboardText =
  Context.field("secret-token", "clipboard", "verified", "clipboard")
snapWithSecrets.fields.selection =
  Context.field("secret-selection", "selection", "verified", "selection")
local stored = History.snapshotForRestore(snapWithSecrets)
eq("timeline: stored is locked", stored.locked, true)
eq("timeline: project kept", stored.fields.project.value, "/home/me/src/ModernByte")
eq("timeline: clipboard stripped", stored.fields.clipboardText.confidenceState, "unavailable")
eq("timeline: clipboard value nil", stored.fields.clipboardText.value, nil)
eq("timeline: selection stripped", stored.fields.selection.confidenceState, "unavailable")
eq("history: record carries a snapshot", type(History.record(snapshot).snapshot), "table")
eq("history: keyForSnapshot", History.keyForSnapshot(snapshot), "/home/me/src/ModernByte")
eq("history: find", History.find({ duplicate, changed }, "snap-c").id, "snap-c")
eq("history: find missing", History.find({ duplicate }, "nope"), nil)

-- inbox capture
local inboxItem = Inbox.item(snapshot)
eq("inbox: kind", inboxItem.kind, "capture")
eq("inbox: project", inboxItem.project, "/home/me/src/ModernByte")
eq("inbox: label", Inbox.label(inboxItem), "ModernByte / AuthService.cs")
eq("inbox: no clipboard", inboxItem.clipboardText, nil)
eq("inbox: no selection", inboxItem.selection, nil)

local inboxList = Inbox.push({}, inboxItem, 2)
eq("inbox: push head", inboxList[1].id, inboxItem.id)
local secondItem = { id = "inbox-2", takenAt = 2, project = "/p2" }
inboxList = Inbox.push(inboxList, secondItem, 2)
eq("inbox: newest first", inboxList[1].id, "inbox-2")
eq("inbox: ring limit", #inboxList, 2)
local afterRemove = Inbox.remove(inboxList, "inbox-2")
eq("inbox: remove length", #afterRemove, 1)
eq("inbox: removed id gone", afterRemove[1].id, inboxItem.id)
eq("inbox: find", Inbox.find(inboxList, "inbox-2").id, "inbox-2")
eq("inbox: find missing", Inbox.find(inboxList, "nope"), nil)

local captureDef = Actions.get("inbox.capture")
eq("inbox: modify risk", captureDef.riskLevel, "modify")
eq("inbox: always previews", Actions.needsPreview(captureDef, false), true)
local capturePreview = Actions.preview(captureDef, snapshot)
eq("inbox: undo supported", capturePreview.supportsUndo, true)
local excludesClipboard = false
for _, name in ipairs(capturePreview.excluded or {}) do
  if name == "clipboard text" then excludesClipboard = true end
end
check("inbox: preview excludes clipboard", excludesClipboard, excludesClipboard)

-- inbox capture execution + undo through the service action path, with an
-- in-memory store so the host filesystem is not touched.
local Store = require("./store.luau")
local inboxMemory = {}
Store.loadInbox = function() return inboxMemory end
Store.saveInbox = function(list) inboxMemory = list; return true end

local captureResult = nil
Actions.execute("inbox.capture", snapshot, function(result) captureResult = result end)
eq("inbox exec: ok", captureResult and captureResult.ok, true)
eq("inbox exec: one item", #inboxMemory, 1)
eq("inbox exec: project stored", inboxMemory[1].project, "/home/me/src/ModernByte")
eq("inbox exec: undo closure", type(captureResult.undo), "function")
captureResult.undo()
eq("inbox undo: emptied", #inboxMemory, 0)

-- lock persistence: the lock is the one snapshot that is stored, restored and
-- published, so the transient fields must be dropped on both sides of the file
-- (PRODUCT §12; History.snapshotForRestore already does it for history).
local lockSnap = {
  id = "snap-lock", takenAt = 7, locked = false,
  fields = Context.deepCopyFields(snapshot.fields),
  derived = snapshot.derived,
}
lockSnap.fields.clipboardText = Context.field("hunter2 secret", "clipboard", "verified", "clipboard")
lockSnap.fields.selection = Context.field("private selection", "selection", "verified", "selection")

local lockWrite = nil
local lockWrites = 0
local storeWrite = Store.write
Store.write = function(name, value)
  lockWrites = lockWrites + 1
  lockWrite = { name = name, value = value }
  return true
end
local storeRead = Store.read
Store.read = function(_, fallback)
  return { snapshot = lockSnap, lockedAt = 7, valid = true }, fallback
end

eq("lock: write accepted", Store.saveLocked({ snapshot = lockSnap, lockedAt = 7, valid = true }), true)
eq("lock: writes locked.json", lockWrite and lockWrite.name, "locked.json")
check("lock: snapshot stored", lockWrite ~= nil and type(lockWrite.value.snapshot) == "table")
eq("lock: clipboard dropped on write", lockWrite.value.snapshot.fields.clipboardText.value, nil)
eq("lock: selection dropped on write", lockWrite.value.snapshot.fields.selection.value, nil)
eq("lock: stored reason", lockWrite.value.snapshot.fields.clipboardText.reason, "not stored")
eq("lock: snapshot marked locked", lockWrite.value.snapshot.locked, true)
eq("lock: project kept", lockWrite.value.snapshot.fields.project.value, snapshot.fields.project.value)
eq("lock: file kept", lockWrite.value.snapshot.fields.file.value, snapshot.fields.file.value)
eq("lock: caller snapshot untouched", lockSnap.fields.clipboardText.value, "hunter2 secret")

-- the same on the way back in: a hand-edited file cannot smuggle a secret,
-- and a record written by 0.12.0 is rewritten once so the secret stops
-- sitting on disk.
local writesBefore = lockWrites
local restoredPref = Store.loadLocked()
-- The rewrite is a write of its own; other checks below must not look at a
-- later one by accident.
local rewrite = lockWrite
check("lock: restored", restoredPref ~= nil)
eq("lock: restored clipboard cleared", restoredPref.snapshot.fields.clipboardText.value, nil)
eq("lock: restored selection cleared", restoredPref.snapshot.fields.selection.value, nil)
eq("lock: restored file kept", restoredPref.snapshot.fields.file.value, snapshot.fields.file.value)
eq("lock: restored valid", restoredPref.valid, true)
eq("lock: restored lockedAt", restoredPref.lockedAt, 7)
eq("lock: legacy dirty record rewritten", lockWrites, writesBefore + 1)
eq("lock: the rewrite is clean", rewrite.value.snapshot.fields.clipboardText.value, nil)

-- a clean record is not rewritten on every start
local cleanRead = Store.read
Store.read = function(_, fallback) return Store.sanitizeLocked({ snapshot = lockSnap, lockedAt = 7 }), fallback end
local writesBeforeClean = lockWrites
Store.loadLocked()
eq("lock: a clean record is left alone", lockWrites, writesBeforeClean)
Store.read = cleanRead

-- a value that is present but marked unavailable still has a secret on disk:
-- "is there text to scrub" is not "is the field usable"
local hiddenSecret = Context.deepCopySnapshot(lockSnap)
hiddenSecret.fields.selection = Context.unavailable("stale", "user")
hiddenSecret.fields.clipboardText = {
  value = "hunter2 secret", source = "clipboard",
  confidenceState = "unavailable", reason = "stale",
}
Store.read = function(_, fallback) return { snapshot = hiddenSecret, lockedAt = 7 }, fallback end
local writesBeforeHidden = lockWrites
local hiddenPref = Store.loadLocked()
eq("lock: hidden secret rewritten", lockWrites, writesBeforeHidden + 1)
eq("lock: hidden secret cleared in memory", hiddenPref.snapshot.fields.clipboardText.value, nil)
eq("lock: hidden secret cleared on disk", lockWrite.value.snapshot.fields.clipboardText.value, nil)
Store.read = function(_, fallback)
  return { snapshot = lockSnap, lockedAt = 7, valid = true }, fallback
end

-- a record that is not a snapshot is refused whole, not half-loaded
eq("lock: garbage refused", Store.sanitizeLocked({ snapshot = "nope" }), nil)
eq("lock: missing id refused", Store.sanitizeLocked({ snapshot = { fields = {} } }), nil)
eq("lock: nil refused", Store.sanitizeLocked(nil), nil)

-- unknown keys survive, so a future field in locked.json is not dropped
eq("lock: unknown key kept", Store.sanitizeLocked({
  snapshot = lockSnap, lockedAt = 7, schema = 2,
}).schema, 2)

Store.write = storeWrite
Store.read = storeRead

-- Lock is a flag, not a new context: the snapshot object is replaced, but the
-- `fields` table is the very same one, and the input is not mutated.
local lockTarget = {
  id = "snap-flag", takenAt = 9, locked = false,
  fields = { project = Context.field("/p", "git", "verified", nil) },
  derived = { isEditor = true },
}
local toggled = Context.withLocked(lockTarget, true)
eq("lock: flag set", toggled.locked, true)
eq("lock: id kept", toggled.id, "snap-flag")
eq("lock: takenAt kept", toggled.takenAt, 9)
check("lock: fields shared", rawequal(toggled.fields, lockTarget.fields), toggled.fields ~= nil)
eq("lock: input untouched", lockTarget.locked, false)
local untoggled = Context.withLocked(lockTarget, false)
eq("unlock: flag cleared", untoggled.locked, false)
check("unlock: fields still shared", rawequal(untoggled.fields, lockTarget.fields), untoggled.fields ~= nil)

-- One definition of "transient", used by history and by the lock.
local stripped = Context.stripTransient(lockSnap, "not stored")
eq("transient: clipboard cleared", stripped.fields.clipboardText.value, nil)
eq("transient: selection cleared", stripped.fields.selection.value, nil)
eq("transient: reason kept", stripped.fields.clipboardText.reason, "not stored")
eq("transient: marked locked", stripped.locked, true)
eq("transient: caller untouched", lockSnap.fields.clipboardText.value, "hunter2 secret")
local historyCopy = History.snapshotForRestore(lockSnap)
eq("transient: history reason", historyCopy.fields.clipboardText.reason, "not stored in history")

-- search: alias and fuzzy
local byAlias = Search.filter(candidates, "push")
check("search: alias", #byAlias >= 1 and byAlias[1].actionId == "git.push", #byAlias)
local byFuzzy = Search.filter(candidates, "stt")
check("search: fuzzy", #byFuzzy >= 1 and byFuzzy[1].actionId == "git.status", #byFuzzy)
-- the intent phrase itself is only ranking input; nothing runs automatically.
eq("search: no match", #Search.filter(candidates, "zzzz"), 0)

local Intent = require("./lib/intent.luau")
eq("intent: single word is weak", Intent.resolve("review"), nil)
eq("intent: unrelated phrase", Intent.resolve("deploy the thing"), nil)
local intentReview = Intent.resolve("prepare this file for review")
check("intent: review phrase", intentReview ~= nil and intentReview.actionId == "workflow.review-changes",
  intentReview and intentReview.actionId)
local intentSave = Intent.resolve("save this for review please")
check("intent: save phrase", intentSave ~= nil and intentSave.actionId == "workflow.capture-review",
  intentSave and intentSave.actionId)
eq("intent: word order free", Intent.resolve("changes review").actionId, "workflow.review-changes")
eq("intent: partial tokens are weak", Intent.resolve("prepare something"), nil)
-- Ambiguous phrases boost nothing instead of guessing.
local ambiguous = Intent.resolve("save review changes")
eq("intent: ambiguous", ambiguous, nil)
-- A phrase finds the workflow even when no alias matches, and never runs it.
local phraseHits = Search.filter(candidates, "prepare this file for review",
  Intent.boostFor("prepare this file for review", candidates))
check("intent: phrase surfaces workflow",
  #phraseHits >= 1 and phraseHits[1].actionId == "workflow.review-changes",
  phraseHits[1] and phraseHits[1].actionId)
-- An exact alias still beats a phrase intent.
local aliasBeatsIntent = Search.filter(candidates, "open terminal",
  Intent.boostFor("open terminal", candidates))
eq("intent: exact alias wins", aliasBeatsIntent[1].actionId, "terminal.open")
-- The intent can only promote a candidate that exists for this snapshot.
eq("intent: no resurrection", Intent.boostFor("prepare review", {}), nil)

-- workflow definitions + run engine
local Workflow = require("./lib/workflow.luau")
local reviewDef = Workflow.get("workflow.review-changes")
check("wf: review def exists", reviewDef ~= nil, reviewDef)
eq("wf: review risk", reviewDef.riskLevel, "local")
eq("wf: review steps", reviewDef.stepCount, 3)
eq("wf: capture def risk", Workflow.get("workflow.capture-review").riskLevel, "modify")

local run = Workflow.newRun(reviewDef, snapshot.id, "wf-1")
eq("wf: run id", run.runId, "wf-1")
eq("wf: run workflowId", run.workflowId, "workflow.review-changes")
eq("wf: steps initialized", #run.steps, 3)
eq("wf: first pending", run.steps[1].status, "pending")
eq("wf: current step", Workflow.current(run).id, "status")
eq("wf: isRiskGated local", Workflow.isRiskGated(Workflow.current(run)), false)
run.stepIndex = 1
local statStep = Workflow.current(run)
eq("wf: local step not gated", Workflow.isRiskGated(statStep), false)
-- capture-review's second step is `modify`, so it must stop for confirmation.
local captureRun = Workflow.newRun(Workflow.get("workflow.capture-review"), snapshot.id, "wf-2")
captureRun.stepIndex = 1
local captureStep = Workflow.current(captureRun)
eq("wf: capture step risk", captureStep.riskLevel, "modify")
eq("wf: capture step isRiskGated", Workflow.isRiskGated(captureStep), true)

-- workflow candidates from score.luau (uses the same candidates array above)
local wfCandidates = {}
for _, c in ipairs(candidates) do
  if c.category == "workflow" then wfCandidates[#wfCandidates+1] = c end
end
check("wf: candidates present", #wfCandidates >= 2, #wfCandidates)
local hasReviewCand = false
for _, c in ipairs(wfCandidates) do
  if c.actionId == "workflow.review-changes" and c.kind == "workflow" and c.stepCount == 3 then
    hasReviewCand = true
  end
end
check("wf: review candidate kind+steps", hasReviewCand, hasReviewCand)
-- A run whose steps are exhausted has no current step.
local doneRun = Workflow.newRun(reviewDef, snapshot.id, "wf-3")
doneRun.stepIndex = 3
eq("wf: exhausted run", Workflow.current(doneRun), nil)

-- action memory: scoped, bounded, resettable, never moves pins
local Memory = require("./lib/memory.luau")
local memorySnap = {
  fields = {
    application = Context.field("VS Code", "compositor", "verified", "focused window"),
    project = Context.field("/home/me/src/ModernByte", "extractor", "verified", "git"),
  },
}
eq("mem: empty bonus", Memory.bonus(Memory.empty(), memorySnap, "git.status"), 0)
eq("mem: two scopes", #Memory.scopeKeys(memorySnap), 2)
local mem = Memory.empty()
mem = Memory.record(mem, memorySnap, "git.status", 100)
eq("mem: count after one", Memory.count(mem, memorySnap, "git.status"), 2) -- app + project
eq("mem: bonus one run", Memory.bonus(mem, memorySnap, "git.status"), 2)
mem = Memory.record(mem, memorySnap, "git.status", 200)
mem = Memory.record(mem, memorySnap, "git.status", 300)
eq("mem: bonus capped per scope", Memory.bonus(mem, memorySnap, "git.status"), 6)
for i = 1, 10 do mem = Memory.record(mem, memorySnap, "git.status", 300 + i) end
eq("mem: bonus ceiling", Memory.bonus(mem, memorySnap, "git.status"), Memory.MAX_BONUS)
eq("mem: unknown action", Memory.bonus(mem, memorySnap, "url.open"), 0)

-- scoping: another app/project must not inherit this memory
local otherSnap = {
  fields = {
    application = Context.field("Google Chrome", "compositor", "verified", "focused window"),
    project = Context.field("/home/me/src/other", "extractor", "verified", "git"),
  },
}
eq("mem: other app isolated", Memory.bonus(mem, otherSnap, "git.status"), 0)
local noProjectSnap = { fields = { application = Context.field("VS Code", "compositor", "verified", "x") } }
eq("mem: app scope only", Memory.bonus(mem, noProjectSnap, "git.status"), Memory.PER_SCOPE_CAP)

-- memory is a nudge, not a shortcut: pins keep their slots and order
local memCandidates = Score.candidates(snapshot, { ["terminal.open"] = 1 }, mem)
eq("mem: pin still first", memCandidates[1].actionId, "terminal.open")
eq("mem: pin shortcut kept", memCandidates[1].stableShortcut, "Ctrl+1")
local statusCandidate = nil
for _, c in ipairs(memCandidates) do
  if c.actionId == "git.status" then statusCandidate = c end
end
check("mem: remembered flag", statusCandidate ~= nil and statusCandidate.remembered == true,
  statusCandidate and statusCandidate.remembered)
check("mem: reason states memory", statusCandidate.matchReason:find("used often here", 1, true) ~= nil,
  statusCandidate.matchReason)
check("mem: bonus below a pin", statusCandidate.score < memCandidates[1].score, statusCandidate.score)

-- bounds and reset
local big = Memory.empty()
for i = 1, 60 do
  big = Memory.record(big, { fields = { application = Context.field("App" .. i, "compositor", "verified", "x") } }, "url.open", i)
end
check("mem: scopes bounded", Memory.size(big) <= Memory.MAX_SCOPES, Memory.size(big))
local oneScope = Memory.record(Memory.empty(), memorySnap, "url.open", 1)
for i = 1, 30 do oneScope = Memory.record(oneScope, memorySnap, "action." .. i, i + 1) end
local kept = 0
for _ in pairs(oneScope.scopes["app:VS Code"] or {}) do kept = kept + 1 end
check("mem: actions bounded", kept <= Memory.MAX_ACTIONS, kept)
eq("mem: reset empties", Memory.size(Memory.empty()), 0)
eq("mem: trackable action", Memory.trackable("git.status"), true)
eq("mem: meta not tracked", Memory.trackable("context.lock"), false)
eq("mem: reset not tracked", Memory.trackable("memory.reset"), false)
eq("mem: sanitize garbage", Memory.size(Memory.sanitize("nope")), 0)

-- the reset command is a real, searchable, non-Quick action
local resetDef = Actions.get("memory.reset")
check("mem: reset def exists", resetDef ~= nil, resetDef)
eq("mem: reset is local", resetDef.riskLevel, "local")
eq("mem: reset never previews", Actions.needsPreview(resetDef, false), false)
local resetMatches = Search.filter(memCandidates, "reset memory")
check("mem: reset searchable", #resetMatches >= 1 and resetMatches[1].actionId == "memory.reset", #resetMatches)
local quickHasReset = false
for _, c in ipairs(Score.quick(memCandidates, 5)) do
  if c.actionId == "memory.reset" then quickHasReset = true end
end
eq("mem: reset not in quick", quickHasReset, false)

-- agent Task Handoff (M3): a structured payload, only declared fields, no raw dump
local explainDef = Actions.get("agent.explain")
check("agent: explain def exists", explainDef ~= nil, explainDef)
eq("agent: explain external", explainDef.riskLevel, "external")
eq("agent: explain needs project", table.concat(explainDef.requiredContext, ","), "project")
local explainPrev = Actions.preview(explainDef, snapshot)
check("agent: explain preview has lines", #explainPrev.lines >= 1, #explainPrev.lines)
check("agent: explain included set", explainPrev.included ~= nil, explainPrev.included)
check("agent: explain excluded set", explainPrev.excluded ~= nil, explainPrev.excluded)
eq("agent: preview is undoable", explainPrev.supportsUndo, true)
local explainExcludedCreds = false
for _, e in ipairs(explainPrev.excluded or {}) do if e == "credentials" then explainExcludedCreds = true end end
check("agent: explain excludes credentials", explainExcludedCreds, explainExcludedCreds)
eq("agent: needs preview (external)", Actions.needsPreview(explainDef, false), true)
check("agent: reason names the handoff",
  Actions.reason(explainDef, snapshot):find("Task Handoff", 1, true) ~= nil,
  Actions.reason(explainDef, snapshot))

local sendDef = Actions.get("agent.send")
check("agent: send def exists", sendDef ~= nil, sendDef)
eq("agent: send external", sendDef.riskLevel, "external")
-- Noctalia exposes no selection getter, so requiring selection would hide the
-- row forever; the review handoff works whenever a file is in context.
eq("agent: send needs file", table.concat(sendDef.requiredContext, ","), "file")
local sendPrev = Actions.preview(sendDef, snapshot)
check("agent: send preview has lines", #sendPrev.lines >= 1, #sendPrev.lines)
local sendExcludedCreds = false
for _, e in ipairs(sendPrev.excluded or {}) do if e == "credentials" then sendExcludedCreds = true end end
check("agent: send excludes credentials", sendExcludedCreds, sendExcludedCreds)
eq("agent: needs preview (external)", Actions.needsPreview(sendDef, false), true)

-- The payload itself follows PRODUCT.md §9: Intent, Snapshot, Selection,
-- Constraints, Expected result. Clipboard text never leaks into it.
local secretSnap = {
  fields = {
    application = Context.field("VS Code", "compositor", "verified", "focused window"),
    project = Context.field("/home/me/src/ModernByte", "extractor", "verified", "git"),
    file = Context.field("/home/me/src/ModernByte/main.luau", "extractor", "verified", "title"),
    clipboardText = Context.field("secret-token", "clipboard", "verified", "clipboard"),
    selection = Context.field(nil, "none", "unavailable", "no selection API"),
  },
}
local handoffText, handoffIncluded = Actions.handoff(explainDef, secretSnap)
check("agent: handoff has title", handoffText:find("Task Handoff", 1, true) ~= nil, handoffText)
check("agent: handoff has intent", handoffText:find("Intent: explain", 1, true) ~= nil, handoffText)
check("agent: handoff has constraints", handoffText:find("Constraints:", 1, true) ~= nil, handoffText)
check("agent: handoff has expected result", handoffText:find("Expected result: explain", 1, true) ~= nil, handoffText)
check("agent: handoff omits clipboard", handoffText:find("secret-token", 1, true) == nil, handoffText)
check("agent: handoff omits empty selection", handoffText:find("Selection:", 1, true) == nil, handoffText)
eq("agent: handoff includes file", handoffIncluded[#handoffIncluded], "file")

-- Running the handoff copies the exact payload and can be undone.
local copied, clipboardBefore = nil, "previous-clipboard"
noctalia.clipboardText = function() return clipboardBefore end
noctalia.copyToClipboard = function(text) copied = text; return true end
local handoffResult = nil
Actions.execute("agent.explain", secretSnap, function(result) handoffResult = result end)
eq("agent exec: ok", handoffResult and handoffResult.ok, true)
check("agent exec: copied handoff", copied ~= nil and copied:find("Task Handoff", 1, true) ~= nil, copied)
eq("agent exec: undo closure", type(handoffResult.undo), "function")
handoffResult.undo()
eq("agent exec: undo restores clipboard", copied, clipboardBefore)
noctalia.clipboardText = function() return nil end


-- Live QA: Context.validateLocked (lock/refresh matrix)
local validSnap = {
  fields = {
    project = Context.field("/tmp", "extractor", "verified", "git"),
    file = Context.field("/tmp", "extractor", "verified", "file"),
  },
}
local ok, reason = Context.validateLocked(validSnap)
check("live: validateLocked both exist", ok, ok)
eq("live: validateLocked both exist reason", reason, nil)

local missingProjectSnap = {
  fields = {
    project = Context.field("/nonexistent/project", "extractor", "verified", "git"),
  },
}
ok, reason = Context.validateLocked(missingProjectSnap)
check("live: validateLocked project missing", not ok, not ok)
eq("live: validateLocked project missing reason", reason, "project closed")

local missingFileSnap = {
  fields = {
    project = Context.field("/tmp", "extractor", "verified", "git"),
    file = Context.field("/nonexistent/file.txt", "extractor", "verified", "file"),
  },
}
ok, reason = Context.validateLocked(missingFileSnap)
check("live: validateLocked file missing", not ok, not ok)
eq("live: validateLocked file missing reason", reason, "file missing")

local emptySnap = { fields = {} }
ok, reason = Context.validateLocked(emptySnap)
check("live: validateLocked empty context", ok, ok)

-- Live QA: Stale context → only universal commands (no requiredContext)
local emptyCands = Score.candidates(
  { fields = Context.emptyFields(), derived = Context.deriveFlags(nil) }, {})
local universalOnly = true
for _, c in ipairs(emptyCands) do
  local def = Actions.get(c.actionId)
  if def and #(def.requiredContext or {}) > 0 then
    universalOnly = false
    break
  end
end
check("live: stale context universal only", universalOnly, universalOnly)

-- Live QA: Pin stability under re-ranking with memory bonus
local memForGit = Memory.record(Memory.empty(), snapshot, "git.status", 1000)
local memCands = Score.candidates(snapshot, { ["terminal.open"] = 1 }, memForGit)
eq("live: pin still first after memory bonus", memCands[1].actionId, "terminal.open")
eq("live: pin shortcut stable", memCands[1].stableShortcut, "Ctrl+1")
local gitIdx = nil
for i, c in ipairs(memCands) do
  if c.actionId == "git.status" then gitIdx = i; break end
end
check("live: git.status below pinned terminal", gitIdx > 1, gitIdx)

-- Action Packs (M4): data only, risk floor, namespacing, bounded
local Packs = require("./lib/packs.luau")
local packRaw = {
  version = 1,
  packs = {
    {
      id = "dev",
      name = "Developer",
      actions = {
        {
          id = "tests",
          label = "Run tests",
          description = "Run the project's test command",
          category = "terminal",
          aliases = { "tests", "run tests" },
          riskLevel = "safe", -- under-declared on purpose
          requiredContext = { "project" },
          priority = 99,
          command = { argv = { "npm", "test" }, terminal = false, timeout = 60000 },
        },
        { id = "bad", label = "No command" }, -- dropped
      },
      workflows = {
        {
          id = "test-capture",
          label = "Test then capture",
          requiredContext = { "project" },
          steps = {
            { id = "tests", label = "run tests", kind = "command", riskLevel = "safe",
              command = { argv = { "npm", "test" } } },
            { id = "capture", label = "capture", kind = "inbox-capture" },
          },
        },
      },
    },
    { id = "dev", name = "Duplicate", actions = { { id = "x", label = "X", command = { argv = { "true" } } } } },
    { id = "Bad ID!", actions = {} },
  },
}
local parsed = Packs.sanitize(packRaw)
eq("pack: duplicate dropped", #parsed, 1)
eq("pack: one action kept", #parsed[1].actions, 1)
eq("pack: namespaced id", parsed[1].actions[1].id, "pack.dev.tests")
eq("pack: risk floor", parsed[1].actions[1].riskLevel, "modify")
eq("pack: priority capped", parsed[1].actions[1].priority, Packs.PRIORITY_CAP)
eq("pack: aliases kept", #parsed[1].actions[1].aliases, 2)
eq("pack: workflow risk", parsed[1].workflows[1].riskLevel, "modify")
eq("pack: step command kept", parsed[1].workflows[1].steps[1].command.argv[1], "npm")
eq("pack: single object", #Packs.sanitize({ id = "solo", name = "Solo", actions = { { id = "a", label = "A", command = { argv = { "echo" } } } } }), 1)
eq("pack: garbage", #Packs.sanitize("nope"), 0)
eq("pack: no packs", #Packs.sanitize({ version = 1, packs = {} }), 0)

-- argv validation: shell strings are not accepted, empty argv is not a command
eq("pack: no argv", Packs.command({ argv = {} }), nil)
eq("pack: non-string argv", Packs.command({ argv = { "ok", 5 } }), nil)
eq("pack: timeout clamped", Packs.command({ argv = { "true" }, timeout = 1 }).timeout, Packs.MIN_TIMEOUT)

-- bounds
local manyActions = { id = "big", name = "Big", actions = {} }
for i = 1, 60 do
  manyActions.actions[i] = { id = "a" .. i, label = "A" .. i, command = { argv = { "true" } } }
end
eq("pack: action cap", #Packs.sanitize({ manyActions })[1].actions, Packs.MAX_ACTIONS)
local manySteps = { id = "steps", name = "Steps", workflows = { { id = "w", label = "W", steps = {} } } }
for i = 1, 12 do
  manySteps.workflows[1].steps[i] = { id = "s" .. i, label = "S" .. i, kind = "command", command = { argv = { "true" } } }
end
eq("pack: step cap", #Packs.sanitize({ manySteps })[1].workflows[1].steps, Packs.MAX_STEPS)

-- registration + ranking
local registered = Actions.registerPacks(Packs.actions(parsed))
eq("pack: action registered", registered, 1)
local packDef = Actions.get("pack.dev.tests")
check("pack: get", packDef ~= nil, packDef)
eq("pack: reason", Actions.reason(packDef, snapshot), "From pack: Developer")
local packCands = Score.candidates(snapshot, {}, nil)
local packCandidate = nil
for _, c in ipairs(packCands) do if c.actionId == "pack.dev.tests" then packCandidate = c end end
check("pack: candidate listed", packCandidate ~= nil, packCandidate)
eq("pack: preview title", Actions.preview(packDef, snapshot).title, "Run tests")
eq("pack: needs preview", Actions.needsPreview(packDef, false), true)

-- pack workflow registration
local wfRegistered = Workflow.registerPacks(Packs.workflows(parsed))
eq("pack: workflow registered", wfRegistered, 1)
local packWf = Workflow.get("pack.dev.test-capture")
check("pack: workflow get", packWf ~= nil, packWf)
local packRun = Workflow.newRun(packWf, "snap", "run")
eq("pack: workflow steps", #packRun.steps, 2)
eq("pack: step command copied", packRun.steps[1].command.argv[1], "npm")
eq("pack: step risk gated", Workflow.isRiskGated(packRun.steps[1]), true)

-- pack action execution through the single service path
local ranArgv, ranTimeout = nil, nil
noctalia.runAsync = function(argv, cb, timeout)
  ranArgv, ranTimeout = argv, timeout
  cb({ exitCode = 0, stdout = "ok\n", stderr = "" })
end
local packResult = nil
Actions.execute("pack.dev.tests", snapshot, function(result) packResult = result end)
eq("pack exec: argv", table.concat(ranArgv, " "), "npm test")
eq("pack exec: timeout", ranTimeout, 60000)
eq("pack exec: ok", packResult and packResult.ok, true)
eq("pack exec: output", packResult.lines[1], "ok")

-- maintenance commands are search-only and never remembered
eq("pack: reload not tracked", Memory.trackable("packs.reload"), false)
local reloadDef = Actions.get("packs.reload")
check("pack: reload def", reloadDef ~= nil, reloadDef)
local reloadMatches = Search.filter(packCands, "reload packs")
check("pack: reload searchable", #reloadMatches >= 1 and reloadMatches[1].actionId == "packs.reload", #reloadMatches)
local quickHasReload = false
for _, c in ipairs(Score.quick(packCands, 5)) do if c.actionId == "packs.reload" then quickHasReload = true end end
eq("pack: reload not in quick", quickHasReload, false)

-- unregister so the registry is core-only again
Actions.registerPacks({})
Workflow.registerPacks({})
eq("pack: core restored", Actions.get("pack.dev.tests"), nil)

-- Integration API (0.13.0): AgentProvider dispatch. The pure decisions live in
-- lib/provider.luau and the thin I/O layer takes the host `run` as an argument,
-- so the whole dispatch path is exercised without a live Noctalia.
local function providerTests()
  local Provider = require("./lib/provider.luau")

  local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
  end

  -- default: the clipboard is always available and changes nothing from 0.12.1
  local defProvider = Provider.normalize(nil)
  eq("provider: default kind", defProvider.kind, "clipboard")
  eq("provider: default id", defProvider.id, "clipboard")
  eq("provider: default label", defProvider.label, "Clipboard")
  eq("provider: default has no reason", defProvider.reason, nil)
  eq("provider: explicit clipboard", Provider.normalize({ kind = "clipboard" }).kind, "clipboard")
  eq("provider: empty kind is default", Provider.normalize({ kind = "" }).kind, "clipboard")

  -- an unknown kind is never silent: clipboard plus the reason
  local unknown = Provider.normalize({ kind = "carrier-pigeon" })
  eq("provider: unknown kind falls back", unknown.kind, "clipboard")
  check("provider: unknown kind reason", has(unknown.reason, "unknown provider kind"), unknown.reason)
  eq("provider: unknown kind keeps requested", unknown.requested, "carrier-pigeon")

  -- command: empty or missing argv, missing template
  local noArgv = Provider.normalize({ kind = "command", command = {} })
  eq("provider: empty argv falls back", noArgv.kind, "clipboard")
  check("provider: empty argv reason", has(noArgv.reason, "argv"), noArgv.reason)
  local noCommand = Provider.normalize({ kind = "command" })
  eq("provider: missing command falls back", noCommand.kind, "clipboard")
  check("provider: missing command reason", has(noCommand.reason, "argv"), noCommand.reason)
  local noTemplate = Provider.normalize({ kind = "command", command = { "agent", "--file" } })
  eq("provider: no template falls back", noTemplate.kind, "clipboard")
  check("provider: no template reason", has(noTemplate.reason, "{{payload}}"), noTemplate.reason)
  eq("provider: non-string argv falls back",
    Provider.normalize({ kind = "command", command = { "agent", 5, "{{payload}}" } }).kind, "clipboard")
  eq("provider: nul byte in argv falls back",
    Provider.normalize({ kind = "command",
      command = { "agent", "a" .. string.char(0) .. "b", "{{payload}}" } }).kind, "clipboard")

  -- command: a valid template is kept as argv, never as a shell string
  local cmdProvider = Provider.normalize({
    kind = "command",
    command = { "agent", "--file", "{{payload}}" },
  })
  eq("provider: command kind", cmdProvider.kind, "command")
  eq("provider: command label", cmdProvider.label, "Command")
  eq("provider: command argv kept", table.concat(cmdProvider.command.argv, "|"),
    "agent|--file|{{payload}}")
  eq("provider: command has no reason", cmdProvider.reason, nil)

  -- http: endpoint must exist and be http(s), headers are a string map
  local noEndpoint = Provider.normalize({ kind = "http" })
  eq("provider: no endpoint falls back", noEndpoint.kind, "clipboard")
  check("provider: no endpoint reason", has(noEndpoint.reason, "endpoint"), noEndpoint.reason)
  eq("provider: file scheme falls back",
    Provider.normalize({ kind = "http", endpoint = "file:///etc/passwd" }).kind, "clipboard")
  eq("provider: flag endpoint falls back",
    Provider.normalize({ kind = "http", endpoint = "-o /tmp/x" }).kind, "clipboard")
  eq("provider: non-string endpoint falls back",
    Provider.normalize({ kind = "http", endpoint = 5 }).kind, "clipboard")

  local httpProvider = Provider.normalize({
    kind = "http",
    endpoint = "https://agent.example/handoff",
    headers = { ["X-Agent"] = "demo", Authorization = "Bearer token" },
  })
  eq("provider: http kind", httpProvider.kind, "http")
  eq("provider: http label", httpProvider.label, "HTTP")
  eq("provider: header count", #httpProvider.headers, 2)
  eq("provider: headers sorted deterministically", httpProvider.headers[1].name, "Authorization")
  eq("provider: header value kept", httpProvider.headers[1].value, "Bearer token")
  eq("provider: header second", httpProvider.headers[2].name, "X-Agent")
  eq("provider: no headers is fine",
    #Provider.normalize({ kind = "http", endpoint = "https://x" }).headers, 0)

  -- header injection must not reach curl as a second header
  eq("provider: crlf header falls back",
    Provider.normalize({ kind = "http", endpoint = "https://x",
      headers = { A = "b\r\nInjected: 1" } }).kind, "clipboard")
  eq("provider: bad header name falls back",
    Provider.normalize({ kind = "http", endpoint = "https://x",
      headers = { ["bad name"] = "v" } }).kind, "clipboard")
  eq("provider: array headers fall back",
    Provider.normalize({ kind = "http", endpoint = "https://x", headers = { "bad" } }).kind, "clipboard")
  eq("provider: nul byte in header falls back",
    Provider.normalize({ kind = "http", endpoint = "https://x",
      headers = { A = "v" .. string.char(0) } }).kind, "clipboard")
  eq("provider: nul byte in endpoint falls back",
    Provider.normalize({ kind = "http",
      endpoint = "https://x/" .. string.char(0) }).kind, "clipboard")

  -- A JSON string is accepted only when a decoder is passed. The service passes
  -- noctalia.json.decode; this is the forward-compatible path for hand-edited
  -- files. Native table settings never touch JSON.
  local fakeDecode = function(raw)
    if raw == '["agent","--file","{{payload}}"]' then
      return { "agent", "--file", "{{payload}}" }
    end
    if raw == '{"X-Token":"t"}' then return { ["X-Token"] = "t" } end
    return nil
  end
  local jsonCommand = Provider.normalize({
    kind = "command",
    command = '["agent","--file","{{payload}}"]',
  }, fakeDecode)
  eq("provider: json argv decoded", jsonCommand.kind, "command")
  eq("provider: json argv element", jsonCommand.command.argv[3], "{{payload}}")
  eq("provider: json argv without decoder falls back",
    Provider.normalize({ kind = "command", command = '["a","{{payload}}"]' }).kind, "clipboard")
  local jsonHeaders = Provider.normalize({
    kind = "http", endpoint = "https://x", headers = '{"X-Token":"t"}',
  }, fakeDecode)
  eq("provider: json headers decoded", jsonHeaders.headers[1].name, "X-Token")
  eq("provider: json headers without decoder fall back",
    Provider.normalize({ kind = "http", endpoint = "https://x",
      headers = '{"X-Token":"t"}' }).kind, "clipboard")

  -- normalize never throws, whatever the settings file contains
  eq("provider: number config", Provider.normalize(42).kind, "clipboard")
  eq("provider: string config", Provider.normalize("http").kind, "clipboard")
  eq("provider: numeric kind", Provider.normalize({ kind = 5 }).kind, "clipboard")
  eq("provider: cyclic-ish config", Provider.normalize({ kind = "http", endpoint = {}, headers = 5 }).kind,
    "clipboard")

  -- renderCommand: {{payload}} becomes exactly one argv element
  local rendered = Provider.renderCommand(cmdProvider, "/data/plugin dir/handoff.md")
  eq("provider: render count", #rendered, 3)
  eq("provider: payload is one argv element", rendered[3], "/data/plugin dir/handoff.md")
  check("provider: path with a space is not split",
    #rendered == 3 and has(rendered[3], " "), table.concat(rendered, "|"))
  eq("provider: provider argv untouched", cmdProvider.command.argv[3], "{{payload}}")
  local embedded = Provider.renderCommand(
    Provider.normalize({ kind = "command", command = { "agent", "--file={{payload}}" } }),
    "/tmp/a b.md")
  eq("provider: embedded token stays one element", embedded[2], "--file=/tmp/a b.md")
  eq("provider: embedded token does not add elements", #embedded, 2)
  local noRender, noRenderWhy = Provider.renderCommand(
    { kind = "command", command = { argv = { "agent" } } }, "/tmp/x")
  eq("provider: render without template is nil", noRender, nil)
  check("provider: render without template reason", has(noRenderWhy, "{{payload}}"), noRenderWhy)

  -- curlArgv: POST, body from the file, one -H per header, endpoint last
  local curl = Provider.curlArgv(httpProvider, "/tmp/handoff file.md")
  eq("provider: curl binary", curl[1], "curl")
  eq("provider: curl argv", table.concat(curl, " "),
    "curl --fail --silent --show-error --max-time 20 -X POST"
    .. " --data-binary @/tmp/handoff file.md"
    .. " -H Authorization: Bearer token -H X-Agent: demo"
    .. " https://agent.example/handoff")
  eq("provider: curl endpoint last", curl[#curl], "https://agent.example/handoff")
  eq("provider: curl data-binary is one element", curl[10], "@/tmp/handoff file.md")
  eq("provider: curl no extra headers without config",
    #Provider.curlArgv(Provider.normalize({ kind = "http", endpoint = "https://x" }), "/tmp/p"), 11)
  local noCurl, noCurlWhy = Provider.curlArgv(cmdProvider, "/tmp/p")
  eq("provider: curl rejects command provider", noCurl, nil)
  check("provider: curl rejection reason", has(noCurlWhy, "http"), noCurlWhy)

  -- plan: the single decision point
  local clipPlan = Provider.plan(defProvider, "/tmp/p")
  eq("plan: clipboard kind", clipPlan.kind, "clipboard")
  eq("plan: clipboard timeout", clipPlan.timeout, 0)
  eq("plan: clipboard argv", clipPlan.argv, nil)
  local commandPlan = Provider.plan(cmdProvider, "/tmp/handoff.md")
  eq("plan: command exec", commandPlan.kind, "exec")
  eq("plan: command argv", commandPlan.argv[1], "agent")
  eq("plan: command payload", commandPlan.argv[3], "/tmp/handoff.md")
  eq("plan: command timeout", commandPlan.timeout, Provider.COMMAND_TIMEOUT)
  local httpPlan = Provider.plan(httpProvider, "/tmp/handoff.md")
  eq("plan: http exec", httpPlan.kind, "exec")
  eq("plan: http timeout", httpPlan.timeout, Provider.HTTP_TIMEOUT)
  eq("plan: http uses curl", httpPlan.argv[1], "curl")
  local brokenPlan = Provider.plan({ kind = "command", command = { argv = { "agent" } } }, "/tmp/p")
  eq("plan: invalid provider falls back", brokenPlan.kind, "clipboard")
  check("plan: invalid provider reason", has(brokenPlan.reason, "{{payload}}"), brokenPlan.reason)
  eq("plan: no provider", Provider.plan(nil, "/tmp/p").kind, "clipboard")

  -- result: success and every failure name the clipboard
  local okResult = Provider.result(cmdProvider, 0, "sent", "")
  eq("result: ok", okResult.ok, true)
  eq("result: success message", okResult.message, "Sent to Command")
  eq("result: payload remains on the clipboard", okResult.keptOnClipboard, true)
  eq("result: http label", Provider.result(httpProvider, 0, "", "").message, "Sent to HTTP")

  local failResult = Provider.result(cmdProvider, 1, "", "boom\nmore")
  eq("result: failure", failResult.ok, false)
  eq("result: failure keeps clipboard", failResult.keptOnClipboard, true)
  eq("result: failure message", failResult.message, "Kept on clipboard: boom")
  check("result: failure message says kept", has(failResult.message, "Kept on clipboard"), failResult.message)
  eq("result: stdout fallback",
    Provider.result(cmdProvider, 2, "agent said no\n", "").message,
    "Kept on clipboard: agent said no")
  eq("result: no output uses exit code",
    Provider.result(cmdProvider, 3, "", "").message,
    "Kept on clipboard: exit code 3")
  eq("result: no exit code", Provider.result(cmdProvider, nil, "", "").message,
    "Kept on clipboard: no result from the provider")
  local timedOut = Provider.result(httpProvider, 0, "", "", true)
  eq("result: timeout is a failure", timedOut.ok, false)
  eq("result: timeout keeps clipboard", timedOut.keptOnClipboard, true)
  check("result: timeout message", has(timedOut.message, "timed out"), timedOut.message)
  local longReason = Provider.result(cmdProvider, 1, "", string.rep("x", 400))
  check("result: long stderr is capped", #longReason.message < 220, #longReason.message)

  -- dispatch: thin I/O layer, `run` is injected so this is fully headless
  local clipboardDone, clipboardRan = nil, false
  Provider.dispatch(defProvider, "/tmp/p", function() clipboardRan = true end,
    function(result) clipboardDone = result end)
  eq("dispatch: clipboard never runs a process", clipboardRan, false)
  eq("dispatch: clipboard result", clipboardDone.message, "Copied")

  local sentArgv, sentTimeout, sentDone = nil, nil, nil
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", function(argv, cb, timeout)
    sentArgv, sentTimeout = argv, timeout
    cb({ exitCode = 0, stdout = "ok", stderr = "" })
  end, function(result) sentDone = result end)
  eq("dispatch: argv is the plan", table.concat(sentArgv, "|"), "agent|--file|/tmp/handoff.md")
  eq("dispatch: timeout is the plan", sentTimeout, Provider.COMMAND_TIMEOUT)
  eq("dispatch: success message", sentDone.message, "Sent to Command")
  eq("dispatch: success keeps clipboard", sentDone.keptOnClipboard, true)

  local failedDone = nil
  Provider.dispatch(httpProvider, "/tmp/handoff.md", function(argv, cb)
    cb({ exitCode = 22, stdout = "", stderr = "HTTP 500" })
  end, function(result) failedDone = result end)
  eq("dispatch: http failure", failedDone.ok, false)
  eq("dispatch: http failure message", failedDone.message, "Kept on clipboard: HTTP 500")

  local timeoutDone = nil
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", function(_, cb)
    cb({ exitCode = 127, stdout = "", stderr = "", timedOut = true })
  end, function(result) timeoutDone = result end)
  eq("dispatch: timeout", timeoutDone.ok, false)
  check("dispatch: timeout message", has(timeoutDone.message, "timed out"), timeoutDone.message)

  local launchDone = nil
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", function() return false end,
    function(result) launchDone = result end)
  eq("dispatch: spawn failure", launchDone.ok, false)
  check("dispatch: spawn failure message", has(launchDone.message, "could not start"), launchDone.message)

  local throwDone = nil
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", function()
    error("no runner")
  end, function(result) throwDone = result end)
  eq("dispatch: throwing run is caught", throwDone.ok, false)
  check("dispatch: throwing run message", has(throwDone.message, "could not start"), throwDone.message)

  local noRunDone = nil
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", nil,
    function(result) noRunDone = result end)
  eq("dispatch: missing run is a failure", noRunDone.ok, false)

  local calls = 0
  Provider.dispatch(cmdProvider, "/tmp/handoff.md", function(_, cb)
    cb({ exitCode = 0 })
    cb({ exitCode = 0 })
  end, function() calls = calls + 1 end)
  eq("dispatch: done called once", calls, 1)

  -- writePayload: one fixed file, atomic replace, payload content only
  local fs = {}
  noctalia.pluginDataDir = function() return "/data/plugin" end
  noctalia.writeFile = function(path, content) fs[path] = content; return true end
  noctalia.renameFile = function(from, to)
    if fs[from] == nil then return false end
    fs[to] = fs[from]
    fs[from] = nil
    return true
  end
  noctalia.removeFile = function(path) fs[path] = nil end

  local payloadText = "Task Handoff\nIntent: review\n"
  eq("payload: write ok", Provider.writePayload("/data/plugin/handoff.md", payloadText), true)
  eq("payload: content is exactly the payload", fs["/data/plugin/handoff.md"], payloadText)
  eq("payload: temp file renamed away", fs["/data/plugin/handoff.md.tmp"], nil)
  local fileCount = 0
  for _ in pairs(fs) do fileCount = fileCount + 1 end
  eq("payload: one file only", fileCount, 1)

  eq("payload: overwrite ok", Provider.writePayload("/data/plugin/handoff.md", "second\n"), true)
  eq("payload: overwritten in place", fs["/data/plugin/handoff.md"], "second\n")
  fileCount = 0
  for _ in pairs(fs) do fileCount = fileCount + 1 end
  eq("payload: no accumulation", fileCount, 1)

  noctalia.writeFile = function() return false end
  eq("payload: write failure is reported", Provider.writePayload("/data/plugin/handoff.md", "x"), false)
  noctalia.writeFile = function(path, content) fs[path] = content; return true end
  eq("payload: non-string text refused", Provider.writePayload("/data/plugin/handoff.md", nil), false)
  eq("payload: empty path refused", Provider.writePayload("", "x"), false)
  eq("payload: directory failure is safe",
    Provider.writePayload("/data/plugin/handoff.md", "x"), true)

  -- privacy: the provider path reuses the previewed payload; clipboardText never
  -- reaches the file, and the file holds nothing but that payload.
  local providerSnap = {
    fields = {
      application = Context.field("VS Code", "compositor", "verified", "focused window"),
      project = Context.field("/home/me/src/ModernByte", "extractor", "verified", "git"),
      file = Context.field("/home/me/src/ModernByte/main.luau", "extractor", "verified", "title"),
      clipboardText = Context.field("secret-token", "clipboard", "verified", "clipboard"),
      selection = Context.unavailable("no selection API", "extractor"),
    },
  }
  local providerPayload = Actions.handoff(explainDef, providerSnap)
  eq("payload: write the handoff", Provider.writePayload("/data/plugin/handoff.md", providerPayload), true)
  local writtenPayload = fs["/data/plugin/handoff.md"] or ""
  eq("payload: file equals clipboard payload", writtenPayload, providerPayload)
  check("payload: no clipboard secret", not has(writtenPayload, "secret-token"), writtenPayload)
  check("payload: no selection section", not has(writtenPayload, "Selection:"), writtenPayload)
  check("payload: has the declared fields", has(writtenPayload, "project:")
    and has(writtenPayload, "file:") and has(writtenPayload, "application:"), writtenPayload)
  check("payload: declares what was excluded", has(writtenPayload, "credentials"), writtenPayload)

  -- Wiring: service.luau is not headless-loadable (host lifecycle, state), so the
  -- glue is pinned by reading the source. The decisions themselves are covered
  -- behaviourally above (normalize/renderCommand/curlArgv/plan/result/dispatch/
  -- writePayload), which is the real proof; these checks only stop the wiring
  -- from drifting away from the modules.
  local function readSource(name)
    local handle = io.open(root .. "/" .. name, "rb")
    if handle == nil then return "" end
    local text = handle:read("*a")
    handle:close()
    return text
  end
  local serviceSrc = readSource("service.luau")
  local providerSrc = readSource("lib/provider.luau")
  local manifestSrc = readSource("plugin.toml")

  check("wire: service requires the provider", has(serviceSrc, 'require("./lib/provider.luau")'))
  check("wire: sendHandoff is the single send point",
    has(serviceSrc, "local function sendHandoff(def, snap, done)"))
  check("wire: the router asks the provider layer",
    has(serviceSrc, 'Provider.routes(def) == "handoff"')
      and has(serviceSrc, "sendHandoff(def, snap, done)"))

  -- Routing is a decision, not a string in another file: test it directly.
  eq("route: agent action goes to the provider", Provider.routes({ id = "agent.send", category = "agent" }), "handoff")
  eq("route: agent.explain goes to the provider", Provider.routes({ id = "agent.explain", category = "agent" }), "handoff")
  eq("route: git.status stays local", Provider.routes({ id = "git.status", category = "git" }), "execute")
  eq("route: universal action stays local", Provider.routes({ id = "context.lock", category = "context" }), "execute")
  eq("route: a missing definition is not routed", Provider.routes(nil), "execute")
  check("wire: copy happens before dispatch",
    has(serviceSrc, "Actions.execute(def.id, snap, function(copied)"))
  check("wire: clipboard provider returns the copied result",
    has(serviceSrc, 'provider.kind == "clipboard"'))
  check("wire: fixed handoff.md path", has(serviceSrc, 'dir .. "/handoff.md"'))
  check("wire: payload file written before dispatch",
    has(serviceSrc, "Provider.writePayload(path, text)"))
  check("wire: dispatch uses the host runAsync",
    has(serviceSrc, "Provider.dispatch(provider, path, noctalia.runAsync"))
  check("wire: fallback reason shown in the result",
    has(serviceSrc, '"Kept on clipboard: " .. tostring(provider.reason)'))
  check("wire: no curl built in the service", not has(serviceSrc, '"curl"'), "curl belongs to provider.luau")
  check("wire: no shell in the provider",
    not has(providerSrc, "os.execute") and not has(providerSrc, "io.popen"))
  check("wire: no clipboard read in the provider", not has(providerSrc, "noctalia.clipboardText"))
  check("wire: provider posts the file as body", has(providerSrc, '"--data-binary"'))
  check("wire: provider endpoint is validated", has(providerSrc, '"^https?://"'))

  check("manifest: provider defaults to clipboard",
    has(manifestSrc, 'key             = "agent_provider"')
    and has(manifestSrc, 'default         = "clipboard"'))
  check("manifest: command is a native string list",
    has(manifestSrc, 'key             = "agent_command"')
    and has(manifestSrc, 'type            = "string_list"'))
  check("manifest: headers are a native string map",
    has(manifestSrc, 'key             = "agent_headers"')
    and has(manifestSrc, 'type            = "string_map"'))
  check("manifest: version is 0.14.0", has(manifestSrc, 'version      = "0.14.0"'))

end

-- Test runner detection + the git read-only actions (0.14.0). `tests` is a
-- documented query (PRODUCT.md §4) and these actions run immediately at risk
-- `local`, so what matters here is that the command is detected rather than
-- guessed, that a missing runner is named instead of silently doing nothing,
-- and that output is shaped (stderr included, long output capped).
local function runnerTests()
  local TestRunner = require("./lib/testrunner.luau")

  local function has(text, needle)
    return type(text) == "string" and text:find(needle, 1, true) ~= nil
  end

  -- detection is injected, so the whole table is testable without disks
  local function fs(files)
    local set = {}
    for _, path in ipairs(files) do set[path] = true end
    local probes = {}
    local probe = function(path)
      probes[#probes + 1] = path
      return set[path] == true
    end
    return probe, probes
  end

  local missing = TestRunner.missingReason()
  check("runner: missing reason names the search", has(missing, "No test runner detected"), missing)
  check("runner: missing reason lists markers", has(missing, "package.json"), missing)

  local _, reason = TestRunner.detect("", function() return false end)
  eq("runner: no project", reason, "No project context")
  local _, badProbe = TestRunner.detect("/repo", nil)
  eq("runner: no probe function", badProbe, "Cannot inspect this project")

  local emptyProbe = fs({})
  local none, noneReason = TestRunner.detect("/repo", emptyProbe)
  eq("runner: nothing found", none, nil)
  eq("runner: nothing found reason", noneReason, missing)

  local npmProbe, npmPaths = fs({ "/repo/package.json" })
  local npm = TestRunner.detect("/repo", npmProbe)
  eq("runner: package.json -> npm", npm and npm.label, "npm test")
  eq("runner: npm argv", npm and table.concat(npm.argv, "|"), "npm|test")
  eq("runner: marker reported", npm and npm.marker, "package.json")
  eq("runner: probe joins the project", npmPaths[1], "/repo/pnpm-lock.yaml")

  -- the lockfile names the package manager that will actually be used
  local pnpmProbe = fs({ "/repo/package.json", "/repo/pnpm-lock.yaml" })
  eq("runner: lockfile wins over package.json", TestRunner.detect("/repo", pnpmProbe).label, "pnpm test")
  local mixedProbe = fs({ "/repo/pnpm-lock.yaml", "/repo/yarn.lock" })
  eq("runner: order is the table", TestRunner.detect("/repo", mixedProbe).label, "pnpm test")
  local yarnProbe = fs({ "/repo/yarn.lock" })
  eq("runner: yarn", TestRunner.detect("/repo", yarnProbe).label, "yarn test")

  local pytestProbe = fs({ "/repo/pyproject.toml" })
  eq("runner: pytest", TestRunner.detect("/repo", pytestProbe).label, "pytest")
  eq("runner: pytest argv", table.concat(TestRunner.detect("/repo", pytestProbe).argv, "|"), "pytest|-q")
  local cargoProbe = fs({ "/repo/Cargo.toml" })
  eq("runner: cargo", TestRunner.detect("/repo", cargoProbe).label, "cargo test")
  local goProbe = fs({ "/repo/go.mod" })
  eq("runner: go", table.concat(TestRunner.detect("/repo", goProbe).argv, "|"), "go|test|./...")
  local makeProbe = fs({ "/repo/Makefile" })
  eq("runner: make", TestRunner.detect("/repo", makeProbe).label, "make test")

  -- extension markers are not supported: a directory cannot be listed
  -- synchronously, and a wrong guess would run the wrong command
  local hasGlob = false
  for _, candidate in ipairs(TestRunner.CANDIDATES) do
    for _, marker in ipairs(candidate.markers) do
      if marker:find("*", 1, true) then hasGlob = true end
    end
  end
  eq("runner: no extension markers", hasGlob, false)

  -- the table is the only source of markers, and the message is stable
  local markers = TestRunner.markers()
  local sorted, unique = true, true
  local seen = {}
  for index, marker in ipairs(markers) do
    if index > 1 and markers[index - 1] > marker then sorted = false end
    if seen[marker] then unique = false end
    seen[marker] = true
  end
  eq("runner: markers sorted", sorted, true)
  eq("runner: markers unique", unique, true)

  -- every command fits the declared bounds, so the guard can never fire late
  local bounded = true
  for _, candidate in ipairs(TestRunner.CANDIDATES) do
    if #candidate.argv > TestRunner.MAX_ARGV then bounded = false end
    for _, arg in ipairs(candidate.argv) do
      if #arg > TestRunner.MAX_ARG_LEN then bounded = false end
    end
  end
  eq("runner: commands are bounded", bounded, true)

  -- the result is a copy: a caller cannot mutate the table
  local copy = TestRunner.detect("/repo", npmProbe)
  copy.argv[1] = "rm"
  eq("runner: argv is copied", TestRunner.detect("/repo", npmProbe).argv[1], "npm")

  -- definitions
  local testDef = Actions.get("test.run")
  check("runner: test.run defined", testDef ~= nil, testDef)
  eq("runner: local risk", testDef and testDef.riskLevel, "local")
  eq("runner: no preview", testDef and testDef.supportsPreview, false)
  eq("runner: needs a project", testDef and table.concat(testDef.requiredContext, ","), "project")
  eq("runner: found by the documented query",
    testDef ~= nil and (function()
      for _, alias in ipairs(testDef.aliases) do
        if alias == "tests" then return true end
      end
      return false
    end)(), true)

  local diffDef = Actions.get("git.diff")
  eq("runner: diff is local", diffDef and diffDef.riskLevel, "local")
  eq("runner: log is local", Actions.get("git.log") and Actions.get("git.log").riskLevel, "local")
  eq("runner: branches is local", Actions.get("git.branches") and Actions.get("git.branches").riskLevel, "local")
  eq("runner: no preview needed", Actions.needsPreview(testDef, false), false)

  -- execution: project context points at a fake repo; detection uses the host
  -- fileExists, which is replaced for this section
  local realFileExists = noctalia.fileExists
  local files = {}
  noctalia.fileExists = function(path) return files[path] == true end
  local repoSnapshot = { fields = Context.deepCopyFields(fields), derived = Context.deriveFlags("code") }

  local calls = {}
  local reply = { exitCode = 0, stdout = "", stderr = "" }
  noctalia.runAsync = function(argv, cb, timeout)
    calls[#calls + 1] = { argv = argv, timeout = timeout }
    if cb then cb(reply) end
    return true
  end

  local projectRoot = tostring(repoSnapshot.fields.project.value)

  local noRunnerResult = nil
  Actions.execute("test.run", repoSnapshot, function(result) noRunnerResult = result end)
  eq("runner exec: no runner runs nothing", #calls, 0)
  eq("runner exec: no runner is not ok", noRunnerResult and noRunnerResult.ok, false)
  eq("runner exec: no runner says why", noRunnerResult and noRunnerResult.lines[1], TestRunner.missingReason())

  files[projectRoot .. "/package.json"] = true
  local runResult = nil
  Actions.execute("test.run", repoSnapshot, function(result) runResult = result end)
  eq("runner exec: detected argv", table.concat(calls[1].argv, "|"), "npm|test")
  eq("runner exec: long timeout for tests", calls[1].timeout, 300000)
  eq("runner exec: ok", runResult and runResult.ok, true)
  eq("runner exec: empty output is named", runResult and runResult.lines[1], "npm test: passed")

  -- a failing run keeps its output and reports the failure
  reply = { exitCode = 1, stdout = "1 failing\n", stderr = "AssertionError: nope\n" }
  runResult = nil
  Actions.execute("test.run", repoSnapshot, function(result) runResult = result end)
  eq("runner exec: failure is not ok", runResult and runResult.ok, false)
  eq("runner exec: failure keeps stdout", runResult and runResult.lines[1], "1 failing")
  eq("runner exec: failure keeps stderr", runResult and runResult.lines[2], "AssertionError: nope")

  reply = { exitCode = 1, stdout = "", stderr = "" }
  runResult = nil
  Actions.execute("test.run", repoSnapshot, function(result) runResult = result end)
  eq("runner exec: silent failure", runResult and runResult.lines[1], "npm test: failed")

  reply = { timedOut = true, exitCode = 0, stdout = "", stderr = "" }
  runResult = nil
  Actions.execute("test.run", repoSnapshot, function(result) runResult = result end)
  eq("runner exec: timeout is named", runResult and runResult.lines[1], "npm test timed out")
  eq("runner exec: timeout is not ok", runResult and runResult.ok, false)

  noctalia.fileExists = realFileExists

  -- git reads: argv shape, empty output, stderr, timeout, cap
  calls = {}
  reply = { exitCode = 0, stdout = "", stderr = "" }
  local diffResult = nil
  Actions.execute("git.diff", repoSnapshot, function(result) diffResult = result end)
  eq("git exec: diff argv", table.concat(calls[1].argv, "|"), "git|-C|" .. projectRoot .. "|diff")
  eq("git exec: clean tree", diffResult and diffResult.lines[1], "No unstaged changes")
  eq("git exec: clean tree is ok", diffResult and diffResult.ok, true)

  calls = {}
  reply = { exitCode = 128, stdout = "", stderr = "fatal: not a git repository\n" }
  local badDiff = nil
  Actions.execute("git.diff", repoSnapshot, function(result) badDiff = result end)
  eq("git exec: stderr shown", badDiff and badDiff.lines[1], "fatal: not a git repository")
  eq("git exec: failure is not ok", badDiff and badDiff.ok, false)

  calls = {}
  reply = { exitCode = nil, stdout = "", stderr = "" }
  local killed = nil
  Actions.execute("git.diff", repoSnapshot, function(result) killed = result end)
  eq("git exec: missing exit code is not 'exit nil'", killed and killed.lines[1], "Command failed")
  eq("git exec: missing exit code is not ok", killed and killed.ok, false)

  calls = {}
  reply = { timedOut = true, exitCode = 0, stdout = "", stderr = "" }
  local slowDiff = nil
  Actions.execute("git.diff", repoSnapshot, function(result) slowDiff = result end)
  eq("git exec: timeout names the action", slowDiff and slowDiff.lines[1], "git diff timed out")
  eq("git exec: timeout is not ok", slowDiff and slowDiff.ok, false)

  calls = {}
  reply = { exitCode = 0, stdout = "", stderr = "" }
  local noLog = nil
  Actions.execute("git.log", repoSnapshot, function(result) noLog = result end)
  eq("git exec: log argv", table.concat(calls[1].argv, "|"),
    "git|-C|" .. projectRoot .. "|log|--oneline|-20|--decorate")
  eq("git exec: no commits", noLog and noLog.lines[1], "No commits yet")

  calls = {}
  local many = {}
  for index = 1, 80 do many[index] = "commit " .. index end
  reply = { exitCode = 0, stdout = table.concat(many, "\n") .. "\n", stderr = "" }
  local longLog = nil
  Actions.execute("git.log", repoSnapshot, function(result) longLog = result end)
  eq("git exec: output capped", longLog and #longLog.lines, 61)
  eq("git exec: cap says how much", longLog and longLog.lines[61], "... 20 more lines")

  calls = {}
  reply = { exitCode = 0, stdout = "", stderr = "" }
  local branches = nil
  Actions.execute("git.branches", repoSnapshot, function(result) branches = result end)
  eq("git exec: branches sorted by use", table.concat(calls[1].argv, "|"),
    "git|-C|" .. projectRoot .. "|branch|--sort=-committerdate")
  eq("git exec: no branches", branches and branches.lines[1], "No branches")

  -- ranking: available with project context, but never above actions that
  -- always work, because detection is unknown until execution
  local ranked = Score.candidates(repoSnapshot, {})
  local testRank, statusRank = nil, nil
  for index, candidate in ipairs(ranked) do
    if candidate.actionId == "test.run" then testRank = index end
    if candidate.actionId == "git.status" then statusRank = index end
  end
  check("runner: listed in quick range", testRank ~= nil and testRank <= 5, testRank)
  check("runner: below git status", testRank ~= nil and statusRank ~= nil and testRank > statusRank,
    tostring(testRank) .. " vs " .. tostring(statusRank))
end

runnerTests()
providerTests()

print(("\n%d passed, %d failed"):format(pass, fail))
os.exit(fail == 0 and 0 or 1)
