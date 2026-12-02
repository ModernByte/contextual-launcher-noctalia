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

## M1 — pins, preview polish, undo

Shared milestone is modes, pins, Preview, risk levels, Context Lock and Undo
(`docs/PRODUCT.md` §13).

- [x] Pins UI (inline, per UX-SPEC section order): pinned candidates sort
      first in Quick/Command, carry a pin glyph and their `Ctrl+N` slot, and
      `Ctrl+P` toggles pin/unpin. Slots persist atomically. No extra Context
      Mode section is added (the shared spec fixes that section order).
- [x] Undo surfacing: preview shows `Cannot undo` when `supportsUndo` is false;
      the result view only offers Undo when the run actually has one.
- [x] `Ctrl+Enter` run-with-preview for safe/local actions (service honours an
      explicit `forcePreview` flag; `onKey` receives `ctrl+Return` live).
- [x] Better file extraction for editors without a title path: editor titles
      now fall back to `/proc/<pid>/cwd` + git root (shared with terminals).
      `parseTitle` no longer mistakes version tokens for files and handles
      multi-part titles after dropping the app suffix. Wayland reverse-DNS ids
      (`com.microsoft.VSCode`, `com.vscodium.codium`) are recognized.
- [ ] `Alt+Enter` alternate action — **blocked on a contract**: the shared
      key table names it, but `DATA-CONTRACTS.md` defines no alternate-action
      field. Do not invent one; implement when the contract lands.

Context Diff moved to M2: `docs/PRODUCT.md` §13 lists it under M2, not M1.
Browser URL integration is not M1 scope either (an explicit integration comes
with the M4 integration API).

## M2 — situations, not commands

- [x] Context Diff against the previous situation in the same project/file/url
      group (shared milestone M2): computed in the service from the compact
      situation record, rendered in Context Mode after Lock/Refresh. Only
      fields the snapshot actually has are reported — no invented file/commit
      counts.
- [x] Situation history: newest-first ring buffer of compact records in
      `history.json` (atomic), capped by the `history_limit` setting (1–50,
      default 20), re-summoning the same situation refreshes the head instead
      of duplicating it, and Context Mode lists it with an obvious
      `Clear history` action.
- [x] Context Timeline jump-back: history rows in Context Mode restore a past
      situation as the frozen session snapshot (locked, `restored from history`
      badge, project/file validated). Stored snapshots erase clipboard/selection.
- [x] Inbox capture: `Capture to Inbox` is a Modify action with a preview
      listing included/excluded fields; Context Mode exposes it for the current
      snapshot. Items live in `inbox.json` (atomic, `inbox_limit`), and Undo
      removes the item the action just wrote. Only declared fields are stored;
      `clipboardText`/`selection` are never persisted.
- [x] Inbox triage UI: a separate `inbox` panel lists captured items, opens
      URL/file/project, deletes the selected item, clears all and refreshes.
      `contextual/inbox` is service-owned; the panel is a pure reader and
      command writer.
- [x] Built-in workflows with per-step status, cancel, retry-step.
  Two built-ins: `review-changes` (git status/stat/diff) and `capture-review`
  (git status → Inbox). Risk-gated confirm, cancel, retry, snapshot-bound run.

## M3 — memory and agents

- [x] Per-app/per-project Action Memory (local, resettable).
  `lib/memory.luau` + `memory.json`: scoped bonus capped at +8, pins untouched,
  `Reset action memory` clears it in one action; the reason line marks a
  remembered row.
- [x] Intent search (weak match shows candidates; never auto-runs).
  `lib/intent.luau`: a phrase promotes the matching workflow, word order is
  free, ambiguous input boosts nothing; an intent only reorders Command Mode.
- [x] Task Handoff: External preview with included/excluded fields.
  `agent.explain` / `agent.send` build the structured handoff (Intent,
  Snapshot, Selection, Constraints, Expected result) and copy exactly that
  payload; Undo restores the previous clipboard.
- [x] Agent rows hidden when no agent is configured.
  `agent_configured` setting → `agentConfigured` in the session state; the
  panel filters agent rows out of Quick and Command until it is on.

## M4 — packs and integrations

- [x] Local Action Pack loading (data: rules, actions, aliases, workflows) —
  `packs.json` in the plugin data dir, `lib/packs.luau` validation, `packs.reload`.
- [x] Plugin SDK surface — the pack format and the `ActionDefinition` /
  `WorkflowDefinition` shapes are documented in `shared/DATA-CONTRACTS.md`;
  a pack is data, never code.
- [x] Community workflows — a community workflow is a workflow inside a pack;
  the same loader registers it, risk is computed as the max of its steps.
- [x] Integration API (real agent provider) — 0.13.0. `lib/provider.luau`
  implements the `AgentProvider` contract: `clipboard` (default), `command`
  (argv template with `{{payload}}`) and `http` (`curl`, payload as POST body).
  `sendHandoff` copies first, then dispatches; failures say
  `Kept on clipboard: ...`. Not live-verified in this environment: the command
  provider was not run against a real agent CLI and the http provider was not
  sent to a real endpoint (see `docs/API-NOTES.md`).
- [x] `tests` query → "Run tests for this file" — 0.14.0. `lib/testrunner.luau`
  detects the runner from marker files (lockfile before bare `package.json`)
  and returns argv, never a shell string; `test.run` is `local`, requires a
  project, and names the reason when nothing is detected.
- [x] Read-only repo views — 0.14.0. `git.diff`, `git.log`, `git.branches` as
  argv `git -C <project> …`, `local` risk, stderr kept, output capped at 60
  lines with an explicit tail. Not live-verified in this environment (no real
  test suite or large diff was run).

## Guardrails

- Do not start M3 before preview and risk levels are complete.
- Do not add a second overlay, auto-run, confidence percentages, or reorder pins.
- Do not edit `docs/PRODUCT.md`, `docs/UX-SPEC.md` or
  `docs/DATA-CONTRACTS.md` to match an implementation shortcut.