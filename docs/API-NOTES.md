# API-NOTES — verified against Noctalia 5.6.0 and niri 26.04

This file records the host facts the MVP relies on. Anything not verified here
must not be invented in code; check the source/docs first.

## Environment used for verification

| Component | Value |
|---|---|
| Noctalia | `5.6.0-1` (`noctalia v5.6.0`) |
| Plugin API range | `3 ... 56` |
| Compositor | niri `26.04 (8ed0da4)` |
| `NIRI_SOCKET` | `/run/user/1000/niri.wayland-1.1208.sock` |
| Lint | `noctalia plugins lint contextual-launcher` |
| There is no | `noctalia validate-plugin` (command does not exist) |

## Why `plugin_api = 54`

Levels are cumulative; the manifest declares the oldest level covering every
capability used.

| Capability | Min level |
|---|---|
| `require("./lib/x.luau")` | 22 |
| argv form of `noctalia.runAsync` | 24 |
| panel `layer = "overlay"` | 30 |
| `scroll-reveal-key` | 33 |
| `container-color-roles` (`surface_container`) | 43 |
| `noctalia.compositor.subscribe` | **54** |

`[[layer]]` is **not** used. A layer has no `onKey` callback and cannot use a
panel's `capture_keys`, so a keyboard-first palette is a `[[panel]]` with
`keyboard_focus = "exclusive"` and `capture_keys`.

## Repository / plugin layout

The source-repo scanner expects the plugin directory name to equal the id
suffix. The repo root is not the plugin directory:

```
contextual-launcher-noctalia/          # repo root
├── contextual-launcher/               # plugin id suffix
│   ├── plugin.toml
│   ├── service.luau
│   ├── panel.luau
│   ├── widget.luau
│   ├── lib/
│   └── translations/
├── docs/
├── .agents/skills/
└── AGENTS.md
```

Adding a path source whose root has no matching directory yields no plugin in
`noctalia msg plugins list`.

## Compositor stream

`noctalia.compositor.name()` → `"niri"` on this host.
`noctalia.compositor.subscribe(options, callback)` returns a subscription id.

For niri, `options` is ignored and the callback receives niri's own JSON event
stream. Payloads observed live (2026-11-30):

| Event | `data` |
|---|---|
| `WorkspacesChanged` | `{ workspaces = { { id, idx, name, output, is_active, is_focused, active_window_id } } }` |
| `WindowsChanged` | `{ windows = { { id, title, app_id, pid, workspace_id, is_focused, is_floating, is_urgent, layout, focus_timestamp } } }` |
| `WindowFocusChanged` | `{ id }` (nullable) |
| `WindowOpenedOrChanged` | `{ window }` |
| `WindowClosed` | `{ id }` |
| `WorkspaceActivated` | `{ id, focused }` |
| `WorkspaceActiveWindowChanged` | `{ workspace_id, active_window_id }` |
| `OutputsChanged` | output map |
| `reset` | `nil` — drop cached state; niri sends a fresh snapshot after re-handshake |

`noctalia.compositor.subscribe` supports niri, Hyprland and Umbriel. Hyprland
delivers `name>>data` strings (`activewindow`, `openwindow`, `workspace`,
`focusedmon`, ...). Other compositors return `nil`; the service publishes
`status = degraded` and keeps Universal Commands.

**Opening the panel changes niri's focus.** A panel with
`keyboard_focus = "exclusive"` takes keyboard focus, and niri reports that as
`WindowFocusChanged { id = nil }` roughly 14 ms after the panel opens — i.e.
*before* the panel's `onOpen` sends `summon`. The reducer therefore keeps the
last real focused window (`lastFocusedWindowId` / `focusLost`) and returns it
while focus is transiently lost. It is cleared on `WindowClosed` and on
`WorkspaceActivated` to an empty workspace, where the loss is real. Without
this, every snapshot taken from a panel had `application = unavailable` even
though a window was focused.

## Window titles and app ids

