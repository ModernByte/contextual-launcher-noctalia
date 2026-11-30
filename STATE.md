# STATE

## Snapshot

| Поле | Значение |
|------|----------|
| Плагин | `0.1.1` |
| Фаза | MVP |
| Ветка | `feat/mvp-noctalia` |
| Каталог плагина | `contextual-launcher/` |
| `plugin_api` | `54` (compositor-subscribe) |
| Entries | `service`, `panel` (palette), `widget` (indicator) |

## Active work

| Agent | Task | Status | Branch |
|---|---|---|---|
| implementer | MVP: snapshot, registry, Quick/Command/Context, risk preview, lock/pins | done | `feat/mvp-noctalia` |
| reviewer | isolation / API / invariants review | done | `feat/mvp-noctalia` |
| qa | live enable + lint + panel smoke + logic harness | done | `feat/mvp-noctalia` |

## Implemented

- `contextual-launcher/service.luau` — compositor subscription, live context,
  frozen session snapshot, scoring, action execution, preview/confirm, undo,
  lock persistence, pins, status.
- `contextual-launcher/panel.luau` + `lib/view.luau` — one palette with Quick,
  Command and Context modes, preview/result views, keyboard paths.
- `contextual-launcher/widget.luau` — ambient project + confidence indicator;
  click summons the palette, right click refreshes live context.
- `lib/context.luau` — ContextField/Snapshot helpers, title/remote parsing.
- `lib/compositor.luau` — niri + Hyprland event reducer.
- `lib/enrich.luau` — terminal cwd, git root, project-name and file resolution.
- `lib/actions.luau` — Action Registry, risk levels, previews, execution.
- `lib/score.luau` — ranking, Quick cap, pinned shortcuts.
- `lib/search.luau` — alias + fuzzy filtering.
- `lib/store.luau` — atomic JSON read/write in `pluginDataDir()`.
- `translations/en.json`, `translations/ru.json`.
- `docs/API-NOTES.md` — verified host facts and limitations.

## Decisions

- The palette is a `[[panel]]`, not a `[[layer]]`: layers have no `onKey`;
  a panel with `capture_keys` is the only keyboard-first surface on Noctalia.
- `plugin_api = 54` because `noctalia.compositor.subscribe` is required.
- URL context comes only from the clipboard until a browser integration exists;
  it is marked `inferred`.
- `selection` is always `unavailable` (no host API).
- The service clears stale session state on start; the panel recovers through
  `summon` or `Ctrl+R`.

## QA evidence

- `noctalia plugins lint contextual-launcher` → `0 errors, 0 warnings`.
- Live enable: 3 entries loaded, service started, niri stream connected.
- Panel opens and renders without unknown-prop warnings.
- Hot reload of `service.luau`, `panel.luau` and `lib/*.luau` applies cleanly.
- Live smoke: panel opens and closes via the service IPC with **0 ui-tree
  warnings** (after the `fontWeight` fix).
- Lock writes/removes `locked.json` under the plugin data dir.
- Pure-logic harness (`tests/logic_test.lua`): title parsing, remote
  normalization, niri reducer, candidates, Quick cap, pin stability, header
  confidence, alias/fuzzy search, inferred-vs-verified ordering, universal
  fallback — 30/30 pass.

## Reviewer findings (0.1.0)

All fixed before commit:

- **Reducersync** (`lib/compositor.luau`): `WindowFocusChanged` left the old
  window's `is_focused` flag set, so the `focusedWindow()` fallback returned an
  unfocused window as the live context. Flags are now reconciled with the id.
- **Enter activation** (`panel.luau`, `lib/view.luau`): a focused search input
  owns Enter, so row activation/confirmation now also runs through
  `onSubmit`; `onKey("Return")` stays as a fallback.
- **Critical confirm** (`panel.luau`): Enter no longer confirms a `critical`
  action; those require the primary button (UX-SPEC “Preview and confirm”).
- **Theme tokens** (`lib/view.luau`): the transparent row fill is now the
  default fill instead of a literal `#00000000` (invariant 12).
- **Doc drift**: `docs/PRODUCT-MAPPING.md`, the `noctalia-plugin` skill and
  `README.md` now name the real channels (`contextual/session`,
  `contextual/command`) and the real entry set.
- **Label weight** (`lib/view.luau`, 0.1.1): `fontWeight = "regular"` is not a
  valid Noctalia token and warned on every render; unselected rows now leave the
  weight unset.

## Next

1. QA: pin/unpin + search via keyboard, lock/refresh matrix, degraded fallback,
   agent-less action hiding, multi-monitor (needs a live desktop session).
2. M1: Context Mode diff, pins UI, Undo surfacing, `Cannot undo` copy,
   `Ctrl+Enter` run-with-preview, browser URL integration.
3. M2: Inbox, Timeline, workflow runs (progress/cancel/retry-step).
4. M3: Action Memory, intent search, Task Handoff.