# Shared HCOM command errors, account settings and tag resolution.

# Prints one line of a launcher error to stderr, with a muted command prefix and
# the words the user should act on highlighted. Colour is only used when stderr is
# a terminal and NO_COLOR is unset. cli-style checks stdout, which is captured
# here, so colour is forced once stderr has passed that check.
#
# @param  {string}  command_name
#     The public command the user ran, shown as the error's prefix.
# @param  {string}  ...
#     Message segments, alternating plain and highlighted text and starting
#     with plain text. Pass an empty first segment to highlight the opening word.
_hcom_command_error_line() {
	local command_name="$1"  # Command prefix shown before the error.
	shift
	local segment  # Current message segment.
	local highlight=0  # Whether the current segment is a word the user should act on.

	if [[ ! -t 2 || -n "${NO_COLOR:-}" ]]; then
		printf '%s: ' "$command_name" >&2
		printf '%s' "$@" >&2
		printf '\n' >&2
		return
	fi

	printf '%s' "$(FORCE_COLOR=1 cli_style_span "$command_name:" muted --weight normal)" >&2
	printf ' ' >&2
	for segment in "$@"; do
		if (( highlight )); then
			printf '%s' "$(FORCE_COLOR=1 cli_style_span "$segment" info)" >&2
		else
			printf '%s' "$segment" >&2
		fi
		highlight=$(( 1 - highlight ))
	done
	printf '\n' >&2
}

# Prints the first line of a launcher error after one blank line. Print any
# further lines with _hcom_command_error_line, so the whole error has a
# single blank line above it.
#
# @param  {string}  command_name
#     The public command the user ran, shown as the error's prefix.
# @param  {string}  ...
#     Message segments passed to _hcom_command_error_line.
_hcom_command_error() {
	printf '\n' >&2
	_hcom_command_error_line "$@"
}

# Builds the account environment passed to fresh HCOM terminals.
#
# Prints shell-safe assignments for the active Claude and Codex account
# overrides. Returns success with an empty string when no override is set.
_hcom_account_environment() {
	local account_environment=""  # Quoted account assignments for a child terminal.

	[[ -n "${CLAUDE_CONFIG_DIR:-}" ]] && account_environment+="CLAUDE_CONFIG_DIR=${(q)CLAUDE_CONFIG_DIR} "
	[[ -n "${CODEX_HOME:-}" ]] && account_environment+="CODEX_HOME=${(q)CODEX_HOME} "

	print -r -- "$account_environment"
}

# Prints the tag for an active or recently stopped hcom agent.
#
# @param  {string}  name
#     The bare hcom agent name.
_hcom_resolve_agent_tag() {
	local name="$1"
	local details tag

	details="$(command hcom list -v "$name" 2>&1)"
	if [[ $? -ne 0 ]]; then
		details="$(command hcom list --stopped "$name" 2>&1)"
	fi

	tag="$(print -r -- "$details" | awk -F': *' '/^  Tag:/{print $2}')"
	print -r -- "$tag"
}
