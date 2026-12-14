#!/usr/bin/env zsh
# Checks role launch, workflow panes, team reset, and progress cleanup.

setopt errexit nounset pipefail

# Keep inherited team settings from affecting this fixture.
unset HCOM_TEAM_LABEL HCOM_TEAM_PROJECT_TAG

repo_root="${0:A:h:h}"  # Repository containing the alias files under test.
fixture_dir="$(mktemp -d)"  # Isolated command stubs and agent-list data.
trap 'rm -rf "$fixture_dir"' EXIT
mkdir -p "$fixture_dir/bin" "$fixture_dir/Agents" "$fixture_dir/project" "$fixture_dir/worktree-state" "$fixture_dir/tsk_A__B" "$fixture_dir/tsk_a_B" "$fixture_dir/tsk_A_-B" "$fixture_dir/tsk_parked"

# Fails with a focused assertion message.
#
# @param  {string}  message
#     Contract that failed.
fail() {
	print -u2 -- "FAIL: $1"
	exit 1
}

# Skips real waits and records requested delays when HCOM_FIXTURE_SLEEP_CALLS is set.
#
# @param  {number}  seconds
#     The requested delay, recorded when the fixture has a sleep log.
sleep() {
	if [[ -n "${HCOM_FIXTURE_SLEEP_CALLS:-}" ]]; then
		print -r -- "$1" >> "$HCOM_FIXTURE_SLEEP_CALLS"
	fi
}

# Supplies task records and active-task IDs without consulting the real project.
cat > "$fixture_dir/bin/progress" <<'STUB'
#!/usr/bin/env zsh
if [[ "$1" == worktree && "$2" == cleanup ]]; then
	print -r -- "$*" >> "$HCOM_FIXTURE_CLEANUP_CALLS"
	[[ "${HCOM_FIXTURE_CLEANUP_FAIL:-0}" == 1 ]] && exit 1
	print -r -- 'Worktree cleaned'
	exit 0
fi
if [[ "$1" == task && "$2" == list && "$3" == --all && "$4" == --json ]]; then
	print -r -- '{"ok":true,"data":{"items":[]}}'
	exit 0
fi
if [[ "$1" == task && "$2" == list && "$3" == --status && "$4" == in-progress && "$5" == --all && "$6" == --json ]]; then
	print -r -- '{"ok":true,"data":{"items":[{"id":"tsk_A_B","title":"First task","status":"in-progress","position":3},{"id":"tsk_a_B","title":"Other task","status":"in-progress","position":1}]}}'
	exit 0
fi
if [[ "$1" == worktree && ( "$2" == get || "$2" == ensure ) && "$4" == --json ]]; then
	print -r -- "$2 $3" >> "$HCOM_FIXTURE_WORKTREE_CALLS"
	worktree_key="${3//A/A_}"  # Keeps task IDs that differ only in letter case apart on macOS, where folder names ignore case.
	worktree_state="$HCOM_FIXTURE_WORKTREE_STATE_DIR/$worktree_key"  # Recorded checkout for this task only.
	worktree_path="$HCOM_FIXTURE_WORKTREE_ROOT/$worktree_key"  # Managed checkout path for this task only.
	if [[ "$2" == get && ! -f "$worktree_state" ]]; then
		print -r -- '{"ok":false,"error":{"code":"not-found","message":"no managed checkout"}}'
		exit 1
	fi
	if [[ "$2" == ensure ]]; then
		print -r -- "$worktree_path" > "$worktree_state"
	fi
	print -r -- "{\"ok\":true,\"data\":{\"task_id\":\"$3\",\"path\":\"$(<"$worktree_state")\"}}"
	exit 0
fi
[[ "$1" == task && "$2" == get && "$4" == --json ]] || exit 1
[[ "$3" == tsk_parked ]] && print -r -- "$3" >> "$HCOM_FIXTURE_PARKED_GET_CALLS"
task_status=ready
task_title='Selected task'  # Title the preview shows for the named task.
task_chunks='[]'  # Chunk records returned with the task, as JSON.
task_overview='Choose the next fixture task.'  # Purpose shown above the chunk list.
task_done_when='["The fixture work is complete."]'  # Completion criterion shown in the launch prompt.
task_files='["aliases.hcom-team.zsh","tests/hcom-team-task.zsh"]'  # Files assigned to the fixture task.
case "$3" in
	tsk_A_B) task_slug=continue-parallel-task-teams ;;
	tsk_a_B) task_slug=another-task; task_status=in-progress; task_title='Other task'; task_overview='Finish the fixture work in order.'; task_chunks='[{"id":"chk_pending","title":"Pending chunk","status":"pending","position":3,"description":"Finish the prompt tests.","review_question":"Do the tests cover the prompt?"},{"id":"chk_skipped","title":"Skipped chunk","status":"skipped","position":4,"description":"Do not print skipped details.","review_question":"Do not print this either?"},{"id":"chk_active","title":"Active chunk","status":"active","position":2,"description":"Print the record.","review_question":"Can the team act from it?"},{"id":"chk_done","title":"Finished chunk","status":"done","position":1,"description":"Keep this off the prompt.","review_question":"Keep this off the prompt?"}]' ;;
	tsk_A-B) task_slug=third-task ;;
	tsk_ready_two) task_slug=second-ready-task ;;
	tsk_team_b) task_slug=other-task ;;
	tsk_legacy) task_slug=older-task ;;
	tsk_bad_slug) task_slug='Bad_Task' ;;
	tsk_blocked) task_slug=blocked-task; task_status=blocked ;;
	tsk_parked) task_slug=parked-task; task_status=parked ;;
	tsk_needs_decision) task_slug=decision-task; task_status=needs-decision ;;
	tsk_done) task_slug=finished-task; task_status=done ;;
	*) print -r -- '{"ok":false}'; exit 1 ;;
esac
print -r -- "{\"ok\":true,\"data\":{\"id\":\"$3\",\"title\":\"$task_title\",\"slug\":\"$task_slug\",\"status\":\"$task_status\",\"overview\":\"$task_overview\",\"done_when\":$task_done_when,\"files\":$task_files,\"updated_at\":\"2026-10-19T10:00:00.123456+00:00\",\"chunks\":$task_chunks,\"project\":{\"name\":\"Fixture\",\"slug\":\"${HCOM_FIXTURE_PROJECT_SLUG:-zsh-config}\"}}}"
STUB

# Resolves the main checkout, reports controlled changes, and logs Git status calls.
cat > "$fixture_dir/bin/git" <<'STUB'
#!/usr/bin/env zsh
if [[ "$1" == -C && "$3" == rev-parse && "$4" == --path-format=absolute && "$5" == --git-common-dir ]]; then
	[[ "${HCOM_FIXTURE_GIT_LOOKUP_FAIL:-0}" == 1 ]] && exit 1
	print -r -- "${HCOM_FIXTURE_GIT_COMMON_DIR:-$HCOM_FIXTURE_MAIN_CHECKOUT/.git}"
	exit 0
fi
if [[ "$1" == -C && "$3" == rev-parse && "$4" == --show-toplevel ]]; then
	if [[ "$2" == "$HCOM_FIXTURE_MAIN_CHECKOUT" || "$2" == "$HCOM_FIXTURE_MAIN_CHECKOUT/"* ]]; then
		print -r -- "$HCOM_FIXTURE_MAIN_CHECKOUT"
	else
		print -r -- "$2"
	fi
	exit 0
fi
[[ "$1" == -C && "$3" == status && ( "$4" == --short || "$4" == --porcelain ) ]] || exit 1
print -r -- "$2 $4" >> "$HCOM_FIXTURE_GIT_CALLS"
if [[ "${HCOM_FIXTURE_GIT_DIRTY:-0}" == 1 ]]; then
	print -r -- ' M fixture-file'
fi
STUB

# Supplies only the fixture's live HCOM agent records.
cat > "$fixture_dir/bin/hcom" <<'STUB'
#!/usr/bin/env zsh
[[ "$1" == list && "$2" == --json ]] || exit 1
[[ "${HCOM_FIXTURE_AGENTS_FAIL:-0}" != 1 ]] || exit 1
if [[ -n "${HCOM_FIXTURE_AGENTS_SEQUENCE:-}" ]]; then
	call_count="$(<"$HCOM_FIXTURE_AGENTS_CALLS")"
	(( call_count++ ))
	print -r -- "$call_count" > "$HCOM_FIXTURE_AGENTS_CALLS"
	line="$(sed -n "${call_count}p" "$HCOM_FIXTURE_AGENTS_SEQUENCE")"
	[[ -n "$line" ]] || line="$(tail -n 1 "$HCOM_FIXTURE_AGENTS_SEQUENCE")"
	print -r -- "$line"
	exit 0
fi
if [[ "${HCOM_FIXTURE_RESET_READY:-0}" == 1 ]]; then
	agents=()
	if grep -Eq '^send-key .*block:(a-|b-)?scout enter$' "$HCOM_FIXTURE_REX_CALLS"; then
		agents+=('{"name":"ready-scout","tag":"saved-scout","status":"listening","directory":"/saved/checkout"}')
	fi
	if grep -Eq '^send-key .*block:(a-|b-)?reviewer enter$' "$HCOM_FIXTURE_REX_CALLS"; then
		agents+=('{"name":"ready-reviewer","tag":"saved-reviewer","status":"active","directory":"/saved/checkout"}')
	fi
	if grep -Eq '^send-key .*block:(a-|b-)?implementer enter$' "$HCOM_FIXTURE_REX_CALLS"; then
		agents+=('{"name":"ready-implementer","tag":"saved-implementer","status":"blocked","directory":"/saved/checkout"}')
	fi
	print -r -- "[${(j:,:)agents}]"
	exit 0
fi
cat "$HCOM_FIXTURE_AGENTS"
STUB

