# Contextual Launcher for Noctalia 5

**Advanced context-aware action engine and launcher plugin**

Version: 1.1.1-design  
Target: Noctalia 5.x (Plugin API ≥ 54 recommended)  
License: MIT (recommended)

Product behaviour (snapshot, modes, risk, workflows) is normative in [docs/PRODUCT.md](docs/PRODUCT.md) and [docs/UX-SPEC.md](docs/UX-SPEC.md). Noctalia hosting is in [PRODUCT-MAPPING.md](docs/PRODUCT-MAPPING.md). This file is the platform architecture.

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
├── service.luau                # Headless brain (singleton)
├── launcher.luau               # Launcher provider
├── panel.luau                  # Full settings + rules editor + analytics
├── widget.luau                 # Optional bar indicator
├── shortcut.luau               # Control Center tile
├── actions/                    # Action modules
│   ├── core.luau
│   ├── browser.luau
│   ├── ide.luau
│   ├── terminal.luau
│   ├── clipboard.luau
│   ├── ai.luau
│   ├── window.luau
│   └── custom.luau
├── extractors/                 # Context extractors
│   ├── url.luau
│   ├── path.luau
│   ├── git.luau
│   └── selection.luau
├── rules/
│   ├── matcher.luau
│   └── scorer.luau
├── storage.luau                # Persistent storage helpers
├── translations/
└── README.md
```

### 2.2 Entry Points

| Entry              | Kind                 | Responsibility                                      |
|--------------------|----------------------|-----------------------------------------------------|
| `service`          | `[[service]]`        | Context collection, rules, scoring, state publisher |
| `launcher`         | `[[launcher_provider]]` | Renders results, handles activation               |
| `panel`            | `[[panel]]`          | Settings, rule editor, history, analytics           |
| `widget`           | `[[widget]]`         | Compact bar indicator + quick actions               |
| `shortcut`         | `[[shortcut]]`       | Control Center quick toggle                         |

### 2.3 Data Flow

1. Compositor events (`noctalia.compositor.subscribe`) + lightweight clipboard/selection watchers update the internal Context object inside the service.
2. Extractors enrich the context (URL, git root, cwd, etc.) with debouncing and caching.
3. Rule engine matches and scores actions.
4. Service publishes a clean, ranked list of actions + current context via `noctalia.state`.
5. Launcher provider, widget and panel only read from state. They never talk to the compositor or do heavy work themselves.

This strict separation guarantees that a slow or crashing UI entry cannot affect context collection.

### 2.4 State Channels (examples)

- `contextual/current` — full current Context
- `contextual/actions` — ranked list of Action objects
- `contextual/history` — recent contexts
- `contextual/stats` — usage statistics
- `contextual/status` — health / last error

---

## 3. Context Model

```luau
type Context = {
    appId: string?,
    title: string?,
    class: string?,
    instance: string?,
    pid: number?,
    workspace: number?,
    output: string?,
    focusedAt: number,

    -- Extracted
    url: string?,
    domain: string?,
    path: string?,          -- cwd or file path
    gitRoot: string?,
    gitBranch: string?,
    selection: string?,
    clipboardText: string?,
    clipboardImage: boolean?,

    -- Derived flags
    isBrowser: boolean,
    isTerminal: boolean,
    isEditor: boolean,
    isMedia: boolean,
    isPrivate: boolean,

    previous: Context[],    -- short history
}
```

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
