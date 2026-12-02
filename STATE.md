# STATE

## Snapshot

| Поле | Значение |
|------|----------|
| Плагин | `0.14.0` |
| Фаза | M4 — provider dispatch и read-only действия реализованы; живой QA и allow/deny — дальше |
| Ветка | `feat/test-runner-and-git-reads` (не смержена) |
| Каталог плагина | `contextual-launcher/` |
| `plugin_api` | `54` (compositor-subscribe) |
| Entries | `service`, `panel` (palette), `panel` (inbox), `widget` (indicator) |

## Active work

| Agent | Task | Status | Branch |
|---|---|---|---|
| implementer | `lib/testrunner.luau` + `test.run` / `git.diff` / `git.log` / `git.branches` | implemented, awaiting review/QA | `feat/test-runner-and-git-reads` |
| implementer | M4: AgentProvider dispatch (`lib/provider.luau`, `sendHandoff`) | released in `0.13.0` | `main` |
| implementer | Fix: lock sanitizes the preference, keeps the live snapshot | released in `0.12.1` | `main` |
| implementer | M4: local Action Packs (validation, registry, reload) | released in `0.12.0` | `main` |
| implementer | Fix: terminal project context via shell process tree + title dir | released in `0.12.0` | `main` |
| reviewer | pack risk floor, namespacing, argv-only, bounds; IPC gate verified | released in `0.12.0` | `main` |
| qa | lint + harness + live: Kitty/Ghostty/Alacritty context, pack action/workflow | released in `0.12.0` | `main` |
| ci | GitHub Actions: pure-logic harness on push/PR | released in `0.12.0` | `main` |

## Implemented

- `contextual-launcher/service.luau` — compositor subscription, live context,
  frozen session snapshot, scoring, action execution, preview/confirm, undo,
  lock persistence, pins, status; `executeAction(..., forcePreview)` for
  `Ctrl+Enter`; workflow engine (start/confirm/cancel/retry, snapshot-bound).
- `contextual-launcher/panel.luau` + `lib/view.luau` — one palette with Quick,
  Command and Context modes, preview/result views, `Ctrl+Enter` preview,
  `Ctrl+P` pin/unpin, keyboard paths; workflow step timeline.
- `contextual-launcher/inbox.luau` — Inbox triage panel: browse, open,
  delete, clear, refresh; pure reader of `contextual/inbox`.
- `contextual-launcher/widget.luau` — ambient project + confidence indicator;
  click summons the palette, right click refreshes live context.
- `lib/context.luau` — ContextField/Snapshot helpers, title/remote parsing,
  app classification and `parseTitle` that rejects version-like tokens;
  `parseTitleDir` extracts a directory hint from a terminal title.
- `lib/compositor.luau` — niri + Hyprland event reducer.
- `lib/enrich.luau` — terminal cwd resolved via the shell's descendants (not
  just the emulator's cwd), editor cwd fallback, git root, project-name and
  file resolution; per-window title path takes precedence so Kitty and Ghostty
  (single-process emulators, shell is a worker-thread child) resolve the right
  repo; a non-repo title falls back to the shell tree, then to the emulator cwd.
- `lib/testrunner.luau` — test runner detection for the documented `tests`
  query: one ordered table of marker files → argv + label (pnpm/yarn/bun/deno/
  npm, pytest, cargo, go, composer, phpunit, rspec, mix, gradle, maven, ctest,
  make), lockfile before bare `package.json`, injected `fileExists`, no
  extension markers, named reason when nothing is found.
- `lib/actions.luau` — Action Registry, risk levels, previews, execution,
  `needsPreview(def, forcePreview)`, `runWorkflowStep` (git status / diff
  stat / diff / inbox capture), pack command execution (argv arrays validated
  by `lib/packs.luau`, `terminal` flag, risk floor `modify`), read-only git
  views (`git.diff`, `git.log`, `git.branches`) and `test.run`, all `local`
  with argv commands; a shared `runLines` helper appends stderr and caps long
  output at 60 lines with an explicit "… N more lines" tail; maintenance
  commands (`memory.reset`, `packs.reload`) that are search-only and never
  remembered or in Quick.