- Wayland `app_id`s are often reverse-DNS (`com.microsoft.VSCode`,
  `com.vscodium.codium`); classify both the short name and the reverse-DNS form.
- `parseTitle` handles `file - project - App`, `project - App`, embedded
  absolute paths and multi-part tab titles. A version-like token (`1.148.0`) is
  not a file; after the app suffix is dropped, a no-file title's project is the
  last remaining part.
- Editors whose title carries no path (folder windows, release-notes tabs) fall
  back to `/proc/<pid>/cwd` + `git rev-parse`, the same signal terminals use.
  Verified live with VS Code (`com.microsoft.VSCode`, cwd = repo root).

## Context fields — what is actually available

| Field | Source | Confidence | Notes |
|---|---|---|---|
| application / class / title / pid | compositor | verified | niri window object |
| workspace | compositor | verified | focused workspace `name` or `idx` |
| output | `noctalia.focusedOutputName()` / workspace | verified | |
| project | `git -C <dir> rev-parse --show-toplevel` | verified | terminal cwd via `readlink /proc/<pid>/cwd`; editor project name resolved under `~/DEV`, `~/Projects`, `~/src`, ... |
| file | window title + `git ls-files` | inferred | only when the title or an absolute path provides a filename |
| url | `noctalia.clipboardText()` | inferred | no browser URL API in MVP |
| selection | — | unavailable | Noctalia exposes no selection getter |
| clipboardText | `noctalia.clipboardText()` | verified | empty/disabled → unavailable |

`git.push` and the Task Handoff actions (`agent.explain`, `agent.send`) are
`external`; they preview the payload (project/command/branch/remote, or the
handoff fields) and list included/excluded data before running.

## Panel behaviour that differs from the product copy

- `Escape` is host-owned: it always dismisses a panel and **cannot** be captured
  by `capture_keys`. The product's "Esc steps back, then closes" is therefore
  implemented as `Tab` (cycle Quick/Context) and `Ctrl+K` (Command); `Escape`
  closes. This is a host constraint, not a product change.
- `ui.input` is uncontrolled: `value` seeds the field once. The panel keeps a
  stable `key` so typing survives re-renders, and bumps the key only when it
  wants to clear the field (`onOpen`, `Ctrl+K`).
- A focused `ui.input` owns plain printable keys, but **declared `capture_keys`
  still win**: `Return` and `ctrl+Return` reach `onKey` while the search field
  has focus, and `onSubmit` does not fire (verified live with `wtype`).
  `panel.luau` keeps an `onSubmit` handler as a fallback for hosts that deliver
  Enter as a submit instead. Chord spelling is the key name from the manifest:
  `Return`, `ctrl+Return` (not `enter` / `ctrl+enter`).
- `ui.label` accepts `fontWeight` from `thin` to `heavy`; `"regular"` is **not**
  a valid token and logs `unknown fontWeight 'regular'`. Leave the prop unset for
  the default weight and use only `"bold"`/`"semibold"` for emphasis.
- `panel.render` must be called from `onOpen` or a callback; it is never called
  while the panel is closed (the panel entry guards on `open`).
- Panel size is host-owned and fixed in the manifest (`660x460`). `height =
  "content"` reserves `max_height` while open, so it does not make Quick
  smaller; fixed height is used for the MVP.

## Verified runtime behaviour

- `noctalia plugins lint contextual-launcher` → `0 errors, 0 warnings`.
- Enabling the plugin loads 3 entries and starts the service:
  `[plugin-service] started service 'ModernByte/contextual-launcher:service'`.
- `[compositor_subscriptions] event stream subscription connected to
  /run/user/1000/niri.wayland-1.1208.sock`.
- The palette panel opens and renders (Quick + universal commands) without
  unknown-prop warnings.
- `Lock context` writes `locked.json` under
  `~/.local/state/noctalia/plugins/data/ModernByte/contextual-launcher/`;
  `Unlock context` removes it.
- Hot reload of `service.luau`, `panel.luau` and the loaded `lib/*.luau` works
  (lib changes reload through the entry that requires them).
