# STATE

## Snapshot

| Поле | Значение |
|------|----------|
| Плагин | `0.7.0` |
| Фаза | M2 |
| Ветка | `feat/m2d-inbox-panel` |
| Каталог плагина | `contextual-launcher/` |
| `plugin_api` | `54` (compositor-subscribe) |
| Entries | `service`, `panel` (palette), `widget` (indicator) |

## Active work

| Agent | Task | Status | Branch |
|---|---|---|---|
| implementer | M2d: Inbox triage panel, `contextual/inbox`, open/delete/clear | done | `feat/m2d-inbox-panel` |
| reviewer | isolation (panel never spawns), state ownership, chords | done | `feat/m2d-inbox-panel` |
| qa | lint + harness + live panel open/delete | done | `feat/m2d-inbox-panel` |

## Implemented

- `contextual-launcher/service.luau` — compositor subscription, live context,
  frozen session snapshot, scoring, action execution, preview/confirm, undo,
  lock persistence, pins, status; `executeAction(..., forcePreview)` for
  `Ctrl+Enter`.
- `contextual-launcher/panel.luau` + `lib/view.luau` — one palette with Quick,
  Command and Context modes, preview/result views, `Ctrl+Enter` preview,
  `Ctrl+P` pin/unpin, keyboard paths.
- `contextual-launcher/inbox.luau` — Inbox triage panel: browse, open,
  delete, clear, refresh; pure reader of `contextual/inbox`.
- `contextual-launcher/widget.luau` — ambient project + confidence indicator;
  click summons the palette, right click refreshes live context.
- `lib/context.luau` — ContextField/Snapshot helpers, title/remote parsing.
- `lib/compositor.luau` — niri + Hyprland event reducer.
- `lib/enrich.luau` — terminal cwd, editor cwd fallback, git root, project-name
  and file resolution; one shared `resolveFromCwd` path.
- `lib/context.luau` — app classification (incl. Wayland reverse-DNS ids) and
  `parseTitle` that rejects version-like tokens and handles multi-part titles.
- `lib/actions.luau` — Action Registry, risk levels, previews, execution,
  `needsPreview(def, forcePreview)` risk policy.
- `lib/score.luau` — ranking, Quick cap, pinned shortcuts.
- `lib/search.luau` — alias + fuzzy filtering.
- `lib/store.luau` — atomic JSON read/write in `pluginDataDir()`; pins, lock,
  situation history (`history.json`).
- `lib/history.luau` — compact situation records, identity key, dedupe, ring
  buffer, previous lookup, Context Diff, `snapshotForRestore`, `find`.
- `lib/inbox.luau` — capture items, label, ring buffer and removal (pure);
  `inbox.capture` is a `modify` action with preview and undo.
- Context Mode: diff block, recent situation list with click-to-restore and
  `Clear history`, `Capture to Inbox`; restored sessions show a badge and are
  validated like a lock.
- `translations/en.json`, `translations/ru.json`.
- `docs/API-NOTES.md` — verified host facts and limitations.
- `tests/logic_test.lua` — 35 pure-logic checks.

## Decisions

- The palette is a `[[panel]]`, not a `[[layer]]`: layers have no `onKey`;
  a panel with `capture_keys` is the only keyboard-first surface on Noctalia.
- `plugin_api = 54` because `noctalia.compositor.subscribe` is required.
- Situation identity = `project` or `file` or `url`; a `global` (no-target)
  situation is not recorded, so history never becomes an activity log.
- Re-summoning an identical situation refreshes the head instead of pushing a
  duplicate; volatile `title` is not part of the identity.
- Context Diff only reports fields the snapshot actually has; it never invents
  branch names, file counts or commit counts.
- Inbox items store only declared fields; `clipboardText` and `selection` are
  never persisted, so capture cannot leak a clipboard secret.
- Editor context falls back to the process cwd when the title has no path; a
  version token is never treated as a file name.
- A stored history snapshot never contains `clipboardText` or `selection`; they
  are erased before `history.json` is written.
- `contextual/session` and `contextual/inbox` are service-owned; the palette
  and inbox panel only read them and write intents to `contextual/command`.
- The inbox panel never spawns or opens files itself; the service owns
  `xdg-open` / `noctalia.openPath`.
- `Alt+Enter` remains blocked on a `DATA-CONTRACTS.md` alternate-action field.
- Pins stay inline (sort first, pin glyph, visible `Ctrl+N`, `Ctrl+P` toggle):
  `UX-SPEC.md` fixes the Context Mode section order and does not include pins,
  so no extra section is added.
- `Alt+Enter` (alternate action) is blocked on a contract:
  `DATA-CONTRACTS.md` has no alternate-action field. Do not invent one.
