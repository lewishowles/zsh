# HCOM team reset and progress task cleanup.

# The text at the start of a saved teammate file's first line. The rest of
# that line names the teammate's agent, how its account was chosen and the
# account it last started on. A file without it holds only a command to replay.
typeset -g _HCOM_TEAM_ROLE_HEADER='# hcom-team-role-v2'

# HCOM statuses that mean a teammate can still be running.
typeset -g _HCOM_TEAM_LIVE_STATUSES='["active","listening","blocked"]'

# Reads the task's team address, status and full task record into `reply`.
# The address starts with the main checkout's folder name, so a team gets
# the same tags in the checkout and in any of its worktrees. Fails when
# Progress cannot read the task, the task slug is not safe for a tag, or
# Git cannot find the main checkout.
#
# @param  {string}  command_name
#     The public command shown in task errors.
#     Role launchers pass hcom to keep their existing plain message.
# @param  {string}  working_directory
#     Checkout containing the project's Progress records.
# @param  {string}  task_id
#     Task whose team address is needed.
_hcom_read_task_team() {
	local command_name="$1"  # Public command responsible for the task lookup.
	local working_directory="$2"  # Checkout used for the task lookup.
	local task_id="$3"  # Exact task ID used to find the Progress record.
	local task_json  # Selected task and its project record from Progress.
	local task_slug task_status  # The validated task slug and its status.
	local checkout_directory checkout_tag  # Main checkout used to name the team.

	if ! task_json="$(cd "$working_directory" && progress task get "$task_id" --json 2>/dev/null)" || ! jq -e --arg task_id "$task_id" '.ok == true and .data.id == $task_id and (.data.slug | type == "string")' >/dev/null 2>&1 <<<"$task_json"; then
		_hcom_command_error "$command_name" 'could not read task ' "$task_id" ' in ' "$working_directory" '.'
		return 1
	fi

	task_slug="$(jq -r '.data.slug' <<<"$task_json")"
	task_status="$(jq -r '.data.status // ""' <<<"$task_json")"
	if [[ -z "$task_slug" || "$task_slug" == -* || "$task_slug" == *- || "$task_slug" == *[^a-z0-9-]* ]]; then
		_hcom_command_error "$command_name" 'invalid Progress task slug: ' "$task_slug"
		return 1
	fi

	if ! checkout_directory="$(_hcom_team_main_checkout "$working_directory")"; then
		_hcom_command_error "$command_name" 'could not find the main checkout for ' "$working_directory" '.'
		return 1
	fi
	# Ignore a tag inherited from a running task team, so the tag comes from this checkout's folder.
	checkout_tag="$(HCOM_TEAM_PROJECT_TAG="" _hcom_scoped_tag "$command_name" "$checkout_directory")" || return 1

	reply=("$checkout_tag" "$task_slug" "$task_status" "$task_json")
}

# Checks a Progress worktree response for a task and sets reply to the
# checkout's folder when that folder exists.
#
# Returns 0 on success. Returns 2 when Progress has no checkout for the task,
# with Progress's message in reply, so the caller decides whether that is an
# error. Returns 1 after printing an error for any other Progress failure or
# when the recorded folder is missing from disk, unless the caller allows that.
#
# @param  {string}  command_name
#     The public command shown in checkout errors.
#     Role launchers pass hcom to keep their existing plain message.
# @param  {string}  checkout_json
#     Response from Progress worktree get or ensure.
# @param  {string}  task_id
#     Task whose checkout the response describes.
# @param  {string}  allow_missing_folder
#     1 to treat a recorded checkout whose folder is gone as no checkout; 0 or omitted to refuse.
_hcom_check_checkout_response() {
	local command_name="$1"  # Public command responsible for the checkout.
	local checkout_json="$2"  # Progress response to validate.
	local task_id="$3"  # Expected task ID in a successful response.
	local allow_missing_folder="${4:-0}"  # Whether a missing recorded folder is allowed.
	local checkout_message  # Error message returned by Progress.
	local checkout_path  # Existing managed checkout path.

	if jq -e '.ok == false and .error.code == "not-found"' >/dev/null 2>&1 <<<"$checkout_json"; then
		reply=("$(jq -r '.error.message // "managed checkout not found."' <<<"$checkout_json")")
		return 2
	fi

	if ! jq -e --arg task_id "$task_id" '.ok == true and .data.task_id == $task_id and (.data.path | type == "string") and (.data.path | startswith("/"))' >/dev/null 2>&1 <<<"$checkout_json"; then
		checkout_message="$(jq -r '.error.message // empty' <<<"$checkout_json" 2>/dev/null)"
		_hcom_command_error "$command_name" '' "${checkout_message:-could not resolve the managed checkout.}"
		return 1
	fi

	checkout_path="$(jq -r '.data.path' <<<"$checkout_json")"
	if [[ ! -d "$checkout_path" ]]; then
		if (( allow_missing_folder )); then
			reply=("")
			return 0
		fi
		_hcom_command_error "$command_name" 'managed checkout not found: ' "$checkout_path"
		return 1
	fi

	reply=("$checkout_path")
}

# Looks up the checkout Progress has recorded for a task and sets reply to its
# folder, or to an empty string when the task has no checkout yet.
#
# Returns 1 after printing an error when Progress fails or a required recorded
# folder is missing, so the launch stops instead of using the wrong folder.
#
# @param  {string}  command_name
#     The public command shown in checkout errors.
# @param  {string}  original_directory
#     Checkout whose Progress project owns the task.
# @param  {string}  task_id
#     Task whose checkout may already exist.
# @param  {string}  allow_missing_folder
#     1 to treat a recorded checkout whose folder is gone as no checkout; 0 or omitted to refuse.
_hcom_get_launch_checkout() {
	local command_name="$1"  # Public command responsible for the checkout.
	local original_directory="$2"  # Checkout used for the Progress lookup.
	local task_id="$3"  # Task whose recorded checkout is requested.
	local allow_missing_folder="${4:-0}"  # Whether a missing recorded folder is allowed.
	local checkout_json  # Response from Progress worktree get.

	checkout_json="$(cd "$original_directory" && progress worktree get "$task_id" --json 2>/dev/null)"
	_hcom_check_checkout_response "$command_name" "$checkout_json" "$task_id" "$allow_missing_folder"
	case "$?" in
		0) ;;
		2) reply=("") ;;
		*) return 1 ;;
	esac
}

# Prints the main checkout of the repository that holds a folder, whether the
# folder is in that checkout or in one of its linked worktrees.
# Returns 1 when the folder is not in a normal Git checkout.
#
# @param  {string}  working_directory
#     Folder to look up.
_hcom_team_main_checkout() {
	# Folder to look up.
	local working_directory="$1"
	# Git directory shared by the repository's worktrees.
	local common_directory

	common_directory="$(git -C "$working_directory" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 1
	[[ "${common_directory:t}" == .git ]] || return 1

	print -r -- "${common_directory:h}"
}

