# Shortcuts for launching standalone agent-team roles.

# @desc  Start the Orchestrator through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
orchestrator() {
	agent-team role orchestrator "$@"
}

# @desc  Start the Codex Orchestrator through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
orchestrator:codex() {
	agent-team role orchestrator --agent codex "$@"
}

# @desc  Start the Implementer through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
implementer() {
	agent-team role implementer "$@"
}

# @desc  Start the Claude Implementer through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
implementer:claude() {
	agent-team role implementer --agent claude "$@"
}

# @desc  Start the Reviewer through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
reviewer() {
	agent-team role reviewer "$@"
}

# @desc  Start the Codex Reviewer through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
reviewer:codex() {
	agent-team role reviewer --agent codex "$@"
}

# @desc  Start the Scout through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
scout() {
	agent-team role scout "$@"
}

# @desc  Start the Claude Scout through agent-team
# @cat   agent
# @needs agent-team
#
# @param  {string}  ...
#     Options and folder accepted by agent-team role.
scout:claude() {
	agent-team role scout --agent claude "$@"
}
