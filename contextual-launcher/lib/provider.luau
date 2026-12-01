--!nonstrict
-- Contextual Launcher - agent provider dispatch (DATA-CONTRACTS "Integration API").
--
-- A provider receives a Task Handoff payload. Three kinds are supported:
--
--   clipboard  the payload is only copied (the default, always available)
--   command    argv template; one element carries `{{payload}}` and receives the
--              payload file path as that element (never a shell string)
--   http       `curl` with the payload as the request body (argv, no shell)
--
-- Rules this module enforces:
--   * the provider configuration is a preference, never part of the snapshot;
--   * a bad configuration never throws: it falls back to `clipboard` and keeps
--     a human-readable `reason`, so the UI can say why nothing was sent;
--   * a provider only ever sees the payload file, and that payload is built by
--     `Actions.handoff` (declared fields only, never `clipboardText`);
--   * a failed invocation leaves the payload on the clipboard (the service
--     copies before it dispatches) and `result` says so.
--
-- Pure logic except `writePayload`, which is the one small I/O helper the
-- service calls. Everything else is exercised by tests/logic_test.lua.

local M = {}

M.DEFAULT_KIND = "clipboard"

-- Bounds mirror lib/packs.luau: a configuration is data from the settings file,
-- so every list stays small and every string stays short.
M.MAX_ARGS = 16
M.MAX_ARG_LEN = 1024
M.MAX_HEADERS = 16
M.MAX_HEADER_LEN = 1024
M.MAX_ENDPOINT_LEN = 2048

M.COMMAND_TIMEOUT = 30000
M.HTTP_SECONDS = 20
M.HTTP_TIMEOUT = 25000

local KINDS = { clipboard = true, command = true, http = true }

