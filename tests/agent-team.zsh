#!/usr/bin/env zsh
# Checks role shortcut arguments and account choice for plain Claude and Codex launches.

setopt errexit nounset pipefail

# Repository containing the shell shortcuts under test.
repo_root="${0:A:h:h}"
# Temporary command stubs and their recorded arguments.
fixture_dir="$(mktemp -d /tmp/agent-team-tests.XXXXXX)"
trap 'trash "$fixture_dir"' EXIT

# Runs the launch checks with command stubs in an isolated folder.
main() {
	mkdir -p "$fixture_dir/bin"
	export PATH="$fixture_dir/bin:$PATH"

	source "$repo_root/aliases.agent-team.zsh"
	check_role_shortcuts

	source "$repo_root/aliases.agents.zsh"
	check_launch_accounts
}

# Checks that each shortcut sends every argument in order, including spaces.
check_role_shortcuts() {
	# File recording the arguments sent to agent-team.
	export AGENT_TEAM_FIXTURE_CALLS="$fixture_dir/agent-team-calls"

	# One argument per line keeps spaces inside an argument visible.
	cat > "$fixture_dir/bin/agent-team" <<'STUB'
#!/usr/bin/env zsh
printf '%s\n' "$@" >> "$AGENT_TEAM_FIXTURE_CALLS"

if [[ "$1" == account ]]; then
	case "$AGENT_TEAM_FIXTURE_CHOICE" in
		second) print -r -- "$HOME/.$2-2" ;;
		default) print -r -- "$HOME/.$2" ;;
		failure)
			print -u2 -r -- 'Account lookup failed.'
			exit 1
			;;
		empty) exit 0 ;;
	esac
fi
STUB
	chmod +x "$fixture_dir/bin/agent-team"

	# Folder argument containing spaces.
	local project_folder="$fixture_dir/project folder"
	# Message option containing spaces.
	local message='Review this change'

	assert_shortcut orchestrator "$project_folder" --message "$message" -- role orchestrator "$project_folder" --message "$message"
	assert_shortcut orchestrator:codex --task tsk_A_B --message "$message" -- role orchestrator --agent codex --task tsk_A_B --message "$message"
	assert_shortcut implementer "$project_folder" --message "$message" -- role implementer "$project_folder" --message "$message"
	assert_shortcut implementer:claude --task tsk_A_B --message "$message" -- role implementer --agent claude --task tsk_A_B --message "$message"
	assert_shortcut reviewer "$project_folder" --message "$message" -- role reviewer "$project_folder" --message "$message"
	assert_shortcut reviewer:codex --task tsk_A_B --message "$message" -- role reviewer --agent codex --task tsk_A_B --message "$message"
	assert_shortcut scout "$project_folder" --message "$message" -- role scout "$project_folder" --message "$message"
	assert_shortcut scout:claude --task tsk_A_B --message "$message" -- role scout --agent claude --task tsk_A_B --message "$message"
}

# Runs one shortcut and compares the arguments captured by the agent-team stub.
#
# @param  {string}  shortcut
#     Shell shortcut to invoke.
# @param  {string}  ...
#     Shortcut arguments, followed by -- and the expected agent-team arguments.
assert_shortcut() {
	# Shortcut under test, used in failure messages.
	local shortcut="$1"
	shift
	# Arguments to pass to the shortcut.
	local -a shortcut_args=()

	while [[ "$1" != -- ]]; do
		shortcut_args+=("$1")
		shift
	done
	shift

	# Expected agent-team arguments, recorded one per line.
	local expected_calls="$(printf '%s\n' "$@")"

	: > "$AGENT_TEAM_FIXTURE_CALLS"
	"$shortcut" "${shortcut_args[@]}" || fail "$shortcut did not call agent-team successfully"
	[[ "$(<"$AGENT_TEAM_FIXTURE_CALLS")" == "$expected_calls" ]] || fail "$shortcut changed the arguments sent to agent-team"
}

