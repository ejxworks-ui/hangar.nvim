# Known limitations

This lists known sharp edges, not a bug tracker. See [SECURITY.md's threat model](SECURITY.md#threat-model) for the intentional risks and security posture.

## Platform

### Windows support is unverified
**The limit.** **Unverified on Windows:** worktree, registry, and review paths use literal `/` joins (`lua/hangar/worktree.lua:52` `M.home`, `lua/hangar/worktree.lua:63` `path`, `lua/hangar/store.lua:20` `M.path`, `lua/hangar/ui/review.lua:25` `wt_file`), and detached-process termination sends signal 15 (`lua/hangar/runner.lua:487` `vim.uv.kill`).
**What you see.** Run directories are created with `vim.fn.mkdir` and branches use `hangar/<run_id>` (`lua/hangar/worktree.lua:64`, `lua/hangar/worktree.lua:65`); Git and agents use argv arrays with an explicit cwd rather than a shell command string (`lua/hangar/worktree.lua:16` `git`, `lua/hangar/runner.lua:290` `vim.system`). The code has no `vim.fs`, `HOME`, `os.getenv`, `uname`, or `sh` platform branch, and CI runs only on Ubuntu (`.github/workflows/ci.yml:22` `runs-on`).
**Workaround.** Use Linux, macOS, or WSL, or manually test worktree creation, review, merge, cleanup, and `:Hangar kill` on the exact Windows/Neovim/Git/CLI combination you intend to use.

### Neovim 0.10 is the runtime floor
**The limit.** Hangar requires Neovim 0.10 or newer because it calls `vim.system` and `vim.uv` (`lua/hangar/doctor.lua:62` `vim.system`/`vim.uv`).
**What you see.** `:Hangar doctor` reports `Neovim >= 0.10 required` as an error (`lua/hangar/doctor.lua:67`), and CI tests v0.10.0, stable, and nightly (`.github/workflows/ci.yml:27` `neovim`).
**Workaround.** Upgrade Neovim before diagnosing Git or agent-CLI problems.

## VCS and repositories

### Git is the only supported VCS
**The limit.** There is no VCS abstraction: lifecycle commands are built by prepending `git` (`lua/hangar/worktree.lua:16` `cmd`), and root discovery is only `git rev-parse --show-toplevel` (`lua/hangar/worktree.lua:40` `M.root`). jj-only, Mercurial, and plain directories cannot spawn runs.
**What you see.** A non-Git cwd returns `not a git repository` (`lua/hangar/worktree.lua:44`), while health checks require Git and its worktree support (`lua/hangar/doctor.lua:75` `git not found`).
**Workaround.** Run Hangar from the Git repository whose branches and worktrees it should own; a colocated jj/Git checkout is still managed through Git.

### A run needs a committed HEAD and Git worktree support
**The limit.** Creation resolves `HEAD` before calling `git worktree add` (`lua/hangar/worktree.lua:59` `rev-parse HEAD`, `lua/hangar/worktree.lua:66` `worktree add`), so an empty repository cannot start.
**What you see.** A repository with no commits fails with `repository has no commits yet` (`lua/hangar/worktree.lua:61`), and `:Hangar doctor` separately probes `git worktree` (`lua/hangar/doctor.lua:85`).
**Workaround.** Make an initial commit and install a Git version with working `git worktree` support before spawning.

### Nested repositories and submodules are not recursively managed
**The limit.** Hangar creates only the outer worktree and does not request recursive submodule checkout (`lua/hangar/worktree.lua:66` `worktree add`). A fresh submodule directory can therefore be unpopulated; a nested Git repository is not given its own Hangar worktree.
**What you see.** Status, review, and changed-file discovery use the outer worktree's `git status`, `git diff`, and `git ls-files` (`lua/hangar/worktree.lua:85`, `lua/hangar/worktree.lua:122`, `lua/hangar/worktree.lua:129`), while auto-commit uses outer `git add -A` (`lua/hangar/worktree.lua:102`). A temporary submodule smoke test confirmed that `git worktree add` created the directory but not the checked-out submodule file; editing an initialized submodule surfaced only its gitlink as outer `M child`, not the inner file path.
**Workaround.** Initialize submodules inside the run worktree yourself, commit changes inside them, then commit the parent gitlink. Manage unrelated nested repositories separately.

### Uncommitted main-tree work is not copied into a run
**The limit.** A run branches from the repository's current `HEAD` (`lua/hangar/worktree.lua:59`) and creates a fresh worktree from it (`lua/hangar/worktree.lua:66`); uncommitted or untracked files that exist only in the user's checkout are not part of that starting point.
**What you see.** The agent's cwd is the new worktree (`lua/hangar/runner.lua:291`), while the security policy promises the user's uncommitted changes remain untouched until an explicit merge (`SECURITY.md:33`, `SECURITY.md:35`).
**Workaround.** Commit context the agent needs before spawning, or include it in the prompt. Do not commit secrets merely to make them visible.

### Merge requires a clean tracked checkout
**The limit.** Hangar refuses a merge when the user's root has tracked changes (`lua/hangar/worktree.lua:165` `--untracked-files=no`, `lua/hangar/worktree.lua:167`), but intentionally ignores untracked files in that precheck.
**What you see.** Git may still reject an untracked file that the merge would overwrite; a run with no commits ahead is refused (`lua/hangar/worktree.lua:172` `rev-list`, `lua/hangar/worktree.lua:174` `no changes`). A failed squash merge is aborted and reset before returning (`lua/hangar/worktree.lua:181` `merge --abort`, `lua/hangar/worktree.lua:182` `reset --merge`).
**Workaround.** Commit or stash tracked edits, move collision-prone untracked files, and do not assume an untracked file is harmless merely because the precheck ignores it.

### Base-branch movement can make merge fail
**The limit.** The `ff` strategy uses `--ff-only`, while the other non-squash strategy uses `--no-ff` (`lua/hangar/worktree.lua:192` `flag`); a root `HEAD` that moved or a content conflict can make Git reject the merge.
**What you see.** Hangar checks for conflicts or fast-forward divergence (`lua/hangar/worktree.lua:195` `ls-files -u`, `lua/hangar/worktree.lua:196` `fast-forward`), aborts a failed merge (`lua/hangar/worktree.lua:197`), and the dashboard offers rebase-and-retry only when the failure is marked rebaseable (`lua/hangar/ui/actions.lua:54`).
**Workaround.** Review the proposed rebase, or rebase the disposable run branch onto the current root `HEAD` and retry; declining the prompt leaves the run available.

### Run edits may be auto-committed and bypass hooks
**The limit.** A successful non-error process exit marks the run done and auto-commits a dirty run worktree (`lua/hangar/runner.lua:237` `status = "done"`, `lua/hangar/runner.lua:241` `commit_all`); that commit uses `--no-verify` (`lua/hangar/worktree.lua:103`).
**What you see.** Failed, killed, and orphaned runs can retain uncommitted edits until merge's pending-commit step (`lua/hangar/runner.lua:705` `commit_pending`), which commits them before Git merge (`lua/hangar/runner.lua:730`).
**Workaround.** Inspect the run worktree before merging, and do not rely on repository hooks to validate Hangar-generated commits.

### Hangar-generated commits need a usable Git identity
**The limit.** Hangar invokes `git commit` without supplying `user.name` or `user.email` (`lua/hangar/worktree.lua:103` `commit`, `lua/hangar/worktree.lua:185` `commit`), so a repository or machine without a usable Git identity cannot complete those commits.
**What you see.** An auto-commit failure changes an otherwise successful run to `failed` (`lua/hangar/runner.lua:241`, `lua/hangar/runner.lua:244`); squash merge also has its own commit step (`lua/hangar/worktree.lua:185`).
**Workaround.** Configure an appropriate repository-local or global Git identity before spawning, without putting secrets in Git configuration.

## Agent CLIs and permissions

### A spawn needs an explicit permission mode
**The limit.** The command parser requires `--yolo` or `--safe` unless `default_permission` is configured (`lua/hangar/init.lua:214` `default_permission`); the Lua API also rejects a spawn with no resolved mode (`lua/hangar/init.lua:241` `spawn needs permission_mode`).
**What you see.** A headless agent is not launched when neither choice is present because the parser returns the instruction to pass a mode or configure a default (`lua/hangar/init.lua:218` `if not permission`, `lua/hangar/init.lua:219` error text).
**Workaround.** Choose a mode for every run, or set `default_permission` deliberately after reading the adapter mapping and [threat model](SECURITY.md#threat-model).

### Safe mode has a different meaning for each adapter
**The limit.** The abstract modes map to `bypassPermissions` and `acceptEdits` (`lua/hangar/init.lua:175` `PERMISSION_MODES`): Claude passes `--permission-mode` (`lua/hangar/adapters/claude_code.lua:25`), Codex maps safe/yolo to `workspace-write`/the dangerous bypass flag (`lua/hangar/adapters/codex.lua:16`, `lua/hangar/adapters/codex.lua:17`), and Gemini maps them to `auto_edit`/`yolo` (`lua/hangar/adapters/gemini.lua:14`, `lua/hangar/adapters/gemini.lua:16`).
**What you see.** OpenCode declares `acceptEdits` unsupported (`lua/hangar/adapters/opencode.lua:16`) and uses `--auto` only for bypass mode (`lua/hangar/adapters/opencode.lua:36`); Hangar rejects that spawn before creating a worktree (`lua/hangar/runner.lua:430`). The README records Claude's mapping (`README.md:149`), Codex's weaker safe shell (`README.md:150`), Gemini's unverified mapping (`README.md:151`), and OpenCode's unsupported safe mode (`README.md:152`).
**Workaround.** Read the selected CLI's policy rather than treating `--safe` as one universal sandbox. Use OpenCode with `--yolo`, or choose another adapter, because its safe request fails fast.

### Claude Code requires its command and stream contract
**The limit.** The adapter launches `claude -p` with `--output-format stream-json`, `--verbose`, `--permission-mode`, `--append-system-prompt`, and optional `--model` (`lua/hangar/adapters/claude_code.lua:18` `build_cmd`, `lua/hangar/adapters/claude_code.lua:22`, `lua/hangar/adapters/claude_code.lua:24`, `lua/hangar/adapters/claude_code.lua:25`, `lua/hangar/adapters/claude_code.lua:28`, `lua/hangar/adapters/claude_code.lua:31`).
**What you see.** Parsing depends on `system/init`, assistant content blocks, user `tool_result`, and `result` events (`lua/hangar/adapters/claude_code.lua:75`, `lua/hangar/adapters/claude_code.lua:79`, `lua/hangar/adapters/claude_code.lua:99`, `lua/hangar/adapters/claude_code.lua:118`); resume additionally requires `--resume` (`lua/hangar/adapters/claude_code.lua:45`). Unknown or malformed JSON is ignored (`lua/hangar/adapters/util.lua:15`).
**Workaround.** Pin a Claude Code version that accepts those flags and event shapes; use the CLI's own logs if a version change produces an empty or incomplete transcript.

### Codex requires its `exec --json` event contract
**The limit.** The adapter runs `codex exec --json --skip-git-repo-check` with either `--sandbox workspace-write` or `--dangerously-bypass-approvals-and-sandbox` (`lua/hangar/adapters/codex.lua:24`, `lua/hangar/adapters/codex.lua:27`, `lua/hangar/adapters/codex.lua:28`, `lua/hangar/adapters/codex.lua:30`).
**What you see.** The parser depends on `thread.started`, `item.started`/`item.completed` with `agent_message`, `command_execution`, or `file_change`, then `turn.completed`, `turn.failed`, or `error` (`lua/hangar/adapters/codex.lua:80`, `lua/hangar/adapters/codex.lua:84`, `lua/hangar/adapters/codex.lua:89`, `lua/hangar/adapters/codex.lua:95`, `lua/hangar/adapters/codex.lua:105`, `lua/hangar/adapters/codex.lua:111`, `lua/hangar/adapters/codex.lua:115`); resume uses `exec resume <thread_id>` (`lua/hangar/adapters/codex.lua:43`).
**Workaround.** Keep Codex on a version that accepts these flags and event names. A changed JSON schema is ignored rather than converted into a compatibility warning.

### Gemini CLI has an unverified safe mapping and stream contract
**The limit.** The command uses `gemini -p <prompt> -o stream-json --skip-trust --approval-mode <mode>` and optional `-m` (`lua/hangar/adapters/gemini.lua:22`, `lua/hangar/adapters/gemini.lua:26`, `lua/hangar/adapters/gemini.lua:30`, `lua/hangar/adapters/gemini.lua:31`, `lua/hangar/adapters/gemini.lua:32`). **Unverified:** the repository does not live-test the `auto_edit` mapping.
**What you see.** Parsing expects `init`, `message`, `tool_use`, `tool_result`, and `result` objects (`lua/hangar/adapters/gemini.lua:48`, `lua/hangar/adapters/gemini.lua:52`, `lua/hangar/adapters/gemini.lua:60`, `lua/hangar/adapters/gemini.lua:68`, `lua/hangar/adapters/gemini.lua:77`); the documentation explicitly marks safe mode not live-verified (`README.md:149`).
**Workaround.** Confirm the installed Gemini CLI's current flags and JSON schema yourself, and do not treat its safe mode as a verified containment boundary.

### OpenCode has no headless safe mode
**The limit.** OpenCode runs `opencode run --format json`, pins the worktree with `--dir`, and adds `--auto` only for bypass mode (`lua/hangar/adapters/opencode.lua:23`, `lua/hangar/adapters/opencode.lua:26`, `lua/hangar/adapters/opencode.lua:32`, `lua/hangar/adapters/opencode.lua:36`).
**What you see.** Its parser expects `step_start`, `text`, `tool_use` state, and `step_finish` events (`lua/hangar/adapters/opencode.lua:54`, `lua/hangar/adapters/opencode.lua:58`, `lua/hangar/adapters/opencode.lua:65`, `lua/hangar/adapters/opencode.lua:79`); `acceptEdits` is rejected by `runner.spawn` (`lua/hangar/runner.lua:430`) rather than hanging on a prompt.
**Workaround.** Use OpenCode only with `--yolo` if its automatic approval behavior is acceptable, or select an adapter with a headless safe mode. There is no OpenCode safe-mode workaround in this adapter.

### Agent CLI version floors are unverified
**The limit.** **Unverified:** no shipped adapter declares a numeric minimum CLI version. Doctor only invokes `<exe> --version` (`lua/hangar/doctor.lua:11`) and checks whether the executable exists (`lua/hangar/doctor.lua:176`); the adapters provide unpinned install commands (`lua/hangar/adapters/claude_code.lua:9`, `lua/hangar/adapters/codex.lua:11`, `lua/hangar/adapters/gemini.lua:12`, `lua/hangar/adapters/opencode.lua:12`).
**What you see.** `:Hangar doctor` can say a CLI is found without checking its flags or event schema (`lua/hangar/doctor.lua:178`), while invalid/non-object stream lines are ignored (`lua/hangar/adapters/util.lua:6`). The exact oldest compatible version of each CLI cannot be established from this repository.
**Workaround.** Pin CLI versions in your own environment and run the real adapter integration checks after upgrades; treat a reported version as presence information, not a compatibility guarantee.

### `--yolo` is not a machine sandbox
**The limit.** The agent's cwd is the isolated worktree (`lua/hangar/runner.lua:291`), but the worktree is not a filesystem jail. The adapter flags remove approval barriers—Claude's `bypassPermissions` (`lua/hangar/adapters/claude_code.lua:25`), Codex's dangerous bypass (`lua/hangar/adapters/codex.lua:17`), Gemini's `yolo` (`lua/hangar/adapters/gemini.lua:32`), and OpenCode's `--auto` (`lua/hangar/adapters/opencode.lua:36`).
**What you see.** The threat model says absolute-path writes and commands such as `rm -rf ~` remain possible (`SECURITY.md:45`), with no network isolation (`SECURITY.md:51`), no secret redaction (`SECURITY.md:53`), and no confirmation for destructive commands under yolo (`SECURITY.md:56`). The worktree protects the checkout until merge, not the rest of the machine.
**Workaround.** Treat yolo as running an unreviewed script with the agent user's privileges. Use a separate account/container/VM and restricted credentials or network when the repository or prompt is untrusted.

### Repository content can prompt-inject the agent
**The limit.** Hangar does not detect or contain instructions embedded in files, fetched pages, or dependency documentation that an agent reads; the security policy calls prompt injection unmitigated (`SECURITY.md:60` `Prompt injection is unmitigated`).
**What you see.** Untrusted content can steer a yolo-capable agent toward unrelated edits, disclosure, or destructive commands even though the run has a separate Git worktree (`SECURITY.md:61`, `SECURITY.md:62`).
**Workaround.** Treat untrusted repository content plus yolo as unsafe. Review the transcript and diff, and use an environment without credentials when the input is not trusted.

### A missing agent CLI fails before a run exists
**The limit.** If `vim.system` cannot start the configured executable, `start_job` returns an error naming it and pointing to health checks (`lua/hangar/runner.lua:338`); startup then removes the just-created worktree (`lua/hangar/runner.lua:375`).
**What you see.** Direct spawn leaves no live record, and a queued run promoted onto a missing executable becomes failed without a worktree or branch (`tests/spec/runner_start_spec.lua:33`, `tests/spec/runner_start_spec.lua:65`).
**Workaround.** Install the selected CLI or configure its adapter `cmd` override, then spawn again. `:Hangar doctor` supplies the adapter's install hint when the executable is absent (`lua/hangar/doctor.lua:180`).

### Spawn flags must precede the prompt
**The limit.** `:Hangar spawn` parses recognized flags only until the first non-flag argument (`lua/hangar/init.lua:183` `Parse`, `lua/hangar/init.lua:209` `prompt starts here`).
**What you see.** A flag typed after prompt text is treated as part of the prompt rather than as an option; the documented usage puts flags before `{prompt}` (`doc/hangar.txt:52`).
**Workaround.** Put `--yolo`/`--safe`, `--adapter`, `--model`, and `--n` before the prompt.

## Runs and lifecycle

### `max_concurrent` is a global queue limit
**The limit.** `max_concurrent` caps simultaneous agent processes across all repositories (`lua/hangar/init.lua:17`); values must be whole numbers of at least one (`lua/hangar/init.lua:61`, `lua/hangar/init.lua:65`). Overflow runs are queued and promoted oldest-first (`lua/hangar/runner.lua:384`, `lua/hangar/runner.lua:391`).
**What you see.** A queued run has no worktree until promoted, and a queued record loaded after Neovim exits is marked killed rather than auto-started (`lua/hangar/store.lua:100`, `lua/hangar/store.lua:102`). Resume deliberately bypasses the cap (`lua/hangar/runner.lua:538`).
**Workaround.** Set a provider- and machine-sized cap, and respawn queued work that was still waiting when Neovim restarted.

### `:Hangar spawn --n` is limited to 1–8 attempts
**The limit.** The command parser hard-codes `MAX_FLEET = 8` (`lua/hangar/init.lua:177`) and rejects values below 1 or above it (`lua/hangar/init.lua:204`).
**What you see.** Best-of-N creates attempts in a loop and stops at the first spawn error (`lua/hangar/init.lua:272`), so a requested fleet can contain fewer runs if setup fails partway through. This bound is on the command parser; the Lua API enters its own `n` loop (`lua/hangar/init.lua:235`, `lua/hangar/init.lua:246`).
**Workaround.** Use several commands or an API loop for more than eight command-line attempts, and fix a setup failure before launching another fleet.

### Restarting Neovim loses live attachment and may lose the final status
**The limit.** Job handles live only in memory (`lua/hangar/runner.lua:36`); a persisted running record becomes `detached` when its PID is alive and `orphaned` when it is not (`lua/hangar/store.lua:34`, `lua/hangar/store.lua:35`, `lua/hangar/store.lua:99`). The dead process's exit code is unknowable (`lua/hangar/runner.lua:63`).
**What you see.** The old stdout callback is gone, so stream events emitted while Neovim is away and the child's final exit result are not reconstructed. A detached run can be signalled directly (`lua/hangar/runner.lua:484`, `lua/hangar/runner.lua:487`), while resume requires an orphaned status, a session ID, and an existing worktree (`lua/hangar/runner.lua:513`, `lua/hangar/runner.lua:523`, `lua/hangar/runner.lua:526`).
**Workaround.** Keep Neovim running for live transcripts and exit reporting. After a restart, use `R` only with Claude Code or Codex, whose adapters implement resume (`lua/hangar/adapters/claude_code.lua:40`, `lua/hangar/adapters/codex.lua:41`); Gemini and OpenCode have no resume builder (`lua/hangar/adapters/gemini.lua:40`, `lua/hangar/adapters/opencode.lua:47`).

### An orphaned run's transcript starts at the resume point
**The limit.** `session_id` is persisted as soon as the adapter's init event arrives (`lua/hangar/runner.lua:163`), and the registry is written again on quit (`lua/hangar/init.lua:177`), so an orphaned run keeps its session id and `R` can resume it (`lua/hangar/runner.lua:530`). What is still not persisted mid-run is the transcript: stream events accumulate in memory and reach disk only at spawn, at an init event, at finish, and on quit.
**What you see.** Transcript events emitted after the last save and before Neovim exits are gone, so a resumed run's transcript begins at the resume point rather than showing what the agent said before the quit. A child process also exits about three seconds after Neovim exits, because the exit closes the agent's stdout pipe; real CLIs write to the same pipe, but their handling of the closed pipe is unverified, so the session outlives Neovim only briefly.
**Workaround.** Keep Neovim open for a complete transcript. If it cannot be, the agent session resumes in its worktree with `R` (Claude Code and Codex only), and the worktree and edits survive either way and can be reviewed and merged (`lua/hangar/runner.lua:737` commits pending edits before merging).
**Deferred.** Making the agent truly outlive Neovim — owning the child's stdout pipe, logging it to disk, and surviving transitively — is a v0.4 change, not a patch. Neovim 0.13 keeps the session alive, but nothing in the ecosystem keeps the transcript.

### Run history is best-effort local JSON
**The limit.** The registry lives at `stdpath("data")/hangar/runs.json` (`lua/hangar/store.lua:20`), save failures are intentionally silent (`lua/hangar/store.lua:38`), and a missing, unreadable, or corrupt file loads as no history (`lua/hangar/store.lua:72`).
**What you see.** A later session can lose the run-to-worktree mapping even while the worktree and agent process remain on disk; the registry and transcripts are stored unencrypted (`SECURITY.md:53`).
**Workaround.** Keep the data directory writable and protected, back up important state, and check `git worktree list` manually if history disappears.

### Transcript and dashboard output is deliberately lossy
**The limit.** Tool summaries are capped at 60 bytes (`lua/hangar/adapters/util.lua:58`), shipped adapter tool results at 120 bytes (`lua/hangar/adapters/claude_code.lua:112`, `lua/hangar/adapters/codex.lua:101`, `lua/hangar/adapters/gemini.lua:74`, `lua/hangar/adapters/opencode.lua:74`), and retained stderr at 2,000 bytes (`lua/hangar/runner.lua:329`).
**What you see.** Dashboard prompts are clipped to fixed prefixes (`lua/hangar/ui/render.lua:157`), and the transcript renders a result as a status/stats footer without displaying its result text (`lua/hangar/ui/transcript.lua:25`).
**Workaround.** Use the agent CLI's own logs or provider history when complete output or an audit trail matters.

### Discard and clean force-remove worktrees
**The limit.** Worktree removal uses `git worktree remove --force` and deletes the Hangar branch (`lua/hangar/worktree.lua:75`, `lua/hangar/worktree.lua:78`). `discard` permits this for every non-running state (`lua/hangar/runner.lua:670`), and `clean` applies it to all non-running runs (`lua/hangar/runner.lua:779`).
**What you see.** Uncommitted edits in failed, killed, or orphaned worktrees are lost if you discard or clean before copying or merging them.
**Workaround.** Review or merge important changes first; use `:Hangar clean` only after confirming that finished, failed, killed, and orphaned runs are disposable.

## Accounting

### Cost and turn statistics are adapter-dependent
**The limit.** Claude parses `total_cost_usd` and `num_turns` (`lua/hangar/adapters/claude_code.lua:123`, `lua/hangar/adapters/claude_code.lua:124`); Codex's result event has no cost or turn fields (`lua/hangar/adapters/codex.lua:111`); Gemini parses duration but not cost or turns (`lua/hangar/adapters/gemini.lua:83`).
**What you see.** OpenCode reports per-step cost (`lua/hangar/adapters/opencode.lua:80`), and the runner accumulates it while counting each partial result as a turn (`lua/hangar/runner.lua:163`, `lua/hangar/runner.lua:165`); the dashboard displays `-` for absent fields (`lua/hangar/ui/render.lua:101`).
**Workaround.** Treat these as adapter-specific UI metadata, not a uniform billing or turn metric; use the provider's usage report for exact accounting.
