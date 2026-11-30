---
name: luau
description: Luau coding conventions for Noctalia plugin entries — modules, style, error handling, async, types, sandbox assumptions. Use when writing or reviewing any .luau file.
---

# Luau Skill

## Language

- Luau (typed subset of Lua 5.1 + extensions).
- Prefer clear imperative code over clever metatables.
- Modules: `local x = require("./lib/foo.luau")` — path starts with `./` or `../`, ends in `.luau`.

## Style

```luau
-- good
local function parseStatus(stdout: string): string
  if string.find(stdout, "Connected", 1, true) then
    return "connected"
  end
  return "unknown"
end
```

- Local functions by default; explicit returns.
- No global mutable state except entry lifecycle globals required by the host.

## Errors

- Never `error()` for expected failures (missing binary, degraded context). Set state + optional notify.
- Reserve hard errors for programmer mistakes.
- Extractors return `nil`/`unavailable` for a missing field; they do not raise.

## Async

- All process/HTTP work via the host async API. Guard with in-flight flags.

```luau
local busy = false
local function refresh()
  if busy then return end
  busy = true
  runAsync({"git", "status", "--short"}, function(result)
    busy = false
    -- publish state; never touch UI directly
  end)
end
```

## Types

- Annotate public library APIs and state payloads.
- Model state as one nested table per channel, with a `seq`/timestamp so the UI can drop stale snapshots.
- Only host globals are available (e.g. `noctalia`, `ui`, `barWidget`); do not assume the full Lua stdlib.

## Review checklist

- [ ] `require` paths `./`-prefixed and `.luau`-suffixed.
- [ ] Expected failures do not `error()`.
- [ ] Async guarded against overlap; cancellable where long.
- [ ] State payloads are plain data, one table per channel.