- `lib/packs.luau` — pure Action Pack validation (M4): namespaced ids
  (`pack.<pack>.<local>`), risk floor (`modify` can never be under-declared),
  computed workflow risk = max of steps, argv-only commands (no shell strings),
  bounded sizes (8 packs, 40 actions, 10 workflows, 8 steps, 16 args, 1 KB arg).
- `lib/workflow.luau` — built-in workflow definitions (data), run creation,
  current step, per-step risk gating; `registerPacks` merges pack workflows
  without shadowing core workflows.
- `lib/memory.luau` — Action Memory: scoped keys (`app:` / `project:`), bounded
  record/trim/sanitize, score bonus, `trackable` policy.
- `lib/score.luau` — ranking, Quick cap (actions only), pinned shortcuts,
  workflow candidates for Command Mode.
- `lib/search.luau` — alias + fuzzy filtering; accepts an optional intent boost
  map (M3b).
- `lib/intent.luau` — phrase intent: every token must be present, word order
  free; ambiguous input boosts nothing; intent only reorders Command Mode.
- `lib/actions.luau` — agent actions `agent.explain` (requires `project`) and
  `agent.send` (requires `file`), both External; `Actions.handoff` builds the
  structured Task Handoff and `Actions.preview` exposes its lines plus
  `included` / `excluded`; execution copies exactly that payload (Undo restores
  the previous clipboard).
- `lib/provider.luau` — `AgentProvider` dispatch (0.13.0): `normalize` (never
  throws; unknown kind / empty argv / template without `{{payload}}` / missing
  or non-http endpoint / bad header → clipboard + reason), `renderCommand`
  (`{{payload}}` is one argv element, spaces never split, provider argv not
  mutated), `curlArgv` (`--fail --silent --show-error --max-time 20 -X POST
  --data-binary @path`, sorted `-H` per header, endpoint last), `plan`
  (clipboard or one argv + timeout), `result` (`Sent to <label>` /
  `Kept on clipboard: <reason>`, timeout included), `dispatch` (thin I/O layer
  taking `run`), `writePayload` (atomic replace of the fixed payload file).
- `service.luau` — `sendHandoff` is the only provider send point: it copies the
  payload to the clipboard first, dispatches `command`/`http` through
  `lib/provider.luau`, and reports `Sent to <label>` or
  `Kept on clipboard: <reason>`. Agent actions are routed by `runAction`;
  preview/confirm and the `external` risk are unchanged. A failed send keeps
  the clipboard-restoring Undo.
- `plugin.toml` / `translations` — provider preferences (`agent_provider`
  `select` default `clipboard`, `agent_command` `string_list`, `agent_endpoint`
  `string`, `agent_headers` `string_map`) with labels in `en`/`ru`; defaults keep
  0.12.1 behaviour.
- `service.luau` — `agent_configured` setting; `agentConfigured` published in
  session state so the panel can hide agent rows when no agent is configured.
- `panel.luau` — hides agent category rows when `session.agentConfigured ~= true`.
- `lib/context.luau` — `validateLocked(snap)` (project/file still on disk) used by
  the service for locked snapshots and exercised by the harness.
- `lib/store.luau` — atomic JSON read/write in `pluginDataDir()`; pins, lock
  (`sanitizeLocked`: a stored or restored lock never carries `clipboardText` /
  `selection`), situation history (`history.json`), inbox, action memory
  (`memory.json`).
- `lib/history.luau` — compact situation records, identity key, dedupe, ring
  buffer, previous lookup, Context Diff, `snapshotForRestore`, `find`.
- `lib/inbox.luau` — capture items, label, ring buffer and removal (pure);
  `inbox.capture` is a `modify` action with preview and undo.
- Context Mode: diff block, recent situation list with click-to-restore and
  `Clear history`, `Capture to Inbox`, `Open Inbox`.
