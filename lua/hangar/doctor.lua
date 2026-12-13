---`:Hangar doctor` — one report of everything a spawn needs, each failure
---paired with the command that fixes it. `:checkhealth hangar` renders the
---same checks; this is the version you can run without opening the health UI.
local M = {}

---First line of `exe --version`, or nil if it is absent or answers non-zero.
---@param exe string
---@return string|nil version
local function version_of(exe)
  local ok, res = pcall(function()
    return vim.system({ exe, "--version" }, { text = true }):wait(5000)
  end)
  if not ok or res.code ~= 0 then
    return nil
  end
  return vim.split(vim.trim(res.stdout or ""), "\n")[1]
end

---@class hangar.DoctorCheck
---@field level "ok"|"warn"|"error" matches vim.health's function names
---@field message string what was found
---@field fix string|nil the next step, on anything that is not "ok"

---@return string[] sorted adapter names with the configured default first
local function ordered_adapters()
  local names = require("hangar.adapters").available()
  local default = require("hangar").config.adapter
  table.sort(names, function(a, b)
    if (a == default) ~= (b == default) then
      return a == default
    end
    return a < b
  end)
  return names
end

---The next step for an adapter whose executable is missing: the install
---command where the adapter declares one, else the executable to add to PATH.
---@param adapter hangar.Adapter
---@param name string
---@param exe string
---@return string
local function install_fix(adapter, name, exe)
  local install = adapter.install and ("install it with `%s`"):format(adapter.install) or ("install `%s`"):format(exe)
  return ("%s, or point setup({ adapters = { %s = { cmd = ... } } }) at an existing executable"):format(install, name)
end

