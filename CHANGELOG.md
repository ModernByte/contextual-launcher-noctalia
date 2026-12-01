# Changelog

All notable changes to **Contextual Launcher for Noctalia** are documented here.
Format based on Keep a Changelog; versioning follows [VERSIONING.md](VERSIONING.md).

## [Unreleased]

## [0.12.1] — Lock no longer stores the clipboard

### Fixed
- **Lock persisted the clipboard** (`lib/store.luau`, `service.luau`): history
  and inbox already dropped `clipboardText` / `selection`, but the lock wrote
  the session snapshot to `locked.json` as-is, so locking a context put the
  user's clipboard on disk and read it back on the next summon. The preference
  is now sanitized on both sides of the file — before it is written and after
  it is read — and a record that is not a snapshot is refused whole instead of
  half-loaded.
- **Lock rewrote the live snapshot**: locking replaced `session.snapshot` with
  the cleaned copy, so Context Mode lost the Clipboard row the moment the user
  locked (and `unlock` left the same snapshot behind). Lock and unlock now
  replace the snapshot object but keep the same `fields` table, matching
  `docs/UX-SPEC.md` ("Lock writes a persistent preference; it does not rewrite
  the current session snapshot mid-flight").

### Notes
- The harness covers both sides: the serialized preference, the caller's object
  (untouched), the restored record, garbage input, and a `locked.json` written
  by 0.12.0 (it is rewritten once, so the secret stops sitting on disk).
  +39 checks, 273 total.
- `Context.stripTransient` is now the single definition of "transient", used by
  `History.snapshotForRestore` and by the lock, so the two cannot drift apart.
  `Context.withLocked` replaces the snapshot object while sharing `fields`, and
  is covered behaviourally (`rawequal`), not by grepping the service.
- Which checks are a regression gate and which merely pin existing behaviour:
  against the previous commit of this branch only `legacy dirty record
  rewritten` and `unknown key kept` fail; the rest pin behaviour that was
  already correct. Running the new block against 0.12.0 aborts at
  `Store.sanitizeLocked` (the function does not exist there), so it is not a
  gate for that release — the clipboard checks fail loudly when the sanitizer
  itself is reverted.
- "Is there text to scrub" is not "is the field usable": a record whose clipboard
  value is present but marked `unavailable` still has a secret on disk, and is
  rewritten too. Unknown keys are carried through as they are, on purpose, so a
  future `schema`/`version` is not dropped.

## [0.12.0] - M4 (Action Packs) and terminal context

### Added
- **Local Action Packs** (`lib/packs.luau`, M4): `packs.json` in the plugin
  data dir registers actions and workflows from data. A pack is never code.
  Ids are namespaced `pack.<pack>.<local>`, so a pack cannot shadow a core
  action or another pack; collisions are dropped.
- **Risk floors and bounds**: a pack command is at least `modify` (it runs a
  process) and can declare a higher level but never a lower one. Workflow risk
  is computed as the max of its steps. Limits: 8 packs, 40 actions, 10
  workflows, 8 steps, 16 args, 1 KB per arg.
- **argv-only commands**: a pack command is an argv array, never a shell
  string, so there is no interpolation; `terminal = true` opens a terminal,
  otherwise output is captured like `git status`.
- **`packs.reload`** re-reads `packs.json` and re-registers definitions. It is
  a maintenance command: searchable, never a Quick row, never remembered.
- **CI** (`.github/workflows/tests.yml`): the pure-logic harness runs on every
  push and pull request.

### Fixed
- **Terminal project context** (`lib/enrich.luau`, `lib/context.luau`): the
  launcher read the emulator's own cwd, so Ghostty and Kitty (single-process
  emulators whose shell is a child of a worker thread) never resolved the
  project after `cd`. It now walks the window's process tree and resolves the
  shell's cwd, and uses a directory carried by the window title first, because
  that is per-window when one process hosts several windows. A title that names
  a file is not treated as a directory; a non-repo title falls back to the shell
  tree, then to the emulator cwd. Verified live on Kitty, Ghostty and Alacritty.

### Notes
- The `AgentProvider` contract is documented in `shared/DATA-CONTRACTS.md`.
  Dispatch is **not** implemented: the clipboard is still the only handoff
  backend, and the result says `Task Handoff copied`, never `sent`.
- `ROADMAP.md` marks M4 packs / SDK format / community workflows as done and
  keeps the provider dispatch as the remaining open item; `README.md` now
  separates *Implemented* from *Backlog* instead of mixing both.
- IPC `execute` cannot bypass confirmation: it calls `executeAction` without
  `forcePreview`, `needsPreview` always previews `external` / `critical`, and
  only the palette's `confirm` command (matching `runId`) can run it.

## [0.11.0] - M3 (Task Handoff)