- `translations/en.json`, `translations/ru.json` (all declared settings).
- `docs/API-NOTES.md` — verified host facts and limitations.
- `tests/logic_test.lua` — 481 pure-logic checks (title parsing incl. terminal
  directory hints, remote normalization, niri reducer, candidates, Quick cap,
  pin stability, header confidence, alias/fuzzy search, inferred-vs-verified
  ordering, universal fallback, risk policy, preview/undo contract, history
  identity/dedupe/ring, previous lookup and diff, restore snapshot, find, inbox
  shape/ring/remove/find, inbox execute + undo, editor cwd fallback, Wayland
  VS Code id, workflow definitions/risk/current/candidates, Quick excludes
  workflows, intent phrases/order/ambiguity/no resurrection, handoff sections,
  no clipboard leak, copy + undo, `validateLocked` matrix, universal-only stale
  context, terminal shell-tree resolution, pack validation/namespacing/risk
  floor/priority cap, pack action execution, pack reload searchable/not in Quick,
  lock sanitized on write and on read, caller snapshot untouched, garbage lock
  refused, a 0.12.0 record rewritten once, a value present but marked
  unavailable rewritten too, a clean record left alone, unknown keys kept,
  `Context.withLocked` sharing `fields` (behavioural, `rawequal`),
  `stripTransient` as the single definition of "transient", provider
  normalize defaults/fallbacks and their reasons, `{{payload}}` as one argv
  element with a space, curl shape/order/endpoint-last, plan for all three
  kinds, result success/failure/timeout, dispatch with an injected `run`
  (success, failure, timeout, spawn failure, done-once), atomic payload
  overwrite with no accumulation, payload privacy, a source-level pin of
  the service wiring, runner detection (marker/project join, lockfile priority,
  table order, bounds, argv copy, no extension markers), runner execution
  (no runner / pass / stdout+stderr failure / silent failure / timeout), git
  reads argv/empty/stderr/timeout/60-line cap, and `test.run` ranking).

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
  are erased before `history.json` is written. The same now holds for the lock
  preference (`Store.sanitizeLocked`), on write and on read.
- Lock writes a preference and marks the snapshot; it does not rewrite the live
  context (UX-SPEC). `setLocked` replaces the snapshot object but keeps the same
  `fields` table, so `contextual/session.fields` and `session.snapshot.fields`
  never disagree.
- `contextual/session` and `contextual/inbox` are service-owned; the palette
  and inbox panel only read them and write intents to `contextual/command`.
- The inbox panel never spawns or opens files itself; the service owns
  `xdg-open` / `noctalia.openPath`.
- Workflow definitions are data (`lib/workflow.luau`); the service owns
  execution, progress and cancellation, the palette only renders `contextual/run`.
- A workflow is risk-gated **per step** on the first crossing of Modify /
  External / Critical (UX-SPEC "Workflow run"), not once per run.
- `Cancel` stops before the next step and reports finished steps honestly; a
  running command is not killed, so its step is marked cancelled on return.
- A failed step keeps the run alive so `Retry step` re-runs only that step.
- Workflows are Command Mode candidates only; Quick Mode stays ≤ 5 actions.
- Action Memory is scoped per `application` and per `project`; there is no
  global counter, so a habit learned in one app cannot leak into another.
- Memory contributes at most `+8` to a score while a pin contributes `+1000`,
  so memory can reorder the dynamic list but never move a `Ctrl+N` slot.
- Memory stores ids and scope keys only; meta commands (`context.*`,
  `memory.*`) are not remembered, and only successful runs are recorded.
- `memory.reset` is a maintenance command: searchable, never in Quick.
- Intent search only reorders Command Mode: a phrase boost (`2500`) is weaker
  than an exact alias (`4000`), ambiguous input boosts nothing, and an intent
  can never resurrect a candidate that the snapshot does not support.
- Agent rows are hidden while `agent_configured` is off, so no broken rows
  appear by default (UX-SPEC "Agent unavailable").
- The Task Handoff payload is built from declared snapshot fields that actually
  exist; `selection` is included only when the host provides it, and clipboard
  text / env / credentials are always listed as excluded.
- Task Handoff is copied **before** any provider dispatch: the clipboard is both
  the default backend and the safety net, so a failed `command`/`http` send
  still leaves the exact payload where the user can paste it, and the result
  says `Kept on clipboard: ...`.
- There is no fake send and no auto-run: a provider runs only after the
  mandatory `external` confirm, and success is reported as
  `Sent to <label>` only when the process exited 0. A provider that cannot be
  used falls back to the clipboard with a reason, never silently.