local function trim(value)
  return (value:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function clipboardFallback(reason, requested)
  return {
    id = "clipboard",
    kind = "clipboard",
    label = "Clipboard",
    reason = reason,
    requested = requested,
  }
end

-- `decode` is `noctalia.json.decode` in the service and a stub in the harness.
-- It is only used when a setting arrives as a JSON string, so normal table
-- settings never touch JSON.
local function decodeValue(raw, decode)
  if type(decode) ~= "function" then return nil end
  local ok, value = pcall(decode, raw)
  if not ok then return nil end
  return value
end

local function stringArgv(value)
  if type(value) ~= "table" then return nil, "command provider has no argv" end
  local argv = {}
  for index = 1, #value do
    local arg = value[index]
    if type(arg) ~= "string" or arg == "" or arg:find("\0", 1, true) then
      return nil, "command provider has an invalid argv element"
    end
    if #arg > M.MAX_ARG_LEN then
      return nil, "command provider has an argv element that is too long"
    end
    argv[#argv + 1] = arg
  end
  if #argv == 0 then return nil, "command provider has no argv" end
  if #argv > M.MAX_ARGS then return nil, "command provider has too many arguments" end
  return argv
end

local function hasPayloadTemplate(argv)
  for _, arg in ipairs(argv) do
    if arg:find("{{payload}}", 1, true) ~= nil then return true end
  end
  return false
end

local function headerList(value)
  if value == nil then return {} end
  if type(value) ~= "table" then
    return nil, "provider headers are not a string map"
  end

  local names = {}
  for name in pairs(value) do
    if type(name) ~= "string" then
      return nil, "provider headers are not a string map"
    end
    names[#names + 1] = name
  end
  -- Deterministic argv: curl order must not depend on `pairs` order.
  table.sort(names)
  if #names > M.MAX_HEADERS then
    return nil, "provider has too many headers"
  end

  local out = {}
  for _, name in ipairs(names) do
    local header = value[name]
    if #name > 64 or name:match("^[%w%-]+$") == nil
      or name:find("\0", 1, true) then
      return nil, "provider headers contain an invalid header name: " .. name
    end
    if type(header) ~= "string" or #header > M.MAX_HEADER_LEN
      or header:find("[\r\n]") ~= nil or header:find("\0", 1, true) then
      return nil, "provider header has an invalid value: " .. name
    end
    out[#out + 1] = { name = name, value = header }
  end
  return out
end

local function buildCommand(config, decode)
  local raw = config.command
  if type(raw) == "string" then
    if trim(raw) == "" then
      return clipboardFallback("command provider has no argv", "command")
    end
    raw = decodeValue(raw, decode)
    if type(raw) ~= "table" then
      return clipboardFallback("agent_command is not a valid JSON array", "command")
    end
  end

  local argv, reason = stringArgv(raw)
  if argv == nil then return clipboardFallback(reason, "command") end
  if not hasPayloadTemplate(argv) then
    return clipboardFallback("command template has no {{payload}}", "command")
  end

  return {
    id = "command",
    kind = "command",
    label = "Command",
    command = { argv = argv },
    requested = "command",
  }
end

local function buildHttp(config, decode)
  local endpoint = config.endpoint
  if type(endpoint) ~= "string" then
    return clipboardFallback("http provider has no endpoint", "http")
  end
  endpoint = trim(endpoint)
  if endpoint == "" then
    return clipboardFallback("http provider has no endpoint", "http")
  end
  if #endpoint > M.MAX_ENDPOINT_LEN
    or endpoint:match("^https?://") == nil
    or endpoint:find("%s") ~= nil
    or endpoint:find("\0", 1, true) then
    return clipboardFallback("http endpoint must be an http(s) URL", "http")
  end

  local rawHeaders = config.headers
  if type(rawHeaders) == "string" then
    if trim(rawHeaders) == "" then
      rawHeaders = nil
    else
      rawHeaders = decodeValue(rawHeaders, decode)
      if type(rawHeaders) ~= "table" then
        return clipboardFallback("agent_headers is not a valid JSON object", "http")
      end
    end
  end

  local headers, reason = headerList(rawHeaders)
  if headers == nil then return clipboardFallback(reason, "http") end

  return {
    id = "http",
    kind = "http",
    label = "HTTP",
    endpoint = endpoint,
    headers = headers,
    requested = "http",
  }
end

local function build(config, decode)
  if type(config) ~= "table" then return clipboardFallback(nil, nil) end

  local requested = config.kind
  -- An unset kind is the documented default, not a misconfiguration.
  if requested == nil or requested == "" then return clipboardFallback(nil, nil) end
  if type(requested) ~= "string" then
    return clipboardFallback("unknown provider kind: " .. tostring(requested), nil)
  end
  if requested == "clipboard" then return clipboardFallback(nil, requested) end
  if not KINDS[requested] then
    return clipboardFallback("unknown provider kind: " .. requested, requested)
  end
  if requested == "command" then return buildCommand(config, decode) end
  return buildHttp(config, decode)
end

-- Never throws and never returns nil. A user configuration that cannot be used
-- yields the clipboard provider plus a `reason` that the service logs and the
-- result line repeats.
function M.normalize(config, decode)
  local ok, provider = pcall(build, config, decode)
  if ok and type(provider) == "table" and type(provider.kind) == "string" then
    return provider
  end
  return clipboardFallback("could not read the agent provider configuration", nil)
end

-- Replace every `{{payload}}` inside one argv element, keeping the result a
-- single element: a path with spaces is never split.
local function substitute(element, payloadPath)
  local out, index = {}, 1
  while true do
    local startAt, endAt = element:find("{{payload}}", index, true)
    if startAt == nil then
      out[#out + 1] = element:sub(index)
      break
    end
    out[#out + 1] = element:sub(index, startAt - 1)
    out[#out + 1] = payloadPath
    index = endAt + 1
  end
  return table.concat(out)
end

-- argv with `{{payload}}` replaced. The provider's own argv is never mutated:
-- the returned array is a copy, so a second send cannot keep an old path.
function M.renderCommand(provider, payloadPath)
  if type(provider) ~= "table" or provider.kind ~= "command" then
    return nil, "provider is not a command provider"
  end
  local argv = provider.command and provider.command.argv
  if type(argv) ~= "table" or #argv == 0 then
    return nil, "command provider has no argv"
  end
  if type(payloadPath) ~= "string" or payloadPath == "" then
    return nil, "no payload path"
  end

  local out, found = {}, false
  for _, element in ipairs(argv) do
    if type(element) ~= "string" then
      return nil, "command provider has an invalid argv element"
    end
    if element:find("{{payload}}", 1, true) ~= nil then found = true end
    out[#out + 1] = substitute(element, payloadPath)
  end
  if not found then return nil, "command template has no {{payload}}" end
  return out
end

-- curl argv for the http provider: POST, body from the payload file, one `-H`
-- per header, endpoint last. No shell string anywhere.
function M.curlArgv(provider, payloadPath)
  if type(provider) ~= "table" or provider.kind ~= "http" then
    return nil, "provider is not an http provider"
  end
  if type(provider.endpoint) ~= "string" or provider.endpoint == "" then
    return nil, "http provider has no endpoint"
  end
  if type(payloadPath) ~= "string" or payloadPath == "" then
    return nil, "no payload path"
  end

  local argv = {
    "curl",
    "--fail", "--silent", "--show-error",
    "--max-time", tostring(M.HTTP_SECONDS),
    "-X", "POST",
    "--data-binary", "@" .. payloadPath,
  }
  for _, header in ipairs(provider.headers or {}) do
    argv[#argv + 1] = "-H"
    argv[#argv + 1] = header.name .. ": " .. header.value
  end
  argv[#argv + 1] = provider.endpoint
  return argv
end

-- Single decision point: clipboard, or exactly one argv to run. A provider that
-- cannot be rendered degrades to clipboard with the reason attached.
function M.plan(provider, payloadPath)
  if type(provider) ~= "table" then
    return { kind = "clipboard", argv = nil, timeout = 0, reason = "no provider" }
  end
  if provider.kind == nil or provider.kind == "clipboard" then
    return { kind = "clipboard", argv = nil, timeout = 0, reason = provider.reason }
  end
  if provider.kind == "command" then
    local argv, reason = M.renderCommand(provider, payloadPath)
    if argv == nil then
      return { kind = "clipboard", argv = nil, timeout = 0, reason = reason }
    end
    return {
      kind = "exec",
      argv = argv,
      timeout = M.COMMAND_TIMEOUT,
      reason = provider.reason,
    }
  end
  if provider.kind == "http" then
    local argv, reason = M.curlArgv(provider, payloadPath)
    if argv == nil then
      return { kind = "clipboard", argv = nil, timeout = 0, reason = reason }
    end
    return {
      kind = "exec",
      argv = argv,
      timeout = M.HTTP_TIMEOUT,
      reason = provider.reason,
    }
  end
  return {
    kind = "clipboard",
    argv = nil,
    timeout = 0,
    reason = "unknown provider kind: " .. tostring(provider.kind),
  }
end

local function firstLine(value, limit)
  if type(value) ~= "string" then return nil end
  local line = value:match("[^\r\n]*") or ""
  line = trim(line)
  if line == "" then return nil end
  if #line > limit then line = line:sub(1, limit) .. "..." end
  return line
end

-- `keptOnClipboard` is a fact about the clipboard, not a claim of success: the
-- service copies the payload before dispatching and never clears it, so the
-- payload is always still there. A failure says so in the message.
function M.result(provider, exitCode, stdout, stderr, timedOut)
  local label = (type(provider) == "table" and provider.label) or "agent"

  if timedOut == true then
    return {
      ok = false,
      keptOnClipboard = true,
      message = "Kept on clipboard: the provider timed out",
    }
  end

  if exitCode == 0 then
    return {
      ok = true,
      keptOnClipboard = true,
      message = "Sent to " .. tostring(label),
    }
  end

  local reason = firstLine(stderr, 160) or firstLine(stdout, 160)
  if reason == nil then
    reason = exitCode == nil and "no result from the provider"
      or ("exit code " .. tostring(exitCode))
  end
  return {
    ok = false,
    keptOnClipboard = true,
    message = "Kept on clipboard: " .. reason,
  }
end

-- Thin I/O layer: `run(argv, callback, timeout)` is `noctalia.runAsync` in the
-- service. The clipboard provider never calls it. `done` is called exactly once
-- even if the host both reports "not launched" and fires the callback.
function M.dispatch(provider, payloadPath, run, done)
  if type(provider) ~= "table" or provider.kind == nil or provider.kind == "clipboard" then
    done({ ok = true, keptOnClipboard = true, message = "Copied", kind = "clipboard" })
    return
  end

  local plan = M.plan(provider, payloadPath)
  if plan.kind ~= "exec" then
    done({
      ok = false,
      keptOnClipboard = true,
      message = "Kept on clipboard: " .. tostring(plan.reason or "the provider is not runnable"),
      kind = "clipboard",
    })
    return
  end

  local finished = false
  local function finish(value)
    if finished then return end
    finished = true
    done(value)
  end

  local launched = nil
  if type(run) == "function" then
    local okRun
    okRun, launched = pcall(run, plan.argv, function(res)
      res = res or {}
      finish(M.result(provider, res.exitCode, res.stdout, res.stderr, res.timedOut))
    end, plan.timeout)
    if not okRun then launched = false end
  else
    launched = false
  end

  -- A synchronous failure to spawn must not hang the run: no callback will
  -- come. `run` returning nil is normal, only `false` is a launch failure.
  if launched == false then
    finish(M.result(provider, nil, nil, "could not start " .. tostring(plan.argv[1])))
  end
end

-- Which execution path an action takes. Agent actions go through the provider
-- dispatch (after the clipboard copy); everything else keeps `Actions.execute`.
-- This is a pure decision, so routing is covered by a test instead of by
-- grepping `service.luau` for the string it happens to contain.
function M.routes(def)
  if type(def) ~= "table" then return "execute" end
  if def.category == "agent" then return "handoff" end
  return "execute"
end

-- The only I/O in this module. The payload is written to a fixed path the
-- service computes (`handoff.md` in the plugin data dir) and is replaced in
-- place: one file, atomic rename, no accumulation.
function M.writePayload(payloadPath, text)
  if type(payloadPath) ~= "string" or payloadPath == "" then return false end
  if type(text) ~= "string" then return false end

  local ok, written = pcall(function()
    local tmp = payloadPath .. ".tmp"
    if noctalia.writeFile(tmp, text) ~= true then return false end
    if noctalia.renameFile(tmp, payloadPath) == true then return true end
    -- Some filesystems refuse a rename over an open file; fall back to a direct
    -- write, like lib/store.luau does.
    local direct = noctalia.writeFile(payloadPath, text) == true
    if noctalia.removeFile then pcall(noctalia.removeFile, tmp) end
    return direct
  end)
  return ok and written == true
end

return M