### Added
- **Task Handoff actions** (`lib/actions.luau`): `agent.explain` (External,
  requires `project`) and `agent.send` (External, requires `file`) join the
  Action Registry. `Actions.handoff` builds the structured payload from
  `PRODUCT.md` §9 — `Intent`, `Snapshot`, optional `Selection`, `Constraints`,
  `Expected result` — and only from snapshot fields that actually exist.
- **Explicit payload preview**: the preview shows the handoff itself plus
  `included` (declared fields present in this snapshot) and `excluded`
  (clipboard text, environment variables, credentials, other open files).
  Running the action copies that exact payload, so it can be pasted into the
  agent; Undo restores the previous clipboard.
- **Agent visibility**: the service publishes `agentConfigured` (from the new
  `agent_configured` setting); the panel hides agent rows while no agent is
  configured, so they never appear as broken rows. Other actions are unchanged.
- **Locked-context validation** is now a pure function (`Context.validateLocked`)
  instead of a service-local duplicate, so the lock/refresh matrix is testable
  headlessly.

### Notes
- `agent.send` requires `file`, not `selection`: Noctalia exposes no selection
  getter, so requiring it would hide the row forever. `selection` joins the
  handoff only when the host actually provides it.
- Provider integration (a real network send) is M4. This release never fakes
  one: the handoff is copied to the clipboard and the result says so.
- Icon names the host does not ship were replaced (`git-push` → `upload`,
  `undo` → `arrow-back-up`); the `missing glyph` warnings are gone.
- Live QA: lock/refresh with a closed project shows
  `locked context invalid: project closed` and only universal commands;
  enabling the agent setting renders the handoff preview and copies the payload;
  disabling it hides the rows again — **0 ui-tree warnings**.

## [0.10.0] - M3 (Intent search)

### Added
- **Intent search** (`lib/intent.luau`): a phrase such as
  `prepare this file for review` promotes the matching workflow, so the user
  can type a task instead of a title (`PRODUCT.md` — "Search understands
  intent, not only titles"). Word order is free; every token of an intent must
  be present.
- Intent phrases only **reorder** the Command Mode list. Nothing is executed:
  the user still moves the selection and presses Enter.
- Weak or ambiguous input changes nothing: a single keyword, a partial phrase
  or two intents pointing at different targets leave the plain alias/fuzzy
  ranking in place, so the list never guesses.

### Notes
- A phrase intent (`2500`) is deliberately weaker than an exact alias match
  (`4000`): the user's own words always win.
- An intent can only promote a candidate that already exists for the current
  snapshot, so a phrase can never resurrect an unavailable action.
- Fixed two icon names the host does not ship (`git-push`, `undo`) — `upload`
  and `arrow-back-up` render, and the `missing glyph` warnings are gone.

## [0.9.0] - M3 (Action Memory)

### Added
- **Action Memory** (`lib/memory.luau`): an action the user repeatedly runs in
  the same application or project rises inside the dynamic list
  (`PRODUCT.md` §8). Memory is scoped per app and per project — never a global
  smear — stored on device in `memory.json` (atomic, bounded to 40 scopes ×
  12 actions) and capped at +8 score, so it can never move a pinned slot
  (`Ctrl+N` stays where it is).
- `Reset action memory` (`memory.reset`): one local command that forgets the
  usage data and re-ranks immediately. It is searchable in Command Mode and
  never listed in Quick.
- A remembered row says so: the reason line gains `· used often here`, so the
  ranking change is visible instead of magic.

### Notes
- Only action ids and scope keys (`app:<name>`, `project:<path>`) are stored;
  no payload, clipboard or selection is written.
- Meta commands (`context.*`, `memory.*`) are never remembered, and only
  actions that actually succeeded are recorded.
- The candidate contract is unchanged: `ActionCandidate` gains no required
  field; the extra `remembered` flag is additive for the view.

## [0.8.0] - M2 (Built-in workflow runs)

### Added
- Built-in workflows: `workflow.review-changes` (git status / diff stat / diff for
  the project) and `workflow.capture-review` (git status → capture to Inbox).
  They appear as Command Mode candidates with their step count and their
  highest-risk step marked; Quick Mode never lists a workflow.
- Workflow engine in the service: step-by-step execution with per-step status,
  risk-gated confirm (risky step → preview → `Run step` / `Cancel`), cancel, and
  retry of the failed step. Runs reference the snapshot they were started from
  and refuse to start on a stale or different snapshot.
- Workflow progress state on the run channel (`workflow` / `workflow-preview` /
  `workflowConfirm` / `workflowCancel` / `workflowRetry`, plus `finished`,
  `cancelled`, `canRetry`, `pendingStep`); the palette renders the step timeline
  with status markers, the latest step output and the actions that apply.
- UI activation path: a palette candidate with `kind = "workflow"` sends
  `workflow` with `workflowId` + `snapshotId` (the UI never runs side effects).
  `Ctrl+P` does not pin a workflow (pin slots address action definitions).

### Fixed
- A workflow owns the overlay while it runs: activation chords no longer fall
  through to the action list behind the step timeline.
- A failed `git` step reports git's own error instead of claiming a clean tree,
  and `Ctrl+Enter`/`Enter` never confirm a `critical` workflow step (those need
  the primary button, same rule as actions).

## [0.7.0] - M2 (Inbox triage)

### Added
- **Inbox triage panel** (`ModernByte/contextual-launcher:inbox`): lists captured
  items, opens (URL / file / project), deletes the selected item, clears all, and
  refreshes. Keyboard: `Up`/`Down`, `Enter` open, `Delete`/`BackSpace` remove,
  `Ctrl+R` refresh; the same actions are available as buttons.
- `contextual/inbox` state channel with service-formatted rows (time, label,
  url/project/application); service commands `inboxRefresh`, `inboxOpen`,
  `inboxRemove`, `inboxClear`, and IPC `inboxPanel` to open the panel.
- Context Mode gets an **Open Inbox** button next to **Capture to Inbox**.
- `Inbox.find`; harness grows to 89 checks.

## [0.6.0] - M2 (Timeline jump-back)

### Added
- **Timeline jump-back**: history rows in Context Mode are clickable and
  restore that past situation as the frozen session snapshot. The restored
  session is locked, validates project/file existence (stale + reason if the
  target is gone), and shows a `restored from history` badge. The next summon
  returns to live context.
- History records now carry a full snapshot for restore, built by
  `History.snapshotForRestore`. `History.find` / `History.keyForSnapshot`.
- `restoreSituation` is available on the command channel and service IPC.
- `tests/logic_test.lua` grows to 87 checks (restore snapshot, privacy strip,
  key lookup, find).

### Privacy
- A stored snapshot **never** contains `clipboardText` or `selection`; both are
  erased before writing `history.json`, so a restore cannot resurrect a secret.

## [0.5.0] - M1 leftover (editor extraction)

### Added
- **Editor cwd fallback**: when an editor's title carries no path (a folder
  window, a tab title like `Release Notes: 1.148.0`), the extractor resolves the
  project from `/proc/<pid>/cwd` + `git rev-parse`, same as terminals. The
  terminal and editor paths now share one `resolveFromCwd` helper.
