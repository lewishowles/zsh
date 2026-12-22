# Types a command into a Rex pane and presses enter.
#
# @param  {string}  session_id
#     Rex session containing the pane.
# @param  {string}  block_id
#     Pane that receives the command.
# @param  {string}  launch_command
#     Exact shell command to type and submit.
_hcom_workflow_type_rex_command() {
	local session_id="$1"  # Rex session containing the pane.
	local block_id="$2"  # Pane that receives the command.
	local launch_command="$3"  # Shell command typed into the pane.

	command rex send -s "$session_id" -b "$block_id" "$launch_command" || return 1
	command rex send-key -s "$session_id" -b "$block_id" enter
}