- The pure-logic harness `tests/logic_test.lua` runs under stock Lua 5.4+ with a
  mocked `noctalia` global: `lua tests/logic_test.lua` from the repo root.
- Situation history writes `history.json` under the plugin data dir (atomic) and
  `noctalia msg plugin ModernByte/contextual-launcher:service all clearHistory`
  removes it. `noctalia.formatTime("%H:%M", unixSeconds)` is used service-side to
  label history rows; the view stays a pure reader.
- Each history record carries a sanitized full snapshot for Timeline jump-back;
  `clipboardText` and `selection` are erased before writing. Restore with
  `noctalia msg plugin ModernByte/contextual-launcher:service all restoreSituation <id>`
  (the panel does this by clicking a history row).
- `history_limit` is a declared int setting (1–50, default 20) and limits the
  persisted ring buffer.
- Inbox capture writes `inbox.json` (atomic) under the plugin data dir;
  `inbox_limit` (1–200, default 50) caps it. An item never includes
  `clipboardText` or `selection`; Undo removes the item the action wrote.
- The triage panel is a second `[[panel]]` (`ModernByte/contextual-launcher:inbox`,
  entry `inbox.luau`). It reads `contextual/inbox` and sends `inboxOpen`,
  `inboxRemove`, `inboxClear`, `inboxRefresh` on the command channel. `Delete`
  and `BackSpace` are valid `capture_keys`; open the panel over IPC with
  `noctalia msg plugin ModernByte/contextual-launcher:service all inboxPanel`.
- Built-in workflows (`lib/workflow.luau`) are data; the service runs them step by
  step and publishes `contextual/run` with `mode = workflow` /
  `workflow-preview`, `steps[]`, `finished`, `cancelled`, `canRetry` and
  `pendingStep`. The palette only sends `workflow`, `workflowConfirm`,
  `workflowCancel`, `workflowRetry` on the command channel.
  IPC shortcuts: `noctalia msg plugin ModernByte/contextual-launcher:service all workflow workflow.review-changes`
  (also `workflow.capture-review`), then `workflowConfirm` / `workflowCancel` /
  `workflowRetry`.
- Workflow candidates carry `kind = "workflow"`; Quick Mode excludes them, so a
  workflow is only reachable from Command Mode (UX-SPEC "Command Mode").
- A workflow step output is real command output: `git status` / `git diff` are
  read-only (`local` risk), so they run immediately; `capture to Inbox` is
  `modify` and stops for the per-step confirmation.
- A failed step keeps the run alive so `Retry step` re-runs only that step; the
  other steps keep their status and output.
- `Run tests` (0.14.0) detects the runner with `noctalia.fileExists` on marker
  files in the project root (`lib/testrunner.luau`), then runs the resulting
  argv with `noctalia.runAsync(argv, cb, timeout)` and a 5 minute timeout. The
  marker table is a plain data list, so detection is checked headlessly. There
  is no directory listing on this host, so extension markers (`*.sln`) are not
  supported and `dotnet` is not offered — a wrong guess would run the wrong
  command. `./gradlew` and `vendor/bin/phpunit` assume the executable bit is
  already set; a failure is reported with its exit code and stderr.
- `git diff`, `git log`, `git branches` (0.14.0) are read-only (`local` risk)
  argv runs of `git -C <project> …`, sharing one output helper: stdout, then
  stderr, exit code decides success, and more than 60 lines are capped with an
  explicit "… N more lines" tail. **Not verified live**: no real test suite or
  large diff was produced in this environment.
- Action Memory lives in `memory.json` (atomic) under the plugin data dir,
  scoped by `app:<name>` and `project:<path>`, bounded to 40 scopes × 12
  actions. It adds at most `+8` to a candidate score, so a pin (`+1000`) can
  never be displaced. `memory.reset` removes the file in one action; it is
  search-only and never appears in Quick.
- Intent search (`lib/intent.luau`) runs in the palette, not the service: it
  maps a phrase to an optional `{ [actionId] = boost }` map that
  `lib/search.luau` applies. A phrase (`2500`) never beats an exact alias
  (`4000`), ambiguous input boosts nothing, and the boost only applies to
  candidates the snapshot already produced. Nothing executes from a phrase.