# Prints the account settings to type before a role's launch command.
#
# Rex panes start fresh shells that don't inherit this shell's exported
# environment, so an active account override has to be typed with the command.
#
# @param  {string}  account
#     The role's account. Account 2 selects that provider's second config
#     directory. An empty account keeps the calling shell's override, which is
#     how forced launches keep their account. Any other value sets only
#     HCOM_ACCOUNT.
# @param  {string}  provider
#     The role's provider, claude or codex.
_hcom_team_role_environment() {
	# The role's account number.
	local account="$1"
	# The role's provider, claude or codex.
	local provider="$2"
	# Config directory for the second account.
	local account_directory

	if [[ "$account" == 2 ]]; then
		if [[ "$provider" == claude ]]; then
			account_directory="$HOME/.claude-2"
			print -rn -- "CLAUDE_CONFIG_DIR=${(q)account_directory} HCOM_ACCOUNT=2 "
		else
			account_directory="$HOME/.codex-2"
			print -rn -- "CODEX_HOME=${(q)account_directory} HCOM_ACCOUNT=2 "
		fi
	else
		if [[ -n "$account" ]]; then
			print -rn -- "HCOM_ACCOUNT=$account "
		else
			print -rn -- "$(_hcom_account_environment)HCOM_ACCOUNT=${HCOM_ACCOUNT:-default} "
		fi
	fi
}