- `agent_command` is a native `string_list` and `agent_headers` a native
  `string_map`, not whitespace-separated or JSON-in-string settings: an argv
  element can contain spaces, and splitting blindly would corrupt it.
  `normalize` still accepts a JSON string through an injected decoder, but the
  manifest never produces one. Settings are preferences, never snapshot data.
- The provider receives only the previewed payload (`Actions.handoff`):
  declared fields, no `clipboardText`, no env, no credentials. The only file
  written is `handoff.md` in the plugin data dir, replaced atomically in place.
- The http backend is `curl` argv, not a new host API: `runAsync` is the only
  verified process primitive, and no shell string is built. It is **not
  live-verified** here; wire behaviour is by the documented `runAsync`
  contract, not observed.
- `agent.send` requires `file`, not `selection`, because Noctalia exposes no
  selection getter — a `selection` requirement would hide the row forever.
- Pins address action definitions, so `Ctrl+P` is ignored on a workflow row.
- `Alt+Enter` remains blocked on a `DATA-CONTRACTS.md` alternate-action field.
- Pins stay inline (sort first, pin glyph, visible `Ctrl+N`, `Ctrl+P` toggle):
  `UX-SPEC.md` fixes the Context Mode section order and does not include pins,
  so no extra section is added.
- Context Diff is M2 per the shared `PRODUCT.md` §13, not M1.
- URL context comes only from the clipboard until a browser integration exists;
  it is marked `inferred`.
- `selection` is always `unavailable` (no host API).
- A pack is data, never code: `lib/packs.luau` validates and namespaces it, and
  `service.luau` is the only registrar. A pack command is argv-only, always at
  least `modify`, and cannot shadow a core action.
- Workflow risk is computed as the max of its steps and never declared by a
  pack; a pack can raise risk, never lower it.
- `packs.reload` is a maintenance command like `memory.reset`: searchable,
  never in Quick, never remembered.
- IPC `execute` cannot bypass a confirmation: it never passes `forcePreview`,
  so `needsPreview` still previews, and only the palette `confirm` matching the
  `runId` can run it. `workflowConfirm` over IPC is the documented automation
  exception for an explicitly started workflow.
- Terminal context is resolved from the shell's process tree, not the emulator's
  cwd, because Ghostty and Kitty host the shell in a worker-thread child; a
  per-window title path is preferred when present, since one process can host
  several windows.
- The service clears stale session state on start; the panel recovers through
  `summon` or `Ctrl+R`.

## QA evidence

- `noctalia plugins lint contextual-launcher` → `0 errors, 0 warnings`.
- Live enable: 3 entries loaded, service started, niri stream connected.
- Live keyboard (wtype, real Wayland input): `Down`, `Return` and `ctrl+Return`
  reach `onKey` while the search field is focused; `onSubmit` does not fire.
- Live pin: `Ctrl+P` on the first Quick row persisted `{"terminal.open": 1}` to
  `pins.json`.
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
  VS Code id, workflow definitions/risk/current/candidates, Quick excludes
  workflows — **106/106 pass**.
- Live Inbox triage: opened `:inbox` over service IPC, `Delete` removed the
  selected item from `inbox.json`, 0 ui-tree warnings; the panel never logs a
  process/open call.
- Live Timeline: recorded A then B, restored A over service IPC, then
  `Capture to Inbox` wrote `url = timeline-A`; **0 ui-tree warnings**.
- Live editor: VS Code folder window → `Capture to Inbox` wrote
  `application = "VS Code"` and `project = …/noctalia` via the cwd fallback.
- Live history: a summoned URL situation was written to `history.json`; the
  Context Mode History section rendered with **0 ui-tree warnings**;
  `clearHistory` over service IPC removed the file.
- Live workflow (success): `workflow.review-changes` in a real repo over IPC →
  `3/3`, all steps `done`, last step output rendered with the `… N more lines`
  cap, `Workflow finished.`, `Back`; **0 ui-tree warnings**.
- Live workflow (risk gate): `workflow.capture-review` stopped at `1/2` with
  `Modify step — review before running` and `Run step` / `Cancel`; the Inbox
  file stayed empty until `workflowConfirm`, then the item appeared.
- Live workflow (cancel): `workflowCancel` at the gated step → `1/2`, completed
  step kept as `done`, pending step `cancelled`, `Workflow cancelled. Completed
  steps above already ran.`