- Task Handoff (`agent.explain`, `agent.send`) is `external`, so the preview is
  mandatory. `Actions.handoff` builds `Intent / Snapshot / Selection /
  Constraints / Expected result` from declared fields that exist; the action
  copies that exact payload (`noctalia.copyToClipboard`) and Undo restores the
  previous clipboard. `agent_configured` (default `false`) drives
  `agentConfigured` in `contextual/session`; the panel hides `agent` rows until
  it is on. IPC: `noctalia msg plugin ModernByte/contextual-launcher:service all execute agent.explain`.
- Agent provider dispatch (0.13.0, `lib/provider.luau`) runs after that copy.
  `sendHandoff` copies first and then, only for a configured `command` or `http`
  provider, writes `handoff.md` in the plugin data dir and calls
  `noctalia.runAsync(argv, cb, timeout)`. The payload is the previewed handoff;
  `clipboardText` and env are never added. Success → `Sent to <label>`, any
  failure or timeout → `Kept on clipboard: <reason>`; the risk stays `external`
  and IPC still cannot skip the confirmation. The clipboard provider remains
  the default, so 0.12.1 behaviour is unchanged when nothing is configured.
  `handoff.md` is not deleted after a send: it is the last payload, replaced on
  the next one. It holds declared snapshot fields only (file, project, url,
  title, ...) and never the clipboard or the environment, so it is the same
  class of data as `history.json`, which is also on disk by design.
- Provider settings use host-native types, observed in installed plugin
  manifests and accepted by `noctalia plugins lint`: `agent_provider` is a
  `select` (clipboard/command/http), `agent_command` is a `string_list`
  (argv array, no whitespace splitting), `agent_endpoint` is a `string` and
  `agent_headers` is a `string_map`. The settings UI was **not** exercised for
  these keys in this environment.
- IPC cannot bypass a confirmation for a single action. `onIpc("execute", id)`
  calls `executeAction(id, session.snapshot.id)` with no `forcePreview`;
  `Actions.needsPreview` always returns true for `modify`/`external`/`critical`,
  so the service publishes a preview and stores `pendingRun`. Only the palette's
  `confirm` command is accepted by `confirmRun`, and it must match the exact
  `runId` — an IPC `execute` alone can never run a gated action.
- Workflow steps are the documented automation exception: `workflowConfirm`
  over IPC confirms the current gated step, because a workflow run is an
  explicit, user-started sequence. `workflowCancel` stops before the next step.
- Action Packs (M4) are data in `packs.json` under the plugin data dir. The
  service registers them once at start and on `packs.reload`. `lib/packs.luau`
  enforces namespacing, a `modify` risk floor for any command, computed workflow
  risk, argv-only commands (never a shell string) and hard bounds. A pack id
  can never replace a core action or workflow.

## Known limitations

- No browser URL integration: a browser with no URL on the clipboard gets
  `No project context` and Universal Commands only.
- No selection API: `selection` is always `unavailable`; the handoff adds a
  `Selection` section only if a future host provides it, and `agent.send`
  requires `file` instead of `selection`.
- Provider dispatch is implemented (0.13.0) but **not verified live here**: the
  `command` provider was not run against a real agent CLI, and the `http`
  provider was not sent to a real endpoint. The `curl` argv is checked
  headlessly only (method, flags, header order, endpoint last), so its wire
  behaviour is *by the documented `runAsync` contract, not verified*. A send
  still always copies to the clipboard first, so a provider failure is
  recoverable and the result says `Kept on clipboard: ...`.
- The provider settings editor (`select` / `string_list` / `string_map`) was not
  opened live; only the manifest lint and the pure `normalize` paths are
  covered.
- A workflow step cannot be killed mid-command: `Cancel` stops before the next
  step and reports the running step as cancelled when its command returns.
- Built-in workflows are fixed data; the workflow composer is not implemented.
