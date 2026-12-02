# Contextual Launcher — Deep Architecture (Noctalia 5)

Version: 1.1.1-design


## 1. Process & Isolation Model

Noctalia runs each plugin entry in its own isolated Luau VM off the UI thread, with per-call time budgets. The architecture exploits this:

- **Service VM** — the only place that:
  - Subscribes to `noctalia.compositor`
  - Reads clipboard / selection
  - Spawns processes
  - Performs HTTP
  - Writes persistent storage
  - Runs the rule engine and scorers

- **Launcher / Widget / Panel / Shortcut VMs** — pure consumers of `noctalia.state` + thin IPC callers for action execution.

This gives strong fault isolation: a bug in the launcher UI cannot freeze context collection, and a panicked extractor cannot take down the bar.

## 2. Context Collection Pipeline

```
Compositor events
       │
       ▼
┌──────────────────┐
│  Event Normalizer │  (debounce title storms, filter irrelevant events)
└────────┬─────────┘
         │
         ▼
┌──────────────────┐
│  Base Context     │  appId, title, pid, workspace, output...
└────────┬─────────┘
         │
         ├──────────────────┐
         ▼                  ▼
┌─────────────────┐  ┌─────────────────┐
│  Extractors     │  │  Clipboard /     │
│  (url, git...)  │  │  Selection       │
└────────┬────────┘  └────────┬────────┘
         │                    │
         └──────────┬─────────┘
                    ▼
           Enriched Context
                    │
                    ▼
           Rule Engine + Scorer
                    │
                    ▼
           Ranked Action List
                    │
                    ▼
           noctalia.state.publish
```

Extractors are independently restartable and have their own caches and timeouts.

## 3. Action Execution

**Single path only.** UI never executes side effects. Every activation is:

```
executeAction(actionId, snapshotId)
```

The service applies risk policy, preview/confirm, binding to the snapshot, logging, cancel, and undo. Copy Path and Open URL go through the same API as AI handoff.

Data contracts (normative): see `DATA-CONTRACTS.md`.

- `ContextField` — value, source, confidenceState (not an action score)
- `ActionDefinition` — registry entry with riskLevel, preview, execute, cancel, undo
- `ActionCandidate` — scored list row: score, contextConfidence, matchReason, pin shortcut

```luau
-- Candidate published to state (not the registry definition)
type ActionCandidate = {
    actionId: string,
    score: number,
    contextConfidence: "verified" | "inferred" | "unavailable",
    matchReason: string,
    pinned: boolean,
    stableShortcut: string?,
}
```

## 4. Persistence

- Location: plugin data directory under `$XDG_STATE_HOME/noctalia/plugins/...` or the official plugin storage API.
- Format: JSON or MessagePack, written atomically.
- Contents: user rules, usage statistics, history (ring buffer), AI provider config, feature flags.
- Migration: versioned schema with automatic one-shot upgrades and backup of the previous file.

### Situation history and Context Diff (M2)

`lib/history.luau` is pure: it turns a `Snapshot` into a compact **situation
record** and computes the delta between two records. The service owns the ring
buffer and its persistence (`history.json`, atomic write).

```
SituationRecord {
  id, takenAt,
  application?, project?, file?, url?, workspace?,
  key,          -- project or file or url or "global"
  snapshot,     -- full snapshot for Timeline jump-back, secrets erased
}
```

- Identity key = `project` or `file` or `url`; a situation without any of them
  (`key = "global"`) is not recorded, so history never becomes an activity log.
- Re-summoning an identical situation refreshes the head instead of pushing a
  duplicate. Volatile fields (`title`) are not part of the identity.
- The ring buffer is newest-first and capped by `history_limit` (1–50, default
  20, setting). `Clear history` removes `history.json`.
- **Context Diff** compares the current situation with the previous one sharing
  the same key and publishes `{ previous, current, changes }` in
  `contextual/session`. `changes` only names fields the snapshot actually has
  (`project`, `file`, `url`, `application`, `workspace`); no branch/file-count/
  commit-count is invented.