# Checks account choice, fallback and explicit home folders for both launchers.
check_launch_accounts() (
	cat > "$fixture_dir/bin/codex" <<'STUB'
#!/usr/bin/env zsh
printf '%s\n' "${CODEX_HOME-<unset>}" "$@"
STUB
	cat > "$fixture_dir/bin/claude" <<'STUB'
#!/usr/bin/env zsh
printf '%s\n' "${CLAUDE_CONFIG_DIR-<unset>}" "$@"
STUB
	chmod +x "$fixture_dir/bin/codex" "$fixture_dir/bin/claude"

	# Agent to launch and home variable that its stub reads.
	local agent home_variable
	# Account request and fallback warning expected for the current agent.
	local account_call fallback_warning
	# Home folder the agent should see when agent-team chooses the default account.
	local default_home
	# Result the agent-team stub returns for an account request.
	export AGENT_TEAM_FIXTURE_CHOICE

	for agent home_variable in codex CODEX_HOME claude CLAUDE_CONFIG_DIR; do
		account_call=$'account\n'"$agent"
		fallback_warning="$agent: Could not choose an account with agent-team. Using the default account."

		# Only Claude needs its home folder set for the default account.
		default_home='<unset>'
		if [[ "$agent" == claude ]]; then
			default_home="$HOME/.claude"
		fi

		unset "$home_variable"
		AGENT_TEAM_FIXTURE_CHOICE=second
		assert_launch_account "$agent" "$HOME/.$agent-2" "$account_call" ''

		unset "$home_variable"
		AGENT_TEAM_FIXTURE_CHOICE=default
		assert_launch_account "$agent" "$default_home" "$account_call" ''

		unset "$home_variable"
		AGENT_TEAM_FIXTURE_CHOICE=failure
		assert_launch_account "$agent" '<unset>' "$account_call" $'Account lookup failed.\n'"$fallback_warning"

		AGENT_TEAM_FIXTURE_CHOICE=empty
		assert_launch_account "$agent" '<unset>' "$account_call" "$fallback_warning"

		export "$home_variable=$fixture_dir/custom home"
		assert_launch_account "$agent" "$fixture_dir/custom home" '' ''
	done
)

# Checks the home and arguments seen by the launcher stub, the account request and standard error.
#
# @param  {string}  agent
#     Shell launcher to invoke.
# @param  {string}  expected_home
#     Home folder the launched agent should see, or <unset>.
# @param  {string}  expected_call
#     Arguments expected by agent-team, one per line, or empty if bypassed.
# @param  {string}  expected_error
#     Expected standard error, or empty for a quiet launch.
assert_launch_account() {
	# Identifies the agent and account choice in any failure.
	local launch_case="$1 with account choice ${AGENT_TEAM_FIXTURE_CHOICE} (expected home $2)"
	# Home variable and arguments expected from the launcher stub.
	local expected_output="$2"
	# Output from the launcher stub and the file holding standard error.
	local launch_output error_file="$fixture_dir/launch-error"

	if [[ "$1" == claude ]]; then
		expected_output+=$'\n--permission-mode\nauto'
	fi
	expected_output+=$'\n--fixture-argument'

	: > "$AGENT_TEAM_FIXTURE_CALLS"
	launch_output="$("$1" --fixture-argument 2> "$error_file")" || fail "$launch_case did not launch"
	[[ "$launch_output" == "$expected_output" ]] || fail "$launch_case used the wrong home or arguments"
	[[ "$(<"$AGENT_TEAM_FIXTURE_CALLS")" == "$3" ]] || fail "$launch_case made an unexpected account request"
	[[ "$(<"$error_file")" == "$4" ]] || fail "$launch_case produced unexpected standard error"
}

# Prints the behaviour that failed and stops the test.
#
# @param  {string}  message
#     Behaviour that failed.
fail() {
	print -u2 -- "FAIL: $1"
	exit 1
}

main "$@"
print -- 'PASS: role shortcut arguments and launch accounts'
