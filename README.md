# hangar.nvim

[![Release](https://img.shields.io/github/v/release/yal212/hangar.nvim?label=release&color=blue)](https://github.com/yal212/hangar.nvim/releases/latest)
[![CI](https://github.com/yal212/hangar.nvim/actions/workflows/ci.yml/badge.svg)](https://github.com/yal212/hangar.nvim/actions/workflows/ci.yml)
[![Neovim](https://img.shields.io/badge/Neovim-0.10%2B-57A143?logo=neovim&logoColor=white)](https://neovim.io)

**Run a fleet of coding agents in parallel git worktrees. Review and merge from a dashboard.**

Spawn headless agent runs — [Claude Code](https://claude.com/claude-code) (default), OpenAI Codex, Gemini CLI, or OpenCode — on different tasks, each in its own git worktree and branch. Watch them work live, diff the results, merge the winners, discard the rest. Never leave Neovim.

*Think: lazygit for coding agents.*

![hangar.nvim: spawn a fleet of agents, watch them work, diff, merge the winner](assets/demo.gif)

## Why

Power users already do this by hand: `tmux` panes, `git worktree add`, `claude -p "..."` in each, then juggle diffs and merges. hangar.nvim turns that workflow into three keystrokes:

```
:Hangar spawn --yolo fix the flaky auth test
:Hangar spawn --yolo add dark mode to the settings page
:Hangar          " dashboard: watch both, diff, merge the good one
```

- **Parallel by default** — each run gets an isolated worktree + branch outside your repo; your working tree is never touched.
- **Live mission control** — dashboard shows status, adapter, elapsed time, model, turn count, cost, and files changed for every run, with repo totals in the footer, sort and filter toggles, all updating in real time.
- **Readable transcripts** — `<CR>` tails a run's stream as clean text and tool calls, not raw JSON.
- **Native review** — `d` lists changed files; `<CR>` opens a real `diffsplit` against the run's base commit. `m` squash-merges the branch (offering a rebase-and-retry when it conflicts), `x` deletes worktree + branch.
- **Zero dependencies** — pure Lua, no plenary, Neovim ≥ 0.10. Requires `git` and at least one agent CLI (`claude` by default).

### How it compares

Other people solve parts of this problem too, some inside Neovim and some outside it. Each column below describes
what that project's own documentation claims for itself; follow the link for the quote in context.

| | hangar.nvim | canopy (+ [canopy.nvim](https://github.com/isacssw/canopy.nvim#features)) | [acp.nvim](https://github.com/zenodea/acp.nvim#what-it-does) | [autobahn.nvim](https://github.com/MartianGreed/autobahn.nvim#how-it-works) | [claude-multi.nvim](https://github.com/mb6611/claude-multi.nvim#git-worktree-integration) | by hand (tmux + git worktree) |
|---|---|---|---|---|---|---|
| **worktree lifecycle** | spawn creates the worktree and branch, `x` and `:Hangar clean` remove them — inside Neovim, which is also why nothing survives a dead editor ([LIMITATIONS.md](LIMITATIONS.md#restarting-neovim-loses-live-attachment-and-may-lose-the-final-status)) | `n` creates a worktree and starts the agent in it, `D` deletes it with 5 seconds of undo; agents run in detached tmux sessions, so quitting Canopy leaves them running ([The loop](https://github.com/isacssw/canopy#the-loop), [How it works](https://github.com/isacssw/canopy#how-it-works)) | optional worktree and branch per thread, in `.worktrees/<thread-name>` ([Features](https://github.com/zenodea/acp.nvim#features), [Notes](https://github.com/zenodea/acp.nvim#notes)) | creates a git worktree or jj workspace under `.autobahn/<branch-name>`; deleting a session removes it ([How It Works](https://github.com/MartianGreed/autobahn.nvim#how-it-works)) | a picker over existing worktrees, or a new branch created automatically as a sibling directory ([Git Worktree Integration](https://github.com/mb6611/claude-multi.nvim#git-worktree-integration)) | `git worktree add <path> -b <branch>` per task ([git-worktree](https://git-scm.com/docs/git-worktree)) |
| **which run needs you** | dashboard shows status, adapter, elapsed time, model, turns, cost and files changed, and only redraws while Neovim is open | each row shows running/waiting/done/error/idle, a waiting agent rings the bell, and `w` jumps to the next one; `canopy.nvim` adds a lualine count ([The loop](https://github.com/isacssw/canopy#the-loop), [Features](https://github.com/isacssw/canopy.nvim#features)) | sidebar status per thread — spinner while working, `?` needs you, `✓` done, `✗` failed — with a notification for background threads ([What it does](https://github.com/zenodea/acp.nvim#what-it-does)) | snacks dashboard with live previews and all/last/running/errors filter views ([Usage](https://github.com/MartianGreed/autobahn.nvim#usage)) | one tab per session in the winbar, with branch names; no status column ([Session Indicators](https://github.com/mb6611/claude-multi.nvim#session-indicators)) | `tmux ls` and your own memory ([tmux](https://man.openbsd.org/tmux)) |
| **in-repo diff review** | `d` lists changed files and `<CR>` opens a real `diffsplit` against the run's base commit | `d` shows the worktree's diff in place, `[`/`]` step through files, `e` opens the file in your editor at the change ([The loop](https://github.com/isacssw/canopy#the-loop)) | diffs and plans stream into the chat; `Enter` expands a tool call's whole diff, `gd` jumps to the code it touched ([What it does](https://github.com/zenodea/acp.nvim#what-it-does)) | unverified | unverified | your own `git diff` ([git-diff](https://git-scm.com/docs/git-diff)) |
| **merge strategy** | `m` squash-merges the `hangar/<id>` branch, with `ff` and `merge` configurable, plus rebase-and-retry when it conflicts | unverified — the docs cover reviewing and deleting worktrees, not merging | unverified | unverified | unverified | whatever you type: `git merge --squash`, `--ff-only` or `--no-ff` ([git-merge](https://git-scm.com/docs/git-merge#Documentation/git-merge.txt---squash)) |
| **multi-adapter** | one small contract — `name`, `build_cmd`, `parse_line` — with Claude Code, Codex, Gemini CLI and OpenCode shipping | any terminal agent (Claude Code, Codex, Aider, Gemini CLI or your own script); only Claude Code and Codex get prompt detection ([Agent support](https://github.com/isacssw/canopy#agent-support)) | any ACP agent, with Claude Code, Codex and Gemini CLI configured out of the box ([What it does](https://github.com/zenodea/acp.nvim#what-it-does)) | custom agents by config; the shipped default is Claude Code ([Adding Custom Agents](https://github.com/MartianGreed/autobahn.nvim#adding-custom-agents)) | Claude Code only ([Requirements](https://github.com/mb6611/claude-multi.nvim#requirements)) | any CLI you can launch in a pane ([tmux](https://man.openbsd.org/tmux)) |
| **dependencies** | none — pure Lua, needs `git` and an agent CLI | the `canopy` binary (Go) plus tmux and git; `canopy.nvim` also needs canopy ≥ 0.4.0 and, optionally, Telescope and lualine ([Requirements](https://github.com/isacssw/canopy.nvim#requirements)) | Node.js, git and a logged-in agent CLI ([Requirements](https://github.com/zenodea/acp.nvim#requirements)) | plenary.nvim and snacks.nvim, with nui.nvim, Telescope and git-worktree.nvim optional ([Requirements](https://github.com/MartianGreed/autobahn.nvim#requirements)) | snacks.nvim, and the optional recall CLI ([Requirements](https://github.com/mb6611/claude-multi.nvim#requirements)) | tmux and git ([tmux](https://man.openbsd.org/tmux)) |
| **cost/turn accounting** | adapter-dependent, and a limitation rather than a feature: Claude reports cost and turns, Codex no cost or turns, Gemini no cost, OpenCode per-step cost ([LIMITATIONS.md](LIMITATIONS.md#cost-and-turn-statistics-are-adapter-dependent)) | unverified | unverified | cost per session with a `max_cost_usd` budget ([Features](https://github.com/MartianGreed/autobahn.nvim#features)) | unverified | `/cost` in the Claude Code session, plus the provider's usage report ([costs](https://code.claude.com/docs/en/costs)) |
| **resume after a restart** | finished runs reload from disk; a run still live at quit comes back detached, or orphaned once its process exits, and `R` resumes it for Claude Code and Codex only — the session outlives Neovim by about three seconds ([LIMITATIONS.md](LIMITATIONS.md#restarting-neovim-loses-live-attachment-and-may-lose-the-final-status)) | agents keep running in detached tmux sessions while Canopy is closed, and it reconnects to them when it starts ([How it works](https://github.com/isacssw/canopy#how-it-works)) | threads, layouts and conversations survive restarts ([Features](https://github.com/zenodea/acp.nvim#features)) | sessions persist to disk and `:AutobahnRestore` brings them back ([How It Works](https://github.com/MartianGreed/autobahn.nvim#how-it-works), [Commands](https://github.com/MartianGreed/autobahn.nvim#commands)) | unverified | `tmux attach -t <session>`; the `git worktree` stays on disk ([tmux](https://man.openbsd.org/tmux)) |

Neovim 0.13's `silent detach!` gives you the session layer; hangar is the layer after the agent starts. The
difference is not who can keep a process alive — tmux already does that, and so will your editor — but what happens
to a run after it exits: the branch it left behind, the diff you read before merging it, and the merge itself.

## Install

lazy.nvim:

```lua
{
  "yal212/hangar.nvim",
  cmd = "Hangar",
  opts = {},
}
```

To pin instead of tracking `main`:

```lua
{ "yal212/hangar.nvim", version = "^0.3", cmd = "Hangar", opts = {} }
```

This resolves to the [latest release](https://github.com/yal212/hangar.nvim/releases/latest). While 0.x, `setup()` option names and the adapter contract are stable within a minor version; breaking changes bump the minor. `:checkhealth hangar` reports the installed version, and [CHANGELOG.md](CHANGELOG.md) records what changed.

See [LIMITATIONS.md](LIMITATIONS.md) for known limits.

## Usage

| Command | |
|---|---|
| `:Hangar` | open the dashboard |
| `:Hangar spawn --yolo <prompt>` | spawn an agent with full tool access (runs sandboxed in its worktree) |
| `:Hangar spawn --safe <prompt>` | spawn an agent with reduced permissions (exact mapping is per adapter, see below) |
| `:Hangar spawn --model haiku <prompt>` | pick a model per run |
| `:Hangar spawn --adapter codex <prompt>` | pick an agent CLI per run (`claude_code`, `codex`, `gemini`, `opencode`) |
| `:Hangar spawn --n 3 --yolo <prompt>` | best-of-3: three attempts of the same prompt in parallel worktrees |
| `:Hangar kill <id>` | stop a running agent |
| `:Hangar clean` | delete worktrees/branches of all finished runs |
| `:Hangar doctor` | check git, config, agent CLIs and the run registry, and print the fix for each problem |
| `:checkhealth hangar` | diagnose setup problems (git, agent CLIs, repo state) |

Dashboard keys: `<CR>` transcript · `d` review/diff · `m` merge · `x` discard · `i` iterate with feedback · `K` kill · `R` resume an orphaned run · `s` spawn · `o` cycle sort · `f` hide merged · `r` refresh · `q` quit. `:h hangar-dashboard` has the details.

With `--n`, the dashboard groups the attempts under one shared prompt line; compare their diffs with `d`, and merging one offers to discard its siblings.

Every spawn needs an explicit `--yolo` or `--safe` — headless agents can't answer permission prompts, so you choose the blast radius per run. `--yolo` disables every confirmation the agent would otherwise ask for; what that does and does not contain is written up in the [threat model](SECURITY.md#threat-model). If you always want one mode:

```lua
opts = { default_permission = "yolo" }
```

## Configuration

```lua
require("hangar").setup({
  default_permission = nil,  -- "yolo" | "safe" | nil (require an explicit flag per spawn)
  merge = "squash",          -- "squash" | "ff" | "merge"
  adapter = "claude_code",   -- default agent CLI for spawns without --adapter
  model = nil,               -- default model for claude_code spawns, e.g. "haiku"
  adapters = {               -- per-adapter overrides (all optional)
    -- codex = { cmd = "/path/to/codex", model = "gpt-5.3-codex" },
  },
  notify = true,             -- notify when a run finishes and the dashboard is closed
                             -- (true | false | function(run) for a custom sink)
  max_concurrent = nil,      -- cap on simultaneously running agents; extra spawns
                             -- queue (◌) and start as slots free up. nil = unlimited
})
```

`claude_cmd` was removed in 0.3.0; use `adapters = { claude_code = { cmd = ... } }` instead.

`setup()` reports an unknown option or an invalid value by name and ignores it, so that option keeps
its default.

Lua API: `require("hangar").spawn(prompt, { permission_mode = "bypassPermissions", model = "haiku", adapter = "codex" })`.

### Statusline

`require("hangar").status()` returns `"hangar 2 ● 1 ✓"` (running / awaiting review / `✗` failed), or `""` when idle — cached, so it's safe on every redraw. lualine:

```lua
require("lualine").setup({
  sections = {
    lualine_x = {
      function()
        -- guard keeps lazy.nvim from loading hangar just to render ""
        if not package.loaded["hangar"] then
          return ""
        end
        return require("hangar").status()
      end,
      "encoding",
      "filetype",
    },
  },
})
```

`require("hangar").status_counts()` returns the raw `{ running, queued, done, failed }` table for custom formatting.

### Pickers (optional)

Fuzzy-find runs by prompt, status, or id as an alternative to the dashboard — `<CR>` transcript, `<C-d>` review/diff, `<C-e>` iterate with feedback, `<C-x>` discard. The core plugin stays dependency-free; these load only if the host picker is installed.

```vim
" telescope.nvim:  :lua require('telescope').load_extension('hangar')  then
:Telescope hangar runs

" fzf-lua:
:lua require("hangar.pickers.fzf").runs()
```

## How it works

`:Hangar spawn` creates a worktree on branch `hangar/<id>` under `stdpath("cache")/hangar/worktrees/` — outside your repo, so agents can never touch your working tree — then runs `claude -p <prompt> --output-format stream-json` there via `vim.system`. Events stream into the run registry and every open UI updates through a `User HangarRunUpdate` autocmd. When a run finishes with uncommitted changes, hangar commits them so the branch is always mergeable. State persists to `stdpath("data")/hangar/runs.json`, so finished runs survive restarting Neovim. Runs that were live when you quit come back as **detached** (◎) while their agent process survives, then flip to **orphaned** (?) when it exits — and `R` in the dashboard resumes an orphaned run's session in its original worktree (claude and codex).

Adapters are a small contract (`name`, `build_cmd`, `parse_line`) — see `lua/hangar/adapters/`. Shipped adapters: **Claude Code** (`claude_code`, the default), **OpenAI Codex** (`codex`, via `codex exec --json`), **Gemini CLI** (`gemini`, via `gemini -p -o stream-json`), and **OpenCode** (`opencode`, via `opencode run --format json`).

`--yolo` / `--safe` map onto each CLI's own permission system (and see the [threat model](SECURITY.md#threat-model) for what isolation hangar does and doesn't provide):

| adapter | `--yolo` | `--safe` | safe mode verified |
| --- | --- | --- | --- |
| `claude_code` | `--permission-mode bypassPermissions` | `--permission-mode acceptEdits` (edits only) | ✅ live e2e |
| `codex` | `--dangerously-bypass-approvals-and-sandbox` | `--sandbox workspace-write` — weaker than claude's: sandboxed shell still allowed | ✅ live e2e |
| `gemini` | `--approval-mode yolo` | `--approval-mode auto_edit` | mapped per CLI docs, not live-verified |
| `opencode` | `--auto` | **unsupported** — spawn fails fast (headless opencode would hang on permission prompts) | ✅ fails fast |

## Tests

```sh
make check                      # everything CI runs: lint, typecheck, tests, docs
make test                       # parser + arg handling (offline, free)
make test-one FILTER=codex      # one spec

# full end-to-end with real agent runs (costs a few cents; adapters optional)
make integration
make integration ADAPTERS="codex"
```

`make integration ADAPTERS="gemini"` additionally needs working Gemini CLI auth.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) — dev setup, tests, style, and a walkthrough for **adding an adapter**, which is the most useful contribution. New adapters implement the three-field contract in `lua/hangar/adapters/`; the guide covers the event kinds a parser must emit and how to verify one against the real CLI.

## License

MIT