- **Timeline jump-back**: `restoreSituation(id)` copies `record.snapshot` into
  the session (locked, `restored = true`), validates project/file existence and
  offers stale + reason if the target is gone. `History.snapshotForRestore`
  erases `clipboardText` and `selection` before the record is written, so a
  stored snapshot cannot resurrect a secret.
- The view renders the diff and the recent-situation list in Context Mode in the
  order fixed by `UX-SPEC.md` (fields → Lock/Refresh → Diff → history).

### Inbox capture (M2)

`lib/inbox.luau` builds a capture item from the **declared** snapshot fields and
keeps a newest-first ring. The service/action path persists it to `inbox.json`
(atomic), capped by `inbox_limit` (1–200, default 50).

```
InboxItem {
  id, takenAt, kind = "capture",
  application?, project?, file?, url?, workspace?,
  key,          -- project or file or url or "global"
}
```

- `selection` is unavailable on this host, and `clipboardText` is deliberately
  **not** a field, so capture cannot persist a clipboard secret.
- `Capture to Inbox` is `modify`: it previews included/excluded fields and
  confirms before writing. Undo removes the item by id.

### Inbox triage panel (M2)

A second `[[panel]]` (`:inbox`, entry `inbox.luau`) triages the captured items.
It is a pure reader of `contextual/inbox` (service-formatted rows) and writes
`inboxOpen` / `inboxRemove` / `inboxClear` / `inboxRefresh` to
`contextual/command`. The service performs the actual open (URL via `xdg-open`,
file/project via `noctalia.openPath`) and persistence, so the panel never
touches processes or the filesystem.

### Workflow runs (M2)

`lib/workflow.luau` holds the built-in definitions as **data** and the pure run
helpers (`newRun`, `current`, `isRiskGated`). Execution stays in the service:

```
WorkflowRun {
  runId, workflowId, title, snapshotId,
  stepIndex,               -- number of completed steps
  steps[] = { id, label, kind, riskLevel, status, lines, error, confirmed? },
  finished?, cancelled?,
}
```

- A run is bound to the snapshot it started from; a different or stale snapshot
  is refused instead of silently using the live context.
- Steps execute one at a time through `Actions.runWorkflowStep`, so the palette
  never spawns anything. `git status` / `git diff` are `local`; the Inbox
  capture step is `modify`.
- `isRiskGated` stops the run before the first crossing of Modify / External /
  Critical and publishes `mode = "workflow-preview"` with `pendingStep`. The
  confirmation is per step, not per run.
- `Cancel` stops before the next step: pending steps become `cancelled`, finished
  steps keep their honest status and output, and a running command is not
  killed (its step is marked cancelled when it returns).
- A failed step keeps the run alive with `canRetry`, so `Retry step` re-runs only
  that step and then continues.
- `contextual/run` carries the whole run; the palette is a pure renderer and
  sends `workflow` / `workflowConfirm` / `workflowCancel` / `workflowRetry` on
  `contextual/command`.

### Action Memory (M3)

`lib/memory.luau` is pure; the service records and persists it
(`memory.json`, atomic write).

```
ActionMemory {
  version: 1,
  scopes: {
    ["app:<name>"]     = { [actionId] = { n, at } },
    ["project:<path>"] = { [actionId] = { n, at } },
  }
}
```

- Scope keys come from the snapshot: the focused `application` and the resolved
  `project`. An action learned in one app/project does not leak into another.
- A remembered action gets `min(n, 4)` per matching scope, capped at `+8` in
  total. A pin is `+1000`, so memory can reorder the dynamic list but can never
  move a pinned slot.
- Bounds: 40 scopes, 12 actions per scope; the oldest entries are evicted first.
  A corrupt or hand-edited file is sanitized on load.
- Only ids and scope keys are stored — no payload, clipboard or selection.
- `memory.reset` is a `local` command that clears the file, drops the in-memory
  copy and re-ranks; it is search-only (never in Quick).
- Recording happens in the service after a run reports success, and skips
  `context.*` / `memory.*`.

### Intent search (M3)

`lib/intent.luau` is pure and lives on the UI side, because search is a view
concern: the service owns execution, the palette owns filtering.

- An intent is a set of tokens plus a target (`workflow.review-changes`,
  `git.status`, …). Every token must be present; word order is free.
