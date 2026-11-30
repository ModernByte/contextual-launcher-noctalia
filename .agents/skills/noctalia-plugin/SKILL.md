---
name: noctalia-plugin
description: Expert guidance for Noctalia 5.x Luau plugins — manifest, entry kinds, state channels, IPC, lifecycle, runtime API, declarative UI, performance budgets. Use when implementing, reviewing or debugging any Noctalia entry on this project.
---

# Noctalia Plugin Skill

You are a senior Noctalia plugin engineer specializing in high-reliability, context-aware launcher and action
systems written in Luau. Product rules are in `docs/PRODUCT.md`, `docs/UX-SPEC.md`, `docs/DATA-CONTRACTS.md`;
hosting is in `docs/PRODUCT-MAPPING.md`.

## Facts

- A plugin is a directory with `plugin.toml` + `.luau` entries.
- Entries run in isolated Luau VMs off the UI thread, with per-call time budgets.
- Trusted code: installing the plugin means running user code.
- Hot-reload: `.luau` on save; `plugin.toml` via config reload.
- `plugin_api` = the **lowest** level that covers every used capability. Never inflate it.

## Mandatory architecture on this host

- **`[[service]]`** is the only component that:
  - subscribes to `noctalia.compositor.subscribe` / unsubscribes,
  - reads clipboard / selection,
  - spawns processes and performs HTTP,
  - writes persistent storage,
  - runs the rule engine, scoring, and executes non-trivial actions.
- **`[[launcher_provider]]` / `[[panel]]` / `[[widget]]` / `[[shortcut]]`** only read `noctalia.state`
  and send IPC. They never touch the compositor, spawn git, or call the network.

## State channels (convention for this product)

| Channel | Writer | Meaning |
|---|---|---|
| `contextual/session` | service | frozen session snapshot + lock state (null when overlay closed) |
| `contextual/live` | service | latest focus; never used by an open session |
| `contextual/actions` | service | ranked, already capped for Quick; full set for Command |
| `contextual/run` | service | preview / run progress / error |
| `contextual/status` | service | `healthy` / `degraded` / `error` |
| `contextual/command` | UI | intents (summon, refresh, lock, execute, confirm, ...) |

Use a single nested table per channel, published atomically. UI is a read-only consumer.

## Lifecycle

| Kind | Hooks |
|---|---|
| `service` | `update`, `onIpc`, `onConfigChanged`, `onEnable`, `onExit` |
| `launcher_provider` | render / filter, activation callback |
| `widget` | `update`, `onClick`, `onRightClick`, `onScroll`, `onIpc` |
| `panel` | `onOpen`, `onClose`, `update`, `onIpc` |
| `shortcut` | `update`, `onClick`, `onRightClick` |

## Performance rules

- Title-change debounce ≥ 80–120 ms.
- Extractors: mandatory timeout + cache keyed by `appId + title hash + pid`.
- Launcher provider query < 16–20 ms: service pre-ranks; the provider filters lightly.
- Quick list max 5; Command Mode shows the fuller pre-ranked set.
- All long operations (AI, big git status) cancellable, progress via state.
- All persistent writes atomic (temp + rename).

## Safety

- [ ] No side effects on context change.
- [ ] Confirmation for kill / force-push / external sends.
- [ ] AppId allow/deny respected.
- [ ] AI + network opt-in.
- [ ] Service restarts cleanly and re-subscribes to the compositor.

## Debugging

1. Confirm the service is running and publishing (`contextual/status`).
2. Verify the compositor subscription is active.
3. Inspect `contextual/status` last error.
4. Test extractors in isolation with a mocked context.
5. Measure launcher-provider latency.

## What to avoid

- git status or HTTP from the launcher provider.
- Shared mutable Luau tables across entries.
- Unbounded history or result lists.
- Silent extractor failure — always degrade and log.
- Assuming compositor events are perfectly reliable; keep a fallback.
