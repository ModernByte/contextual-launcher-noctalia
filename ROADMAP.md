# Roadmap — Noctalia implementation

Product milestones are normative in [`docs/PRODUCT.md`](docs/PRODUCT.md) §13.
This file only maps them onto the Noctalia plugin. Do not add scope here that
does not exist in the shared spec.

## MVP — shipped in `0.1.0`

- [x] One palette panel (Quick default, Command by typing / `Ctrl+K`,
      Context by `Tab`).
- [x] Frozen `Context Snapshot` with `ContextField` confidence + source.
- [x] niri/Hyprland compositor stream, clipboard, terminal cwd, git root,
      project/file inference.
- [x] Action Registry with 14 definitions and risk levels.
- [x] Quick top-5, alias + fuzzy search, stable pinned `Ctrl+1..5`.
- [x] `executeAction(actionId, snapshotId)`; UI never runs side effects.
- [x] Preview + explicit confirm for External (`git.push`).
- [x] Lock/Unlock persisted atomically; invalid lock keeps Universal Commands.
- [x] Undo for clipboard-restoring actions.
- [x] Unavailable/degraded fallback and `Context limited` status.
- [x] Bar indicator that only summons; panel/widget/README agent scaffolding.

## M1 — modes and safety polish

- [ ] Context Diff against the previous snapshot in the same project.
- [ ] Pins UI (pin/unpin from the panel, visible slot management).
- [ ] Undo surfacing: disable the button when `supportsUndo` is false and show
      `Cannot undo` in the preview.
- [ ] `Ctrl+Enter` run-with-preview, `Alt+Enter` alternate action.
- [ ] Better file extraction for editors without a title path.
- [ ] Browser URL integration (an explicit integration, not a guess).

## M2 — situations, not commands

- [ ] Inbox capture (`Capture to Inbox` as Modify with preview).
- [ ] Situation history (project/file/url ring buffer, local, clearable).
- [ ] Context Timeline.
- [ ] Built-in workflows with per-step status, cancel, retry-step.

## M3 — memory and agents

- [ ] Per-app/per-project Action Memory (local, resettable).
- [ ] Intent search (weak match shows candidates; never auto-runs).
- [ ] Task Handoff: External preview with included/excluded fields.
- [ ] Agent rows hidden when no agent is configured.

## M4 — packs and integrations

- [ ] Local Action Pack loading (data: rules, actions, aliases, workflows).
- [ ] Plugin SDK surface.
- [ ] Community workflows.
- [ ] Integration API.

## Guardrails

- Do not start M3 before preview and risk levels are complete.
- Do not add a second overlay, auto-run, confidence percentages, or reorder pins.
- Do not edit `docs/PRODUCT.md`, `docs/UX-SPEC.md` or
  `docs/DATA-CONTRACTS.md` to match an implementation shortcut.