- Reverse-DNS editor app ids for Wayland: `com.microsoft.VSCode` and
  `com.vscodium.codium` map to `VS Code` / `VSCodium` and classify as editors.
- `tests/logic_test.lua` grows to 78 checks (cwd fallback through `Enrich.enrich`,
  Wayland VS Code id, release-notes title).

### Fixed
- `Context.parseTitle`: a version-like token (`1.148.0`) is no longer mistaken
  for a file (`looksFile` now requires a letter in a 1–5 char extension and
  rejects names with spaces/colons). A multi-part title with no file now uses
  the last remaining part as the project once the app suffix is dropped.

### Deferred
- `Alt+Enter` alternate action stays blocked: `DATA-CONTRACTS.md` defines no
  alternate-action field, so there is nothing to implement against.

## [0.4.0] - M2 (Inbox capture)

### Added
- **Capture to Inbox** action (`inbox.capture`): a `modify` action that
  previews the declared fields and writes a local inbox item. Undo removes the
  item it just wrote.
- `lib/inbox.luau` pure helpers (`item`, `label`, `push`, `remove`) and
  `Store.loadInbox` / `saveInbox` / `clearInbox`.
- Context Mode exposes **Capture to Inbox** for the current snapshot
  (UX-SPEC Context Mode §6).
- New `inbox_limit` setting (1–200, default 50); `inbox.json` is written
  atomically.
- `tests/logic_test.lua` grows to 67 checks (inbox shape, ring/remove,
  preview inclusion/exclusion, execute + undo through the action path).

### Privacy
- An inbox item stores only application, project, file, url, workspace and
  timestamp. `selection` is unavailable on this host and `clipboardText` is
  never persisted, so capture cannot smuggle clipboard secrets.

### Fixed
- `lib/compositor.luau`: opening the panel (`keyboard_focus = "exclusive"`)
  makes niri emit `WindowFocusChanged { id = nil }` ~14 ms later, which cleared
  the application right before the snapshot was taken. The reducer now retains
  the last real window across that transient loss and clears it on
  `WindowClosed` or when switching to an empty workspace. Verified live: a
  capture now records `application = "Google Chrome"`.

## [0.3.0] - M2 (Context Diff + situation history)