# Records Rex calls and answers tab creation and pane splits with fixture IDs.
cat > "$fixture_dir/bin/rex" <<'STUB'
#!/usr/bin/env zsh
print -r -- "$*" >> "$HCOM_FIXTURE_REX_CALLS"
case "$1" in
	ls)
		if [[ -n "${HCOM_FIXTURE_REX_SESSIONS:-}" ]]; then
			print -r -- "$HCOM_FIXTURE_REX_SESSIONS"
		else
			print -r -- '{"sessions":[]}'
		fi
		;;
	window)
		if [[ "$2" == new ]]; then
			print -r -- '{"window_id":"window:new","block_ids":["block:new"]}'
		elif [[ "$2" == ls ]]; then
			if [[ -n "${HCOM_FIXTURE_REX_WINDOWS:-}" ]]; then
				print -r -- "$HCOM_FIXTURE_REX_WINDOWS"
			else
				print -r -- '{"windows":[]}'
			fi
		fi
		;;
	block)
		case "$2" in
			ls)
				if [[ -n "${HCOM_FIXTURE_REX_BLOCKS:-}" ]]; then
					print -r -- "$HCOM_FIXTURE_REX_BLOCKS"
				else
					print -r -- '{"blocks":[{"block_id":"block:orchestrator","label":"orchestrator"},{"block_id":"block:implementer","label":"implementer"},{"block_id":"block:reviewer","label":"reviewer"},{"block_id":"block:scout","label":"scout"}]}'
				fi
				;;
			call)
				if [[ -n "${HCOM_FIXTURE_REX_PROCESS_ERROR_BLOCK:-}" && "$*" == *"$HCOM_FIXTURE_REX_PROCESS_ERROR_BLOCK"* ]]; then
					exit 1
				fi
				if [[ -n "${HCOM_FIXTURE_REX_BUSY_BLOCK:-}" && "$*" == *"$HCOM_FIXTURE_REX_BUSY_BLOCK"* ]]; then
					print -r -- '{"child":{"pid":200},"foreground":{"name":"login"}}'
				else
					print -r -- '{"child":{"pid":100},"foreground":{"name":"login"}}'
				fi
				;;
			close)
				if [[ -n "${HCOM_FIXTURE_REX_CLOSE_ERROR_BLOCK:-}" && "$*" == *"$HCOM_FIXTURE_REX_CLOSE_ERROR_BLOCK"* ]]; then
					exit 1
				fi
				;;
		esac
		;;
	split)
		[[ "${HCOM_FIXTURE_REX_SPLIT_FAIL:-0}" == 1 ]] && exit 1
		[[ -n "${HCOM_FIXTURE_REX_SPLIT_FAIL_LABEL:-}" && "$*" == *"--label $HCOM_FIXTURE_REX_SPLIT_FAIL_LABEL"* ]] && exit 1
		case "$*" in
			*'--label implementer'*) print -r -- '{"block_ids":["block:implementer"]}' ;;
			*'--label reviewer'*) print -r -- '{"block_ids":["block:reviewer"]}' ;;
			*'--label scout'*) print -r -- '{"block_ids":["block:scout"]}' ;;
			*'--label plan-codex'*) print -r -- '{"block_ids":["block:plan-codex"]}' ;;
			*'--label plan-scout-claude'*) print -r -- '{"block_ids":["block:plan-scout-claude"]}' ;;
			*'--label plan-scout-codex'*) print -r -- '{"block_ids":["block:plan-scout-codex"]}' ;;
			*'--label insights-consolidator'*) print -r -- '{"block_ids":["block:insights-consolidator"]}' ;;
			*'--label insights-codex'*) print -r -- '{"block_ids":["block:insights-codex"]}' ;;
			*'--label insights-scout-claude'*) print -r -- '{"block_ids":["block:insights-scout-claude"]}' ;;
			*'--label insights-scout-codex'*) print -r -- '{"block_ids":["block:insights-scout-codex"]}' ;;
		esac
		;;
	send)
		if [[ -n "${HCOM_FIXTURE_REX_SEND_ERROR_BLOCK:-}" && "$*" == *"$HCOM_FIXTURE_REX_SEND_ERROR_BLOCK"* ]]; then
			exit 1
		fi
		;;
esac
STUB
# Reports process states for an idle pane tree (100 -> 101 -> 102) and an agent pane tree (200 -> 201 -> 202).
cat > "$fixture_dir/bin/ps" <<'STUB'
#!/usr/bin/env zsh
[[ "$1" == -p && "$3" == -o && "$4" == 'stat=' && "$5" == -o && "$6" == 'comm=' ]] || exit 1
case "$2" in
	100|200) print -r -- 'Ss /usr/bin/login' ;;
	101|201) print -r -- 'Ss lig' ;;
	102) print -r -- 'Ss+ /bin/zsh' ;;
	202) print -r -- 'Ss /bin/zsh' ;;
	*) exit 1 ;;
esac
STUB
# Links each fixture process to its single child, so the walk passes login and lig.
cat > "$fixture_dir/bin/pgrep" <<'STUB'
#!/usr/bin/env zsh
[[ "$1" == -P ]] || exit 1
case "$2" in
	100) print -r -- 101 ;;
	101) print -r -- 102 ;;
	200) print -r -- 201 ;;
	201) print -r -- 202 ;;
	*) exit 1 ;;
esac
STUB
chmod +x "$fixture_dir/bin/progress" "$fixture_dir/bin/hcom" "$fixture_dir/bin/git" "$fixture_dir/bin/rex" "$fixture_dir/bin/ps" "$fixture_dir/bin/pgrep"
export PATH="$fixture_dir/bin:$PATH"
export HCOM_FIXTURE_AGENTS="$fixture_dir/agents.json"
export HCOM_FIXTURE_WORKTREE_CALLS="$fixture_dir/worktree-calls"
export HCOM_FIXTURE_GIT_CALLS="$fixture_dir/git-calls"
export HCOM_FIXTURE_MAIN_CHECKOUT="$fixture_dir/Agents"
export HCOM_FIXTURE_PARKED_GET_CALLS="$fixture_dir/parked-get-calls"
export HCOM_FIXTURE_WORKTREE_STATE_DIR="$fixture_dir/worktree-state"
export HCOM_FIXTURE_WORKTREE_ROOT="$fixture_dir"
export HCOM_FIXTURE_REX_CALLS="$fixture_dir/rex-calls"
export HCOM_FIXTURE_CLEANUP_CALLS="$fixture_dir/cleanup-calls"
export XDG_STATE_HOME="$fixture_dir/state"
export HCOM_FIXTURE_GIT_DIRTY=0
export ZSH_CONFIG_ROOT="$repo_root"
export REX_SESSION=fixture-origin-session
print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"

source "$repo_root/aliases.hcom-core.zsh"
source "$repo_root/aliases.hcom-workflow.zsh"
source "$repo_root/aliases.hcom-team-placement.zsh"
source "$repo_root/aliases.hcom-team.zsh"
source "$repo_root/aliases.progress.zsh"

source "$repo_root/aliases.hcom-roles.zsh"
source "$repo_root/aliases.hcom-learn.zsh"
source "$repo_root/aliases.hcom-session.zsh"

# The retained workflows load reset and cleanup without the removed launchers.
HCOM_FIXTURE_REPO_ROOT="$repo_root" zsh <<'RETAINED'
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-core.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-quota.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-workflow.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team-placement.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.progress.zsh"
(( $+functions[team-reset] && $+functions[_hcom_team_cleanup_task] )) || exit 1
(( ! $+functions[team] && ! $+functions[team:codex] && ! $+functions[team:claude] && ! $+functions[team:done] && ! $+functions[cont:hcom] && ! $+functions[handoff] && ! $+functions[ho] && ! $+functions[hr] && ! $+functions[hi] && ! $+functions[hs] )) || exit 1
unset REX_SESSION
team-reset scout 2> /dev/null && exit 1
_hcom_team_cleanup_task tsk_without_record || exit 1
RETAINED
[[ "$?" == 0 ]] || fail 'retained workflow loading, reset refusal, or cleanup without a record changed'

# A login and lig wrapper lead to a shell whose terminal state decides idleness.
_hcom_team_pane_is_idle '{"child":{"pid":100},"foreground":{"name":"login"}}' || fail 'idle shell behind login and lig was missed'
if _hcom_team_pane_is_idle '{"child":{"pid":200},"foreground":{"name":"login"}}'; then
	fail 'agent pane shell was accepted as idle'
fi
if _hcom_team_pane_is_idle '{"child":{"pid":999},"foreground":{"name":"login"}}'; then
	fail 'missing process tree was accepted as idle'
fi

# Checks that a launcher rejects the call with status 1 and exactly this
# uncoloured error after a blank line. Stderr is redirected to a file.
#
# @param  {string}  expected
#     The error text that should follow the leading blank line.
# @param  {string}  ...
#     The launcher call and arguments that should be rejected.
assert_command_error() {
	local expected="$1"  # The uncoloured launcher error to check.
	local exit_code  # Status returned by the rejected call.
	shift

	if "$@" 2>"$error_file"; then
		fail "launcher accepted an invalid call: $expected"
	else
		exit_code=$?
	fi

	[[ "$exit_code" == 1 ]] || fail "launcher error returned status $exit_code instead of 1: $expected"
	[[ "$(<"$error_file")" == $'\n'"$expected" ]] || fail "launcher error changed: $expected"
}

error_file="$fixture_dir/error"  # Captured error output for the exact-text checks below.
_hcom_read_task_team scout "$fixture_dir/project" tsk_A_B || fail 'task address derives'
project_tag="${reply[1]}"  # Stable main checkout folder tag for comparisons.
team_label="${reply[2]}"  # Readable task slug for stop targeting.
[[ "$project_tag" == Agents && "$team_label" == continue-parallel-task-teams ]] || fail 'task address does not use the main checkout folder'
[[ "$project_tag$team_label" != *[^a-zA-Z0-9-]* ]] || fail 'task address has unsafe characters'
_hcom_read_task_team scout "$fixture_dir/tsk_A__B" tsk_A_B || fail 'worktree address derives'
[[ "${reply[1]}" == "$project_tag" && "${reply[2]}" == "$team_label" ]] || fail 'worktree changes the address'
_hcom_read_task_team scout "$fixture_dir/project" tsk_a_B || fail 'case-distinct address derives'
[[ "${reply[2]}" != "$team_label" ]] || fail 'case-distinct tasks collide'
_hcom_read_task_team scout "$fixture_dir/project" tsk_A-B || fail 'separator-distinct address derives'
[[ "${reply[2]}" != "$team_label" ]] || fail 'separator-distinct tasks collide'
if _hcom_read_task_team scout "$fixture_dir/project" tsk_unknown 2>"$error_file"; then
	fail 'unknown task ID resolved'
fi
[[ "$(<"$error_file")" == $'\n'"scout: could not read task tsk_unknown in $fixture_dir/project." ]] || fail 'unknown task read error was misleading'
if _hcom_read_task_team scout "$fixture_dir/project" tsk_bad_slug 2>/dev/null; then
	fail 'invalid task slug was rewritten or accepted'
fi
HCOM_FIXTURE_PROJECT_SLUG='Bad_Project' _hcom_read_task_team scout "$fixture_dir/project" tsk_A_B || fail 'unused project slug blocked the task address'
[[ "${reply[1]}" == Agents ]] || fail 'project slug changed the checkout folder tag'
HCOM_TEAM_PROJECT_TAG=Other _hcom_read_task_team scout "$fixture_dir/project" tsk_A_B || fail 'inherited team tag blocked the task address'
[[ "${reply[1]}" == Agents ]] || fail 'inherited team tag replaced the checkout folder tag'
export HCOM_FIXTURE_GIT_LOOKUP_FAIL=1
assert_command_error "scout: could not find the main checkout for $fixture_dir/project." _hcom_read_task_team scout "$fixture_dir/project" tsk_A_B
unset HCOM_FIXTURE_GIT_LOOKUP_FAIL
export HCOM_FIXTURE_GIT_COMMON_DIR="$fixture_dir/Agents/.git/modules/example"
assert_command_error "scout: could not find the main checkout for $fixture_dir/project." _hcom_read_task_team scout "$fixture_dir/project" tsk_A_B
unset HCOM_FIXTURE_GIT_COMMON_DIR
# Records whether a single role reaches the launch boundary.
#
# @param  {string}  ...
#     Role launch arguments.
_hcom_role_invoke() {
	role_invoke_calls=$((role_invoke_calls + 1))
}

mkdir -p "$fixture_dir/roles"
print -r -- 'Fixture role prompt.' > "$fixture_dir/roles/scout.md"
print -r -- 'Fixture role prompt.' > "$fixture_dir/roles/orchestrator.md"
print -r -- 'Fixture role prompt.' > "$fixture_dir/roles/learner.md"
export HCOM_ROLE_DIR="$fixture_dir/roles"
role_invoke_calls=0  # Number of single-role launch calls.
scout_tag="$(_hcom_scoped_tag scout "$PWD")-scout"  # Full role tag for the fixture checkout.
print -r -- "[{\"tag\":\"$scout_tag\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
if _hcom_launch_role --command scout --tool codex --tag scout --model fixture --role-file scout.md 2>"$error_file"; then
	fail 'duplicate single role launched'
