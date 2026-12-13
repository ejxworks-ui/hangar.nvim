---:Hangar doctor — one report of everything a spawn needs, each failure
---paired with the command that fixes it.
---@param harness table
return function(harness)
  local check = harness.check
  local hangar = require("hangar")
  local doctor = require("hangar.doctor")

  ---First check at `level` whose message contains `pattern`.
  local function find(report, level, pattern)
    for _, c in ipairs(report) do
      if c.level == level and c.message:find(pattern, 1, true) then
        return c
      end
    end
  end

  local pristine = vim.deepcopy(hangar.config)

  ---Replace the config with the pristine one plus `opts`.
  local function configure(opts)
    hangar.config = vim.deepcopy(pristine)
    for k, v in pairs(opts or {}) do
      hangar.config[k] = v
    end
  end

  ---Config where every shipped CLI is missing, so no adapter probe spawns
  ---whatever this machine happens to have installed.
  local function configure_missing(default)
    configure({
      adapter = default or "codex",
      adapters = {
        claude_code = { cmd = "hangar-missing-claude" },
        codex = { cmd = "hangar-missing-codex" },
        gemini = { cmd = "hangar-missing-gemini" },
        opencode = { cmd = "hangar-missing-opencode" },
      },
    })
  end

  do
    configure({})
    os.remove(require("hangar.store").path()) -- other specs persist runs to the same scratch dir
    local checks = doctor.check()
    check(find(checks, "ok", "hangar.nvim " .. hangar.version), "doctor: reports the plugin version")
    check(find(checks, "ok", "git found:"), "doctor: reports git as found")
    check(find(checks, "ok", "Neovim "), "doctor: reports the Neovim version")
    check(find(checks, "ok", "git worktree support available"), "doctor: reports worktree support")
    check(find(checks, "ok", "git repo detected: "), "doctor: reports the repo it is in")
    check(find(checks, "ok", "setup() options are valid"), "doctor: reports a valid configuration")
    check(find(checks, "ok", "no state file yet"), "doctor: reports a fresh registry as fine")
  end

  -- Done-when: with no agent CLI installed, doctor names the missing piece
  -- and the command that installs it.
  do
    local bindir = assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/hangar-doctor-XXXXXX"))
    local fake_cli = bindir .. "/hangar-fake-cli"
    local script = assert(io.open(fake_cli, "w"))
    script:write("#!/bin/sh\necho 'fake-cli 1.2.3'\n")
    script:close()
    vim.uv.fs_chmod(fake_cli, tonumber("755", 8))

    -- codex is the default, so its absence must be an error; the others are
    -- only needed for --adapter runs, so their absence is a warning
    configure_missing("codex")
    hangar.config.adapters.claude_code = { cmd = fake_cli }

    local checks = doctor.check()

    local missing = find(checks, "error", "codex (default adapter): `hangar-missing-codex` not found")
    check(missing ~= nil, "doctor: a missing default adapter is an error naming the CLI")
    check(
      missing and missing.fix and missing.fix:find("npm install -g @openai/codex", 1, true) ~= nil,
      "doctor: the missing-CLI fix names the install command"
    )

    check(
      find(checks, "ok", ("claude_code: `%s` found — fake-cli 1.2.3"):format(fake_cli)) ~= nil,
      "doctor: an installed adapter is reported ok, with its version"
    )

    local optional = find(checks, "warn", "gemini: `hangar-missing-gemini` not found")
    check(optional ~= nil, "doctor: a missing non-default adapter is a warning")
    check(
      optional and optional.fix and optional.fix:find("npm install -g @google/gemini-cli", 1, true) ~= nil,
      "doctor: a missing optional adapter still names its install command"
    )
    check(find(checks, "error", "gemini") == nil, "doctor: a missing non-default adapter is not an error")

    os.remove(fake_cli)
    vim.uv.fs_rmdir(bindir)
  end

  -- outside a repo there is nothing to branch a run from
  do
    configure_missing()
    local dir = assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/hangar-doctor-cwd-XXXXXX"))
    local cwd = assert(vim.uv.cwd())
    local ok, checks = pcall(function()
      vim.uv.chdir(dir)
      return doctor.check()
    end)
    vim.uv.chdir(cwd)
    vim.uv.fs_rmdir(dir)
    check(ok, "doctor: checking outside a repo does not error")
    local problem = ok and find(checks, "error", "current directory is not a git repository")
    check(problem ~= nil, "doctor: outside a repo is an error")
    check(
      problem and problem.fix and problem.fix:find("cd into", 1, true) ~= nil,
      "doctor: the not-a-repo fix says what to do"
    )
  end

  -- worktrees branch off HEAD, so an empty repo cannot spawn either
  do
    configure_missing()
    local repo = assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/hangar-doctor-nocommit-XXXXXX"))
    harness.sh(repo, { "git", "init", "-b", "main" })
    local cwd = assert(vim.uv.cwd())
    local ok, checks = pcall(function()
      vim.uv.chdir(repo)
      return doctor.check()
    end)
    vim.uv.chdir(cwd)
    vim.fn.delete(repo, "rf")
    local problem = ok and find(checks, "error", "git repo has no commits yet")
    check(problem ~= nil, "doctor: a repo with no commits is an error")
    check(
      problem and problem.fix and problem.fix:find("initial commit", 1, true) ~= nil,
      "doctor: the no-commits fix says what to do"
    )
  end

  -- a default adapter name that does not resolve fails every spawn
  do
    configure_missing("nope")
    local checks = doctor.check()
    local problem = find(checks, "error", 'default adapter "nope" is not available')
    check(problem ~= nil, "doctor: an unknown default adapter is an error")
    check(
      problem and problem.fix and problem.fix:find("claude_code", 1, true) ~= nil,
      "doctor: the unknown-adapter fix lists the shipped adapters"
    )
  end

  -- a typo in the per-adapter overrides is otherwise silent
  do
    configure_missing()
    hangar.config.adapters.codx = { cmd = "codex" }
    local checks = doctor.check()
    local problem = find(checks, "error", "adapters = { codx = ... }")
    check(problem ~= nil, "doctor: an unknown adapter override is an error")
    check(
      problem and problem.fix and problem.fix:find("codex", 1, true) ~= nil,
      "doctor: the unknown-override fix lists the shipped adapters"
    )
  end

  -- default_permission is only valid when the default adapter supports it
  do
    configure_missing("opencode")
    hangar.config.default_permission = "safe"
    local checks = doctor.check()
    local problem = find(checks, "error", 'default_permission "safe"')
    check(problem ~= nil, "doctor: a default permission mode the adapter refuses is an error")
    check(
      problem and problem.fix and problem.fix:find("yolo", 1, true) ~= nil,
      "doctor: the permission-mode fix names the mode that works"
    )
  end

  -- doctor must report a broken configuration, not crash on it
  do
    configure({ adapters = "bogus" })
    local ok, checks = pcall(doctor.check)
    check(ok, "doctor: a non-table adapters option does not crash")
    check(ok and find(checks, "error", "invalid configuration") ~= nil, "doctor: an invalid option type is reported")
  end

  do
    configure({ default_permission = "wild" })
    local checks = doctor.check()
    check(find(checks, "ok", "default permission mode") == nil, "doctor: an invalid permission mode is not reported ok")
    check(find(checks, "error", "invalid configuration") ~= nil, "doctor: an invalid permission mode is an error")
  end

  -- a machine with no git at all still gets a report
  do
    configure_missing()
    local path = vim.env.PATH
    local ok, checks = pcall(function()
      vim.env.PATH = ""
      return doctor.check()
    end)
    vim.env.PATH = path
    check(ok, "doctor: a machine with no git on PATH does not crash")
    check(ok and find(checks, "error", "git not found on PATH") ~= nil, "doctor: missing git is an error")
    check(
      ok and find(checks, "error", "not a git repository") == nil,
      "doctor: without git it does not also claim the directory is not a repo"
    )
  end

  -- registry health: a corrupt file is an error whose fix is the delete command
  do
    configure({})
    local store = require("hangar.store")
    local path = store.path()
    vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
    local f = assert(io.open(path, "w"))
    f:write("{not json")
    f:close()

    local checks = doctor.check()
    local corrupt = find(checks, "error", "state file is corrupt: " .. path)
    check(corrupt ~= nil, "doctor: a corrupt registry is an error naming the file")
    check(
      corrupt and corrupt.fix and corrupt.fix:find("rm " .. path, 1, true) ~= nil,
      "doctor: the corrupt-registry fix names the delete command"
    )

    f = assert(io.open(path, "w"))
    f:write('{"abc":{}}')
    f:close()
    check(find(doctor.check(), "ok", "state file OK (1 run(s))"), "doctor: a readable registry is reported ok")
    os.remove(path)
  end

  -- the printed report is the same data, one line per check plus its fix
  do
    local lines = doctor.format({
      { level = "ok", message = "fine" },
      { level = "error", message = "broken", fix = "do the thing" },
    })
    local text = table.concat(lines, "\n")
    check(text:find("[ok]    fine", 1, true) ~= nil, "doctor: format prints each check")
    check(text:find("-> do the thing", 1, true) ~= nil, "doctor: format prints the fix under its check")
    check(text:find("1 problem", 1, true) ~= nil, "doctor: the summary counts the errors")
    check(
      table.concat(doctor.format({ { level = "ok", message = "fine" } }), "\n"):find("all checks passed", 1, true)
        ~= nil,
      "doctor: a clean report says so"
    )
  end

  -- :Hangar doctor dispatches to the report
  do
    local real = package.loaded["hangar.doctor"]
    local printed = false
    package.loaded["hangar.doctor"] = {
      print = function()
        printed = true
      end,
    }
    hangar._command({ fargs = { "doctor" } })
    package.loaded["hangar.doctor"] = real
    check(printed, "doctor: :Hangar doctor prints the report")
  end

  configure({})
end
