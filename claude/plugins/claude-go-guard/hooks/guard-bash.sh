#!/usr/bin/env bash
# PreToolUse hook for Bash: runs guard.py with python3. Without python3 it
# fails closed: every Bash command goes to a person.
here="$(cd "$(dirname "$0")" && pwd)"
py="$(command -v python3 || true)"
if [[ -z $py ]]; then
  cat >/dev/null
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":"claude-go guard: no python3 to check this command, so a person must approve it (install python3 to restore automatic checks)."}}'
  exit 0
fi
exec "$py" "$here/guard.py"
