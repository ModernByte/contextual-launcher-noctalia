---
name: qa
description: Verification and acceptance for the Contextual Launcher Noctalia plugin — lint, hot-reload, IPC transcript, UX-state and risk-path tests. Use after the implementer delivers runtime code.
---

# QA Skill

## Static

- [ ] `plugin.toml` is valid; required fields `id`, `name`, `version` (`X.Y.Z`), `plugin_api` present.
- [ ] Plugin lints clean (no missing i18n keys, no unread settings literals).
- [ ] `plugin_api` is the lowest level that covers the used APIs.

## Runtime

- [ ] Plugin enables with a clean log.
- [ ] Service publishes `contextual/status = healthy` and a snapshot on summon.
- [ ] Hot-reload of `.luau` applies without a full shell restart.
- [ ] Service death → overlay shows `Context limited`; Command Mode still works.

## Product acceptance (map each to `docs/SCENARIOS.md` and `docs/UX-SPEC.md`)

- [ ] Quick Mode ≤ 5 actions, first row focused.
- [ ] Typing enters Command Mode in the same window; `Tab` → Context Mode; `Esc` steps back then closes.
- [ ] Snapshot does **not** change when focus moves while the overlay is open.
- [ ] `Refresh` replaces the snapshot; `Lock` persists; `Unlock` reverts to live.
- [ ] Invalid lock → banner + reason + Unlock/Refresh; Universal Commands work.
- [ ] safe/local run immediately; modify previews; external/critical confirm with include/exclude.
- [ ] Pinned `Ctrl+1..9` unchanged after ranking changes.
- [ ] Workflow run shows per-step status; cancel is honest; retry targets one step.
- [ ] Agent action hidden when no agent configured.
- [ ] Degraded context still opens Command Mode.

## Isolation tests

- [ ] Launcher/widget/panel never spawn or call HTTP (inspect — no `runAsync`/http in those VMs).
- [ ] Only the service writes `contextual/*` channels.

## Report

```
ACCEPTANCE: pass/fail per item
IPC/state transcript: ...
Latency: launcher query ___ ms
Findings: ...
```

PASS only when every product acceptance item is green **and** no invariant from `product-spec` is broken.
