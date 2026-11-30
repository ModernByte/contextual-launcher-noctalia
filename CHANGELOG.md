# Changelog

All notable changes to **Contextual Launcher for Noctalia** are documented here.
Format based on Keep a Changelog; versioning follows [VERSIONING.md](VERSIONING.md).

## [Unreleased]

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
