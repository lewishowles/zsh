# Basic agent CLI aliases and Agents-repo setup shortcuts.

# Keep Claude Code in the normal terminal buffer for native selection and scrollback.
export CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN=1

export VISUAL="zed --wait"
export EDITOR="$VISUAL"

# @desc  Run Codex on the account chosen by agent-team
# @cat   agent
# @needs agent-team
#
# A non-empty CODEX_HOME takes precedence over the choice from agent-team.
# If agent-team cannot choose an account, Codex starts on the default account with a warning.
#
# @param  {string}  arguments
#     Optional arguments forwarded to Codex.
codex() {
	if [[ -n "${CODEX_HOME:-}" ]]; then
		command codex "$@"
		return
	fi

	# Home folder of the chosen account, or empty if agent-team could not choose one.
	local account_directory
	account_directory="$(agent_team_account_directory codex)"

	if [[ -n "$account_directory" && "$account_directory" != "$HOME/.codex" ]]; then
		CODEX_HOME="$account_directory" command codex "$@"
	else
		command codex "$@"
	fi
}
# @desc  Run Claude in auto permission mode on the account chosen by agent-team
# @cat   agent
# @needs agent-team
#
# A non-empty CLAUDE_CONFIG_DIR takes precedence over the choice from agent-team.
# If agent-team cannot choose an account, Claude starts on the default account with a warning.
#
# CLAUDE_CONFIG_DIR is set even when the choice is ~/.claude. Without it, Claude keeps its
# state in ~/.claude.json instead of the ~/.claude/.claude.json file that acct1 uses.
#
# @param  {string}  arguments
#     Optional arguments forwarded to Claude.
claude() {
	if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
		command claude --permission-mode auto "$@"
		return
	fi

	# Home folder of the chosen account, or empty if agent-team could not choose one.
	local account_directory
	account_directory="$(agent_team_account_directory claude)"

	if [[ -n "$account_directory" ]]; then
		CLAUDE_CONFIG_DIR="$account_directory" command claude --permission-mode auto "$@"
	else
		command claude --permission-mode auto "$@"
	fi
}

# Prints the home folder of the account chosen by agent-team.
# Warns on standard error if agent-team cannot supply a home folder.
# The name has no leading underscore because Claude's copy of the shell leaves
# out functions that start with one, while keeping `claude` and `codex`.
#
# @param  {string}  agent
#     The agent to choose an account for, either claude or codex.
agent_team_account_directory() {
	# Agent name used in the account request and the warning.
	local agent="$1"
	# Home folder returned by agent-team.
	local account_directory

	if ! account_directory="$(command agent-team account "$agent")" || [[ -z "$account_directory" ]]; then
		printf '%s: Could not choose an account with agent-team. Using the default account.\n' "$agent" >&2
		return 0
	fi

	print -r -- "$account_directory"
}
# @desc  Run any command under the second Claude/Codex account (e.g. acct2 claude, acct2 orchestrator)
# @cat   agent
acct2() {
	# "$@" bypasses alias expansion (aliases only expand in command
	# position while a line is parsed), so any short alias passed here
	# would otherwise silently fall through or drop its flags.
	# Expand one level of alias manually before dispatching.
	local head="$1"
	shift
	if (( ${+aliases[$head]} )); then
		local -a expanded
		expanded=("${(z)aliases[$head]}")
		set -- "${expanded[@]}" "$@"
	else
		set -- "$head" "$@"
	fi

	CLAUDE_CONFIG_DIR="$HOME/.claude-2" CODEX_HOME="$HOME/.codex-2" "$@"
}

# @desc  Run any command under the default Claude/Codex account (e.g. acct1 claude, acct1 orchestrator)
# @cat   agent
#
# Setting the default account's home folders lets the launchers skip account selection.
acct1() {
	# Expand one level of alias by hand, for the same reason as acct2.
	local head="$1"
	shift
	if (( ${+aliases[$head]} )); then
		local -a expanded
		expanded=("${(z)aliases[$head]}")
		set -- "${expanded[@]}" "$@"
	else
		set -- "$head" "$@"
	fi

	CLAUDE_CONFIG_DIR="$HOME/.claude" CODEX_HOME="$HOME/.codex" "$@"
}