---Run every check and return the report in display order.
---@return hangar.DoctorCheck[]
function M.check()
  local checks = {}

  ---@param level "ok"|"warn"|"error"
  ---@param message string
  ---@param fix string|nil
  local function add(level, message, fix)
    checks[#checks + 1] = { level = level, message = message, fix = fix }
  end

  add("ok", ("hangar.nvim %s"):format(require("hangar").version))

  -- the plugin calls vim.system and vim.uv, both 0.10
  if vim.fn.has("nvim-0.10") == 1 then
    local v = vim.version()
    add("ok", ("Neovim %d.%d.%d (>= 0.10)"):format(v.major, v.minor, v.patch))
  else
    add("error", "Neovim >= 0.10 required (hangar uses vim.system)", "upgrade Neovim")
  end

  -- git, and the worktree subcommand runs branch on
  local git_found = vim.fn.executable("git") == 1
  if git_found then
    add("ok", ("git found: %s"):format(version_of("git") or "unknown version"))
  else
    add("error", "git not found on PATH", "install git >= 2.5 — hangar cannot create worktrees without it")
  end

  -- nowhere to look without git; pcall because worktree.root() spawns it
  local root
  if git_found then
    local ok, res = pcall(require("hangar.worktree").root)
    root = ok and res or nil
  end
  if root then
    local res = vim.system({ "git", "worktree", "list", "--porcelain" }, { cwd = root, text = true }):wait()
    if res.code == 0 then
      add("ok", "git worktree support available")
    else
      add(
        "error",
        "`git worktree` is not usable here: " .. vim.trim(res.stderr or ""),
        "install git >= 2.5 — `git worktree` is what isolates each run"
      )
    end

    local head = vim.system({ "git", "rev-parse", "HEAD" }, { cwd = root, text = true }):wait()
    if head.code == 0 then
      add("ok", ("git repo detected: %s"):format(root))
    else
      add("error", "git repo has no commits yet", "make an initial commit — hangar branches worktrees off HEAD")
    end
  elseif git_found then
    add(
      "error",
      "current directory is not a git repository",
      "cd into the repo you want hangar to work in — every run branches off its HEAD"
    )
  end

  -- configuration: the resolved table, plus the names it points at
  local config = require("hangar").config
  local registry = require("hangar.adapters")
  local names = ordered_adapters()
  local known = {}
  for _, name in ipairs(names) do
    known[name] = true
  end

  local problems = require("hangar")._validate(config)
  if #problems == 0 then
    add("ok", "setup() options are valid")
  else
    for _, problem in ipairs(problems) do
      add("error", "invalid configuration: " .. problem, "fix the value in your init.lua, then restart Neovim")
    end
  end

  if not registry.get(config.adapter) then
    add(
      "error",
      ("default adapter %q is not available"):format(tostring(config.adapter)),
      ("set setup({ adapter = ... }) to one of: %s"):format(table.concat(names, ", "))
    )
  end
  local adapters_ok = type(config.adapters) == "table"
  for name in pairs(adapters_ok and config.adapters or {}) do
    if not known[name] then
      add(
        "error",
        ("setup({ adapters = { %s = ... } }) names an adapter that does not exist"):format(name),
        ("rename it to one of: %s"):format(table.concat(names, ", "))
      )
    end
  end

  -- the permission mode every spawn would fall back to must suit the adapter;
  -- an unrecognised string is already an "invalid configuration" error
  if config.default_permission then
    local mode = ({ yolo = "bypassPermissions", safe = "acceptEdits" })[config.default_permission]
    local adapter = registry.get(config.adapter)
    local reason = mode and adapter and adapter.unsupported_modes and adapter.unsupported_modes[mode]
    if reason then
      add(
        "error",
        ("default_permission %q does not work with the default adapter %s: %s"):format(
          config.default_permission,
          config.adapter,
          reason
        ),
        'set setup({ default_permission = "yolo" }) or make another adapter the default'
      )
    elseif mode then
      add("ok", ("default permission mode: %s"):format(config.default_permission))
    end
  end

  -- agent CLIs: the configured default first, then the rest of the shipped set
  for _, name in ipairs(names) do
    local adapter = registry.get(name)
    if adapter then
      local overrides = (adapters_ok and config.adapters[name]) or {}
      local exe = overrides.cmd
        or (name == "claude_code" and config.claude_cmd ~= "claude" and config.claude_cmd)
        or adapter.build_cmd({ prompt = "", permission_mode = "acceptEdits" })[1]
      local is_default = name == config.adapter
      local label = is_default and (name .. " (default adapter)") or name
      local fix = install_fix(adapter, name, exe)
      if vim.fn.executable(exe) == 1 then
        local ver = version_of(exe)
        add("ok", ("%s: `%s` found%s"):format(label, exe, ver and (" — " .. ver) or ""))
      elseif is_default then
        add("error", ("%s: `%s` not found on PATH"):format(label, exe), fix)
      else
        add("warn", ("%s: `%s` not found on PATH (only needed for --adapter %s runs)"):format(label, exe, name), fix)
      end
    end
  end

  -- persisted state
  local state = require("hangar.store").path()
  local f = io.open(state, "r")
  if not f then
    add("ok", "no state file yet (created on first spawn): " .. state)
  else
    local content = f:read("*a")
    f:close()
    local ok, decoded = pcall(vim.json.decode, content)
    if ok and type(decoded) == "table" then
      add("ok", ("state file OK (%d run(s)): %s"):format(vim.tbl_count(decoded), state))
    else
      add(
        "error",
        "state file is corrupt: " .. state,
        "delete it: rm " .. state .. " — finished-run history is lost, worktrees are untouched"
      )
    end
  end

  return checks
end

---Render a report as plain lines: one per check, its fix indented under it,
---and a closing summary.
---@param checks hangar.DoctorCheck[]
---@return string[]
function M.format(checks)
  local lines = { "hangar.nvim doctor" }
  local errors, warns = 0, 0
  for _, c in ipairs(checks) do
    lines[#lines + 1] = ("%-7s %s"):format("[" .. c.level .. "]", c.message)
    if c.fix then
      lines[#lines + 1] = "        -> " .. c.fix
    end
    if c.level == "error" then
      errors = errors + 1
    elseif c.level == "warn" then
      warns = warns + 1
    end
  end
  if errors > 0 then
    lines[#lines + 1] = ("%d problem%s — fix the error%s above, then run :Hangar doctor again"):format(
      errors,
      errors == 1 and "" or "s",
      errors == 1 and "" or "s"
    )
  elseif warns > 0 then
    lines[#lines + 1] = ("no problems — %d optional warning%s above"):format(warns, warns == 1 and "" or "s")
  else
    lines[#lines + 1] = "all checks passed"
  end
  return lines
end

---Run the checks and echo the report, keeping it in `:messages` history.
function M.print()
  local checks = M.check()
  local lines = M.format(checks)
  local hl = { ok = "DiagnosticOk", warn = "DiagnosticWarn", error = "DiagnosticError" }
  local chunks = { { lines[1] .. "\n", "Title" } }
  local i = 2
  for _, c in ipairs(checks) do
    chunks[#chunks + 1] = { lines[i] .. "\n", hl[c.level] }
    i = i + 1
    if c.fix then
      chunks[#chunks + 1] = { lines[i] .. "\n", "Comment" }
      i = i + 1
    end
  end
  chunks[#chunks + 1] = { lines[i], "Title" }
  vim.api.nvim_echo(chunks, true, {})
end

return M