- Live workflow (retry): the project directory was renamed so `git status`
  failed → `0/3` with git's own error and `Retry step`; after restoring the
  directory, `workflowRetry` re-ran only that step and the run finished `3/3`.
- Live workflow (no context): a snapshot without `project` → `Missing context:
  project` on the run view, `Back` offered, **0 ui-tree warnings**.
- Live keyboard chords in the workflow view were exercised through IPC
  (`workflowConfirm` / `workflowCancel` / `workflowRetry`); the panel binds the
  same commands to `Enter` / `Tab`.
- Live Action Memory: four successful `git.status` runs in the noctalia repo
  wrote `memory.json` with `app:Alacritty` and `project:…/noctalia` scopes
  (`n = 5` after repeated runs); a fresh summon rendered `Git status — Detected
  project: noctalia · used often here` above its unremembered neighbours, with
  the pinned `Ctrl+1` row still first and **0 ui-tree warnings**.
- Live reset: `memory.reset` over IPC removed `memory.json`, the reason line
  lost `used often here` and the list returned to the base order.
- Harness additions: memory scoping (app vs project vs other app), per-scope cap,
  ceiling, bounds (scopes/actions), reset, `trackable` policy, pins untouched,
  reset command searchable and absent from Quick — **132/132 pass**.
- Live intent search: typing `prepare this file for review` in Command Mode put
  `Review changes` first; a weak `review` left the plain candidate list
  unchanged and ran nothing; **0 ui-tree warnings**.
- Live Task Handoff (agent setting on): the row `Prepare handoff: explain`
  appeared, the preview showed `Intent / Snapshot / Constraints / Expected
  result` plus `Included` and `Excluded`, confirming produced
  `Task Handoff copied`, `wl-paste` contained the exact payload and `Undo` was
  offered; **0 ui-tree warnings**, no `missing glyph` warnings.
- Live agent visibility (setting off): `explain` showed `No matching actions`
  again — the row is hidden, other actions are unchanged.
- Live lock/refresh: locked a real git project, removed the directory,
  `refresh` → `locked context invalid: project closed` and only universal
  commands remained; **0 ui-tree warnings**.
- Live terminal context: Kitty and Ghostty (single-process emulators, shell is a
  worker-thread child) no longer resolve to the emulator's launch cwd — the
  shell's cwd is resolved via the process tree, verified live: `fish` in Kitty
  with `cd ~/DEV/contextual-launcher/noctalia` shows `Detected project: noctalia`
  for every project row (`Open terminal`, `Open terminal here`, `Git status`,
  `Open on GitHub`, `Copy project path`). Alacritty resolves identically. A
  title that carries a directory (`~/DEV/contextual-launcher/noctalia - fish`)
  wins per-window; a non-repo title falls back to the shell tree, then to the
  emulator cwd; a file name in the title is never treated as a directory.
  **0 ui-tree warnings**.
- Live Action Packs: a local `packs.json` with one action and one workflow
  registered after `packs.reload`; searching `QA hello` showed the row
  `QA hello — From pack: QA Pack`, and its preview listed `Pack / Command
  echo pack-hello / Runs in the background / Risk modify`, i.e. the `modify`
  risk floor held even though the pack declared `safe`. A pack workflow started
  and ran its two steps. **0 ui-tree warnings**.
- IPC risk gate re-verified: `execute` over IPC publishes a preview and stores
  `pendingRun`; only the palette `confirm` with the matching `runId` runs it, so
  IPC alone cannot bypass a gated action (documented in `docs/API-NOTES.md`).
- `Esc` re-verified live: the host dismisses the panel from Command Mode and
  `capture_keys` cannot take it; the product's "back" is `Tab` (Quick/Context)
  and `Ctrl+K` (Command), as recorded in `docs/API-NOTES.md`.
- CI: `.github/workflows/tests.yml` runs `lua5.4 tests/logic_test.lua` on every
  push to `main` and every pull request; the harness also passes on Lua 5.4.9.
- Harness additions: intent phrases/word order/ambiguity/no resurrection,
  handoff sections, no clipboard leak, copy + undo, `validateLocked` matrix,
  universal-only stale context, pin stability under memory bonus — **179/179 pass**.