fi
[[ "$(<"$error_file")" == $'\n'"scout: peer already holds $scout_tag. Switch to that agent, or stop it with \"hcom kill peer\" and run scout again." ]] || fail 'single-role duplicate refusal text'
[[ "$role_invoke_calls" == 0 ]] || fail 'duplicate single role reached the launch boundary'
print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
_hcom_launch_role --command scout --tool codex --tag scout --model fixture --role-file scout.md || fail 'single role with no live duplicate did not launch'
[[ "$role_invoke_calls" == 1 ]] || fail 'single role with no live duplicate missed the launch boundary'

assert_command_error 'scout: unknown option: --bad' scout --bad
assert_command_error 'scout: task tsk_A_B has no registered worktree.' scout --task tsk_A_B
assert_command_error "agent:resume: 'bad' is not a valid agent name" _hcom_resolve_agent bad
mkdir -p "$fixture_dir/---"
assert_command_error "learn:codex: cannot derive a tag from directory: $fixture_dir/---" zsh -c 'source "$1/aliases.hcom-core.zsh"; source "$1/aliases.hcom-learn.zsh"; cd "$2"; _hcom_learning_context learn:codex learn-codex source ""' -- "$repo_root" "$fixture_dir/---"

# Records solo tool launches without starting an installed agent.
cat > "$fixture_dir/bin/codex" <<'STUB'
#!/usr/bin/env zsh
print -r -- "codex ${CODEX_HOME:-} $*" >> "$HCOM_FIXTURE_SOLO_CALLS"
STUB
cat > "$fixture_dir/bin/claude" <<'STUB'
#!/usr/bin/env zsh
print -r -- "claude ${CLAUDE_CONFIG_DIR:-} $*" >> "$HCOM_FIXTURE_SOLO_CALLS"
STUB
chmod +x "$fixture_dir/bin/codex" "$fixture_dir/bin/claude"
export HCOM_FIXTURE_SOLO_CALLS="$fixture_dir/solo-calls"
source "$repo_root/aliases.hcom-quota.zsh"
source "$repo_root/aliases.agents.zsh"

# Records each solo launcher quota request and selects its second account.
_hcom_quota_allocate() {
	print -r -- "$1 $2" >> "$HCOM_FIXTURE_SOLO_CALLS"
	print -r -- '2 1 0'
}

unset CODEX_HOME CLAUDE_CONFIG_DIR
codex --fixture-codex || fail 'Codex solo fixture launch failed'
claude --fixture-claude || fail 'Claude solo fixture launch failed'
expected_solo_calls="$(printf '%s\n' 'codex codex' "codex $HOME/.codex-2 --fixture-codex" 'claude claude' "claude $HOME/.claude-2 --permission-mode auto --fixture-claude")"  # Quota requests and stubbed tool launches in order.
[[ "$(<"$HCOM_FIXTURE_SOLO_CALLS")" == "$expected_solo_calls" ]] || fail 'solo launchers lost the quota provider or second account'

# Records the learner role and team label without starting an agent.
#
# @param  {string}  role
#     Learner role selected by the public launcher.
# @param  {string}  ...
#     Role launch arguments following the configured role.
_hcom_launch_configured_role() {
	launched_learner_role="$1"
	learner_team_label="$HCOM_TEAM_LABEL"
}

launched_learner_role=""  # Most recent learner role sent to the launch boundary.
learner_team_label=""  # Most recent learner team label sent to the launch boundary.
learner_repository_tag="$(_hcom_scoped_tag learn:codex "$PWD")"  # Repository tag shared by fixture learners.
export REX_BLOCK=block:learner  # Rex pane the fixture learners run in.
print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
: > "$HCOM_FIXTURE_REX_CALLS"

for provider in claude codex; do
	learn:$provider --team blue fixture-source fixture-context || fail "labelled $provider learner did not launch"
	[[ "$learner_team_label" == "learn-$provider-blue" && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *"HCOM_TEAM_LABEL=learn-$provider-blue scout "* ]] || fail "labelled $provider learner and Scout use different labels"
	[[ "$launched_learner_role" == "learner-$provider" ]] || fail "labelled $provider launcher selected the wrong role"

	learn:$provider fixture-source || fail "unlabelled $provider learner did not launch"
	[[ "$learner_team_label" == "learn-$provider" && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *"HCOM_TEAM_LABEL=learn-$provider scout "* ]] || fail "unlabelled $provider learner tags changed"
done
[[ "$(grep -c '^split -s fixture-origin-session -b block:learner --split=right --ratio 33 --label scout --focus=false -c .* --json$' "$HCOM_FIXTURE_REX_CALLS")" == 4 ]] || fail 'learners did not split their own Rex pane for each Scout'
[[ "$(grep -c '^send -s fixture-origin-session -b block:scout .* scout ' "$HCOM_FIXTURE_REX_CALLS")" == 4 && "$(grep -c '^send-key -s fixture-origin-session -b block:scout enter$' "$HCOM_FIXTURE_REX_CALLS")" == 4 ]] || fail 'learners did not start every Scout in its Rex pane'

print -r -- "[{\"tag\":\"${learner_repository_tag}-learn-codex-orchestrator\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
prior_learner_pane_calls="$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")"  # Pane count before duplicate and input errors.
assert_command_error "learn:codex: peer already holds ${learner_repository_tag}-learn-codex-orchestrator. Switch to that agent, or stop it with \"hcom kill peer\" and run learn:codex again. Rerun with --team <label> to start another learner team." learn:codex fixture-source
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == "$prior_learner_pane_calls" ]] || fail 'unlabelled duplicate opened a Scout pane'

print -r -- "[{\"tag\":\"${learner_repository_tag}-learn-codex-blue-scout\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
assert_command_error "learn:codex: peer already holds ${learner_repository_tag}-learn-codex-blue-scout. Switch to that agent, or stop it with \"hcom kill peer\" and run learn:codex again. Choose a different --team label to start another learner team." learn:codex --team blue fixture-source
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == "$prior_learner_pane_calls" ]] || fail 'labelled duplicate opened a Scout pane'
print -r -- "[{\"tag\":\"${learner_repository_tag}-learn-codex-blue-orchestrator\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
assert_command_error "learn:codex: peer already holds ${learner_repository_tag}-learn-codex-blue-orchestrator. Switch to that agent, or stop it with \"hcom kill peer\" and run learn:codex again. Choose a different --team label to start another learner team." learn:codex --team blue fixture-source
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == "$prior_learner_pane_calls" ]] || fail 'labelled learner duplicate opened a Scout pane'

print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
assert_command_error $'learn:codex: invalid team label: Bad_Label\nlearn:codex: use lowercase letters, numbers, and internal hyphens.\nlearn:codex: usage: learn:codex [--team <label>] <source> [context]' learn:codex --team Bad_Label fixture-source
assert_command_error $'learn:codex: --team requires a label.\nlearn:codex: usage: learn:codex [--team <label>] <source> [context]' learn:codex --team
if learn:codex --team blue 2>"$error_file"; then
	fail 'learner accepted a label without source material'
fi
[[ "$(<"$error_file")" == 'learn:codex: usage: learn:codex [--team <label>] <source> [context]' ]] || fail 'missing learner source omitted usage'
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == "$prior_learner_pane_calls" ]] || fail 'invalid learner arguments opened a Scout pane'

: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'learn:codex: each Rex layout pane needs five arguments.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'invalid Rex layout opened a pane'

# The invalid second pane must be refused before the valid first pane opens.
assert_command_error 'learn:codex: invalid Rex layout parent for the reviewer pane: 2.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 2 right 50 reviewer 'reviewer second'
assert_command_error 'learn:codex: invalid Rex layout parent for the reviewer pane: abc.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' abc right 50 reviewer 'reviewer second'
assert_command_error 'learn:codex: invalid Rex layout side for the reviewer pane: diagonal.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 0 diagonal 50 reviewer 'reviewer second'
assert_command_error 'learn:codex: invalid Rex layout percentage for the reviewer pane: 0.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 0 right 0 reviewer 'reviewer second'
assert_command_error 'learn:codex: invalid Rex layout percentage for the reviewer pane: 100.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 0 right 100 reviewer 'reviewer second'
assert_command_error 'learn:codex: invalid Rex layout percentage for the reviewer pane: 50.5.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 0 right 50.5 reviewer 'reviewer second'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'invalid later Rex layout entry opened a pane'

_hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 1 below 40 reviewer 'reviewer second' || fail 'chained Rex layout did not launch'
layout_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"  # Rex calls recorded by the latest layout test.
[[ "$layout_calls" == *'split -s fixture-origin-session -b block:learner --split=right --ratio 50 --label scout'*'split -s fixture-origin-session -b block:scout --split=below --ratio 40 --label reviewer'*'send -s fixture-origin-session -b block:scout scout first'*'send-key -s fixture-origin-session -b block:scout enter'*'send -s fixture-origin-session -b block:reviewer reviewer second'* ]] || fail 'chained Rex layout split or command order changed'

: > "$HCOM_FIXTURE_REX_CALLS"
export HCOM_FIXTURE_REX_SPLIT_FAIL_LABEL=reviewer
assert_command_error 'learn:codex: could not set up the reviewer pane in Rex.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 1 below 40 reviewer 'reviewer second'
layout_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"
[[ "$layout_calls" == *'split -s fixture-origin-session -b block:learner --split=right'*'split -s fixture-origin-session -b block:scout --split=below'* && "$layout_calls" != *'send -s '* ]] || fail 'a later Rex split failure started a pane command'
unset HCOM_FIXTURE_REX_SPLIT_FAIL_LABEL

: > "$HCOM_FIXTURE_REX_CALLS"
export HCOM_FIXTURE_REX_SEND_ERROR_BLOCK=block:scout
assert_command_error 'learn:codex: could not start the scout pane in Rex.' _hcom_workflow_launch_rex_layout learn:codex "$PWD" 0 right 50 scout 'scout first' 1 below 40 reviewer 'reviewer second'
layout_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"
[[ "$layout_calls" == *'split -s fixture-origin-session -b block:learner --split=right'*'split -s fixture-origin-session -b block:scout --split=below'*'send -s fixture-origin-session -b block:scout scout first'* && "$layout_calls" != *'send -s fixture-origin-session -b block:reviewer'* ]] || fail 'failed Rex command typing skipped a split or started a later command'
unset HCOM_FIXTURE_REX_SEND_ERROR_BLOCK

: > "$HCOM_FIXTURE_REX_CALLS"
launched_learner_role=not-launched
export HCOM_FIXTURE_REX_SPLIT_FAIL=1
assert_command_error 'learn:codex: could not set up the scout pane in Rex.' learn:codex fixture-source
[[ "$launched_learner_role" == not-launched ]] || fail 'failed Scout pane started the learner'
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == 1 && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s '* ]] || fail 'failed Scout split sent a command or retried'
unset HCOM_FIXTURE_REX_SPLIT_FAIL

unset REX_SESSION
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'learn:codex: open Rex to start a learner.' learn:codex fixture-source
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'learner touched Rex outside a Rex session'
export REX_SESSION=fixture-origin-session
unset REX_BLOCK
assert_command_error 'learn:codex: open Rex to start a learner.' learn:codex fixture-source
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'learner touched Rex without a calling pane'

source "$repo_root/aliases.hcom-plan.zsh"

# Records each planning peer's team label without starting an agent.
#
# @param  {string}  ...
#     Role launch options, ignored by this recorder.
_hcom_launch_role() {
	plan_peer_team_labels+=("$HCOM_TEAM_LABEL")
}

