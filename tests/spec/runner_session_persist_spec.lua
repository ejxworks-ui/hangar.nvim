---runner: an init event persists the session id at once, so a run left behind
---by a quit Neovim is resumable instead of "no captured session id".
---@param harness table
return function(harness)
  local check, sh = harness.check, harness.sh
  local runner = require("hangar.runner")
  local store = require("hangar.store")

  do
    local original_dir = vim.fn.fnamemodify(store.path(), ":h:h")
    local snapshot = vim.deepcopy(runner.runs)

    -- a stub agent that prints an init line carrying a session id, then keeps
    -- running like a real CLI whose Neovim went away mid-run
    package.preload["hangar.adapters.fakeinit"] = function()
      return {
        name = "fakeinit",
        build_cmd = function()
          return { "sh", "-c", "echo 'init sess-1'; sleep 30" }
        end,
        build_resume_cmd = function()
          return { "sleep", "30" }
        end,
        parse_line = function(line)
          local session_id = line:match("^init (.+)$")
          if session_id then
            return { kind = "init", session_id = session_id }
          end
        end,
      }
    end

    local repo = harness.git_repo("session")
    sh(repo, { "git", "commit", "--allow-empty", "-m", "init" })
    local prev = assert(vim.uv.cwd())
    vim.fn.chdir(repo)
    require("hangar").setup({ notify = false })

    store.set_state_dir(assert(vim.uv.fs_mkdtemp(vim.uv.os_tmpdir() .. "/hangar-session-XXXXXX")))
    runner._unload()

    local run = assert(runner.spawn("p", { permission_mode = "acceptEdits", adapter = "fakeinit" }))
    vim.wait(10000, function()
      return run.session_id ~= nil
    end, 20)
    check(run.session_id == "sess-1", "session: init event captures the session id")
    local id = run.id

    -- one write per captured id, not one per event. Counted on a throwaway run
    -- so the probes cannot alter what is on disk.
    local writes = 0
    local real_save = store.save
    rawset(store, "save", function(...)
      writes = writes + 1
      return real_save(...)
    end)
    local probe = { id = "probe", session_id = "sess-1", events = {} }
    runner._apply_event(probe, { kind = "init", session_id = "sess-1" })
    check(writes == 0, "session: a repeated init event does not write the registry again")
    runner._apply_event(probe, { kind = "init", session_id = "sess-2" })
    check(writes == 1 and probe.session_id == "sess-2", "session: a changed session id is written once")
    runner._apply_event(probe, { kind = "init", model = "m" })
    check(writes == 1 and probe.session_id == "sess-2", "session: an init event without an id leaves it alone")
    rawset(store, "save", real_save)

    -- quitting writes the registry: cost and turns reached in memory since the
    -- last event-driven save must reach disk with the run
    require("hangar")._command({ fargs = { "doctor" } }) -- an entry point subscribes the hook
    run.cost, run.turns = 0.42, 7
    local leave = vim.api.nvim_get_autocmds({ group = "Hangar", event = "VimLeavePre" })
    check(#leave > 0, "session: a Hangar VimLeavePre autocmd saves on quit")
    vim.api.nvim_exec_autocmds("VimLeavePre", { group = "Hangar" })
    local persisted = (store.read() or {})[id]
    check(
      persisted ~= nil and persisted.cost == 0.42 and persisted.turns == 7,
      "session: in-memory cost and turns are on disk after the quit hook"
    )
    run.cost, run.turns = nil, nil

    -- nvim quits and the child outlives it for a moment: the record on disk is
    -- a live run, so a fresh session sees it as detached, with the id in hand
    runner._unload()
    local loaded = runner.get(id)
    check(loaded ~= nil and loaded.status == "detached", "session: a live run loads as detached")
    check(loaded.session_id == "sess-1", "session: the persisted record keeps the session id")

    -- the child dies after the quit: the same record now classifies as orphaned
    vim.uv.kill(run.pid, 9)
    vim.wait(5000, function()
      return not store.pid_alive(run.pid)
    end, 20)
    runner._unload()
    loaded = runner.get(id)
    check(loaded ~= nil and loaded.status == "orphaned", "session: a quit mid-run loads as orphaned")
    check(loaded.session_id == "sess-1", "session: the orphaned record keeps the session id")

    -- resume's preconditions: the adapter must resume, the id must be there,
    -- and the worktree must still exist. Pointing at a missing worktree shows
    -- the id check at runner.lua:523 was passed (in memory only, not saved).
    loaded.worktree = "/no/such/dir"
    local ok, err = runner.resume(id)
    check(ok == false and err ~= nil, "session: resume stops at a precondition, not the agent")
    local msg = err or ""
    check(msg:find("session id", 1, true) == nil, "session: resume passes the session id check")
    check(msg:find("does not support", 1, true) == nil, "session: resume passes the adapter check")
    check(msg:find("worktree", 1, true) ~= nil, "session: resume reaches the worktree check")

    runner.discard(id)
    vim.fn.chdir(prev)
    package.loaded["hangar.adapters.fakeinit"] = nil
    package.preload["hangar.adapters.fakeinit"] = nil

    store.set_state_dir(original_dir)
    runner._unload()
    runner.load()
    for _, r in pairs(snapshot) do
      runner.runs[r.id] = r
    end
  end
end