- Provider dispatch (0.13.0), headless only — **419 checks**:
  - routing (`Provider.routes`) is a pure decision, so "agent actions use the
    provider, everything else stays local" is a test, not a grep;
  - `normalize` defaults and every fallback (unknown kind, empty/missing argv,
    template without `{{payload}}`, missing/non-http endpoint, invalid header,
    JSON string without a decoder), each with a reason;
  - `renderCommand` keeps a path with spaces as one argv element and does not
    mutate the provider's argv; embedded `--file={{payload}}` stays one element;
  - `curlArgv` full argv (flags, `-X POST`, `--data-binary @path`, sorted `-H`,
    endpoint last) and the header-less case;
  - `plan` for clipboard/command/http and its fallback; `result` for success,
    non-zero exit, empty stderr, missing exit code and timeout; `dispatch` with
    an injected `run` (clipboard never runs, argv/timeout forwarded, failure,
    timeout, spawn failure, done called once);
  - `writePayload` atomic rename, exact content, in-place overwrite with one
    file, refusal of garbage; payload privacy (no `clipboardText`, no
    `Selection:` when unavailable);
  - a source-level pin of the service wiring (`sendHandoff`, agent routing,
    copy-before-dispatch, fixed `handoff.md`, `Provider.dispatch` with
    `runAsync`, no `curl` in the service, no shell/clipboard in `provider.luau`)
    and of the manifest defaults.
  - Mutation-checked: reverting the atomic rename, single-element substitution,
    endpoint-last, the fallback reason, `keptOnClipboard`, `runAction` routing
    or the manifest default each makes the corresponding checks fail.
- `noctalia plugins lint contextual-launcher` after the new settings →
  `0 errors, 0 warnings`.
- Runner + git reads (0.14.0), headless only — **481/481 pass**:
  - detection is pure and injected, so the whole marker table is checked:
    nothing found (named reason), `package.json` → `npm test`, lockfile beats a
    bare `package.json`, table order decides between two lockfiles, pytest /
    cargo / go / make argv, markers are probed as `<project>/<marker>`;
  - extension markers are pinned as *unsupported* (no `*` in any marker) and
    every candidate argv is inside the declared bounds; `detect` returns a copy,
    so a caller cannot mutate the table;
  - execution: no runner runs nothing and reports the reason, detected runner
    keeps a 5 minute timeout, failure keeps stdout **and** stderr, silent
    failure is named, timeout is named;
  - `git.diff` / `log` / `branches`: exact argv, empty output named, stderr
    shown on failure, timeout named, 80 lines capped to 60 + "… 20 more lines";
  - ranking: `test.run` is in the Quick range and below `git status`, because
    a runner is unknown until execution.
  - Mutation-checked: raising `test.run` above `git status`, dropping the cap,
    dropping stderr, probing a marker without the project, or swapping two
    lockfile rows each makes the corresponding checks fail.
- `noctalia plugins lint contextual-launcher` after 0.14.0 →
  `0 errors, 0 warnings`.
- **Not verified live:** no real `npm test` / `pytest` / `cargo test` was run in
  this environment, and the executable bit of `./gradlew` /
  `vendor/bin/phpunit` is not checked. Output shape and timeouts rest on the
  same `runAsync` contract the existing `git status` action uses.
- **Not verified live:** the `command` provider was not run against a real agent
  CLI and the `http` provider was not sent to a real endpoint. The provider
  settings UI (`select` / `string_list` / `string_map`) was not opened live.
  `curl` wire behaviour is by the documented `runAsync` contract, not observed.
  This is the first live-QA item below.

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

Fixed in 0.8.0:

- **Chord fall-through** (`panel.luau`): `workflow` was not in the early-return
  list, so `Return`/`Down` could activate a candidate behind the step timeline.
- **Stale finalizer** (`service.luau`): `finalizeWorkflow` marked pending steps
  `done`; only a cancel may mark them, and it marks them `cancelled`. The run
  now carries `finished` / `cancelled` so the view stops offering `Cancel`.
- **Late callback** (`service.luau`): a step callback now checks the `runId`, so
  a new run cannot be mutated by an old command's completion.
- **Quick pollution** (`lib/score.luau`): workflow candidates could take a Quick
  slot; Quick is actions only, workflows are Command Mode results.
