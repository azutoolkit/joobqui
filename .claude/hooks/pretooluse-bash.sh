#!/usr/bin/env bash
# PreToolUse (Bash) hook: routes noisy commands (git status/diff/log, test runners, linters, compilers) through
# RTK when it is installed, using RTK's own rewrite hook (rtk-rewrite.sh, rules in `rtk rewrite`). Without RTK
# it only applies rewrites that keep the meaning: bare `git status` becomes `git status -sb`. It never blocks a
# command and never grants a permission by itself.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export PATH="$HOME/.local/bin:$PATH"

if command -v rtk >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
  exec "$HERE/rtk-rewrite.sh"
fi

command -v jq >/dev/null 2>&1 || exit 0
INPUT="$(cat)"
CMD="$(jq -r '.tool_input.command // empty' <<<"$INPUT")"
case "$CMD" in
  "git status") NEW="git status -sb" ;;
  *) exit 0 ;;
esac
jq -c --arg cmd "$NEW" '.tool_input.command = $cmd |
  {"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": .tool_input}}' <<<"$INPUT"
