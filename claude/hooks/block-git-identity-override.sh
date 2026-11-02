#!/usr/bin/env bash
# Blocks git commands that override the commit identity. The repository's own
# configured user.name / user.email must decide authorship - never the caller.
set -uo pipefail

command=$(jq -r '.tool_input.command // empty')

if printf '%s' "$command" | grep -qiE -- '-c[[:space:]]+(user\.(email|name)|author)|--author[= ]|GIT_(AUTHOR|COMMITTER)_(EMAIL|NAME)='; then
  cat <<'JSON'
{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Blocked: this command overrides the git commit identity. Do not pass -c user.email, -c user.name, --author, or GIT_AUTHOR_*/GIT_COMMITTER_* . Run the git command without them so the repository's own configured identity is used. If the identity is genuinely wrong, tell the user and let them fix their git config."}}
JSON
fi
exit 0
