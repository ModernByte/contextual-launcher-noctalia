# Changelog

All notable changes to **Contextual Launcher for Noctalia** are documented here.
Format based on Keep a Changelog; versioning follows [VERSIONING.md](VERSIONING.md).

## [Unreleased]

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
