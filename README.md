# Contextual Launcher for Noctalia 5

**Advanced context-aware action engine and launcher plugin**

Version: 1.1.1-design (shared spec) · Plugin: 0.14.0 (M4 provider dispatch, run tests)  
Target: Noctalia 5.x (Plugin API 54)  
License: MIT

Product behaviour (snapshot, modes, risk, workflows) is normative in [docs/PRODUCT.md](docs/PRODUCT.md) and [docs/UX-SPEC.md](docs/UX-SPEC.md). Noctalia hosting is in [PRODUCT-MAPPING.md](docs/PRODUCT-MAPPING.md). This file is the platform architecture.

## Repository layout

```
contextual-launcher-noctalia/      # this repository
├── contextual-launcher/           # the plugin (id suffix = directory)
│   ├── plugin.toml
│   ├── service.luau               # compositor, context, registry, execution
│   ├── panel.luau                 # the one palette
│   ├── inbox.luau                 # Inbox triage panel (pure reader)
│   ├── widget.luau                # ambient indicator (summons only)
│   ├── lib/                       # context, compositor, actions, workflow, score, view, store
│   └── translations/
├── docs/                          # normative spec + platform docs + API notes
├── .agents/skills/                # agent skills
├── AGENTS.md · STATE.md · ROADMAP.md
└── CHANGELOG.md · VERSIONING.md
```

## Plugin status

**Implemented now (0.14.0)** — in code, live on Noctalia 5.6 + niri unless noted:

- One panel with Quick / Command / Context modes, frozen Context Snapshot,
  ranked actions, alias + fuzzy + intent search, pinned `Ctrl+1..5` shortcuts.
- Preview and risk levels (`safe`/`local`/`modify`/`external`/`critical`);
  `git push` is `external` with an explicit preview and confirmation.
- Context Lock with persistence and `locked context invalid` fallback,
  unavailable/degraded states, universal commands when no context exists.
- Context Diff, situation history with Timeline jump-back, Inbox capture and a
  triage panel.
- Built-in workflows with per-step status, cancel and retry-step.
- Local Action Memory scoped per app/project, resettable in one command.
- Task Handoff rows with an explicit payload preview, hidden until an agent is
  configured. The payload is always copied first; a confirmed handoff can then
  be dispatched to a configured `command` (argv template) or `http` (`curl`)
  provider, and a failure reports `Kept on clipboard: ...`.
- Provider configuration is a preference (`clipboard` default), never part of
  the snapshot; it does not weaken the external risk gate.
- Terminal project context from the shell's cwd (process tree) or the window
  title, verified on Kitty, Ghostty and Alacritty; editors resolve from the
  title or the process cwd.
- `Run tests` (`tests`) with a detected runner (pnpm/yarn/bun/deno/npm,
  pytest, cargo, go, composer, phpunit, rspec, mix, gradle, maven, ctest, make):
  argv only, `local` risk, and a named reason instead of a guess when no marker
  is found. Read-only `git diff` / `log` / `branches` alongside it, with stderr
  kept and long output capped.
- Local Action Packs: data-only actions/workflows from `packs.json`, namespaced
  ids, risk floors, argv-only commands, `packs.reload`.
- Pure-logic harness (`481` checks) and CI on every push and pull request.

**Backlog (not implemented, or not live-verified)** — tracked in [ROADMAP.md](ROADMAP.md):

- Live verification of provider dispatch: the `command` provider with a real
  agent CLI and the `http` provider against a real endpoint (the argv shape is
  covered headlessly; wire behaviour is not).
- App allow/deny list for context extraction.
- Browser URL integration and `selection` (no host API on Noctalia 5.6).
- `Alt+Enter` alternate action (no contract field in `DATA-CONTRACTS.md`).
- Omarchy (QML/Quickshell) port of the same product.

Verified host facts and known limitations are in
[docs/API-NOTES.md](docs/API-NOTES.md). Sections 4–10 below describe the
platform design intent; anything not listed under *Implemented now* is backlog.

---

## 1. Overview

Contextual Launcher is hosted on Noctalia as a service-backed overlay that implements the shared product contract. Product behaviour is not redefined here.

It is designed as a first-class Noctalia citizen: isolated Luau VMs, proper use of `noctalia.state`, compositor events, theme-aware UI where applicable, and zero impact on shell stability.

### Core Value Proposition