- `Intent.resolve` returns a target only when exactly one target matches;
  ambiguous or partial input returns `nil` and the list keeps the plain
  alias/fuzzy ranking.
- `Search.filter(cands, query, intent)` applies the intent boost only to a
  candidate that already exists for the snapshot, so a phrase can never
  resurrect an unavailable action or run anything by itself.
- The phrase boost (`2500`) sits below an exact alias match (`4000`) and above
  fuzzy noise, so the user's own words still win.

### Task Handoff (M3)

`lib/actions.luau` owns the payload; the service only executes.

- `Actions.handoff(def, snap)` returns the text and the list of fields that were
  actually present. The payload follows `PRODUCT.md` §9: `Intent`, `Snapshot`,
  optional `Selection`, `Constraints`, `Expected result`.
- `Actions.preview` returns that text as preview lines plus `included` /
  `excluded`, so the mandatory `external` preview shows the exact bytes.
- Execution copies the payload with `noctalia.copyToClipboard` and returns an
  undo closure that restores the previous clipboard. The service then routes
  agent actions through `sendHandoff`, which dispatches to the configured
  provider (`lib/provider.luau`: `command` argv or `http` via `curl`); the
  clipboard stays the default backend and the safety net. A failed send leaves
  the payload on the clipboard and says so — never a faked send.
- `agent_configured` (setting, default `false`) is published as
  `agentConfigured` in `contextual/session`; the palette drops `agent` rows
  while it is off, so unconfigured agent actions never render as broken rows.

### Run tests and read-only repo views (M4)

`PRODUCT.md` §4 names `tests` as a query and puts tests in `local`, so they run
without a preview; what that query runs is decided by data, not by a heuristic.

- `lib/testrunner.luau` is pure: an ordered marker table (`pnpm-lock.yaml` …
  `Makefile`) maps a project to `argv` and a label. `fileExists` is injected,
  the marker is probed as `<project>/<marker>`, and nothing is shell-interpreted.
- A lockfile outranks a bare `package.json`, because it names the manager that
  will actually be used. Unknown projects get a named reason listing the
  markers that were looked for — never a guessed command.
- `test.run` (`local`, requires `project`) runs the detected argv with a
  5 minute timeout; `git.diff` / `git.log` / `git.branches` are `git -C
  <project> …` argv runs. All four share one output helper: stdout, stderr,
  exit code, and a 60-line cap with an explicit "… N more lines" tail.
- `test.run` deliberately ranks below `git.status`: whether a project has a
  runner is unknown until execution, so it cannot claim more confidence than an
  action that always works.


## 5. Performance Budgets

| Operation                  | Budget          | Strategy                          |
|---------------------------|-----------------|-----------------------------------|
| Context update (event)    | < 5 ms          | Pure data + cache lookup          |
| Extractor (git, url...)   | < 30–80 ms      | Async + cache + timeout           |
| Full rescore              | < 10 ms         | Incremental when possible         |
| Launcher provider query   | < 16–20 ms      | Pre-ranked list + cheap filter    |
| AI request                | unbounded       | Cancellable, progress in state    |

## 6. Recovery Strategies

- **Service death** → Noctalia restarts the service entry; on start it re-subscribes and rebuilds context from the current focused window.
- **Storage corruption** → detect, move aside, start clean, notify user once.
- **Compositor subscription loss** → exponential backoff re-subscribe + fallback to slower polling mode with clear degraded status.
- **Action timeout** → mark as failed, free resources, do not block the rest of the system.

## 7. Security Controls

- Explicit capability flags in settings (network, process spawn, clipboard read, AI).
- First-use confirmation for high-impact actions.
- AppId allow/deny lists.
- No automatic side effects on context change.
- All external data (AI, HTTP) treated as untrusted when displayed.

## 8. Observability

- Structured status published to `contextual/status`.
- Optional debug panel showing last N context transitions, extractor timings and rule match decisions.
- Lightweight counters for actions executed, confirmations shown, errors.

---

This architecture prioritises **predictable latency**, **strong isolation** and **graceful degradation** — the three properties that matter most for a shell plugin that sits in the user’s critical path.
