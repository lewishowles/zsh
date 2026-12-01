# zsh

My macOS terminal and shell configuration, split into small, focused files and loaded from one version-controlled repository.

The configuration lives here so it can be version-controlled, reviewed and edited from one place rather than being buried in `~/.zshrc`.

Built around:

- Zsh
- Starship
- Ghostty
- zoxide
- eza
- fzf
- Atuin
- bat

## Setup on a fresh machine

### 1. Install Homebrew

Install [Homebrew](https://brew.sh/) first.

### 2. Install the terminal and shell tools

Check out this repository at `~/Dev/Repositories/Configuration/zsh`, then install everything in its Brewfile:

```sh
cd ~/Dev/Repositories/Configuration/zsh
brew bundle
```

The Brewfile installs Ghostty, the JetBrains Mono Nerd Font and the shell tools in the table below. The Nerd Font provides the symbols used by the Starship prompt.

These provide:

| Tool                  | Purpose                                               |
| --------------------- | ----------------------------------------------------- |
| `starship`            | Configurable shell prompt                             |
| `zoxide`              | Frecency-based directory navigation with `z` and `zi` |
| `eza`                 | Clearer file listings and directory trees             |
| `fzf`                 | Fuzzy file, directory and command selection           |
| `atuin`               | Searchable, contextual shell history                  |
| `bat`                 | Syntax-highlighted file viewing                       |
| `zsh-autosuggestions` | Suggestions from earlier commands as you type         |
| `tlrc`                | Short command examples with `tldr`                    |
| `fd`                  | Fast file search                                      |
| `ripgrep`             | Fast text search with `rg`                            |
| `gh`                  | The GitHub command line                               |
| `coreutils`           | GNU tools such as `gtimeout`                          |

### 3. Link the configuration

```sh
mkdir -p ~/.config
mkdir -p "$HOME/Library/Application Support/com.mitchellh.ghostty"

ln -sf ~/Dev/Repositories/Configuration/zsh/zshrc ~/.zshrc
ln -sf ~/Dev/Repositories/Configuration/zsh/zprofile ~/.zprofile
ln -sf ~/Dev/Repositories/Configuration/zsh/starship.toml ~/.config/starship.toml
ln -sf ~/Dev/Repositories/Configuration/zsh/ghostty.config \
	"$HOME/Library/Application Support/com.mitchellh.ghostty/config.ghostty"

touch ~/.hushlogin

cd ~/Dev/Repositories/Configuration/zsh
git config core.hooksPath hooks
```

`~/.hushlogin` suppresses macOS’s `Last login` message.

The Ghostty symlink keeps terminal appearance, padding, key behaviour and shell integration version-controlled alongside the Zsh configuration.

The `core.hooksPath` setting activates the repository’s Git hooks, including the pre-commit hook that keeps the README command table up to date.

Run `zsh:reload` or open a new terminal after linking the files to apply the linked configuration. The shell automatically loads every `aliases.*.zsh` file in sorted order, so adding a new alias file does not require editing `zshrc`.

### 4. Import existing shell history

On a machine with existing Zsh history:

```sh
atuin import auto
```

Atuin remains local unless synchronisation is configured separately.

## Shell features

### Navigation

`zoxide` learns commonly visited directories:

```sh
z helpers
zi
```

`zi` opens an interactive directory picker powered by `fzf`.

### Fuzzy search

The fzf shell integration provides:

| Shortcut   | Action                                             |
| ---------- | -------------------------------------------------- |
| `Ctrl-R`   | Search command history through Atuin               |
| `Ctrl-T`   | Find a file and insert it into the current command |
| `Option-C` | Find a directory and change into it                |

Ghostty must treat Option as Alt for `Option-C` to work:

```ini
macos-option-as-alt = left
```

### File listings

The eza aliases provide progressively more detail:

| Command | Output                                               |
| ------- | ---------------------------------------------------- |
| `ls`    | Basic file listing                                   |
| `ll`    | Detailed listing with headings, icons and Git status |
| `la`    | Detailed listing including hidden files              |
| `lt`    | Two-level directory tree                             |

### Shell history

Atuin records commands with contextual information such as their directory, duration and exit status.

The up arrow searches Atuin history for the current directory when `filter_mode_shell_up_key_binding` is set to `directory` in `~/.config/atuin/config.toml`. `Ctrl-R` searches all history.

### File viewing

Use `bat` for syntax-highlighted file output:

```sh
bat README.md
bat package.json
bat --diff src/example.ts
```

The standard `cat` command is left unchanged.

## Private aliases

`aliases.private.zsh` is gitignored.

Copy the example file to create it locally:

```sh
cp aliases.private.zsh.example aliases.private.zsh
```

It is intended for `goto:*` navigation shortcuts and other personal or machine-specific configuration.

## Health check

```sh
zsh:doctor
```

Reports:

- required file and tool availability;
- `goto:*` path validity;
- Zsh syntax errors;
- duplicate `PATH` entries;
- whether the generated README command table is current.

## Repository structure

| File                       | What it holds                                                                                                                 |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `zprofile`                 | Login-shell loader. Sources the shared environment and is symlinked from `~/.zprofile`.                                       |
| `zshrc`                    | Interactive-shell loader. Sources the environment, aliases, hooks and interactive tool integrations.                          |
| `Brewfile`                 | The terminal, font and command-line tools to install with `brew bundle`.                                                      |
| `environment.zsh`          | Shared `PATH` and command environment for interactive and non-interactive login shells, including the cli-style Bash adapter. |
| `starship.toml`            | Starship prompt layout, Git status, package version, command duration and background-job configuration.                       |
| `aliases.agents.zsh`       | Agent setup aliases and the basic Codex, Claude, progress and agents commands.                                                |
| `aliases.config.zsh`       | Colour variables and configuration-editing aliases. Loaded first so shared values are available elsewhere.                    |
| `aliases.discovery.zsh`    | `alias:list`, `alias:find` and `docs:generate` for browsing commands and maintaining this README.                             |
| `aliases.doctor.zsh`       | The `zsh:doctor` health check.                                                                                                |
| `aliases.hcom-core.zsh`    | Shared HCOM launch helpers, role prompts and tag resolution.                                                                  |
| `aliases.hcom-team.zsh`    | Rex team layout and configured HCOM role launchers.                                                                           |
| `aliases.hcom-team-placement.zsh` | Rex team session placement and tab names.                                                                        |
| `aliases.hcom-learn.zsh`   | Source-learning learner and Scout launchers.                                                                                  |
| `aliases.hcom-plan.zsh`    | HCOM plan-review launchers and planning-peer prompts.                                                                         |
| `aliases.hcom-session.zsh` | HCOM agent resolution and stopped-agent session commands.                                                                     |
| `aliases.project.zsh`      | `dev`, `build`, `lint` and `test:*` project commands.                                                                         |
| `aliases.packages.zsh`     | `deps:*` dependency helpers and `package:*` functions for local `@lewishowles/*` development.                                 |
| `aliases.tools.zsh`        | Tool aliases, file listings, repository helpers, SVG optimisation and agent setup commands.                                   |
| `bun-settings.zsh`         | Bun shell completions.                                                                                                        |
| `ghostty.config`           | Ghostty typography, padding, cursor, shell integration, tab behaviour and macOS-specific settings.                            |
| `ignores.fd`               | Shared ignore patterns for file discovery.                                                                                    |
| `hooks/`                   | Zsh hooks, including repository-aware Ghostty tab titles.                                                                     |

## Adding an alias or function

Choose the file that matches the command’s purpose. Add a new `aliases.<topic>.zsh` file when no existing category is appropriate; it will be sourced automatically.

Annotate public commands so they appear in `alias:list`, `alias:find` and this README:

```zsh
# @desc  Short description shown in the command table
# @cat   category-name
# @needs optional-tool-dependency
alias my:command="..."
```

The pre-commit hook regenerates the command table automatically before each commit.

## Commands

Run `team` or `cont:hcom` from inside Rex to put each team in a tab of an existing Rex session. A free launcher tab is used unless another session has the repository's name. Otherwise, a new tab opens in the repository session when one exists, or in the current session. A session is named after the repository only when the team's pane is the only one in it. Each team tab uses a short task name or `Team` when there is no task. The orchestrator takes the left two thirds, with the implementer, reviewer and scout stacked on the right. Continuing the same task focuses its saved tab when every role pane is at a shell prompt. A team without a task follows the same tab placement and refuses if its role tags are already live. When the orchestrator exits, the other three agents stop and all four panes stay open at shell prompts. After changing these shell functions, open a new Rex tab so it loads the new versions.
<!-- commands:start -->

### agent

| Command | Parameters | Description |
| --- | --- | --- |
| `acct1` |  | Run any command under the default Claude/Codex account (e.g. acct1 claude, acct1 team) |
| `acct2` |  | Run any command under the second Claude/Codex account (e.g. acct2 claude, acct2 team) |
| `agents` |  | Open the current AGENTS.md file |
| `claude` |  | Run Claude in auto-mode on the account with more quota headroom |
| `codex` |  | Run Codex on the account with more quota headroom |
| `morning` |  | Start the Claude and Codex usage windows on both accounts |

### agents

| Command | Parameters | Description |
| --- | --- | --- |
| `agents:setup` |  | Set up agent files (Claude + Codex) globally, for both accounts |

### config

| Command | Parameters | Description |
| --- | --- | --- |
| `alias:find` |  | Interactively browse and run annotated commands with fzf |
| `alias:list` |  | List all annotated commands, grouped by category |
| `zsh:doctor` |  | Check zsh config health: files, tools, goto paths, syntax, PATH, docs |
| `zsh:reload` |  | Replace the current shell with a fresh login shell |
| `zshrc` |  | Open .zshrc in the configured editor |

### deps

| Command | Parameters | Description |
| --- | --- | --- |
| `deps:outdated` |  | Report available dependency updates without making changes |
| `deps:refresh` |  | Wipe node_modules and lockfile, then reinstall all dependencies |
| `deps:update` |  | Upgrade all dependencies to latest versions, then install |

### dev

| Command | Parameters | Description |
| --- | --- | --- |
| `build` |  | Build the project for production |
| `check` |  | Run lint, unit tests and build, stopping at the first failure |
| `dev` |  | Run the dev server |
| `lint` |  | Run the linter |
| `xcode:build` |  | Build the current app in Xcode |

### docs

| Command | Parameters | Description |
| --- | --- | --- |
| `docs:generate` |  | Regenerate the command table in README.md from annotations |

### hcom

| Command | Parameters | Description |
| --- | --- | --- |
| `agent:resume` |  | Resume a stopped hcom agent by name (hcom r already replays its stored model/tag/role prompt) |
| `cont:hcom` |  | Continue an hcom team for a task or the next task, with an optional clipboard note; --force relaunches over a busy pane |
| `handoff` |  | Hand over an hcom team from copied messages, optionally for a named task |
| `hi` |  | Start the Implementer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `ho` |  | Start the Orchestrator hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `hr` |  | Start the Reviewer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `hs` |  | Start the Scout hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `implementer` |  | Start the Implementer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `implementer:claude` |  | Start the Claude Implementer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `insights` | <report-path> | Start the complete hcom insights review of a given report file in five Rex panes |
| `insights:claude` | <report-path> | Start a Claude insights-review peer review of a given report file |
| `insights:codex` | <report-path> | Start a Codex insights-review peer review of a given report file |
| `insights:consolidate` | <report-path> | Start a Claude agent that combines both insights reviews of a given report file |
| `learn:claude` |  | Start a Claude source-learning learner and its dedicated Scout |
| `learn:codex` |  | Start a Codex source-learning learner and its dedicated Scout |
| `orchestrator` |  | Start the Orchestrator hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `orchestrator:codex` |  | Start the Codex Orchestrator hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `plan` | [--team <label>] <task-name> | Start the complete hcom plan review of a given task name or path in four Rex panes |
| `plan:claude` | [--team <label>] <task-name> | Start a Claude planning-peer review of a given task name or path |
| `plan:codex` | [--team <label>] <task-name> | Start a Codex planning-peer review of a given task name or path |
| `reviewer` |  | Start the Reviewer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `reviewer:codex` |  | Start the Codex Reviewer hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `scout` |  | Start the Scout hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `scout:claude` |  | Start the Claude Scout hcom role on the account with more quota headroom; --task <id> joins that task's team |
| `team` | [continue\|handover\|handoff] [--task <id>] [--dir <path>] [--message <text>] [--clipboard] [--team <label>] [--yes] | Start an hcom team or quick task, continue or hand over a task, with an optional clipboard note |
| `team-reset` | scout\|implementer\|reviewer\|all | Restart teammates in their Rex panes, switching accounts or agents when usage runs low |
| `team:claude` | [continue\|handover\|handoff] [--task <id>] [--dir <path>] [--message <text>] [--clipboard] [--team <label>] [--yes] | Start a Claude hcom team or quick task, continue or hand over a task, with an optional clipboard note |
| `team:codex` | [continue\|handover\|handoff] [--task <id>] [--dir <path>] [--message <text>] [--clipboard] [--team <label>] [--yes] | Start a Codex hcom team or quick task, continue or hand over a task, with an optional clipboard note |
| `team:done` | --team <label> | Stop a labelled quick team and complete its task |

### node

| Command | Parameters | Description |
| --- | --- | --- |
| `nvm` |  | Manage Node versions through Vite+ using nvm-style commands |

### package

| Command | Parameters | Description |
| --- | --- | --- |
| `package:latest` | <package-name> | Show the latest published npm version of a package |
| `package:link` | <library-name> | Symlink a local @lewishowles package into this project |
| `package:reinstall` | <library-name> | Wipe and reinstall a @lewishowles package from the registry |
| `package:relink` | <library-name> | Unlink then re-link a local @lewishowles package |
| `package:status` | [library-name] | Report the state of @lewishowles dependencies |
| `package:unlink` | <library-name> | Restore a linked @lewishowles package to its registry version |

### port

| Command | Parameters | Description |
| --- | --- | --- |
| `port:find` | <port> | Show the process listening on a TCP port |
| `port:kill` | <port> | Kill the process listening on a TCP port |

### progress

| Command | Parameters | Description |
| --- | --- | --- |
| `chunk` |  | Show details for the given chunk, or the selected next chunk if omitted |
| `chunks` |  | List chunks for the selected next task, or for another task with --task ID |
| `clean` |  | Clean completed tasks and releases |
| `cleanup` |  | Clean up a completed worktree and its idle teammate panes |
| `completed` |  | Complete the given task or chunk, depending on ID format |
| `inbox` |  | Show the progress inbox messages |
| `inbox:add` |  | Add a new message to the progress inbox |
| `progress:check` |  | Summarise progress across all known projects |
| `releases` |  | List all releases for the current project |
| `task` |  | Show details for the given task, or the selected next task if omitted |
| `tasks` |  | List all tasks for the current project |

### repo

| Command | Parameters | Description |
| --- | --- | --- |
| `repo:actions` |  | Open the GitHub actions page for a repo |
| `repo:open` |  | Open the main GitHub page for a repo |
| `repo:root` |  | Jump to the current Git repository root |

### system

| Command | Parameters | Description |
| --- | --- | --- |
| `caches:clean` |  | Clear the developer and app caches that Mole doesn't cover |
| `processes:runaway` |  | Report processes with high average CPU use over a minimum age |
| `processes:watch-install` |  | Install a 15-minute notification watch for runaway processes |
| `processes:watch-uninstall` |  | Remove the runaway-process notification watch |

### test

| Command | Parameters | Description |
| --- | --- | --- |
| `test:e2e` |  | Run all e2e tests headlessly |
| `test:e2e:spec` |  | Run e2e tests matching an optional file path filter |
| `test:e2e:ui` |  | Run e2e tests in interactive UI mode |
| `test:unit` |  | Run unit tests headlessly |
| `test:unit:spec` |  | Run unit tests matching an optional file path filter |
| `test:unit:ui` |  | Run unit tests in browser UI mode |
| `xcode:test` |  | Run Xcode tests, which may include UI tests |

### tools

| Command | Parameters | Description |
| --- | --- | --- |
| `b` |  | Read files with syntax highlighting and no pager |
| `clip` |  | Copy the output of one command (or multiple "if quoted") to clipboard. |
| `fa` |  | Add review feedback |
| `fc` |  | Finish the review and copy the feedback to the clipboard |
| `form` |  | Convert the clipboard form shorthand into finished form code. |
| `la` |  | List all files in long format with Git status and icons |
| `ll` |  | List files in long format with Git status and icons |
| `ls` |  | List files in a compact grid |
| `lt` |  | Show a two-level directory tree with icons |
| `svg` |  | Optimise SVG files in ~/Downloads using SVGO |
| `updates:check` |  | List available global updaters without starting them |
| `updates:run` |  | Update global tools while preserving each updater's interaction |

<!-- commands:end -->
