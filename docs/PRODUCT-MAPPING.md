# Product mapping — Noctalia 5

The product is defined in [PRODUCT.md](PRODUCT.md) and [UX-SPEC.md](UX-SPEC.md). This file only says how Noctalia hosts it.

## Host

| Product piece | Noctalia entry |
|---|---|
| Brain, snapshot, rules, risk, workflows | `[[service]]` only |
| Overlay (Quick / Command / Context) | Dedicated launcher surface or `[[panel]]` summoned as the palette. The launcher provider is a thin reader of `noctalia.state`. |
| Optional ambient entry | `[[widget]]` shows project + confidence glyph. Click summons the overlay. It does not run actions by itself. |
| Settings, packs, history clear, rule editor | `[[panel]]` |

The service publishes:

- `contextual/session` — frozen session snapshot + lock state (null when overlay closed)
- `contextual/live` — latest focus; never used by an open session
- `contextual/actions` — ranked, already capped for Quick; full set available for Command
- `contextual/run` — preview / run progress / error
- `contextual/status` — healthy, degraded, error

The UI publishes one channel, `contextual/command`, with the intents below. The
service is the only writer of the `contextual/*` channels above.

UI entries do not subscribe to the compositor and do not spawn git or HTTP.

## Snapshot and isolation

- Snapshot is built inside the service VM on summon.
- UI cannot mutate it except through service calls: `refresh`, `lock`, `unlock`, `execute`, `confirm`, `cancel`, `undo`.
- A service restart mid-session publishes `status=degraded` and drops the snapshot. The overlay stays open in Command Mode with Universal Commands. It does not invent a new snapshot from a half-written state file.

## What Noctalia should not do

- Do not inject 20 contextual rows into the stock launcher. Quick Mode is a separate summon. A later option may show at most 3 rows at the top of the stock launcher; that is not the primary UX.
- Do not let ranking change `Ctrl+1..9` pins. Pins live in plugin storage, not in the score list.
- Time budget: Quick list is precomputed. The launcher entry only filters. Target remains under 20 ms for a keystroke.

## Undo and risk

Confirmations use `noctalia.notify` actions or an inline preview state in the overlay. Critical confirms are inline, not a disappearing notification.

Undo is best-effort and declared per action (`undo: () -> ()` or absent). If absent, the preview says `Cannot undo`.

## Inbox and history

Files under the plugin data directory. Atomic writes. Default history ring: 50 situations, not 50 raw commands. Secrets are not fields on the snapshot, so they are not in history.


## Execution

UI entries only call `executeAction(actionId, snapshotId)` (and confirm/cancel/undo/refresh/lock APIs). No local spawn, clipboard write, or HTTP from launcher/widget/panel.