export REX_BLOCK=block:plan-caller  # Calling Rex pane for the planning layout.
plan_peer_team_labels=()  # Team labels each planning peer launched with, oldest first.
plan_repository_tag="$(_hcom_scoped_tag plan "$PWD")"  # Repository tag shared by fixture planners.

print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
: > "$HCOM_FIXTURE_REX_CALLS"
plan --team blue fixture-task || fail 'labelled plan did not launch'
plan_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"  # Rex calls recorded by the most recent plan launch.
[[ "$plan_calls" == *'split -s fixture-origin-session -b block:plan-caller --split=right --ratio 50 --label plan-codex'*'split -s fixture-origin-session -b block:plan-caller --split=below --ratio 40 --label plan-scout-claude'*'split -s fixture-origin-session -b block:plan-codex --split=below --ratio 40 --label plan-scout-codex'* ]] || fail 'labelled plan opened the wrong Rex layout'
[[ "$plan_calls" == *'send -s fixture-origin-session -b block:plan-codex '*'HCOM_PLANNING_WORKFLOW=1 plan:codex --team blue fixture-task'*'send -s fixture-origin-session -b block:plan-scout-claude '*'HCOM_PLANNING_WORKFLOW=1 HCOM_TEAM_LABEL=plan-claude-blue scout'*'send -s fixture-origin-session -b block:plan-scout-codex '*'HCOM_PLANNING_WORKFLOW=1 HCOM_TEAM_LABEL=plan-codex-blue scout'* ]] || fail 'labelled plan commands lost their workflow flag or label'
[[ "$(print -r -- "$plan_calls" | grep -F -c -- "-c $PWD --json")" == 3 ]] || fail 'plan panes did not open in the launch directory'
[[ "$(print -r -- "$plan_calls" | grep -c '^split ')" == 3 && "$(print -r -- "$plan_calls" | grep -c '^send -s ')" == 3 && "$(print -r -- "$plan_calls" | grep -c '^send-key -s .* enter$')" == 3 ]] || fail 'labelled plan did not start three new panes'
[[ "${plan_peer_team_labels[-1]}" == plan-claude-blue ]] || fail 'labelled plan:claude used the wrong team label'

: > "$HCOM_FIXTURE_REX_CALLS"
plan fixture-task || fail 'unlabelled plan did not launch'
plan_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"
[[ "$plan_calls" == *'plan:codex fixture-task'*'HCOM_TEAM_LABEL=plan-claude scout'*'HCOM_TEAM_LABEL=plan-codex scout'* ]] || fail 'unlabelled plan commands changed'
[[ "${plan_peer_team_labels[-1]}" == plan-claude ]] || fail 'unlabelled plan:claude team label changed'

plan:claude --team blue fixture-task || fail 'labelled plan:claude did not launch'
[[ "${plan_peer_team_labels[-1]}" == plan-claude-blue ]] || fail 'plan:claude ignored the label'
plan:codex --team blue fixture-task || fail 'labelled plan:codex did not launch'
[[ "${plan_peer_team_labels[-1]}" == plan-codex-blue ]] || fail 'plan:codex ignored the label'

: > "$HCOM_FIXTURE_REX_CALLS"
print -r -- "[{\"tag\":\"${plan_repository_tag}-plan-codex-scout\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
assert_command_error "plan: peer already holds ${plan_repository_tag}-plan-codex-scout. Switch to that agent, or stop it with \"hcom kill peer\" and run plan again. Rerun with --team <label> to start another planning review." plan fixture-task
print -r -- "[{\"tag\":\"${plan_repository_tag}-plan-claude-blue-orchestrator\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
assert_command_error "plan: peer already holds ${plan_repository_tag}-plan-claude-blue-orchestrator. Switch to that agent, or stop it with \"hcom kill peer\" and run plan again. Choose a different --team label to start another planning review." plan --team blue fixture-task
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'duplicate plan touched Rex'

print -r -- "[{\"tag\":\"${plan_repository_tag}-plan-claude-orchestrator\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
plan --team blue fixture-task || fail 'labelled plan was refused beside a live unlabelled planning team'
[[ "$(grep -c '^split ' "$HCOM_FIXTURE_REX_CALLS")" == 3 ]] || fail 'labelled plan beside a live unlabelled team did not open panes'
: > "$HCOM_FIXTURE_REX_CALLS"

print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
assert_command_error $'plan: invalid team label: Bad_Label\nplan: use lowercase letters, numbers, and internal hyphens.\nplan: usage: plan [--team <label>] <task-name>' plan --team Bad_Label fixture-task
if plan --team blue 2>"$error_file"; then
	fail 'plan accepted a label without a task name'
fi
[[ "$(<"$error_file")" == 'plan: usage: plan [--team <label>] <task-name>' ]] || fail 'missing plan task omitted usage'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'invalid plan arguments touched Rex'

unset REX_SESSION
assert_command_error 'plan: open Rex to start a planning review.' plan fixture-task
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'plan touched Rex outside a Rex session'
export REX_SESSION=fixture-origin-session
unset REX_BLOCK
assert_command_error 'plan: open Rex to start a planning review.' plan fixture-task
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'plan touched Rex without a calling pane'

source "$repo_root/aliases.hcom-insights-review.zsh"

export REX_BLOCK=block:insights-caller  # Calling Rex pane for the insights layout.
insights_report_path="$fixture_dir/insights report.md"  # Readable report whose name checks shell quoting.
print -r -- 'Insights report' > "$insights_report_path"
quoted_insights_report_path="${(q)insights_report_path}"  # Report path expected in typed commands.
insights_repository_tag="$(_hcom_scoped_tag insights "$PWD")"  # The repository prefix of the insights pane tags in this fixture.