- Reduce cognitive load: the right action is usually already visible.
- Keyboard-first, mouse-friendly.
- Deep integration with existing Noctalia plugins (Notes, Bitwarden, Translator, Focus modes, etc.).
- Extensible rule and action system.
- Production-grade reliability and performance.

---

## 2. Architecture

### 2.1 High-level Components

```
contextual-launcher/
├── plugin.toml                 # Manifest + settings schema
├── service.luau                # Headless brain: compositor, context, registry, execution
├── panel.luau                  # The one overlay (Quick / Command / Context)
├── inbox.luau                  # Inbox triage panel (browse/open/delete)
├── widget.luau                 # Ambient bar indicator (summons only)
├── lib/
│   ├── context.luau            # ContextField / Snapshot helpers (pure)
│   ├── compositor.luau         # niri + Hyprland event reducer (pure)
│   ├── enrich.luau             # cwd, git root, project/file extractors
│   ├── actions.luau            # Action Registry, risk, preview, execution
│   ├── score.luau              # Ranking + Quick cap (pure)
│   ├── search.luau             # alias + fuzzy filtering (pure)
│   ├── view.luau               # Declarative UI tree for the panel
│   └── store.luau              # Atomic JSON persistence
└── translations/
```

### 2.2 Entry Points

| Entry              | Kind          | Responsibility                                      |
|--------------------|---------------|-----------------------------------------------------|
| `service`          | `[[service]]` | Context pipeline, ranking, execution, state publisher |
| `panel` (palette)  | `[[panel]]`   | The one keyboard-first overlay                       |
| `panel` (inbox)    | `[[panel]]`   | Inbox triage: browse / open / delete / clear         |
| `widget` (indicator) | `[[widget]]` | Ambient project + confidence glyph; summons only     |

There is no `launcher_provider` and no separate settings panel in the MVP. The
panel is a `[[panel]]`, not a `[[layer]]`: a layer has no `onKey`, so a panel
with `capture_keys` is the only keyboard-first surface on Noctalia.

### 2.3 Data Flow

1. Compositor events (`noctalia.compositor.subscribe`) refresh the *live* context inside the service; clipboard text is read there when URL context is wanted (no polling watcher).
2. Extractors enrich a fresh snapshot (git root, project, file) asynchronously with caching; a failed extractor leaves its field `unavailable`.
3. The registry is scored against the frozen snapshot; risk level decides whether an action runs immediately or previews first.
4. The service publishes the ranked candidates and run state through `noctalia.state`.
5. The panel and widget only read state and send intents on `contextual/command`. They never talk to the compositor, spawn processes, or do heavy work themselves.

This strict separation guarantees that a slow or crashing UI entry cannot affect context collection.

### 2.4 State Channels

- `contextual/live` — latest focus (never used by an open session)
- `contextual/session` — frozen session snapshot + lock state (null when closed)
- `contextual/actions` — ranked candidates; `quick` capped, `all` for Command
- `contextual/run` — preview / run progress / error
- `contextual/status` — `healthy` / `degraded` / `error`
- `contextual/inbox` — formatted Inbox rows for the triage panel
- `contextual/command` — UI → service intents (summon, refresh, lock, execute, ...)

---

## 3. Context Model

The snapshot shape is normative in [docs/DATA-CONTRACTS.md](docs/DATA-CONTRACTS.md).
The service builds it from the compositor stream plus extractors:

```luau
type ContextField = {
    value: any?,
    source: "compositor" | "extractor" | "clipboard" | "selection" | "integration" | "user",
    confidenceState: "verified" | "inferred" | "unavailable",
    reason: string?,
}

type Snapshot = {
    id: string,
    takenAt: number,
    locked: boolean,
    fields: {
        application: ContextField, title: ContextField, class: ContextField,
        pid: ContextField, workspace: ContextField, output: ContextField,
        project: ContextField, file: ContextField, url: ContextField,
        selection: ContextField, clipboardText: ContextField,
    },
    derived: {
        isBrowser: boolean, isTerminal: boolean, isEditor: boolean,
        isMedia: boolean, isPrivate: boolean,
    },
}
```

`lib/context.luau` owns the pure helpers (`available`, `header`, `weakest`,
`parseTitle`, `normalizeRemote`, deep copies). `lib/enrich.luau` fills `project`
and `file` asynchronously; a failed extractor leaves the field `unavailable`
rather than inventing a value.