### Added
- **Context Diff** in Context Mode: the current situation is compared with the
  previous one in the same project/file/url group, showing `Previous`,
  `Current` and the changed fields. Only fields the snapshot actually has are
  reported; no invented branch/file/commit counts.
- **Situation history**: newest-first ring buffer of compact records in
  `history.json` (atomic write), capped by the new `history_limit` setting
  (1–50, default 20). Re-summoning the same situation refreshes the head
  instead of duplicating it. Context Mode lists the recent situations for the
  current group and offers `Clear history`.
- `lib/history.luau` pure helpers (`record`, `key`, `same`, `push`, `previous`,
  `label`, `diff`) and `Store.loadHistory` / `saveHistory` / `clearHistory`.
- `contextual/session` now carries `diff` and `history`; `clearHistory` is
  available on the command channel and service IPC.
- `tests/logic_test.lua` grows to 48 checks (history identity, dedupe, ring
  limit, previous lookup, diff, same-situation).

### Changed
- `docs/ARCHITECTURE.md` documents the situation record, ring buffer and diff
  shape; `ROADMAP.md` marks Context Diff and situation history done, with
  Timeline jump-back still open.

## [0.2.0] - M1

### Added
- `Ctrl+Enter` run-with-preview: `executeAction` accepts an explicit
  `forcePreview` flag, the `ctrl+Return` chord is captured, and safe/local
  actions open the same preview state instead of running immediately.
- `Actions.needsPreview(def, forcePreview)` as a pure, testable risk policy.
- Preview shows `Cannot undo` when the action's `supportsUndo` is false.
- Pins hint is now `Ctrl+P pin/unpin`; pinned rows already expose their stable
  `Ctrl+N` slot and pin glyph, and pin slots persist atomically.
- `tests/logic_test.lua` grows to 35 checks (risk policy, preview/undo contract).

### Changed
- `ROADMAP.md` re-aligned with the shared spec: Context Diff moved from M1 to
  M2 (`PRODUCT.md` §13), and `Alt+Enter` / browser URL integration are marked
  deferred with their blocking reason instead of being silently re-scoped.
- `docs/API-NOTES.md` records the live keyboard finding: declared
  `capture_keys` (`Return`, `ctrl+Return`) reach `onKey` while the search input
  is focused; only plain printable keys are typed into the input.

## [0.1.1] - MVP patch

### Fixed
- `lib/view.luau`: row labels used `fontWeight = "regular"`, which Noctalia
  rejects (`ui.label` accepts `thin`...`heavy`), producing an
  `unknown fontWeight` warning on every render. Unselected rows now leave the
  weight unset.

### Added
- `tests/logic_test.lua`: headless pure-logic harness (context parsing, header
  confidence, niri reducer, ranking, pins, Quick cap, universal fallback,
  alias/fuzzy search). Run from the repository root with `lua tests/logic_test.lua`.

## [0.1.0] - MVP

### Added
- Noctalia plugin in `contextual-launcher/`: headless service, one palette panel
  (Quick / Command / Context), and a bar indicator that only summons.
- Frozen `Context Snapshot` built from `noctalia.compositor.subscribe`
  (niri + Hyprland), clipboard, terminal cwd, git root, and window-title file
  inference.
- Action Registry with risk levels, preview + explicit confirm for External
  actions, undo for clipboard-restoring actions, atomic lock persistence, and
  stable pinned `Ctrl+1..5` shortcuts.
- Alias + fuzzy search, Quick top-5 cap, unavailable/degraded fallback,
  `Context limited` status.
- Agent scaffolding: `AGENTS.md`, `.agents/skills/*`, `docs/API-NOTES.md`,
  `STATE.md`, `ROADMAP.md`.
- Bootstrap: repository, agent team, skills, verbatim shared-spec sync.

### Fixed
- `lib/compositor.luau`: `WindowFocusChanged` now reconciles the per-window
  `is_focused` flag, so an unfocused window is no longer surfaced as the live
  context after focus is lost.
- `panel.luau` / `lib/view.luau`: Enter activates rows through the focused
  input's `onSubmit` as well as `onKey`, so keyboard activation works while the
  search field owns Enter.
- `panel.luau`: `critical` actions are no longer confirmed by bare Enter.
- `lib/view.luau`: transparent row fill uses the default theme fill instead of a
  literal color.
- Docs: `README.md`, `docs/PRODUCT-MAPPING.md` and the `noctalia-plugin` skill
  now describe the real entries and state channels (`contextual/session`,
  `contextual/command`).

## [1.1.1] - design

- Initial design imported from the shared product spec (`docs/PRODUCT.md`, `docs/UX-SPEC.md`,
  `docs/DATA-CONTRACTS.md`) and the Noctalia hosting documents.