: > "$HCOM_FIXTURE_REX_CALLS"
# A live peer on any one of the five pane tags stops the review before Rex is touched.
for insights_role_tag in insights-claude-orchestrator insights-codex-orchestrator insights-claude-scout insights-codex-scout insights-reviewer; do
	print -r -- "[{\"tag\":\"${insights_repository_tag}-${insights_role_tag}\",\"name\":\"peer\"}]" > "$HCOM_FIXTURE_AGENTS"
	assert_command_error "insights: peer already holds ${insights_repository_tag}-${insights_role_tag}. Switch to that agent, or stop it with \"hcom kill peer\" and run insights again. Stop the running insights review before starting another." insights "$insights_report_path"
	[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'duplicate insights review touched Rex'
done

print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"
CLAUDE_CONFIG_DIR="$HOME/.claude-2" insights "$insights_report_path" || fail 'insights review did not launch'
insights_calls="$(<"$HCOM_FIXTURE_REX_CALLS")"  # Rex calls recorded by the insights launch.
[[ "$insights_calls" == *'split -s fixture-origin-session -b block:insights-caller --split=right --ratio 33 --label insights-consolidator'*'split -s fixture-origin-session -b block:insights-caller --split=right --ratio 50 --label insights-codex'*'split -s fixture-origin-session -b block:insights-caller --split=below --ratio 40 --label insights-scout-claude'*'split -s fixture-origin-session -b block:insights-codex --split=below --ratio 40 --label insights-scout-codex'* ]] || fail 'insights opened the wrong Rex layout or split order'
[[ "$insights_calls" == *"send -s fixture-origin-session -b block:insights-consolidator CLAUDE_CONFIG_DIR="*"/.claude-2 HCOM_INSIGHTS_REVIEW_WORKFLOW=1 insights:consolidate $quoted_insights_report_path"*"send -s fixture-origin-session -b block:insights-codex CLAUDE_CONFIG_DIR="*"/.claude-2 HCOM_INSIGHTS_REVIEW_WORKFLOW=1 insights:codex $quoted_insights_report_path"*'send -s fixture-origin-session -b block:insights-scout-claude CLAUDE_CONFIG_DIR='*'/.claude-2 HCOM_INSIGHTS_REVIEW_WORKFLOW=1 HCOM_TEAM_LABEL=insights-claude scout'*'send -s fixture-origin-session -b block:insights-scout-codex CLAUDE_CONFIG_DIR='*'/.claude-2 HCOM_INSIGHTS_REVIEW_WORKFLOW=1 HCOM_TEAM_LABEL=insights-codex scout'* ]] || fail 'insights pane commands lost the report, Claude config, workflow flag or team label'
[[ "$(print -r -- "$insights_calls" | grep -F -c -- "-c $PWD --json")" == 4 ]] || fail 'insights panes did not open in the launch directory'
[[ "$(print -r -- "$insights_calls" | grep -c '^split ')" == 4 && "$(print -r -- "$insights_calls" | grep -c '^send -s ')" == 4 && "$(print -r -- "$insights_calls" | grep -c '^send-key -s .* enter$')" == 4 && "$insights_calls" != *'send -s '*' cd '* ]] || fail 'insights did not start four new panes without changing directory'
[[ "${plan_peer_team_labels[-1]}" == insights-claude ]] || fail 'insights did not launch the Claude reviewer in the caller pane'

: > "$HCOM_FIXTURE_REX_CALLS"
if insights 2>"$error_file"; then
	fail 'insights accepted a missing report path'
fi
[[ "$(<"$error_file")" == 'insights: usage: insights <report-path>' ]] || fail 'missing insights report path omitted usage'
if insights missing-report.md 2>"$error_file"; then
	fail 'insights accepted an unreadable report file'
fi
[[ "$(<"$error_file")" == 'insights: report file is missing or unreadable: missing-report.md' ]] || fail 'unreadable insights report file changed its error'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'invalid insights report or arguments touched Rex'

unset REX_SESSION
assert_command_error 'insights: open Rex to start an insights review.' insights "$insights_report_path"
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'insights touched Rex outside a Rex session'
export REX_SESSION=fixture-origin-session
unset REX_BLOCK
assert_command_error 'insights: open Rex to start an insights review.' insights "$insights_report_path"
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'insights touched Rex without a calling pane'

# Moves fixture paths aside so cleanup and reset can test missing saved state.
#
# @param  {string}  path
#     The saved file or directory to move.
trash() {
	print -r -- "$1" >> "$fixture_dir/trashed"
	mkdir -p "$fixture_dir/trashed-state"
	mv "$1" "$fixture_dir/trashed-state/${1:t}"
}

# A successful worktree cleanup closes idle teammate panes and forgets the task's saved session.
export HCOM_FIXTURE_REX_SESSIONS='{"sessions":[{"session_id":"session:cleanup"},{"session_id":"session:busy"},{"session_id":"session:self"},{"session_id":"session:close-error"}]}'
export REX_SESSION=fixture-origin-session
export REX_BLOCK=block:orchestrator
mkdir -p "$XDG_STATE_HOME/hcom-team/tasks" "$XDG_STATE_HOME/hcom-team/session:cleanup"
print -r -- session:cleanup > "$XDG_STATE_HOME/hcom-team/tasks/tsk_cleanup"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup_output="$(cleanup tsk_cleanup)" || fail 'worktree cleanup with idle teammates'
[[ "$cleanup_output" == 'Worktree cleaned' && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block close block:implementer -s session:cleanup'*'block close block:reviewer -s session:cleanup'*'block close block:scout -s session:cleanup'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:orchestrator'* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_cleanup" && ! -e "$XDG_STATE_HOME/hcom-team/session:cleanup" ]] || fail 'idle teammate panes or saved session survived cleanup'

# A running teammate stays open with an explanation while the task state is forgotten.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:busy"
print -r -- session:busy > "$XDG_STATE_HOME/hcom-team/tasks/tsk_busy"
export HCOM_FIXTURE_REX_BUSY_BLOCK=block:reviewer
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup_output="$(cleanup tsk_busy 2>&1)" || fail 'worktree cleanup with running teammate'
[[ "$cleanup_output" == *"the reviewer pane in the 'Team' tab was left open because an agent is still running there. Stop that agent, then close the pane in Rex."* && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block close block:implementer -s session:busy'*'block close block:scout -s session:busy'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:reviewer'* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_busy" && ! -e "$XDG_STATE_HOME/hcom-team/session:busy" ]] || fail 'running teammate pane was closed or not explained'
unset HCOM_FIXTURE_REX_BUSY_BLOCK

# A pane whose process cannot be checked stays open with a next step.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:busy"
print -r -- session:busy > "$XDG_STATE_HOME/hcom-team/tasks/tsk_unchecked"
export HCOM_FIXTURE_REX_PROCESS_ERROR_BLOCK=block:reviewer
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup_output="$(cleanup tsk_unchecked 2>&1)" || fail 'worktree cleanup with an unchecked pane'
[[ "$cleanup_output" == *"the reviewer pane in the 'Team' tab was left open because its process could not be checked. Check it in Rex before closing it."* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:reviewer'* ]] || fail 'unchecked teammate pane was closed or not explained'
unset HCOM_FIXTURE_REX_PROCESS_ERROR_BLOCK

# Two teams in one session keep their panes and saved commands separate.
export HCOM_FIXTURE_RESET_READY=1
export HCOM_FIXTURE_REX_SESSIONS='{"sessions":[{"session_id":"session:shared"}]}'
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:a-orchestrator","window_id":"window:a","label":"orchestrator"},{"block_id":"block:a-implementer","window_id":"window:a","label":"implementer"},{"block_id":"block:a-reviewer","window_id":"window:a","label":"reviewer"},{"block_id":"block:a-scout","window_id":"window:a","label":"scout"},{"block_id":"block:b-orchestrator","window_id":"window:b","label":"orchestrator"},{"block_id":"block:b-implementer","window_id":"window:b","label":"implementer"},{"block_id":"block:b-reviewer","window_id":"window:b","label":"reviewer"},{"block_id":"block:b-scout","window_id":"window:b","label":"scout"}]}'
mkdir -p "$XDG_STATE_HOME/hcom-team/session:shared/window:a" "$XDG_STATE_HOME/hcom-team/session:shared/window:b"
printf 'session:shared\nwindow:a\n' > "$XDG_STATE_HOME/hcom-team/tasks/tsk_team_a"
printf 'session:shared\nwindow:b\n' > "$XDG_STATE_HOME/hcom-team/tasks/tsk_team_b"
print -rn -- 'team:a-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/window:a/scout"
print -rn -- 'team:b-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout"
print -rn -- 'legacy-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/scout"
print -r -- session:shared > "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy"
print -r -- session:shared > "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy_copy"
trash "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy_copy" >/dev/null
export REX_SESSION=session:shared REX_BLOCK=block:a-orchestrator
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'reset in a shared session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block ls -s session:shared --json'*'send -s session:shared -b block:a-scout team:a-scout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block:b-scout'* ]] || fail 'reset reached another team in the shared session'
# A side tab uses the only team with panes in its session.
# Panes in both team tabs, reused by the side-tab checks.
shared_blocks="$HCOM_FIXTURE_REX_BLOCKS"
export HCOM_FIXTURE_REX_BLOCKS="$(jq -c '.blocks |= map(select(.window_id == "window:a")) | .blocks += [{"block_id":"block:side","window_id":"window:side","label":"shell"}]' <<<"$shared_blocks")"
export REX_BLOCK=block:side
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'reset from a side tab with one team'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s session:shared -b block:a-scout team:a-scout'* ]] || fail 'side-tab reset missed the only team'

# A failed lookup of the current tab stops before another team can be selected.
functions -c _hcom_team_blocks_in_window _hcom_team_blocks_in_window_real
_hcom_team_blocks_in_window() { return 1; }
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'side-tab reset continued after its tab lookup failed'
fi
functions[_hcom_team_blocks_in_window]="${functions[_hcom_team_blocks_in_window_real]}"
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'window ls '* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s session:shared '* ]] || fail 'failed side-tab lookup selected or reset another team'

# A side tab with several teams lists their tabs and refuses to guess without a terminal.
export HCOM_FIXTURE_REX_BLOCKS="$(jq -c '.blocks += [{"block_id":"block:side","window_id":"window:side","label":"shell"}]' <<<"$shared_blocks")"
export HCOM_FIXTURE_REX_WINDOWS='{"windows":[{"window_id":"window:a","label":"First team"},{"window_id":"window:b","label":""}]}'
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout < /dev/null > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'side-tab reset guessed between two teams without a terminal'
fi
[[ "$(<"$fixture_dir/reset-error")" == *'1. First team'*'2. other-task'*'several teams share Rex session session:shared (First team, other-task); choose one from a terminal.'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s session:shared '* ]] || fail "ambiguous side-tab reset did not name and preserve both teams: $(<"$fixture_dir/reset-error")"

# An answered choice resets only the selected team and leaves the other command intact.
functions -c _hcom_team_reset_selection _hcom_team_reset_selection_real
_hcom_team_reset_selection() { reply=(2); }
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'side-tab reset with a chosen team'
functions[_hcom_team_reset_selection]="${functions[_hcom_team_reset_selection_real]}"
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s session:shared -b block:b-scout team:b-scout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block:a-scout'* && "$(<"$XDG_STATE_HOME/hcom-team/session:shared/window:a/scout")" == team:a-scout ]] || fail 'side-tab choice reached another team or changed its command'

# A side tab with no team has nothing to reset.
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:side","window_id":"window:side","label":"shell"}]}'
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'team-reset: no team in Rex session session:shared.' team-reset scout
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s session:shared '* ]] || fail 'reset typed into a session without a team'
export HCOM_FIXTURE_REX_BLOCKS="$shared_blocks" REX_BLOCK=block:a-orchestrator
unset HCOM_FIXTURE_REX_WINDOWS
trash "$XDG_STATE_HOME/hcom-team/session:shared/window:a" >/dev/null
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'older team reset after another tab joined its session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s session:shared -b block:a-scout legacy-scout'* ]] || fail 'older team did not use its shared launch command'

# A side tab can name and select an older team while another team has its own folder.
export HCOM_FIXTURE_REX_BLOCKS="$(jq -c '.blocks += [{"block_id":"block:side","window_id":"window:side","label":"shell"}]' <<<"$shared_blocks")" REX_BLOCK=block:side
export HCOM_FIXTURE_REX_WINDOWS='{"windows":[{"window_id":"window:a","label":""},{"window_id":"window:b","label":"Second team"}]}'
functions -c _hcom_team_reset_selection _hcom_team_reset_selection_real
_hcom_team_reset_selection() { reply=(2); }
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'older team selection from a side tab'
functions[_hcom_team_reset_selection]="${functions[_hcom_team_reset_selection_real]}"
[[ "$(<"$fixture_dir/reset-error")" == *'older-task'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s session:shared -b block:a-scout legacy-scout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s session:shared -b block:b-scout '* ]] || fail 'side-tab choice did not use the older team name and command'
export HCOM_FIXTURE_REX_BLOCKS="$shared_blocks" REX_BLOCK=block:a-orchestrator
unset HCOM_FIXTURE_REX_WINDOWS

mkdir -p "$XDG_STATE_HOME/hcom-team/session:shared/window:a"
print -rn -- 'team:a-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/window:a/scout"
export REX_BLOCK=block:b-orchestrator
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'reset from the second team in a shared session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s session:shared -b block:b-scout team:b-scout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block:a-scout'* ]] || fail 'reset from the second team reached the first team'
trash "$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout" >/dev/null
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'team-reset: no saved launch command for scout in Rex session session:shared.' team-reset scout
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s session:shared -b block:b-scout '* ]] || fail 'reset used another team command from the shared folder'
export REX_BLOCK=block:a-orchestrator

# Two tabs without saved folders cannot be assigned to an older team during cleanup.
mv "$XDG_STATE_HOME/hcom-team/session:shared/window:a" "$fixture_dir/ambiguous-older-window-a"
mv "$XDG_STATE_HOME/hcom-team/session:shared/window:b" "$fixture_dir/ambiguous-older-window-b"
: > "$HCOM_FIXTURE_REX_CALLS"
if cleanup tsk_legacy > "$fixture_dir/cleanup-output" 2> "$fixture_dir/cleanup-error"; then
	fail 'cleanup guessed which tab held an older team'
fi
[[ "$(<"$fixture_dir/cleanup-error")" == *"cannot tell which tab holds this task's team in Rex session session:shared; its saved state was kept."* && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy" && -f "$XDG_STATE_HOME/hcom-team/session:shared/scout" && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close '* ]] || fail 'ambiguous older-team cleanup lost its saved state or closed a pane'
mv "$fixture_dir/ambiguous-older-window-a" "$XDG_STATE_HOME/hcom-team/session:shared/window:a"
mv "$fixture_dir/ambiguous-older-window-b" "$XDG_STATE_HOME/hcom-team/session:shared/window:b"
print -rn -- 'team:b-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout"

: > "$HCOM_FIXTURE_REX_CALLS"
cleanup_output="$(cleanup tsk_legacy 2>&1)" || fail 'cleanup with an unknown tab in a shared session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close '* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy" && ! -e "$XDG_STATE_HOME/hcom-team/session:shared/scout" && -d "$XDG_STATE_HOME/hcom-team/session:shared/window:a" && -d "$XDG_STATE_HOME/hcom-team/session:shared/window:b" ]] || fail 'cleanup touched a saved team tab while forgetting an older task'
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_team_a >/dev/null || fail 'cleanup in a shared session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block ls -s session:shared --json'*'block close block:a-implementer -s session:shared'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:b-'* && ! -e "$XDG_STATE_HOME/hcom-team/session:shared/window:a" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_team_b" && -d "$XDG_STATE_HOME/hcom-team/session:shared/window:b" ]] || fail 'cleanup touched another team in the shared session'

# An older team's closed tab cannot adopt the remaining team's tab.
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:b-orchestrator","window_id":"window:b","label":"orchestrator"},{"block_id":"block:b-implementer","window_id":"window:b","label":"implementer"},{"block_id":"block:b-reviewer","window_id":"window:b","label":"reviewer"},{"block_id":"block:b-scout","window_id":"window:b","label":"scout"}]}'
print -rn -- 'team:b-scout' > "$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout"
print -r -- session:shared > "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_legacy >/dev/null || fail 'cleanup of an older team whose tab closed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:b-'* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_team_b" && "$(<"$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout")" == team:b-scout ]] || fail 'older team cleanup touched the remaining team'
# An older team's cleanup leaves a newer team's idle panes when the newer team's orchestrator pane has closed.
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:b-implementer","window_id":"window:b","label":"implementer"},{"block_id":"block:b-reviewer","window_id":"window:b","label":"reviewer"},{"block_id":"block:b-scout","window_id":"window:b","label":"scout"}]}'
print -r -- session:shared > "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_legacy >/dev/null || fail 'cleanup after a newer orchestrator pane closed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:b-'* && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_team_b" && -f "$XDG_STATE_HOME/hcom-team/session:shared/window:b/scout" ]] || fail 'older team cleanup closed newer team panes'

# One orchestrator pane with no tab ID counts as one team, even when the session has no saved folder.
_hcom_team_older_tab session:no-folder '{"blocks":[{"block_id":"block:only","label":"orchestrator"}]}' || fail 'older tab lookup without a tab ID'
(( ${#reply} == 2 && reply[2] == 1 )) || fail 'one orchestrator pane with no tab ID was counted as several teams'

# A saved tab can close while its Rex session and other team tabs stay open.
printf 'session:shared\nwindow:gone\n' > "$XDG_STATE_HOME/hcom-team/tasks/tsk_closed_tab"
mkdir -p "$XDG_STATE_HOME/hcom-team/session:shared/window:gone"
printf 'session:shared\nwindow:gone\n' > "$XDG_STATE_HOME/hcom-team/tasks/tsk_closed_tab"
mkdir -p "$XDG_STATE_HOME/hcom-team/session:shared/window:gone"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_closed_tab >/dev/null || fail 'cleanup after a saved tab closed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close '* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_closed_tab" && ! -e "$XDG_STATE_HOME/hcom-team/session:shared/window:gone" ]] || fail 'cleanup touched another team after its saved tab closed'

# An older one-team session removes its shared commands after its tab is found.
export HCOM_FIXTURE_REX_SESSIONS='{"sessions":[{"session_id":"session:legacy"}]}'
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:legacy-orchestrator","window_id":"window:legacy","label":"orchestrator"},{"block_id":"block:legacy-scout","window_id":"window:legacy","label":"scout"}]}'
mkdir -p "$XDG_STATE_HOME/hcom-team/session:legacy"
print -rn -- 'legacy-scout' > "$XDG_STATE_HOME/hcom-team/session:legacy/scout"
print -r -- session:legacy > "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy_single"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_legacy_single >/dev/null || fail 'cleanup of an older team with a known tab'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block close block:legacy-scout -s session:legacy'* && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_legacy_single" && ! -e "$XDG_STATE_HOME/hcom-team/session:legacy/scout" ]] || fail 'older team shared commands survived cleanup'

# Forgetting the last team removes its now empty session folder.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:empty/window:only"
print -r -- 'session:empty' > "$XDG_STATE_HOME/hcom-team/tasks/tsk_empty"
_hcom_team_forget_session tsk_empty session:empty window:only || fail 'forgetting the last team'
[[ ! -e "$XDG_STATE_HOME/hcom-team/session:empty" ]] || fail 'the empty session folder survived forgetting its last team'
unset HCOM_FIXTURE_REX_BLOCKS
export HCOM_FIXTURE_REX_SESSIONS='{"sessions":[{"session_id":"session:cleanup"},{"session_id":"session:busy"},{"session_id":"session:self"},{"session_id":"session:close-error"}]}'
export REX_SESSION=fixture-origin-session REX_BLOCK=block:orchestrator

# Cleanup never closes its own pane, even when it has a teammate label.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:self"
print -r -- session:self > "$XDG_STATE_HOME/hcom-team/tasks/tsk_self"
export REX_BLOCK=block:reviewer
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_self >/dev/null || fail 'worktree cleanup from a teammate pane'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'block close block:reviewer'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block close block:implementer -s session:self'*'block close block:scout -s session:self'* ]] || fail 'cleanup closed its own pane'
export REX_BLOCK=block:orchestrator

# A successful cleanup that keeps the checkout leaves the panes and saved state alone.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:kept"
mkdir -p "$fixture_dir/tsk_kept"
print -r -- session:kept > "$XDG_STATE_HOME/hcom-team/tasks/tsk_kept"
print -r -- "$fixture_dir/tsk_kept" > "$HCOM_FIXTURE_WORKTREE_STATE_DIR/tsk_kept"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_kept >/dev/null || fail 'worktree cleanup that kept its checkout'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_kept" && -d "$XDG_STATE_HOME/hcom-team/session:kept" ]] || fail 'kept checkout changed Rex panes or saved state'

# A saved session that has closed is forgotten without trying to inspect its panes.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:missing"
print -r -- session:missing > "$XDG_STATE_HOME/hcom-team/tasks/tsk_missing"
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_missing >/dev/null || fail 'worktree cleanup with a closed session'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == 'ls --json' && ! -e "$XDG_STATE_HOME/hcom-team/tasks/tsk_missing" && ! -e "$XDG_STATE_HOME/hcom-team/session:missing" ]] || fail 'closed Rex session kept its saved state or inspected panes'

# A pane that Rex cannot close is reported while cleanup continues with other panes.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:close-error"
print -r -- session:close-error > "$XDG_STATE_HOME/hcom-team/tasks/tsk_close_error"
export HCOM_FIXTURE_REX_CLOSE_ERROR_BLOCK=block:reviewer
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup_output="$(cleanup tsk_close_error 2>&1)" || fail 'worktree cleanup with a pane close failure'
[[ "$cleanup_output" == *"the reviewer pane in the 'Team' tab could not be closed. Close it in Rex."* && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block close block:reviewer -s session:close-error'*'block close block:scout -s session:close-error'* ]] || fail 'pane close failure stopped cleanup or hid the error'
unset HCOM_FIXTURE_REX_CLOSE_ERROR_BLOCK

# Help output never changes Rex panes or saved state.
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_kept --help >/dev/null || fail 'worktree cleanup help'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_kept" ]] || fail 'worktree cleanup help changed Rex state'

# Outside Rex and without a saved session, worktree cleanup still runs alone.
mkdir -p "$XDG_STATE_HOME/hcom-team/session:outside"
print -r -- session:outside > "$XDG_STATE_HOME/hcom-team/tasks/tsk_outside"
unset REX_SESSION
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_outside >/dev/null || fail 'worktree cleanup outside Rex'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_outside" ]] || fail 'cleanup changed a Rex team outside Rex'
export REX_SESSION=fixture-origin-session
: > "$HCOM_FIXTURE_REX_CALLS"
cleanup tsk_without_session >/dev/null || fail 'worktree cleanup without a saved session'
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'cleanup inspected Rex without a saved session'

# A failed worktree cleanup leaves every pane and saved file untouched.
export HCOM_FIXTURE_CLEANUP_FAIL=1
: > "$HCOM_FIXTURE_REX_CALLS"
if cleanup tsk_outside >/dev/null; then
	fail 'failed worktree cleanup reported success'
fi
[[ ! -s "$HCOM_FIXTURE_REX_CALLS" && -f "$XDG_STATE_HOME/hcom-team/tasks/tsk_outside" && -d "$XDG_STATE_HOME/hcom-team/session:outside" ]] || fail 'failed worktree cleanup touched Rex state'
unset HCOM_FIXTURE_CLEANUP_FAIL
[[ "$(<"$HCOM_FIXTURE_CLEANUP_CALLS")" == *'worktree cleanup tsk_cleanup'*'worktree cleanup tsk_busy'*'worktree cleanup tsk_self'*'worktree cleanup tsk_outside'*'worktree cleanup tsk_without_session'* ]] || fail 'cleanup did not pass task IDs to Progress'

unset HCOM_FIXTURE_REX_SESSIONS

mkdir -p "$XDG_STATE_HOME/hcom-team/fixture-origin-session"
# Reset quotas are mocked so these checks never inspect a real account.
functions -c _hcom_quota_probe _hcom_quota_probe_before_reset
# Prints the fixture's two account lines, or fails when a test asks for a failed
# usage check.
#
# @param  {string}  provider
#     The agent being checked, recorded so tests can confirm whether a check ran.
_hcom_quota_probe() {
	print -r -- "$1" >> "$fixture_dir/reset-quota-calls"
	[[ "${HCOM_FIXTURE_RESET_PROBE_FAIL:-0}" != 1 ]] || return 1
	[[ "${HCOM_FIXTURE_RESET_FAIL_PROVIDER:-}" != "$1" ]] || return 1
	if [[ "$1" == claude && -n "${HCOM_FIXTURE_RESET_CLAUDE_DEFAULT:-}" ]]; then
		print -r -- "$HCOM_FIXTURE_RESET_CLAUDE_DEFAULT"
		print -r -- "$HCOM_FIXTURE_RESET_CLAUDE_SECOND"
		return 0
	fi
	print -r -- "${HCOM_FIXTURE_RESET_DEFAULT:-90 9999999999 18000 90 9999999999 604800}"
	print -r -- "${HCOM_FIXTURE_RESET_SECOND:-90 9999999999 18000 90 9999999999 604800}"
}
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex auto 2 || fail 'auto-allocated reset command save'
# A new name with the right role and directory is required, even when another live scout already exists.
export HCOM_FIXTURE_AGENTS_SEQUENCE="$fixture_dir/agents-sequence"
export HCOM_FIXTURE_AGENTS_CALLS="$fixture_dir/agents-calls"
print -r -- 0 > "$HCOM_FIXTURE_AGENTS_CALLS"
cat > "$HCOM_FIXTURE_AGENTS_SEQUENCE" <<'SEQUENCE'
[{"name":"old-scout","tag":"saved-scout","status":"listening","directory":"/saved/checkout"}]
[{"name":"old-scout","tag":"saved-scout","status":"listening","directory":"/saved/checkout"},{"name":"wrong-directory","tag":"saved-scout","status":"active","directory":"/other/checkout"},{"name":"wrong-status","tag":"saved-scout","status":"stopped","directory":"/saved/checkout"},{"name":"still-launching","tag":"saved-scout","status":"launching","directory":"/saved/checkout"},{"name":"wrong-role","tag":"saved-reviewer","status":"active","directory":"/saved/checkout"}]
[{"name":"old-scout","tag":"saved-scout","status":"listening","directory":"/saved/checkout"},{"name":"new-scout","tag":"saved-scout","status":"blocked","directory":"/saved/checkout"}]
SEQUENCE
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'reset did not wait for a new live scout'
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout; ready as new-scout.' && "$(<"$HCOM_FIXTURE_AGENTS_CALLS")" == 3 ]] || fail 'reset accepted an existing or mismatched agent'
# A successful wait does not print the agents it rejected on an earlier check.
[[ ! -s "$fixture_dir/reset-error" ]] || fail 'successful reset printed near-miss agents'
# A saved command without a directory can match a new teammate in any directory.
_hcom_team_save_role fixture-origin-session '' scout 'scout' codex forced default || fail 'directory-free reset command save'
print -r -- 0 > "$HCOM_FIXTURE_AGENTS_CALLS"
cat > "$HCOM_FIXTURE_AGENTS_SEQUENCE" <<'SEQUENCE'
[]
[{"name":"directory-free-scout","tag":"saved-scout","status":"active","directory":"/other/checkout"}]
SEQUENCE
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" || fail 'reset without a saved directory failed'
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout; ready as directory-free-scout.' ]] || fail 'reset without a saved directory did not accept the live teammate'
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex auto 2 || fail 'restore saved reset command'
print -r -- 0 > "$HCOM_FIXTURE_AGENTS_CALLS"
cat > "$HCOM_FIXTURE_AGENTS_SEQUENCE" <<'SEQUENCE'
[{"name":"old-scout","tag":"saved-scout","status":"active","directory":"/saved/checkout"}]
[{"name":"old-scout","tag":"saved-scout","status":"active","directory":"/saved/checkout"},{"name":"wrong-role","tag":"saved-reviewer","status":"stopped","directory":"/other/checkout"},{"name":"not-ready","tag":"saved-scout","status":"stopped","directory":"/other/checkout"},{"name":"wrong-directory","tag":"saved-scout","status":"active","directory":"/other/checkout"}]
[{"name":"old-scout","tag":"saved-scout","status":"active","directory":"/saved/checkout"},{"name":"wrong-role","tag":"saved-reviewer","status":"stopped","directory":"/other/checkout"},{"name":"not-ready","tag":"saved-scout","status":"active","directory":"/other/checkout"},{"name":"wrong-directory","tag":"saved-scout","status":"active","directory":"/other/checkout"}]
SEQUENCE
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset reported success for near-miss agents'
fi
[[ ! -s "$fixture_dir/reset-output" ]] || fail 'near-miss timeout printed success'
[[ "$(<"$fixture_dir/reset-error")" == *'wrong-role joined HCOM, but its tag does not end in -scout (status: stopped).'*'not-ready joined HCOM, but it is active in /other/checkout, not /saved/checkout.'*'wrong-directory joined HCOM, but it is active in /other/checkout, not /saved/checkout.'*'scout restarted but did not become ready in HCOM within 90s.'* ]] || fail "reset timeout did not explain every near-miss: $(<"$fixture_dir/reset-error")"
[[ "$(grep -c '^team-reset: not-ready joined HCOM' "$fixture_dir/reset-error")" == 1 && "$(<"$fixture_dir/reset-error")" != *'not-ready joined HCOM, but its status is stopped'* ]] || fail 'reset timeout did not keep the latest reason once for each agent'
[[ "$(<"$HCOM_FIXTURE_AGENTS_CALLS")" == 91 ]] || fail 'near-miss timeout checked HCOM the wrong number of times'
print -r -- 0 > "$HCOM_FIXTURE_AGENTS_CALLS"
print -r -- '[]' > "$HCOM_FIXTURE_AGENTS_SEQUENCE"
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset reported success without a new live scout'
fi
[[ ! -s "$fixture_dir/reset-output" ]] || fail "reset timeout printed success: $(<"$fixture_dir/reset-output")"
[[ "$(<"$fixture_dir/reset-error")" == 'team-reset: the replacement never joined HCOM.'$'\n''team-reset: scout restarted but did not become ready in HCOM within 90s.' ]] || fail "reset timeout reported a different error: $(<"$fixture_dir/reset-error")"
[[ "$(<"$HCOM_FIXTURE_AGENTS_CALLS")" == 91 ]] || fail "reset timeout checked HCOM $(<"$HCOM_FIXTURE_AGENTS_CALLS") times instead of 91"
unset HCOM_FIXTURE_AGENTS_SEQUENCE HCOM_FIXTURE_AGENTS_CALLS
# An unavailable HCOM list must leave the current teammate running in its pane.
export HCOM_FIXTURE_AGENTS_FAIL=1
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset continued without a live-agent snapshot'
fi
[[ "$(<"$fixture_dir/reset-error")" == *'team-reset: cannot check which agents are live.'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key -s fixture-origin-session -b block:scout ctrl+c'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s fixture-origin-session -b block:scout '* ]] || fail 'failed live-agent snapshot touched the teammate pane'
unset HCOM_FIXTURE_AGENTS_FAIL
: > "$HCOM_FIXTURE_REX_CALLS"
: > "$fixture_dir/reset-quota-calls"
CODEX_HOME="$fixture_dir/caller-account" HCOM_TEAM_LABEL=caller HCOM_TEAM_PROJECT_TAG=Caller team-reset scout >/dev/null || fail 'auto-allocated scout reset failed'
[[ "$(<"$fixture_dir/reset-quota-calls")" == codex && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout CODEX_HOME='*'/.codex-2 HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'caller-account'* ]] || fail 'reset changed a usable saved account or used the caller scope'

_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex auto default || fail 'default-account reset command save'
: > "$HCOM_FIXTURE_REX_CALLS"
CODEX_HOME="$fixture_dir/caller-account" team-reset scout >/dev/null || fail 'default-account scout reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout HCOM_ACCOUNT=default HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'caller-account'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s fixture-origin-session -b block:scout CODEX_HOME='* ]] || fail 'default-account reset used the caller account'

_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex auto 2 || fail 'low-account reset command save'
HCOM_FIXTURE_RESET_SECOND='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" || fail 'low saved account reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout HCOM_ACCOUNT=default HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout'* && "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on the default account; ready as ready-scout.' ]] || fail 'reset did not report the switch from a low saved account'
[[ "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout")" == '# hcom-team-role-v2 codex auto default'$'\n'* ]] || fail 'switched account was not saved'
unset HCOM_FIXTURE_RESET_SECOND
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'second reset after account switch failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout HCOM_ACCOUNT=default HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout'* ]] || fail 'second reset moved back to the recovered old account'

# A failed save reports the ready teammate, then leaves the old account in the saved header.
functions -c _hcom_team_save_role _hcom_team_save_role_before_failed_reset
# Refuses to save one role during a reset, while other roles use the real saver.
#
# @param  {string}  session_id
#     Rex session that contains the role's pane.
# @param  {string}  window_id
#     Tab containing the role's pane, when known.
# @param  {string}  role
#     Role whose saved command is being written.
# @param  {string}  ...
#     The remaining saved command details.
_hcom_team_save_role() {
	if [[ "$3" == "$HCOM_FIXTURE_RESET_SAVE_FAIL_ROLE" ]]; then
		return 1
	fi
	_hcom_team_save_role_before_failed_reset "$@"
}
_hcom_team_save_role_before_failed_reset fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto default || fail 'failed second-account save fixture'
HCOM_FIXTURE_RESET_SAVE_FAIL_ROLE=scout
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset reported success after the switched account could not be saved'
fi
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on account 2; ready as ready-scout.' && "$(<"$fixture_dir/reset-error")" == *'could not save account 2 for scout, so the next reset checks the default account first.'* && "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout")" == '# hcom-team-role-v2 codex auto default'$'\n'* ]] || fail 'failed save did not report readiness or keep the saved account'

# A teammate that never joins reports the timeout even when saving its account failed.
functions -c _hcom_team_wait_ready _hcom_team_wait_ready_before_save_timeout
# Simulates a teammate that never joins HCOM after a failed save.
_hcom_team_wait_ready() { return 1; }
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset reported success when saving failed and the teammate did not join'
fi
[[ ! -s "$fixture_dir/reset-output" && "$(<"$fixture_dir/reset-error")" == 'team-reset: scout restarted but did not become ready in HCOM within 90s.' ]] || fail 'save failure obscured the missing-teammate timeout'
functions[_hcom_team_wait_ready]="${functions[_hcom_team_wait_ready_before_save_timeout]}"

_hcom_team_save_role_before_failed_reset fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto 2 || fail 'failed default-account save fixture'
unset HCOM_FIXTURE_RESET_DEFAULT
HCOM_FIXTURE_RESET_SECOND='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset reported success after the default account could not be saved'
fi
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on the default account; ready as ready-scout.' && "$(<"$fixture_dir/reset-error")" == *'could not save the default account for scout, so the next reset checks account 2 first.'* && "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout")" == '# hcom-team-role-v2 codex auto 2'$'\n'* ]] || fail 'failed save did not report readiness or keep the saved header'

_hcom_team_save_role_before_failed_reset fixture-origin-session '' reviewer 'HCOM_TEAM_LABEL=saved reviewer /saved/checkout' claude auto default || fail 'all-peer failed-save fixture'
_hcom_team_save_role_before_failed_reset fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto default || fail 'all-peer scout fixture'
HCOM_FIXTURE_RESET_SAVE_FAIL_ROLE=reviewer
unset HCOM_FIXTURE_RESET_SECOND
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset all > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'all-peer reset reported success after a switched account could not be saved'
fi
[[ "$(<"$fixture_dir/reset-error")" == *'could not save account 2 for reviewer, so the next reset checks the default account first.'* && "$(<"$fixture_dir/reset-output")" == *'team-reset: restarted reviewer on account 2; ready as ready-reviewer.'*'team-reset: restarted scout on account 2; ready as ready-scout.'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout '* ]] || fail 'all-peer reset stopped after a failed save or omitted the ready reviewer'
unset HCOM_FIXTURE_RESET_DEFAULT HCOM_FIXTURE_RESET_SAVE_FAIL_ROLE
functions[_hcom_team_save_role]="${functions[_hcom_team_save_role_before_failed_reset]}"

# A low default account moves to account 2 and saves that choice.
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto default || fail 'default-to-second reset command save'
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" || fail 'default-to-second reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout CODEX_HOME='*'/.codex-2 HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved scout /saved/checkout'* && "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on account 2; ready as ready-scout.' && "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout")" == '# hcom-team-role-v2 codex auto 2'$'\n'* ]] || fail 'default-to-second reset did not report and save account 2'
unset HCOM_FIXTURE_RESET_DEFAULT

# Claude teammates use the same reset account rule.
_hcom_team_save_role fixture-origin-session '' reviewer 'HCOM_TEAM_LABEL=saved reviewer /saved/checkout' claude auto default || fail 'Claude reset command save'
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset reviewer >/dev/null || fail 'Claude reviewer reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:reviewer CLAUDE_CONFIG_DIR='*'/.claude-2 HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved reviewer /saved/checkout'* && "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/reviewer")" == '# hcom-team-role-v2 claude auto 2'$'\n'* ]] || fail 'Claude reviewer did not switch accounts'
unset HCOM_FIXTURE_RESET_DEFAULT

_hcom_team_save_role fixture-origin-session '' scout 'CODEX_HOME=/forced/account HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex forced 2 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout:claude /saved/checkout' || fail 'forced-account reset command save'
: > "$HCOM_FIXTURE_REX_CALLS"
: > "$fixture_dir/reset-quota-calls"
team-reset scout >/dev/null || fail 'forced-account scout reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout CODEX_HOME=/forced/account HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout'* && ! -s "$fixture_dir/reset-quota-calls" ]] || fail 'forced-account reset changed the saved account or probed quota'