- Context Diff is M2 per the shared `PRODUCT.md` §13, not M1.
- URL context comes only from the clipboard until a browser integration exists;
  it is marked `inferred`.
- `selection` is always `unavailable` (no host API).
- The service clears stale session state on start; the panel recovers through
  `summon` or `Ctrl+R`.

## QA evidence

- `noctalia plugins lint contextual-launcher` → `0 errors, 0 warnings`.
- Live enable: 3 entries loaded, service started, niri stream connected.
- Live keyboard (wtype, real Wayland input): `Down`, `Return` and `ctrl+Return`
  reach `onKey` while the search field is focused; `onSubmit` does not fire.
- Live pin: `Ctrl+P` on the first Quick row persisted
  `{"terminal.open": 1}` to `pins.json`.
- Live smoke: panel opens, switches to Context Mode and closes with **0 ui-tree
  warnings**.
- Hot reload of entries and loaded `lib/*.luau` applies cleanly.
- Lock writes/removes `locked.json` under the plugin data dir.
- Pure-logic harness (`tests/logic_test.lua`): title parsing, remote
  normalization, niri reducer, candidates, Quick cap, pin stability, header
  confidence, alias/fuzzy search, inferred-vs-verified ordering, universal
  fallback, risk policy, preview/undo contract, history identity/dedupe/ring,
  previous lookup and diff, restore snapshot (secrets stripped), find, inbox
  shape/ring/remove/find, inbox execute + undo, editor cwd fallback, Wayland
  VS Code id — **89/89 pass**.
- Live Inbox triage: opened `:inbox` over service IPC, `Delete` removed the
  selected item from `inbox.json`, 0 ui-tree warnings; the panel never logs a
  process/open call.
- Live Timeline: recorded A then B, restored A over service IPC, then
  `Capture to Inbox` wrote `url = timeline-A`; **0 ui-tree warnings**.
- Live editor: VS Code (`com.microsoft.VSCode`, folder window, title without a
  path) → `Capture to Inbox` wrote `application = "VS Code"` and
  `project = /home/.../contextual-launcher/noctalia` via the cwd fallback, with
  0 ui-tree warnings. VS Code was closed and focus restored afterwards.
- Live history: a summoned URL situation was written to `history.json`; the
  Context Mode History section rendered with **0 ui-tree warnings**;
  `clearHistory` over service IPC removed the file.
- Live render: Context Mode with the `Capture to Inbox` affordance renders with
  **0 ui-tree warnings**.
- Live capture: `inbox.capture` (Modify) preview → Enter → `inbox.json` written;
  the item now includes `application = "Google Chrome"` after the focus-loss
  fix.

## Reviewer findings

Fixed in 0.1.x:

- **Reducer sync** (`lib/compositor.luau`): `WindowFocusChanged` left the old
  window's `is_focused` flag set, so the `focusedWindow()` fallback returned an
  unfocused window as the live context. Flags are now reconciled with the id.
- **Critical confirm** (`panel.luau`): Enter no longer confirms a `critical`
  action; those require the primary button (UX-SPEC “Preview and confirm”).
- **Theme tokens** (`lib/view.luau`): the transparent row fill is the default
  fill instead of a literal `#00000000` (invariant 12).
- **Label weight** (`lib/view.luau`, 0.1.1): `fontWeight = "regular"` is not a
  valid Noctalia token and warned on every render; unselected rows leave the
  weight unset.
- **Doc drift**: `docs/PRODUCT-MAPPING.md`, the `noctalia-plugin` skill and
  `README.md` now name the real channels (`contextual/session`,
  `contextual/command`) and the real entry set.
- **Focus loss at summon** (`lib/compositor.luau`, 0.4.0): `keyboard_focus =
  "exclusive"` makes niri emit `WindowFocusChanged { id = nil }` when the panel
  opens, so the snapshot lost `application`. The reducer retains the last real
  window across a transient loss and clears it on close/empty workspace.
- **Spec drift**: `ROADMAP.md` moved Context Diff to M2 and does not silently
  re-scope `Alt+Enter` / browser integration.

Corrected assumption (0.2.0): an earlier pass believed a focused input owned
Enter and routed activation only through `onSubmit`. Live `wtype` testing shows
declared `capture_keys` win: `Return`/`ctrl+Return` arrive in `onKey`.
`onSubmit` stays as a defensive fallback.

## Next

1. Merge this PR, tag `v0.7.0`, sync `STATE.md`.
2. M2 remains: built-in workflow runs (per-step status / cancel / retry-step).
3. Dry-run the remaining live QA: lock/refresh matrix, degraded fallback,
   multi-monitor, `Ctrl+1..5` stable after re-ranking.
4. `Alt+Enter` only when a contract exists.