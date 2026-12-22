#!/usr/bin/env zsh
# Checks role shortcut arguments and quota selection for solo Claude and Codex launches.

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
	source "$repo_root/aliases.hcom-quota.zsh"
	check_solo_launches
}

# Checks that each shortcut sends every argument in order, including spaces.
check_role_shortcuts() {
	# File recording the arguments sent to agent-team.
	export AGENT_TEAM_FIXTURE_CALLS="$fixture_dir/agent-team-calls"

	# One argument per line keeps spaces inside an argument visible.
	cat > "$fixture_dir/bin/agent-team" <<'STUB'
#!/usr/bin/env zsh
printf '%s\n' "$@" >> "$AGENT_TEAM_FIXTURE_CALLS"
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

# Checks that each solo launcher requests its provider and uses the selected account.
check_solo_launches() (
	# File recording quota requests and launches in order.
	export HCOM_FIXTURE_SOLO_CALLS="$fixture_dir/solo-calls"

	cat > "$fixture_dir/bin/codex" <<'STUB'
#!/usr/bin/env zsh
print -r -- "codex ${CODEX_HOME:-} $*" >> "$HCOM_FIXTURE_SOLO_CALLS"
STUB
	cat > "$fixture_dir/bin/claude" <<'STUB'
#!/usr/bin/env zsh
print -r -- "claude ${CLAUDE_CONFIG_DIR:-} $*" >> "$HCOM_FIXTURE_SOLO_CALLS"
STUB
	chmod +x "$fixture_dir/bin/codex" "$fixture_dir/bin/claude"

	# Records each solo launcher quota request and selects its second account.
	#
	# @param  {string}  command_name
	#     The solo launcher requesting an account.
	# @param  {string}  provider
	#     The provider whose quota the launcher requests.
	_hcom_quota_allocate() {
		print -r -- "$1 $2" >> "$HCOM_FIXTURE_SOLO_CALLS"
		print -r -- '2 1 0'
	}

	unset CODEX_HOME CLAUDE_CONFIG_DIR HCOM_ACCOUNT
	codex --fixture-codex || fail 'Codex solo fixture launch failed'
	claude --fixture-claude || fail 'Claude solo fixture launch failed'

	# Expected quota requests and stubbed launches for the second account.
	local expected_solo_calls="$(printf '%s\n' \
		'codex codex' "codex $HOME/.codex-2 --fixture-codex" \
		'claude claude' "claude $HOME/.claude-2 --permission-mode auto --fixture-claude")"
	[[ "$(<"$HCOM_FIXTURE_SOLO_CALLS")" == "$expected_solo_calls" ]] || fail 'solo launchers lost the quota provider or second account'
)

# Prints the behaviour that failed and stops the test.
#
# @param  {string}  message
#     Behaviour that failed.
fail() {
	print -u2 -- "FAIL: $1"
	exit 1
}

main "$@"
print -- 'PASS: role shortcut arguments and solo launch accounts'