_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto default || fail 'exhausted reset command save'
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
HCOM_FIXTURE_RESET_SECOND='90 9999999999 18000 4 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset stopped a teammate when both accounts were exhausted'
fi
[[ "$(<"$fixture_dir/reset-error")" == *'under 5% usage left on both accounts'*'Restart the team'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key -s fixture-origin-session -b block:scout ctrl+c'* ]] || fail 'exhausted reset touched the running teammate'

# A new team can move its scout to the other agent's account with more usage left.
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' codex auto default 'HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout:claude /saved/checkout' || fail 'cross-agent scout save'
HCOM_FIXTURE_RESET_CLAUDE_DEFAULT='40 9999999999 18000 40 9999999999 604800'
HCOM_FIXTURE_RESET_CLAUDE_SECOND='70 9999999999 18000 70 9999999999 604800'
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" || fail 'cross-agent scout reset'
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on Claude, account 2; ready as ready-scout.' && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'CLAUDE_CONFIG_DIR='*'/.claude-2 HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout:claude /saved/checkout'* && "$(<"$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout")" == '# hcom-team-role-v2 claude auto 2'$'\n''HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout:claude /saved/checkout'$'\n''HCOM_TEAM_LABEL=saved HCOM_TEAM_PROJECT_TAG=Saved scout /saved/checkout' ]] || fail 'cross-agent reset did not use Claude and save both commands'

# The saved agent is checked first on the next reset, even if the old agent recovers.
unset HCOM_FIXTURE_RESET_DEFAULT HCOM_FIXTURE_RESET_SECOND
: > "$fixture_dir/reset-quota-calls"
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'reset after cross-agent move'
[[ "$(<"$fixture_dir/reset-quota-calls")" == claude && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'scout:claude /saved/checkout'* ]] || fail 'reset returned to the old agent before the new agent ran out'

# All four spent accounts leave the running pane untouched.
HCOM_FIXTURE_RESET_DEFAULT='4 9999999999 18000 90 9999999999 604800'
HCOM_FIXTURE_RESET_SECOND='90 9999999999 18000 4 9999999999 604800'
HCOM_FIXTURE_RESET_CLAUDE_DEFAULT="$HCOM_FIXTURE_RESET_DEFAULT"
HCOM_FIXTURE_RESET_CLAUDE_SECOND="$HCOM_FIXTURE_RESET_SECOND"
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset moved a teammate with all four accounts spent'
fi
[[ "$(<"$fixture_dir/reset-error")" == *'all four accounts'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key -s fixture-origin-session -b block:scout ctrl+c'* ]] || fail 'all-account refusal touched the running scout'

# Unreadable usage on the other agent chooses its first account and warns.
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto default 'HCOM_TEAM_LABEL=saved scout:claude /saved/checkout' || fail 'unreadable-other-agent fixture'
HCOM_FIXTURE_RESET_FAIL_PROVIDER=claude
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'unreadable-other-agent reset'
[[ "$(<"$fixture_dir/reset-error")" == *"could not check Claude usage; moving scout to that agent's default account."* && "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout on Claude, the default account; ready as ready-scout.' && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'HCOM_ACCOUNT=default HCOM_TEAM_LABEL=saved scout:claude /saved/checkout'* ]] || fail 'unreadable-other-agent fallback did not move and warn'
unset HCOM_FIXTURE_RESET_FAIL_PROVIDER HCOM_FIXTURE_RESET_CLAUDE_DEFAULT HCOM_FIXTURE_RESET_CLAUDE_SECOND

# A Claude-only teammate can move to Codex when Claude's accounts are spent.
_hcom_team_save_role fixture-origin-session '' reviewer 'HCOM_TEAM_LABEL=saved reviewer /saved/checkout' claude auto default 'HCOM_TEAM_LABEL=saved reviewer:codex /saved/checkout' || fail 'Claude-only reviewer fixture'
HCOM_FIXTURE_RESET_CLAUDE_DEFAULT="$HCOM_FIXTURE_RESET_DEFAULT"
HCOM_FIXTURE_RESET_CLAUDE_SECOND="$HCOM_FIXTURE_RESET_SECOND"
unset HCOM_FIXTURE_RESET_DEFAULT HCOM_FIXTURE_RESET_SECOND
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset reviewer > "$fixture_dir/reset-output" || fail 'Claude-only reviewer reset'
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted reviewer on Codex, the default account; ready as ready-reviewer.' && "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'HCOM_ACCOUNT=default HCOM_TEAM_LABEL=saved reviewer:codex /saved/checkout'* ]] || fail 'Claude-only reviewer did not move to Codex'
unset HCOM_FIXTURE_RESET_CLAUDE_DEFAULT HCOM_FIXTURE_RESET_CLAUDE_SECOND

unset HCOM_FIXTURE_RESET_DEFAULT HCOM_FIXTURE_RESET_SECOND
_hcom_team_save_role fixture-origin-session '' scout 'HCOM_TEAM_LABEL=saved scout /saved/checkout' codex auto 2 || fail 'probe-failure reset command save'
HCOM_FIXTURE_RESET_PROBE_FAIL=1
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'quota-probe fallback reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send -s fixture-origin-session -b block:scout CODEX_HOME='*'/.codex-2 HCOM_ACCOUNT=2 HCOM_TEAM_LABEL=saved scout /saved/checkout'* && "$(<"$fixture_dir/reset-error")" == 'team-reset: could not check Codex usage; kept account 2.' ]] || fail 'quota-probe failure did not warn and keep the saved account'
unset HCOM_FIXTURE_RESET_PROBE_FAIL

# A header with no command is rejected before the running teammate is stopped.
print -rn -- '# hcom-team-role-v2 codex auto 2' > "$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout"
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'team-reset: invalid saved launch command for scout in Rex session fixture-origin-session.' team-reset scout
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key -s fixture-origin-session -b block:scout ctrl+c'* ]] || fail 'header-only command stopped the teammate'
functions[_hcom_quota_probe]="${functions[_hcom_quota_probe_before_reset]}"

print -rn -- 'HCOM_ACCOUNT=scout-agent team:scout' > "$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout"
print -rn -- 'HCOM_ACCOUNT=implementer-agent team:implementer' > "$XDG_STATE_HOME/hcom-team/fixture-origin-session/implementer"
print -rn -- 'HCOM_ACCOUNT=reviewer-agent team:reviewer' > "$XDG_STATE_HOME/hcom-team/fixture-origin-session/reviewer"
: > "$HCOM_FIXTURE_REX_CALLS"
team-reset scout >/dev/null || fail 'scout reset failed'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'block ls -s fixture-origin-session --json'*'send-key -s fixture-origin-session -b block:scout ctrl+c ctrl+c'*'block call process -s fixture-origin-session -b block:scout'*'send -s fixture-origin-session -b block:scout HCOM_ACCOUNT=scout-agent team:scout'*'send-key -s fixture-origin-session -b block:scout enter'* ]] || fail 'scout reset did not stop, check and replay its saved command'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s fixture-origin-session -b block:scout clear'* ]] || fail 'scout reset cleared its pane'

# Claude's shell has the public command but no private helpers. team-reset retries once in a full zsh that loads them.
mkdir -p "$fixture_dir/zdotdir"
cat > "$fixture_dir/zdotdir/.zshrc" <<'STUB'
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-core.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-workflow.zsh"
source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team.zsh"
STUB
: > "$HCOM_FIXTURE_REX_CALLS"
HCOM_FIXTURE_REPO_ROOT="$repo_root" ZDOTDIR="$fixture_dir/zdotdir" zsh -c 'source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team.zsh"; unfunction _hcom_team_reset_role; team-reset scout' > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error" || fail 'reset did not reload missing helpers'
[[ "$(<"$fixture_dir/reset-output")" == 'team-reset: restarted scout; ready as ready-scout.' && ! -s "$fixture_dir/reset-error" && "$(grep -c '^block ls -s fixture-origin-session --json$' "$HCOM_FIXTURE_REX_CALLS")" == 1 ]] || fail 'missing-helper reset did not restart scout exactly once'

# A retried reset still refuses a busy pane and passes on its failure.
export HCOM_FIXTURE_REX_BUSY_BLOCK=block:scout
: > "$HCOM_FIXTURE_REX_CALLS"
if HCOM_FIXTURE_REPO_ROOT="$repo_root" ZDOTDIR="$fixture_dir/zdotdir" zsh -c 'source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team.zsh"; unfunction _hcom_team_reset_role; team-reset scout' > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'missing-helper reset lost the inner failure status'
fi
[[ "$(<"$fixture_dir/reset-error")" == *"the scout pane in the 'Team' tab did not return to a shell prompt. Stop the agent there, or close the pane in Rex."* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s fixture-origin-session -b block:scout '* ]] || fail 'missing-helper reset typed into a busy pane'
unset HCOM_FIXTURE_REX_BUSY_BLOCK

# A shell that is already the retry fails instead of retrying again.
: > "$HCOM_FIXTURE_REX_CALLS"
if HCOM_TEAM_RESET_RETRIED=1 HCOM_FIXTURE_REPO_ROOT="$repo_root" ZDOTDIR="$fixture_dir/zdotdir" zsh -c 'source "$HCOM_FIXTURE_REPO_ROOT/aliases.hcom-team.zsh"; unfunction _hcom_team_reset_role; team-reset scout' > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'reset retried after the full shell lacked its helpers'
fi
[[ "$(<"$fixture_dir/reset-error")" == 'team-reset: a full interactive zsh did not load the team helpers.' && ! -s "$HCOM_FIXTURE_REX_CALLS" ]] || fail 'missing helpers caused a second retry'

: > "$HCOM_FIXTURE_REX_CALLS"
team-reset all >/dev/null || fail 'all-peer reset failed'
[[ "$(grep -c '^send-key .* ctrl+c ctrl+c$' "$HCOM_FIXTURE_REX_CALLS")" == 3 && "$(grep -c '^send-key .* enter$' "$HCOM_FIXTURE_REX_CALLS")" == 3 ]] || fail 'all-peer reset did not restart every teammate'
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *' clear'* ]] || fail 'all-peer reset cleared a pane'

# Every peer receives stop keys before the shared wait begins.
export HCOM_FIXTURE_RESET_READY=0
print -r -- '[{"tag":"fixture-implementer","status":"active"},{"tag":"fixture-reviewer","status":"listening"},{"tag":"fixture-scout","status":"blocked"}]' > "$HCOM_FIXTURE_AGENTS"
# Matching every pane ID keeps all peers busy for the entire shared wait.
export HCOM_FIXTURE_REX_BUSY_BLOCK=block:
export HCOM_FIXTURE_SLEEP_CALLS="$fixture_dir/stop-sleeps"
: > "$HCOM_FIXTURE_REX_CALLS"
: > "$HCOM_FIXTURE_SLEEP_CALLS"
if _hcom_team_stop_peers fixture-origin-session fixture-implementer block:implementer fixture-reviewer block:reviewer fixture-scout block:scout 2>"$fixture_dir/reset-error"; then
	fail 'busy peers were accepted after the shared wait'
fi
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" == *'send-key -s fixture-origin-session -b block:implementer ctrl+c ctrl+c'*'send-key -s fixture-origin-session -b block:reviewer ctrl+c ctrl+c'*'send-key -s fixture-origin-session -b block:scout ctrl+c ctrl+c'*'block call process'* && "$(wc -l < "$HCOM_FIXTURE_SLEEP_CALLS" | tr -d ' ')" == 24 ]] || fail 'peer stops did not share one deadline'
unset HCOM_FIXTURE_REX_BUSY_BLOCK HCOM_FIXTURE_SLEEP_CALLS
export HCOM_FIXTURE_RESET_READY=1
print -r -- '[]' > "$HCOM_FIXTURE_AGENTS"

unset REX_SESSION
assert_command_error 'team-reset: open the team in Rex before resetting a teammate.' team-reset scout
export REX_SESSION=fixture-origin-session
assert_command_error 'team-reset: usage: team-reset scout|implementer|reviewer|all' team-reset orchestrator
export HCOM_FIXTURE_REX_BLOCKS='{"blocks":[{"block_id":"block:orchestrator","label":"orchestrator"}]}'
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'team-reset: no scout pane in Rex session fixture-origin-session.' team-reset scout
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key '* ]] || fail 'missing scout pane received stop keys'
unset HCOM_FIXTURE_REX_BLOCKS
trash "$XDG_STATE_HOME/hcom-team/fixture-origin-session/scout" >/dev/null
: > "$HCOM_FIXTURE_REX_CALLS"
assert_command_error 'team-reset: no saved launch command for scout in Rex session fixture-origin-session.' team-reset scout
[[ "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send-key '* ]] || fail 'missing saved launch command received stop keys'
export HCOM_FIXTURE_REX_BUSY_BLOCK=block:reviewer
: > "$HCOM_FIXTURE_REX_CALLS"
if team-reset all > "$fixture_dir/reset-output" 2> "$fixture_dir/reset-error"; then
	fail 'all-peer reset succeeded despite a busy reviewer'
fi
[[ "$(<"$fixture_dir/reset-error")" == *"the reviewer pane in the 'Team' tab did not return to a shell prompt. Stop the agent there, or close the pane in Rex."* && "$(<"$fixture_dir/reset-output")" == *'restarted implementer; ready as ready-implementer.'* && "$(<"$HCOM_FIXTURE_REX_CALLS")" != *'send -s fixture-origin-session -b block:reviewer '* ]] || fail 'all-peer reset typed into a busy pane or stopped early'
unset HCOM_FIXTURE_REX_BUSY_BLOCK

print -r -- 'PASS: role launch, solo quota selection, learner and planning labels, insights layout, cleanup, and team reset'