- **Pin leak** (`panel.luau`): `Ctrl+P` on a workflow wrote an id that pin
  resolution could never satisfy.
- **Dishonest git error** (`lib/actions.luau`): a failed `git` step showed
  `Working tree clean` before git's error; stderr is now the only output.
- **Critical step** (`panel.luau`): `Enter` no longer confirms a `critical`
  workflow step (primary button only), matching the action rule.

Released in 0.12.1 (PR #14, tag `v0.12.1`):

- **Lock stored the clipboard** (`lib/store.luau`, `service.luau`): the lock
  wrote the raw session snapshot to `locked.json`, so locking context persisted
  the clipboard. The preference is sanitized on write and on read now, and a
  0.12.0 record is rewritten once instead of lingering on disk.
- **Lock rewrote the live snapshot** (`service.luau`): the cleaned copy replaced
  `session.snapshot`, so Context Mode lost the Clipboard row right after Lock
  (and `unlock` kept it). `Context.withLocked` replaces the object but shares
  `fields`; the harness checks that by identity, not by grepping the service.
- **Two lists of "transient"** (`lib/context.luau`): `Context.stripTransient`
  is now the one definition, used by history and by the lock.

Fixed in 0.11.0:

- **Fake send** (`lib/actions.luau`): the first Task Handoff stub returned
  `ok = true` / `Sent to agent (configured provider)` without any provider.
  It now copies the exact handoff payload and says so; nothing pretends to
  reach the network.
- **Dead row** (`lib/actions.luau`): `agent.send` required `selection`, which
  the host never provides, so the row could never appear. It requires `file`
  now, and `selection` is added to the payload only when available.
- **Inaccurate preview** (`lib/actions.luau`): `included` listed `selection`
  unconditionally. It is now derived from the fields actually present.
- **Missing i18n** (`translations/en.json`, `ru.json`): the `agent_configured`
  setting had no label/description; both locales now define them.
- **Unshipped icon** (`lib/actions.luau`): `agent` is not in the host icon set;
  the row uses `arrow-up-right`.
- **Untested copy path** (`tests/logic_test.lua`): the harness now mocks
  `clipboardText` / `copyToClipboard`, so the handoff payload, the copy and the
  undo restore are checked headlessly.

## Next

1. **Live QA for provider dispatch** (0.13.0 shipped without it):
   - open the plugin settings live and confirm `agent_provider`,
     `agent_command`, `agent_endpoint`, `agent_headers` render and save;
   - `command` provider with a real agent CLI (payload file path as one argv
     element, `Sent to Command`, exit-code failure → `Kept on clipboard: ...`);
   - `http` provider against a local listener: POST body equals `handoff.md`,
     headers present, non-2xx/timeout → `Kept on clipboard: ...`;
   - verify `handoff.md` is replaced (single file) and contains no
     `clipboardText`/env;
   - verify the external confirm is still mandatory and IPC `execute` alone
     never sends.
2. **Live QA for the runner and git reads** (0.14.0): run `tests` in a real
   npm/pytest/cargo project, confirm the detected label and the failure output
   (stdout + stderr) in the result panel, and that a long diff ends with the
   "… N more lines" tail.
3. **App allow/deny for extraction** (`PRODUCT.md` §12): the canon names the
   feature but not the setting, the matcher (window class / binary / glob), the
   defaults or where the user edits it. CEO decision (2026-12-01): it is a
   backlog feature with its own UX spec first, not a drive-by change; the
   hardcoded `deriveFlags` privacy path stays until then.
4. **Handoff labels** ("Prepare handoff: ...") are exact for the clipboard
   default and vague once a provider is configured. Rewording is a UX-string
   change with its own copy pass (`UX-SPEC.md` owns user-visible copy).
5. Optional: split the command router / run store out of `service.luau` before
   provider work grows it further.
6. Remaining live QA: multi-monitor, `Ctrl+1..5` stable after re-ranking under
   memory bonus, degraded fallback after a service restart.
7. `Alt+Enter` only when a contract exists (DATA-CONTRACTS.md defines no
   alternate-action field).
8. Omarchy parity (separate repo): the host adapter, `packs.reload` and the
   provider dispatch still have to land there.