---

## 4. Performance Design

- **Event-driven first**. Compositor subscription is the primary source of truth. Polling is used only for clipboard/selection with aggressive debouncing and only when the launcher or widget is visible / recently used.
- **Debounce + throttle** on title changes (many apps spam title updates).
- **Per-extractor cache** with invalidation keys (appId + title hash + pid).
- **Time budgets** respected: all heavy work happens inside the service VM with proper yielding where the API allows.
- **Lazy loading** of action modules and extractors.
- **Quick Mode list** is capped at 5 actions (shared UX). Command Mode may show more after search; the service pre-ranks candidates.
- **Background pre-warming** of expensive data (git status, simple AI embeddings) only for high-priority contexts and only when system is idle.

Target: launcher provider response < 16–20 ms on typical hardware.

---

## 5. Concurrency & Isolation

Noctalia already runs every entry in its own isolated Luau VM with time budgets. The design leans into this:

- Service is the only component that performs I/O, spawning, HTTP and compositor interaction.
- UI entries are pure readers + thin executors (they call back into the service via IPC or state for actual execution when needed).
- Long-running operations (AI requests, git status on huge repos) are cancellable and report progress through state.
- No shared mutable Lua memory between entries — only `noctalia.state`.

---

## 6. Fault Tolerance & Recovery

- Service crash → launcher and widget gracefully show “Context unavailable” and continue to work as a normal launcher provider if desired.
- Corrupt storage → automatic fallback to defaults + one-time migration/backup of the broken file.
- Extractor failure → that field is simply omitted; the rest of the context continues to work.
- Network/AI failure → actions that require network are disabled or show a clear error state; offline actions remain available.
- Watchdog inside service: if the main loop stops publishing state for too long, it self-restarts the collection pipeline.
- All persistent writes are atomic (write to temp + rename).

---

## 7. Security Model

- Plugin is **trusted** (standard Noctalia model). Installing it is equivalent to running user code.
- Dangerous actions (kill process, git push --force, send data to external services) require explicit user confirmation the first time or when the target changes significantly.
- Configurable allow-list / deny-list for appIds that may be inspected.
- AI and external HTTP calls are opt-in and clearly marked.
- No automatic execution of actions on context change — only on explicit user activation.
- Clipboard and selection access is limited to text by default; image handling is optional.
- Settings and rules are stored in the plugin’s own data directory with normal user permissions.

---

## 8. UX surface (hosting only)

Primary surface: one overlay implementing Quick / Command / Context (see shared UX-SPEC).

Optional ambient entry: bar widget that **only summons** the overlay (no action execution).

Optional later: at most 3 contextual rows at the top of the stock launcher. That is not the primary UX and must not diverge from Quick Mode ranking rules.

## 9. Key Scenarios

### Developer
- Focused source file in editor → Open on GitHub, Create PR, Ask AI to explain/refactor, Run tests for current file, Generate commit message.
- Browser on a PR page → Checkout branch, Summarize diff, Leave review comment via AI.
- Terminal in repo root → git status/push, Create branch, Open in IDE.

### Knowledge Worker
- Browser article → Summarize, Save to Notes, Rewrite in my style, Extract action items.
- Any selection → Translate, Search, Create note, Send to AI.

### DevOps / SRE
- Terminal on remote host or browser on cloud console → Restart service, Tail logs, Open metrics, Create incident.

### Universal
- Clipboard contains URL → Open, Archive, Share, Create note.
- Long focus on one app → Offer Focus Mode / Pomodoro for this application.

---

## 10. Settings (high-level)

- Enable/disable categories of actions
- AI provider and model configuration
- Rule editor (GUI + optional raw view)
- History size and retention
- Privacy controls (which apps may be inspected)
- Appearance and launcher integration mode
- Keybind hints and IPC surface

---

## 11. Implementation Roadmap

Product milestones (MVP → M4) are defined only in [docs/PRODUCT.md](docs/PRODUCT.md) §13. This package implements those milestones on Noctalia; it does not maintain a parallel phase list.

MVP on this host: service + snapshot + overlay (or launcher provider as thin reader) + executeAction API + five ranked actions + search aliases + unavailable fallback.

## 12. References

- Noctalia Plugin Development docs
- Plugin API levels (especially compositor.subscribe, state, httpStream, notifications with actions)
- Official `example` and `screen_recorder` plugins as structural references
