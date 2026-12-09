#!/usr/bin/env zsh
# Checks which role a solo launch starts when both Codex accounts are spent.

source "${0:A:h}/../aliases.hcom-quota.zsh" || exit 1

# Role settings in the shape aliases.hcom-roles.zsh defines, cut to the fields the check reads.
typeset -gA HCOM_ROLE_CONFIG=(
	scout 'codex|scout'
	scout-claude 'claude|scout'
	orchestrator-codex 'codex|orchestrator'
	reviewer 'claude|reviewer'
)
# Allocator output the stub returns for the case being run.
test_allocation=''
# Exit code the stub returns for the case being run.
test_allocation_exit=0
# Set to 1 when the stub runs, to show whether the quota was checked at all.
test_allocation_called=0

# Prints the outcome the case asks for in place of a live quota check.
#
# @param  {string}  ...
#     The command name and provider, unused by the stub.
_hcom_quota_allocate() {
	test_allocation_called=1
	print -r -- "$test_allocation"
	return "$test_allocation_exit"
}

# Reports a failed case and stops the test.
#
# @param  {string}  message
#     The case that failed.
fail() {
	print -r -- "FAIL: $1" >&2
	exit 1
}

# Runs one case and checks the role printed and whether a warning appeared.
#
# @param  {string}  name
#     The case shown in a failure.
# @param  {string}  role
#     The role asked for.
# @param  {string}  expected_role
#     The role the launch should start.
# @param  {string}  expected_warning
#     Text the warning must contain, or empty when no warning is expected.
check_role() {
	# Role printed by the check.
	local actual
	# Warning printed by the check.
	local warning
	# File that collects the warning.
	local warning_file

	warning_file="$(command mktemp)" || fail "$1: no temporary file"
	actual="$(_hcom_quota_role scout "$2" 2>"$warning_file")"
	warning="$(<"$warning_file")"
	command rm -f -- "$warning_file"

	[[ "$actual" == "$3" ]] || fail "$1: expected $3, got $actual"
	if [[ -z "$4" ]]; then
		[[ -z "$warning" ]] || fail "$1: unexpected warning: $warning"
	else
		[[ "$warning" == *"$4"* ]] || fail "$1: missing warning, got: $warning"
	fi
}

unset CODEX_HOME CLAUDE_CONFIG_DIR HCOM_ACCOUNT

test_allocation='default 2 1'
check_role 'spent Codex moves scout to Claude' scout scout-claude 'launching the Claude scout instead'
check_role 'spent Codex keeps a role with no Claude version' orchestrator-codex orchestrator-codex 'launching anyway'

test_allocation='default 2 0'
check_role 'Codex with quota keeps scout' scout scout ''

test_allocation='default default 0'
test_allocation_exit=2
check_role 'failed quota check keeps scout' scout scout ''
test_allocation_exit=0

test_allocation='default 2 1'
test_allocation_called=0
_hcom_quota_role scout reviewer >/dev/null 2>&1
(( test_allocation_called == 0 )) || fail 'Claude role checked Codex quota'

CODEX_HOME=/path/to/codex check_role 'account chosen by hand keeps scout' scout scout ''
HCOM_ACCOUNT=2 check_role 'team account keeps scout' scout scout ''

print -r -- 'PASS: solo role choice when Codex is spent'
