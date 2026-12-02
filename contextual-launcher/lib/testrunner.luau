--!nonstrict
-- Contextual Launcher - test runner detection.
--
-- PRODUCT.md §4 lists `tests` as a query that resolves to "Run tests for this
-- file", and §4 risk levels put tests in `local`: they run immediately, no
-- preview. The launcher cannot know every ecosystem, so detection is a small,
-- ordered table of marker files, and a project without a recognised marker
-- says so instead of guessing a command.
--
-- Pure: `fileExists` is injected, so the whole table is exercised headlessly.
-- `detect` never runs anything and never returns a shell string.

local M = {}

-- Ordered from the most specific to the most generic. A lockfile wins over a
-- bare `package.json`, because the lockfile names the package manager that will
-- actually be used.
--
-- Each entry: markers (any one is enough), argv, label.
M.CANDIDATES = {
  { markers = { "pnpm-lock.yaml" }, argv = { "pnpm", "test" }, label = "pnpm test" },
  { markers = { "yarn.lock" }, argv = { "yarn", "test" }, label = "yarn test" },
  { markers = { "bun.lockb", "bun.lock" }, argv = { "bun", "test" }, label = "bun test" },
  { markers = { "deno.json", "deno.jsonc" }, argv = { "deno", "test" }, label = "deno test" },
  { markers = { "package.json" }, argv = { "npm", "test" }, label = "npm test" },
  { markers = { "pyproject.toml", "pytest.ini", "tox.ini", "setup.cfg" }, argv = { "pytest", "-q" }, label = "pytest" },
  { markers = { "Cargo.toml" }, argv = { "cargo", "test" }, label = "cargo test" },
  { markers = { "go.mod" }, argv = { "go", "test", "./..." }, label = "go test" },
  { markers = { "composer.json" }, argv = { "composer", "test" }, label = "composer test" },
  { markers = { "phpunit.xml", "phpunit.xml.dist" }, argv = { "vendor/bin/phpunit" }, label = "phpunit" },
  { markers = { "Gemfile" }, argv = { "bundle", "exec", "rspec" }, label = "rspec" },
  { markers = { "mix.exs" }, argv = { "mix", "test" }, label = "mix test" },
  { markers = { "gradlew" }, argv = { "./gradlew", "test" }, label = "gradle test" },
  { markers = { "pom.xml" }, argv = { "mvn", "-q", "test" }, label = "maven test" },
  { markers = { "CMakeLists.txt" }, argv = { "ctest", "--output-on-failure" }, label = "ctest" },
  { markers = { "Makefile" }, argv = { "make", "test" }, label = "make test" },
}

M.MAX_ARGV = 8
M.MAX_ARG_LEN = 1024

-- Every marker the detector knows, for the "nothing found" message. Sorted and
-- de-duplicated so the message is stable.
function M.markers()
  local seen, out = {}, {}
  for _, candidate in ipairs(M.CANDIDATES) do
    for _, marker in ipairs(candidate.markers) do
      if not seen[marker] then
        seen[marker] = true
        out[#out + 1] = marker
      end
    end
  end
  table.sort(out)
  return out
end

function M.missingReason()
  return "No test runner detected (looked for " .. table.concat(M.markers(), ", ") .. ")"
end

-- Markers are exact file names in the project root. Extensions are deliberately
-- not supported: probing a fixed file name is honest, listing a directory is
-- not available on this host, and a wrong guess would run the wrong command.
local function markerPresent(project, marker, fileExists)
  return fileExists(project .. "/" .. marker) == true
end

-- Returns `runner` (`{ argv, label, marker }`) or `nil, reason`.
function M.detect(project, fileExists)
  if type(project) ~= "string" or project == "" then
    return nil, "No project context"
  end
  if type(fileExists) ~= "function" then
    return nil, "Cannot inspect this project"
  end

  for _, candidate in ipairs(M.CANDIDATES) do
    for _, marker in ipairs(candidate.markers) do
      if markerPresent(project, marker, fileExists) then
        local argv = {}
        for index, arg in ipairs(candidate.argv) do
          if index > M.MAX_ARGV or #arg > M.MAX_ARG_LEN then
            return nil, "Test runner command is too large"
          end
          argv[index] = arg
        end
        return { argv = argv, label = candidate.label, marker = marker }
      end
    end
  end

  return nil, M.missingReason()
end

return M