# @desc  Start the Claude and Codex usage windows on both accounts
# @cat   agent
# @needs gtimeout
#
# Sends "good morning" to Claude and Codex on both accounts at the same time, so each
# account's 5-hour usage window starts now. Prints one success or failure line per account
# and tool, and returns non-zero if any of them failed.
#
# A call that takes longer than two minutes is stopped and reported as timed out. Pressing
# Ctrl-C stops every call that is still running.
morning() {
	if ! command -v gtimeout >/dev/null 2>&1; then
		printf 'morning: gtimeout is required (install Homebrew coreutils).\n' >&2
		return 1
	fi

	# gtimeout can only run programs, not shell functions, so each call starts a fresh zsh
	# that loads this file to get acct1, acct2 and the claude and codex wrappers.
	local source_file="$ZSH_CONFIG_ROOT/aliases.agents.zsh"
	local result_dir  # Temporary directory holding each call's error output.
	result_dir="$(mktemp -d)" || return 1
	local -a account_names=(acct1 acct1 acct2 acct2)  # The account for each call.
	local -a tool_names=(claude codex claude codex)  # The tool for each call.
	local -a process_ids  # Calls still running, which are stopped if morning exits early.
	local -a exit_codes  # The exit code of each call.
	local -i index  # The call being started, waited for, or reported.
	local -i failed=0  # 1 when any call failed.
	# The last non-empty line of a failed call's error output. Codex prints a banner there
	# first, so the error comes last.
	local error_line

	# Turning off job control keeps the "[1] 12345" and "done" job notices out of the output.
	setopt localoptions localtraps nomonitor
	trap 'return 130' INT TERM

	{
		for index in {1..4}; do
			if [[ "$tool_names[index]" == claude ]]; then
				gtimeout --kill-after=10s 120s zsh -fc 'source "$1"; shift; "$@"' morning "$source_file" \
					"$account_names[index]" claude -p 'good morning. Reply briefly without using tools.' --model haiku \
					>/dev/null 2>"$result_dir/$index.err" &
			else
				gtimeout --kill-after=10s 120s zsh -fc 'source "$1"; shift; "$@"' morning "$source_file" \
					"$account_names[index]" codex exec --model gpt-6-luna \
					--skip-git-repo-check --sandbox read-only \
					'good morning. Reply briefly without using tools.' \
					>/dev/null 2>"$result_dir/$index.err" &
			fi
			process_ids[index]="$!"
		done

		for index in {1..4}; do
			wait "$process_ids[index]"
			exit_codes[index]=$?

			# A finished call's process ID can be reused by an unrelated process, so the
			# cleanup must not signal it.
			process_ids[index]=
		done

		for index in {1..4}; do
			if (( exit_codes[index] == 0 )); then
				printf '%s %s: success\n' "$account_names[index]" "$tool_names[index]"
				continue
			fi

			failed=1
			# gtimeout exits 124 when it stops a call and 137 when it has to kill one.
			if (( exit_codes[index] == 124 || exit_codes[index] == 137 )); then
				printf '%s %s: failed (timed out)\n' "$account_names[index]" "$tool_names[index]"
				continue
			fi

			error_line="$(grep -v '^[[:space:]]*$' "$result_dir/$index.err" | tail -n 1)"
			if [[ -n "$error_line" ]]; then
				printf '%s %s: failed (exit %s: %s)\n' "$account_names[index]" "$tool_names[index]" "$exit_codes[index]" "$error_line"
			else
				printf '%s %s: failed (exit %s)\n' "$account_names[index]" "$tool_names[index]" "$exit_codes[index]"
			fi
		done

		return "$failed"
	} always {
		kill $process_ids 2>/dev/null
		wait $process_ids 2>/dev/null
		rm -rf -- "$result_dir"
	}
}
# @desc  Open the current AGENTS.md file
# @cat   agent
alias agents="zed AGENTS.md"

# @desc  Set up agent files (Claude + Codex) globally, for both accounts
# @cat   agents
agents:setup() {
	"$HOME/Dev/Repositories/Configuration/Agents/scripts/setup.sh" --both "$@"
	"$HOME/Dev/Repositories/Configuration/Agents/scripts/setup.sh" --both \
		--claude-dir "$HOME/.claude-2" --codex-dir "$HOME/.codex-2" "$@"
}