# Stops the agents in teammate panes, leaving the panes open.
#
# Sends Ctrl-C to every pane first, then waits up to about five seconds for all
# of them together. Sets reply to the panes whose shell is back in charge of the
# terminal, which are safe to type into. A role that HCOM no longer lists as live
# counts as stopped but stays out of reply, because its pane may still be running
# something. Returns non-zero when any teammate is still running after the wait.
#
# @param  {string}  session_id
#     Rex session that contains the team.
# @param  {string}  ...
#     Alternating exact HCOM tags and teammate pane IDs. An empty tag uses only
#     the pane check.
_hcom_team_stop_peers() {
	# Team session containing the peer panes.
	local session_id="$1"
	# Teammate pane IDs and their matching role tags.
	local -a blocks=() tags=()
	# Current pane receiving stop keys or a timeout warning.
	local block_id
	# Position of the current teammate in blocks and tags.
	local index
	# Role named by the current teammate's tag, or empty when the tag has none.
	local role
	# HCOM agent list shared by the current poll.
	local agents_json
	# Number of polls under the shared five-second deadline.
	local attempt
	# Each pane's result: idle when its shell owns the terminal, stopped when HCOM no longer lists its role.
	local -A resolved=()
	# Whether any peer still needs a poll.
	local pending
	# Whether exact tags were supplied for an HCOM status check.
	local has_role_tags=0
	# Whether any teammate was still running when the wait ended.
	local stop_status=0
	reply=()
	shift
	while (( $# >= 2 )); do
		tags+=("$1")
		[[ -z "$1" ]] || has_role_tags=1
		blocks+=("$2")
		shift 2
	done
	for block_id in "${blocks[@]}"; do
		command rex send-key -s "$session_id" -b "$block_id" ctrl+c ctrl+c || :
	done
	for attempt in {1..25}; do
		agents_json=""
		if (( has_role_tags )); then
			agents_json="$(command hcom list --json 2>/dev/null)" || agents_json=""
			jq -e 'type == "array"' >/dev/null 2>&1 <<<"$agents_json" || agents_json=""
		fi
		_hcom_team_poll_stopping_peers "$session_id" "$agents_json"
		(( pending )) || break
		(( attempt == 25 )) || sleep 0.2
	done
	for (( index = 1; index <= ${#blocks}; index++ )); do
		block_id="${blocks[index]}"
		if [[ -z "${resolved[$block_id]:-}" ]]; then
			role="${tags[index]##*-}"
			case "$role" in
				orchestrator|implementer|reviewer|scout) ;;
				*) role="" ;;
			esac
			print -ru2 -- "team: $(_hcom_team_pane_name "$session_id" "$role" "$block_id") did not return to a shell prompt. Stop the agent there, or close the pane in Rex."
			stop_status=1
		fi
	done
	return "$stop_status"
}

# Checks, once, each pane that has not stopped yet. Reads blocks, tags and resolved
# from _hcom_team_stop_peers, and updates resolved, reply and pending there.
#
# @param  {string}  session_id
#     Rex session that contains the team.
# @param  {string}  agents_json
#     Current HCOM agent list, or empty when unavailable.
_hcom_team_poll_stopping_peers() {
	# Team session containing the peer panes.
	local session_id="$1"
	# HCOM agent list shared by this poll.
	local agents_json="$2"
	# Index of the peer inspected during this poll.
	local index
	# Current pane and its exact role tag.
	local block_id tag
	# Rex process details for the current pane.
	local process_json

	pending=0
	for (( index = 1; index <= ${#blocks}; index++ )); do
		block_id="${blocks[index]}"
		tag="${tags[index]}"
		[[ -z "${resolved[$block_id]:-}" ]] || continue
		if process_json="$(command rex block call process -s "$session_id" -b "$block_id")" && _hcom_team_pane_is_idle "$process_json"; then
			resolved[$block_id]=idle
			reply+=("$block_id")
		elif [[ -n "$tag" && -n "$agents_json" ]] && ! _hcom_team_role_is_live "$tag" "$agents_json"; then
			resolved[$block_id]=stopped
		else
			pending=1
		fi
	done
}

# Succeeds when HCOM still lists the exact role as live.
#
# @param  {string}  tag
#     Exact HCOM role tag.
# @param  {string}  agents_json
#     Agent list returned by HCOM.
_hcom_team_role_is_live() {
	jq -e --arg tag "$1" --argjson live_statuses "$_HCOM_TEAM_LIVE_STATUSES" 'type == "array" and any(.[]; .tag == $tag and (.status as $status | $live_statuses | index($status) != null))' >/dev/null 2>&1 <<<"$2"
}

# Succeeds when the pane's shell is in charge of its terminal, so typed text
# reaches the shell rather than a running agent.
#
# Follows the pane's processes down through single-child wrappers such as login
# and lig to the first shell. Fails when the tree looks unexpected or ps cannot
# read it, so an unknown pane is treated as busy.
#
# @param  {string}  process_json
#     Process details returned by Rex for the pane.
_hcom_team_pane_is_idle() {
	# The process being inspected, starting from the pane's top process in Rex.
	local process_id="$(jq -r '.child.pid // empty' <<<"$1")"
	# Process state and command reported by ps.
	local process_line
	# Parsed process state and command.
	local -a process_fields
	# Child process IDs reported by pgrep.
	local -a children
	# Process command without its path or login-shell prefix.
	local command_name
	# Steps taken through wrapper processes, capped in case the tree is unexpected.
	local depth
	[[ "$process_id" == <-> ]] || return 1
	for depth in {1..5}; do
		process_line="$(command ps -p "$process_id" -o stat= -o comm= 2>/dev/null)" || return 1
		process_fields=("${=process_line}")
		(( ${#process_fields} == 2 )) || return 1
		command_name="${process_fields[2]:t}"
		command_name="${command_name#-}"
		if [[ "$command_name" == (zsh|bash|sh|fish) ]]; then
			# A + in the process state means the shell owns the terminal.
			[[ "${process_fields[1]}" == *+* ]]
			return $?
		fi
		children=("${(@f)$(command pgrep -P "$process_id" 2>/dev/null)}")
		(( ${#children} == 1 )) || return 1
		process_id="${children[1]}"
	done
	return 1
}

# Prints the panes in a team's tab, in the same format as `rex block ls`. With no
# tab ID, it looks for an older team instead: it prints the panes in the tab of
# that team's orchestrator pane, or the panes in every tab without saved launch
# commands when no orchestrator pane can be the older team's. It returns 2 when
# several orchestrator panes could be the older team's, and 1 when Rex cannot be
# read.
#
# @param  {string}  session_id
#     Rex session containing the tab.
# @param  {string}  window_id
#     Team tab, or empty for older sessions without a saved tab.
# @param  {string}  blocks_json
#     The session's pane listing, if the caller has already read it.
_hcom_team_blocks_in_window() {
	# Rex session containing the tab.
	local session_id="$1"
	# Team tab, when known.
	local window_id="$2"
	# The session's pane listing, read here when the caller has none.
	local blocks_json="${3:-}"
	# Tab of the older team's orchestrator pane, when one can be identified.
	local older_window_id=""
	# Tabs with saved launch commands, which belong to newer teams.
	local -a saved_windows
	# A folder of saved launch commands, named after its tab.
	local saved_window

	if [[ -z "$blocks_json" ]]; then
		blocks_json="$(command rex block ls -s "$session_id" --json)" || return 1
	fi

	if [[ -n "$window_id" ]]; then
		jq -c --arg id "$window_id" '.blocks |= map(select(.window_id == $id))' <<<"$blocks_json"
	else
		_hcom_team_older_tab "$session_id" "$blocks_json" || return 1
		if (( reply[2] > 1 )); then
			return 2
		fi
		older_window_id="${reply[1]}"
		for saved_window in "$(_hcom_team_state_directory "$session_id")"/*(N/); do
			saved_windows+=("${saved_window:t}")
		done
		jq -c --arg older "$older_window_id" '.blocks |= map(select((.window_id == null or (.window_id as $id | ($ARGS.positional | index($id) | not))) and ($older == "" or .window_id == $older)))' --args "${saved_windows[@]}" <<<"$blocks_json"
	fi
}

# Reads a task's saved Rex session and tab. Sets reply=(session ID, tab ID); the
# tab ID is empty for an older record, which holds only the session ID.
#
# @param  {string}  task_session_file
#     File that links a task to its team.
_hcom_team_read_task_record() {
	# File that links a task to its team.
	local task_session_file="$1"
	# The record's lines: the session ID, then the tab ID when there is one.
	local -a lines

	lines=("${(@f)$(<"$task_session_file")}")
	reply=("${lines[1]:-}" "${lines[2]:-}")
}

# Finds the tab of an older team, whose record has no tab ID. Only orchestrator
# panes in tabs without a folder of saved launch commands can be that team's,
# because a newer team saves that folder as soon as its panes start and an older
# team never does. Sets reply=(tab ID, number of those panes). The tab ID is empty
# unless exactly one pane qualifies and Rex gave it a tab ID.
#
# @param  {string}  session_id
#     Rex session containing the panes.
# @param  {string}  blocks_json
#     Pane listing for the session.
_hcom_team_older_tab() {
	# Rex session containing the panes.
	local session_id="$1"
	# Pane listing for the session.
	local blocks_json="$2"
	# All orchestrator panes in the session.
	local orchestrator_json
	# Number of orchestrator panes that could be the older team's. A pane with no
	# tab ID always counts.
	local count
	# Tab of the last pane that could be the older team's.
	local window_id=""
	# Tab of a candidate orchestrator pane.
	local candidate_window_id
	# Tabs named by orchestrator panes.
	local candidate_windows

	orchestrator_json="$(jq -c '[.blocks[] | select(.label == "orchestrator")]' <<<"$blocks_json")" || return 1
	count="$(jq '[.[] | select(.window_id == null)] | length' <<<"$orchestrator_json")" || return 1
	candidate_windows="$(jq -r '.[] | .window_id // empty' <<<"$orchestrator_json")" || return 1

	# Left unquoted so that an empty list runs the loop no times.
	for candidate_window_id in ${(f)candidate_windows}; do
		if [[ ! -d "$(_hcom_team_state_directory "$session_id" "$candidate_window_id")" ]]; then
			(( count += 1 ))
			window_id="$candidate_window_id"
		fi
	done

	(( count == 1 )) || window_id=""
	reply=("$window_id" "$count")
}

# Prints the ID of the first pane labelled with a role, or nothing when no pane has that label.
#
# @param  {string}  blocks_json
#     Pane listing from rex block ls for the team session.
# @param  {string}  role
#     Role label to look for.
_hcom_team_role_block() {
	# Pane listing for the team session.
	local blocks_json="$1"
	# Role label to look for.
	local role="$2"
	# Every pane ID with that label, one per line.
	local block_id

	block_id="$(jq -r --arg role "$role" '.blocks[] | select(.label == $role) | .block_id' <<<"$blocks_json")" || return 1
	print -r -- "${block_id%%$'\n'*}"
}

# Closes the implementer, reviewer and scout panes of a cleaned-up task's Rex
# team, then forgets the task's saved session so the next launch can build a
# team in the orchestrator's tab.
# The orchestrator pane and the pane running cleanup stay open, and a pane
# still running an agent is left open with a message.
# Returns non-zero when Rex cannot list the session or its panes, or when the
# saved session cannot be forgotten.
#
# @param  {string}  task_id
#     Task whose worktree was cleaned up.
_hcom_team_cleanup_task() {
	# Task whose worktree was cleaned up.
	local task_id="$1"
	# File naming the Rex session saved for the task.
	local task_session_file="$(_hcom_team_task_record_path "$task_id")"
	[[ -f "$task_session_file" ]] || return 0
	# Rex session saved for the task.
	_hcom_team_read_task_record "$task_session_file"
	local session_id="${reply[1]}"
	[[ -n "$session_id" ]] || return 0
	# Tab saved for the task, absent from older records.
	local window_id="${reply[2]}"
	# Whether the record is an older one, with its commands in the session folder.
	local legacy_record=0
	[[ -n "$window_id" ]] || legacy_record=1
	# Labelled panes in that session, then only those in the team's tab.
	local blocks_json
	# Teammate role currently being inspected.
	local role
	# Pane carrying the teammate role.
	local block_id
	# Foreground process for that pane.
	local process_json
	# Open Rex sessions.
	local sessions_json
	# Whether the saved Rex session is still open.
	local session_present
	# The exit status of the tab lookup, where 2 means several tabs could hold the team.
	local lookup_status

	sessions_json="$(command rex ls --json)" || return 1
	session_present="$(jq -r --arg id "$session_id" 'any(.sessions[]; .session_id == $id)' <<<"$sessions_json")" || return 1
	if [[ "$session_present" != true ]]; then
		_hcom_team_forget_session "$task_id" "$session_id" "$window_id" "$legacy_record"
		return $?
	fi

	blocks_json="$(command rex block ls -s "$session_id" --json)" || return 1
	if [[ -z "$window_id" ]]; then
		_hcom_team_older_tab "$session_id" "$blocks_json" || return 1
		window_id="${reply[1]}"
	fi
	blocks_json="$(_hcom_team_blocks_in_window "$session_id" "$window_id" "$blocks_json")"
	lookup_status=$?
	if (( lookup_status )); then
		if (( lookup_status == 2 )); then
			print -u2 -- "cleanup: cannot tell which tab holds this task's team in Rex session $session_id; its saved state was kept."
		else
			print -u2 -- "cleanup: could not inspect Rex session $session_id; its saved state was kept."
		fi
		return 1
	fi
	# The saved tab has closed while its session stays open, so no panes need closing.
	if [[ -n "$window_id" && "$(jq '.blocks | length' <<<"$blocks_json")" == 0 ]]; then
		_hcom_team_forget_session "$task_id" "$session_id" "$window_id" "$legacy_record"
		return $?
	fi
	for role in implementer reviewer scout; do
		block_id="$(_hcom_team_role_block "$blocks_json" "$role")" || return 1
		[[ -n "$block_id" && "$block_id" != "${REX_BLOCK:-}" ]] || continue
		if ! process_json="$(command rex block call process -s "$session_id" -b "$block_id")"; then
			print -u2 -- "cleanup: $(_hcom_team_pane_name "$session_id" "$role" "$block_id" "$window_id") was left open because its process could not be checked. Check it in Rex before closing it."
			continue
		fi
		if _hcom_team_pane_is_idle "$process_json"; then
			if ! command rex block close "$block_id" -s "$session_id"; then
				print -u2 -- "cleanup: $(_hcom_team_pane_name "$session_id" "$role" "$block_id" "$window_id") could not be closed. Close it in Rex."
			fi
		else
			print -u2 -- "cleanup: $(_hcom_team_pane_name "$session_id" "$role" "$block_id" "$window_id") was left open because an agent is still running there. Stop that agent, then close the pane in Rex."
		fi
	done

	_hcom_team_forget_session "$task_id" "$session_id" "$window_id" "$legacy_record"
}

# Moves the task's session and tab record and that team's saved commands to the
# trash, so the launcher no longer treats that tab as a team's.
#
# @param  {string}  task_id
#     Task mapped to the session, or empty for a root team.
# @param  {string}  session_id
#     Rex session whose saved launch commands should be forgotten.
# @param  {string}  window_id
#     Team tab, or empty when the tab is not known. An empty tab also removes the
#     commands in the session's shared folder.
# @param  {number}  legacy_record
#     1 when the task's record is an older one, whose commands are in the
#     session's shared folder.
_hcom_team_forget_session() {
	# Task mapped to the session.
	local task_id="$1"
	# Rex session to forget.
	local session_id="$2"
	# Tab owned by the task, when known.
	local window_id="${3:-}"
	# Whether the commands in the session's shared folder belong to this task.
	local legacy_record="${4:-0}"
	# File linking the task to the session.
	local task_session_file="$(_hcom_team_task_record_path "$task_id")"
	# Saved launch commands for the team.
	local state_directory="$(_hcom_team_state_directory "$session_id" "$window_id")"

	if [[ -n "$task_id" && -f "$task_session_file" ]]; then
		trash "$task_session_file" || return 1
	fi
	if [[ -n "$window_id" && -d "$state_directory" ]]; then
		trash "$state_directory" || return 1
	fi
	if (( legacy_record )) || [[ -z "$window_id" ]]; then
		# Session folder holding an older team's commands and other teams' tab folders.
		local session_directory="$(_hcom_team_state_directory "$session_id")"
		if [[ -d "$session_directory" ]]; then
			# Other teams' tab folders sit inside this folder, so it stays while any exist.
			if [[ -n "$(print -r -- "$session_directory"/*(N/))" ]]; then
				# One saved command belonging to the older team.
				local role_file
				for role_file in "$session_directory"/{orchestrator,reviewer,implementer,scout}(N.); do
					trash "$role_file" || return 1
				done
			else
				trash "$session_directory" || return 1
			fi
		fi
	fi
	if [[ -d "$(_hcom_team_state_directory "$session_id")" ]]; then
		# rmdir leaves the folder in place while another team's commands are in it.
		rmdir "$(_hcom_team_state_directory "$session_id")" 2>/dev/null || true
	fi
}

# Saves what a reset needs to start a role again. The orchestrator's file holds
# its launch command. A teammate's file starts with a header line naming its
# agent, how its account was chosen and the account it last started on. The
# command for that agent follows on the next line, then the command for the other
# agent on the line after, when one was saved.
#
# @param  {string}  session_id
#     Rex session that contains the role's pane.
# @param  {string}  window_id
#     Tab containing the role's pane, when known.
# @param  {string}  role
#     Role used to name the saved command file.
# @param  {string}  saved_command
#     Exact command to save. The caller removes the account prefix for auto allocation.
# @param  {string}  provider
#     Teammate's agent, or empty for the orchestrator, whose file is run with
#     source and so stays a plain command.
# @param  {string}  allocation_mode
#     Whether the account was chosen by usage (auto) or forced by the launching
#     shell (forced).
# @param  {string}  account
#     The account the teammate is starting on: default, 1 or 2.
# @param  {string}  other_command
#     The same role's command for the other agent, without an account prefix.
_hcom_team_save_role() {
	# Rex session that contains the role's pane.
	local session_id="$1"
	# Tab containing the role's pane, when known.
	local window_id="$2"
	# Role that names the saved command file.
	local role="$3"
	# Exact command to keep for a later reset.
	local saved_command="$4"
	# Teammate's agent, or empty for the orchestrator.
	local provider="${5:-}"
	# Whether the account was chosen by usage or forced by the launching shell.
	local allocation_mode="${6:-}"
	# The account the teammate is starting on.
	local account="${7:-default}"
	# Command that launches this teammate on the other agent.
	local other_command="${8:-}"
	# Folder holding this team's saved teammate commands.
	local state_directory="$(_hcom_team_state_directory "$session_id" "$window_id")"

	mkdir -p "$state_directory" || return 1
	if [[ -n "$provider" ]]; then
		print -rn -- "$_HCOM_TEAM_ROLE_HEADER $provider $allocation_mode $account"$'\n'"$saved_command" > "$state_directory/$role" || return 1
		if [[ -n "$other_command" ]]; then
			print -rn -- $'\n'"$other_command" >> "$state_directory/$role" || return 1
		fi
	else
		print -rn -- "$saved_command" > "$state_directory/$role" || return 1
	fi
}

# Prints the folder that holds a team's saved launch commands: one folder per
# tab, or the session's shared folder for an older team with no tab ID.
#
# @param  {string}  session_id
#     Rex session that the commands belong to.
# @param  {string}  window_id
#     Tab containing the team, when known.
_hcom_team_state_directory() {
	# Rex session that the commands belong to.
	local session_id="$1"
	# Tab containing the team, when known.
	local window_id="${2:-}"

	if [[ -n "$window_id" ]]; then
		print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/hcom-team/$session_id/$window_id"
	else
		print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/hcom-team/$session_id"
	fi
}

# Prints the file linking a task to its saved Rex session and tab.
#
# @param  {string}  task_id
#     Task whose record path is needed.
_hcom_team_task_record_path() {
	# Task whose record path is needed.
	local task_id="${1:-}"

	print -r -- "${XDG_STATE_HOME:-$HOME/.local/state}/hcom-team/tasks/$task_id"
}

# Prints the tab ID for a pane in a Rex pane listing.
#
# @param  {string}  block_id
#     Pane whose tab is needed.
# @param  {string}  blocks_json
#     Rex pane listing for its session.
_hcom_team_block_window() {
	# Pane whose tab is needed.
	local block_id="$1"
	# Rex pane listing for its session.
	local blocks_json="$2"

	jq -r --arg id "$block_id" '.blocks[] | select(.block_id == $id) | .window_id // empty' <<<"$blocks_json"
}

# Prints a plain name for a team pane, such as "the scout pane in the 'x' tab",
# for messages the user acts on. With no role given, the role comes from the
# pane's Rex label. A tab whose name cannot be found is called Team, as in the
# team selector.
#
# @param  {string}  session_id
#     Rex session containing the pane.
# @param  {string}  role
#     Pane role, or empty when no role is known.
# @param  {string}  block_id
#     Pane whose tab is needed.
# @param  {string}  window_id
#     Known tab ID, when the caller has one.
_hcom_team_pane_name() {
	# Rex session containing the pane.
	local session_id="$1"
	# Pane role, when known.
	local role="$2"
	# Pane whose tab is needed.
	local block_id="$3"
	# Known tab ID, when supplied.
	local window_id="${4:-}"
	# Rex pane listing used to locate the tab and its fallback name.
	local blocks_json
	# Rex tab listing used to read its label.
	local windows_json
	# Resolved tab name.
	local tab_name=Team

	blocks_json="$(command rex block ls -s "$session_id" --json 2>/dev/null)" || blocks_json='{"blocks":[]}'
	if [[ -z "$role" ]]; then
		role="$(jq -r --arg id "$block_id" '.blocks[] | select(.block_id == $id) | .label // empty' <<<"$blocks_json")" || role=""
		case "$role" in
			orchestrator|implementer|reviewer|scout) ;;
			*) role="" ;;
		esac
	fi
	if [[ -z "$window_id" ]]; then
		window_id="$(_hcom_team_block_window "$block_id" "$blocks_json")" || window_id=""
	fi

	if [[ -n "$window_id" ]]; then
		windows_json="$(command rex window ls -s "$session_id" --json 2>/dev/null)" || windows_json='{"windows":[]}'
		tab_name="$(_hcom_team_tab_name "$session_id" "$window_id" "$blocks_json" "$windows_json")" || tab_name=Team
	fi

	if [[ -n "$role" ]]; then
		print -r -- "the $role pane in the '$tab_name' tab"
	else
		print -r -- "a leftover team pane in the '$tab_name' tab"
	fi
}

# Stops one teammate and starts it again in the same Rex pane. An auto-allocated
# teammate keeps its saved account while that account has at least 5% usage
# left. It uses the other account when needed, then the other agent when both
# accounts are spent. A forced account or an older saved command is replayed as saved.
#
# Refuses without touching the pane when no pane has the role's label, no launch
# command was saved for it, or no saved agent has an account with 5% left. Does
# not type the command when the agent is still running after the stop keys.
#
# @param  {string}  session_id
#     Rex session that contains the team.
# @param  {string}  blocks_json
#     Pane listing for the team's tab.
# @param  {string}  window_id
#     Tab containing the team, when known.
# @param  {string}  role
#     Teammate role to restart.
_hcom_team_reset_role() {
	# Rex session that contains the team.
	local session_id="$1"
	# Pane listing for the team's tab.
	local blocks_json="$2"
	# Tab containing the team, when known.
	local window_id="$3"
	# Teammate role to restart.
	local role="$4"
	# Pane labelled with the role.
	local block_id
	# File holding the teammate's saved launch details.
	local command_file="$(_hcom_team_state_directory "$session_id" "$window_id")/$role"
	# The tab whose folder holds the saved file, empty when an older team's session folder holds it.
	local saved_window_id="$window_id"
	if [[ -n "$window_id" && ! -d "$(_hcom_team_state_directory "$session_id" "$window_id")" ]]; then
		# A team with no tab folder is an older team, whose commands are in the session folder.
		command_file="$(_hcom_team_state_directory "$session_id")/$role"
		saved_window_id=""
	fi
	# Command to type in the pane, with the account chosen for this reset.
	local launch_command
	# The text of the role's saved file.
	local saved_contents
	# The account chosen for this reset and the account named in the saved file.
	local reset_account saved_account
	# The command without its account prefix, written back to the saved file after a switch.
	local saved_command
	# The agent named in the saved file, the agent chosen for this reset, and the command for the agent not chosen.
	local saved_provider reset_provider other_command
	# JSON array of the names of agents that were live before the replacement started.
	local existing_names
	# The team's folder, which a saved command in the current format names as its last word.
	local working_directory
	# The launch command split into shell words.
	local -a launch_words
	# Name assigned to the restarted teammate by HCOM.
	local ready_name
	# Whether the reset selected a different account or agent from the saved choice.
	local account_changed=0
	# Whether the new account details could not be saved for the next reset.
	local save_failed=0

	block_id="$(_hcom_team_role_block "$blocks_json" "$role")" || return 1
	if [[ -z "$block_id" ]]; then
		_hcom_command_error team-reset "no $role pane in Rex session $session_id."
		return 1
	fi

	if [[ ! -s "$command_file" ]]; then
		_hcom_command_error team-reset "no saved launch command for $role in Rex session $session_id."
		return 1
	fi

	saved_contents="$(<"$command_file")"
	_hcom_team_reset_command "$saved_contents" "$role" "$session_id" || return 1
	launch_command="${reply[1]}"
	reset_account="${reply[2]:-}"
	saved_command="${reply[3]:-}"
	saved_provider="${reply[4]:-}"
	saved_account="${reply[5]:-}"
	reset_provider="${reply[6]:-}"
	other_command="${reply[7]:-}"

	if ! existing_names="$(command hcom list --json 2>/dev/null)" || ! jq -e 'type == "array"' >/dev/null 2>&1 <<<"$existing_names"; then
		_hcom_command_error team-reset 'cannot check which agents are live.'
		return 1
	fi
	existing_names="$(jq -c '[.[] | .name | select(type == "string")]' <<<"$existing_names")"

	launch_words=("${(z)launch_command}")
	working_directory="${(Q)launch_words[-1]}"
	if [[ "$working_directory" != /* ]]; then
		working_directory=""
	fi

	if [[ -n "$reset_account" && ( "$reset_account" != "$saved_account" || "$reset_provider" != "$saved_provider" ) ]]; then
		account_changed=1
	fi

	if ! _hcom_team_stop_peers "$session_id" "" "$block_id"; then
		_hcom_command_error team-reset "$role was not restarted."
		return 1
	fi

	_hcom_workflow_type_rex_command "$session_id" "$block_id" "$launch_command" || return 1
	if (( account_changed )); then
		if ! _hcom_team_save_role "$session_id" "$saved_window_id" "$role" "$saved_command" "$reset_provider" auto "$reset_account" "$other_command"; then
			save_failed=1
		fi
	fi

	if ! ready_name="$(_hcom_team_wait_ready "$role" "$working_directory" "$existing_names")"; then
		print -u2 -- "team-reset: $role restarted but did not become ready in HCOM within 90s."
		return 1
	fi

	_hcom_team_reset_report "$role" "$ready_name" "$account_changed" "$reset_provider" "$saved_provider" "$reset_account" "$saved_account" "$save_failed"
}

# Prints the line saying the restarted teammate is ready. Fails after printing
# the save error when the reset could not save its new account choice.
#
# @param  {string}  role
#     Teammate role that restarted.
# @param  {string}  ready_name
#     Name assigned to the restarted teammate.
# @param  {integer}  account_changed
#     Whether the reset chose a different account or agent.
# @param  {string}  reset_provider
#     Agent chosen for this reset.
# @param  {string}  saved_provider
#     Agent named in the saved command.
# @param  {string}  reset_account
#     Account chosen for this reset.
# @param  {string}  saved_account
#     Account named in the saved command.
# @param  {integer}  save_failed
#     Whether the new account choice could not be saved.
_hcom_team_reset_report() {
	# Teammate role that restarted.
	local role="$1"
	# Name assigned to the restarted teammate.
	local ready_name="$2"
	# Whether the reset chose a different account or agent.
	local account_changed="$3"
	# Agent chosen for this reset.
	local reset_provider="$4"
	# Agent named in the saved command.
	local saved_provider="$5"
	# Account chosen for this reset.
	local reset_account="$6"
	# Account named in the saved command.
	local saved_account="$7"
	# Whether the new account choice could not be saved.
	local save_failed="$8"

	if (( account_changed )); then
		if [[ "$reset_provider" != "$saved_provider" ]]; then
			print -r -- "team-reset: restarted $role on ${(C)reset_provider}, $(_hcom_team_account_label "$reset_account"); ready as $ready_name."
		else
			print -r -- "team-reset: restarted $role on $(_hcom_team_account_label "$reset_account"); ready as $ready_name."
		fi
	else
		print -r -- "team-reset: restarted $role; ready as $ready_name."
	fi

	if (( save_failed )); then
		if [[ "$reset_provider" != "$saved_provider" ]]; then
			_hcom_command_error team-reset "could not save ${(C)reset_provider} $(_hcom_team_account_label "$reset_account") for $role, so the next reset checks ${(C)saved_provider} $(_hcom_team_account_label "$saved_account") first."
		else
			_hcom_command_error team-reset "could not save $(_hcom_team_account_label "$reset_account") for $role, so the next reset checks $(_hcom_team_account_label "$saved_account") first."
		fi
		return 1
	fi
}

# Prints the name of the agent that joined HCOM for a restarted role, checking once
# a second for up to 90 seconds. On timeout, it says why each new agent did not count
# as the replacement, or that no new agent joined.
#
# @param  {string}  role
#     Teammate role to find.
# @param  {string}  working_directory
#     Directory named in the saved command, or empty for a legacy command.
# @param  {string}  existing_names
#     JSON array of agent names present before the replacement launched.
_hcom_team_wait_ready() {
	# Teammate role to find.
	local role="$1"
	# Directory named in the saved command, if any.
	local working_directory="$2"
	# Names present before the replacement launched.
	local existing_names="$3"
	# Live agent records returned by HCOM on this check.
	local agents_json
	# Name of the first matching replacement.
	local ready_name
	# Number of checks completed.
	local attempt
	# New agents that did not count as the replacement, in the order they first appeared.
	local -a missed_names
	# The latest reason each of those agents did not count, by agent name.
	local -A missed_conditions
	# One line per non-matching new agent: name, failed check, status and directory.
	local missed_rows
	# The fields read from one of those lines.
	local agent_name missed_condition agent_status agent_directory

	for (( attempt = 0; attempt < 90; attempt++ )); do
		if agents_json="$(command hcom list --json 2>/dev/null)" && jq -e 'type == "array"' >/dev/null 2>&1 <<<"$agents_json"; then
			ready_name="$(jq -r --arg role "$role" --arg directory "$working_directory" --argjson existing "$existing_names" --argjson live_statuses "$_HCOM_TEAM_LIVE_STATUSES" '
				first(.[] | select(
					(.name | type == "string") and
					(.name as $name | $existing | index($name) | not) and
					(.tag | type == "string" and endswith("-" + $role)) and
					(.status as $status | $live_statuses | index($status) != null) and
					($directory == "" or .directory == $directory)
				) | .name) // empty
			' <<<"$agents_json")"
			if [[ -n "$ready_name" ]]; then
				print -r -- "$ready_name"
				return 0
			fi

			# Lists each new agent that does not match yet with the first check it fails.
			# These checks must stay in step with the ready filter above.
			missed_rows="$(jq -r --arg role "$role" --arg directory "$working_directory" --argjson existing "$existing_names" --argjson live_statuses "$_HCOM_TEAM_LIVE_STATUSES" '
				.[] | select((.name | type == "string") and (.name != "")) |
				select(.name as $name | $existing | index($name) | not) |
				[.name, (if (.tag | type != "string" or (endswith("-" + $role) | not)) then "tag"
					elif (.status as $status | $live_statuses | index($status) == null) then "status"
					elif ($directory != "" and .directory != $directory) then "directory"
					else empty end), (.status // "unknown"), (.directory // "unknown")] | @tsv
			' <<<"$agents_json")"
			while IFS=$'\t' read -r agent_name missed_condition agent_status agent_directory; do
				[[ -n "$agent_name" ]] || continue

				# Lists each agent once, but replaces its reason on every check so the
				# timeout shows the agent's latest state.
				if [[ -z "${missed_conditions[$agent_name]-}" ]]; then
					missed_names+=("$agent_name")
				fi

				missed_conditions[$agent_name]="$(_hcom_team_wait_missed_condition "$missed_condition" "$role" "$agent_status" "$agent_directory" "$working_directory")"
			done <<<"$missed_rows"
		fi

		if (( attempt < 89 )); then
			sleep 1
		fi
	done

	if (( ${#missed_names} )); then
		for agent_name in "${missed_names[@]}"; do
			print -u2 -- "team-reset: $agent_name joined HCOM, but ${missed_conditions[$agent_name]}."
		done
	else
		print -u2 -- 'team-reset: the replacement never joined HCOM.'
	fi

	return 1
}

# Prints, in plain words, why a new agent did not count as the replacement.
#
# @param  {string}  condition
#     The failed check: tag, status or directory.
# @param  {string}  role
#     The role expected for the replacement.
# @param  {string}  agent_status
#     The agent's status as HCOM reported it.
# @param  {string}  agent_directory
#     The directory HCOM reported for the agent.
# @param  {string}  working_directory
#     The directory expected for the replacement.
_hcom_team_wait_missed_condition() {
	# The failed check.
	local condition="$1"
	# The expected role.
	local role="$2"
	# The status reported by HCOM.
	local agent_status="$3"
	# The directory reported by HCOM.
	local agent_directory="$4"
	# The expected directory.
	local working_directory="$5"

	case "$condition" in
		tag) print -r -- "its tag does not end in -$role (status: $agent_status)" ;;
		status) print -r -- "its status is $agent_status, so it is not ready" ;;
		directory) print -r -- "it is $agent_status in $agent_directory, not $working_directory" ;;
	esac
}

# Prints the name of an account for a reset message.
#
# @param  {string}  account
#     The account named in the saved command or chosen for this reset.
_hcom_team_account_label() {
	# Account to name in a reset message.
	local account="$1"

	if [[ "$account" == default ]]; then
		print -r -- 'the default account'
	else
		print -r -- "account $account"
	fi
}

# Sets reply to the command to type for a reset. For an auto-allocated teammate,
# reply also holds the account chosen for this reset, the chosen agent's command
# without its account prefix, the agent and the account named in the saved file,
# the chosen agent, and the command for the agent not chosen. An older command or
# a forced account gives only the command, as saved. Fails with an error when the
# saved details are invalid or every account the teammate can use is too low.
#
# @param  {string}  saved_contents
#     The text of the role's saved file.
# @param  {string}  role
#     Teammate role whose command is being prepared.
# @param  {string}  session_id
#     Rex session named in a refusal message.
_hcom_team_reset_command() {
	# Exact saved role file contents.
	local saved_contents="$1"
	# Teammate role being restarted.
	local role="$2"
	# Rex session named in a refusal message.
	local session_id="$3"
	# Header and commands from a role file with account details.
	local saved_header saved_command other_command
	# The agent, how the account was chosen and the account named in the saved file.
	local saved_provider allocation_mode saved_account
	# The header line split into words: the comment mark, the format name, the agent, the account source and the account.
	local -a metadata

	if [[ "$saved_contents" != "$_HCOM_TEAM_ROLE_HEADER "* ]]; then
		reply=("$saved_contents")
		return 0
	fi

	saved_header="${saved_contents%%$'\n'*}"
	saved_command="${saved_contents#*$'\n'}"
	if [[ "$saved_command" == *$'\n'* ]]; then
		other_command="${saved_command#*$'\n'}"
		saved_command="${saved_command%%$'\n'*}"
	fi
	metadata=(${=saved_header})
	saved_provider="${metadata[3]:-}"
	allocation_mode="${metadata[4]:-}"
	saved_account="${metadata[5]:-}"
	if [[ "$saved_contents" != *$'\n'* || -z "$saved_command" || "$other_command" == *$'\n'* ]] ||
		[[ "$saved_provider" != claude && "$saved_provider" != codex ]] ||
		[[ "$allocation_mode" != auto && "$allocation_mode" != forced ]] ||
		[[ "$saved_account" != default && "$saved_account" != 1 && "$saved_account" != 2 ]]; then
		_hcom_command_error team-reset "invalid saved launch command for $role in Rex session $session_id."
		return 1
	fi

	if [[ "$allocation_mode" == forced ]]; then
		reply=("$saved_command")
		return 0
	fi

	# The agent and account chosen before the pane is stopped.
	local reset_provider reset_account
	_hcom_team_reset_account "$saved_provider" "$saved_account" "$role" "$other_command" || return 1
	reset_provider="${reply[1]}"
	reset_account="${reply[2]}"
	if [[ "$reset_provider" != "$saved_provider" ]]; then
		# Keep both commands so a later reset can return when this agent runs out.
		local former_command="$saved_command"
		saved_command="$other_command"
		other_command="$former_command"
	fi
	reply=("$(_hcom_team_role_environment "$reset_account" "$reset_provider")$saved_command" "$reset_account" "$saved_command" "$saved_provider" "$saved_account" "$reset_provider" "$other_command")
}

# Sets reply to the agent and account a teammate should restart on.
# It keeps the saved account while that has at least 5% usage left, then tries the
# agent's other account, then the other agent. Fails with an error when no account
# the teammate can use has 5% left, or both of its agent's accounts are under 5%
# and no command was saved for the other agent.
#
# @param  {string}  provider
#     The teammate's agent, claude or codex.
# @param  {string}  saved_account
#     The account named in the teammate's saved file.
# @param  {string}  role
#     The teammate role named in a refusal message.
# @param  {string}  other_command
#     Saved command for the other agent, empty for an older running team.
_hcom_team_reset_account() {
	# The teammate's agent.
	local provider="$1"
	# The account named in the saved file.
	local saved_account="$2"
	# The account to restart on, which stays the saved one unless it is too low.
	local reset_account="$saved_account"
	# The teammate role named in a refusal message.
	local role="$3"
	# The other agent's saved command, if this team was launched with one.
	local other_command="$4"
	# The percentage each account can give the teammate.
	local default_usable second_usable saved_usable other_usable

	if ! _hcom_team_reset_usage "$provider"; then
		# A failed usage check says nothing about the account, so it never blocks a restart or moves the teammate.
		print -r -- "team-reset: could not check ${(C)provider} usage; kept account $saved_account." >&2
		reply=("$provider" "$saved_account")
		return 0
	fi
	default_usable="${reply[1]}"
	second_usable="${reply[2]}"
	saved_usable="$default_usable"
	other_usable="$second_usable"
	if [[ "$saved_account" == 2 ]]; then
		saved_usable="$second_usable"
		other_usable="$default_usable"
	fi
	if (( saved_usable < 5 )); then
		if (( other_usable < 5 )); then
			if [[ -z "$other_command" ]]; then
				_hcom_command_error team-reset "${(C)provider} has under 5% usage left on both accounts; $role was not stopped. Restart the team to enable switching agents."
				return 1
			fi

			_hcom_team_reset_other_agent "$provider" "$role"
			return
		fi
		if [[ "$saved_account" == 2 ]]; then
			reset_account=default
		else
			reset_account=2
		fi
	fi

	reply=("$provider" "$reset_account")
}

# Sets reply to the other agent and its account with the most usage left for a
# teammate whose own agent has run out. The default account wins a tie.
# Fails with an error when both of the other agent's accounts are under 5% too.
#
# @param  {string}  provider
#     The agent that has run out, claude or codex.
# @param  {string}  role
#     The teammate role named in messages.
_hcom_team_reset_other_agent() {
	# The agent that has run out.
	local provider="$1"
	# The teammate role named in messages.
	local role="$2"
	# The agent to move the teammate to.
	local other_provider=claude
	# The percentage each of the other agent's accounts can give the teammate.
	local default_usable second_usable

	if [[ "$provider" == claude ]]; then
		other_provider=codex
	fi

	if ! _hcom_team_reset_usage "$other_provider"; then
		# The teammate's own accounts are known to be empty, so an unknown account is still the better bet.
		print -r -- "team-reset: could not check ${(C)other_provider} usage; moving $role to that agent's default account." >&2
		reply=("$other_provider" default)
		return 0
	fi

	default_usable="${reply[1]}"
	second_usable="${reply[2]}"
	if (( default_usable < 5 && second_usable < 5 )); then
		_hcom_command_error team-reset "Claude and Codex have under 5% usage left on all four accounts; $role was not stopped."
		return 1
	fi

	if (( second_usable > default_usable )); then
		reply=("$other_provider" 2)
	else
		reply=("$other_provider" default)
	fi
}

# Sets reply to the usable percentages for an agent's default and second accounts.
# Fails when the agent's usage cannot be read.
#
# @param  {string}  provider
#     The agent whose two accounts are being checked.
_hcom_team_reset_usage() {
	# The agent whose two accounts are being checked.
	local provider="$1"
	# The usage check's output, one line per account.
	local quota_output
	# The usage check's output split into those lines.
	local -a quota_lines
	# One clock reading for both accounts.
	local current_time

	quota_output="$(_hcom_quota_probe "$provider" 2>/dev/null)" || return 1
	quota_lines=("${(@f)quota_output}")
	current_time="$(_hcom_quota_now)"
	reply=("$(_hcom_quota_usable "${quota_lines[1]}" "$current_time")" "$(_hcom_quota_usable "${quota_lines[2]}" "$current_time")")
}

# Chooses the team to reset when team-reset runs in a tab with no team. Uses the
# only team in the session, and asks the user to pick one by number when there
# are several. Sets reply to the chosen tab ID. Fails with an error when the
# session holds no team.
#
# @param  {string}  session_id
#     Rex session containing the teams.
# @param  {string}  blocks_json
#     Pane listing for the session.
_hcom_team_reset_window() {
	# Rex session containing the teams.
	local session_id="$1"
	# Pane listing for the session.
	local blocks_json="$2"
	# Tabs that contain a team.
	local -a team_windows=()
	# Names shown for the teams.
	local -a team_names=()
	# Tab labels returned by Rex.
	local windows_json
	# Number chosen by the user.
	local selection
	# Index of a team in the displayed list.
	local index

	_hcom_team_windows_with_teams "$session_id" "$blocks_json" || return 1
	team_windows=("${reply[@]}")

	if (( ${#team_windows} == 0 )); then
		_hcom_command_error team-reset "no team in Rex session $session_id."
		return 1
	fi
	if (( ${#team_windows} == 1 )); then
		reply=("${team_windows[1]}")
		return 0
	fi

	windows_json="$(command rex window ls -s "$session_id" --json)" || return 1
	print -u2 -- 'team-reset: choose a team tab:'
	for (( index = 1; index <= ${#team_windows}; index++ )); do
		team_names+=("$(_hcom_team_tab_name "$session_id" "${team_windows[index]}" "$blocks_json" "$windows_json")") || return 1
		print -u2 -- "  $index. ${team_names[index]}"
	done
	if ! _hcom_team_reset_selection "$session_id" "${team_names[@]}"; then
		return 1
	fi
	selection="${reply[1]}"
	if [[ "$selection" != <-> ]] || (( selection < 1 || selection > ${#team_windows} )); then
		_hcom_command_error team-reset 'choose a listed team number.'
		return 1
	fi
	reply=("${team_windows[selection]}")
}

# Lists the tabs in a Rex session that hold a team, including an older team
# found through its orchestrator pane. Sets reply to their tab IDs.
#
# @param  {string}  session_id
#     Rex session containing the teams.
# @param  {string}  blocks_json
#     Pane listing for the session.
_hcom_team_windows_with_teams() {
	# Rex session containing the teams.
	local session_id="$1"
	# Pane listing for the session.
	local blocks_json="$2"
	# Session folder holding saved launch commands.
	local session_directory="$(_hcom_team_state_directory "$session_id")"
	# Team tab folders in that session.
	local team_directory
	# Tab of the current team folder.
	local candidate_window
	# Panes in a candidate team tab.
	local candidate_blocks
	# Tabs that contain a team.
	local -a team_windows=()

	for team_directory in "$session_directory"/*(N/); do
		candidate_window="${team_directory:t}"
		candidate_blocks="$(_hcom_team_blocks_in_window "$session_id" "$candidate_window" "$blocks_json")" || return 1
		if _hcom_team_has_team_panes "$candidate_blocks"; then
			team_windows+=("$candidate_window")
		fi
	done

	# Older teams keep commands in the session folder and have no saved tab folder.
	if [[ -f "$session_directory/implementer" || -f "$session_directory/reviewer" || -f "$session_directory/scout" ]]; then
		_hcom_team_older_tab "$session_id" "$blocks_json" || return 1
		if [[ -n "${reply[1]}" ]]; then
			team_windows+=("${reply[1]}")
		fi
	fi

	reply=("${team_windows[@]}")
}

# Succeeds when a pane listing includes an orchestrator, implementer, reviewer
# or scout pane.
#
# @param  {string}  blocks_json
#     Pane listing for a tab.
_hcom_team_has_team_panes() {
	# Pane listing for a tab.
	local blocks_json="$1"

	jq -e 'any(.blocks[]; .label == "orchestrator" or .label == "implementer" or .label == "reviewer" or .label == "scout")' >/dev/null <<<"$blocks_json"
}

# Prints the name to show for a team's tab: its Rex tab label, otherwise the
# slug of the task saved for that tab, otherwise "Team".
#
# @param  {string}  session_id
#     Rex session containing the tab.
# @param  {string}  window_id
#     Tab whose name is needed.
# @param  {string}  blocks_json
#     Pane listing used to locate an older team's tab.
# @param  {string}  windows_json
#     Rex tab listing for the session.
_hcom_team_tab_name() {
	# Rex session containing the tab.
	local session_id="$1"
	# Tab whose name is needed.
	local window_id="$2"
	# Pane listing used to locate an older team's tab.
	local blocks_json="$3"
	# Rex tab listing for the session.
	local windows_json="$4"
	# Name found in Rex or in a saved task.
	local team_name
	# Saved task record used when a tab has no label.
	local task_file
	# Rex session saved with the task.
	local saved_session
	# Rex tab saved with the task.
	local saved_window
	# Task details used for the slug fallback.
	local task_json

	team_name="$(jq -r --arg id "$window_id" '.windows[] | select(.window_id == $id) | .label // empty' <<<"$windows_json")" || return 1
	if [[ -z "$team_name" ]]; then
		for task_file in "$(_hcom_team_task_record_path)"*(N.); do
			_hcom_team_read_task_record "$task_file"
			saved_session="${reply[1]}"
			saved_window="${reply[2]}"
			if [[ "$saved_session" == "$session_id" && -z "$saved_window" ]]; then
				_hcom_team_older_tab "$session_id" "$blocks_json" || return 1
				saved_window="${reply[1]}"
			fi
			if [[ "$saved_session" == "$session_id" && "$saved_window" == "$window_id" ]]; then
				task_json="$(command progress task get "${task_file:t}" --json)" || return 1
				team_name="$(jq -r '.data.slug // empty' <<<"$task_json")" || return 1
				break
			fi
		done
	fi
	print -r -- "${team_name:-Team}"
}

# Asks the user for the number of the team to reset and sets reply to the
# answer. When input is not a terminal it refuses and names the teams, so a
# script never resets a team it had to guess.
#
# @param  {string}  session_id
#     Rex session containing the teams.
# @param  {string}  ...
#     Names of the teams offered to the user.
_hcom_team_reset_selection() {
	# Rex session containing the teams.
	local session_id="$1"
	shift
	# Names of the teams offered to the user.
	local -a team_names=("$@")
	# Number entered by the user.
	local selection

	if [[ ! -t 0 ]]; then
		_hcom_command_error team-reset "several teams share Rex session $session_id (${(j:, :)team_names}); choose one from a terminal."
		return 1
	fi
	read -r 'selection?Which team? ' || return 1
	reply=("$selection")
}

# @desc  Restart teammates in their Rex panes, switching accounts or agents when usage runs low
# @cat   hcom
#
# Usage: team-reset scout|implementer|reviewer|all
# Run it from any pane in the team's tab. From another tab in the same Rex
# session, it uses the only team in the session, or lists the teams and asks which
# one when there are several. With all, a teammate that cannot restart does not
# stop the others; the command then returns non-zero.
# Claude Code's shell loads public commands but not the private helpers they
# call. When those helpers are missing, the command runs itself once in a full
# interactive zsh.
#
team-reset() {
	# Teammate role to restart, or all.
	local role="${1:-}"
	# Rex session of the pane the command runs in.
	local session_id="${REX_SESSION:-}"
	# Pane listing for that session.
	local blocks_json
	# Becomes 1 when any teammate could not restart.
	local result=0
	# Teammate being restarted when the role is all.
	local peer
	# Tab containing the pane that ran team-reset.
	local window_id=""

	if (( ! $+functions[_hcom_team_reset_role] || ! $+functions[_hcom_command_error] )); then
		# The marker stops the inner shell from retrying when it lacks the helpers too.
		if [[ "${HCOM_TEAM_RESET_RETRIED:-}" == 1 ]]; then
			print -u2 -- 'team-reset: a full interactive zsh did not load the team helpers.'
			return 1
		fi

		HCOM_TEAM_RESET_RETRIED=1 REX_SESSION="$session_id" command zsh -ic 'team-reset "$@"' -- "$@"
		return $?
	fi

	if [[ "$#" != 1 || "$role" != (scout|implementer|reviewer|all) ]]; then
		_hcom_command_error team-reset 'usage: team-reset scout|implementer|reviewer|all'
		return 1
	fi

	if [[ -z "$session_id" ]]; then
		_hcom_command_error team-reset 'open the team in Rex before resetting a teammate.'
		return 1
	fi

	blocks_json="$(command rex block ls -s "$session_id" --json)" || return 1
	window_id="$(_hcom_team_block_window "${REX_BLOCK:-}" "$blocks_json")" || return 1
	if [[ -n "$window_id" ]]; then
		# A tab with no team, such as a side tab of plain shells, resets a team
		# from elsewhere in the session.
		local current_blocks
		current_blocks="$(_hcom_team_blocks_in_window "$session_id" "$window_id" "$blocks_json")" || return 1
		if ! _hcom_team_has_team_panes "$current_blocks"; then
			_hcom_team_reset_window "$session_id" "$blocks_json" || return 1
			window_id="${reply[1]}"
		fi
	fi
	if ! blocks_json="$(_hcom_team_blocks_in_window "$session_id" "$window_id" "$blocks_json")"; then
		_hcom_command_error team-reset "this team's tab cannot be identified in Rex session $session_id."
		return 1
	fi

	if [[ "$role" == all ]]; then
		for peer in implementer reviewer scout; do
			_hcom_team_reset_role "$session_id" "$blocks_json" "$window_id" "$peer" || result=1
		done
		return "$result"
	fi
	_hcom_team_reset_role "$session_id" "$blocks_json" "$window_id" "$role"
}

