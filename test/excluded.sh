#!/usr/bin/env bash
# sandbox.excludedCommands under claude-go, against a real Claude Code.
# config/claude-settings.json sets allowUnsandboxedCommands: false, so the model
# cannot opt a command out of the sandbox. Commands that cannot work sandboxed
# (a Slurm client talks to munge and slurmctld over sockets the sandbox
# blocks) are listed under sandbox.excludedCommands in ~/.claude-go/settings.json.
# These checks pin that such a list takes effect from ~/.claude-go/settings.json
# (it merges with claude-go's flag settings), that a project's list has no effect
# (Claude Code ignores repository exclusions while allowUnsandboxedCommands is
# false), and that an excluded command still needs permission.
# Needs `claude`, python3 and, on Linux, bubblewrap and socat; see test/claude_harness.sh.
#
# Usage: test/excluded.sh
set -uo pipefail
if [[ $(uname -s) == Linux ]] && ! { command -v bwrap && command -v socat; } >/dev/null; then
  echo "skipping: the sandbox needs bubblewrap and socat on Linux (e.g. apt-get install bubblewrap socat)"; exit 0
fi
# shellcheck source=claude_harness.sh
. "$(dirname "${BASH_SOURCE[0]}")/claude_harness.sh"

# The probe touches a file in HOME, outside the repository: only an unsandboxed run can.
# It also leaves a marker in the repository, so a check can tell a sandboxed run that
# failed to write outside from one that never ran the probe at all.
probe='printf "touch ran-here\ntouch \"\$HOME/outside-repo\"\n" >run.sh'
excluded='{"sandbox":{"excludedCommands":["sh run.sh"]}}'
user_excludes="mkdir -p \"\$HOME/.claude-go\" && printf '%s' '$excluded' >\"\$HOME/.claude-go/settings.json\""
export FAKE_TOOL='{"name": "Bash", "input": {"command": "sh run.sh", "description": "run the probe"}}'

echo "== excludedCommands still apply with allowUnsandboxedCommands: false ($("$CLAUDE_BIN" --version 2>/dev/null))"
REPO_SETUP="$probe" turn --allowedTools 'Bash(sh run.sh)'
check "without an exclusion the allowed command runs sandboxed" test -e "$case_dir/repo/ran-here" -a ! -e "$case_dir/home/outside-repo"

REPO_SETUP="$probe" HOME_SETUP="$user_excludes" turn --allowedTools 'Bash(sh run.sh)'
check "listed in ~/.claude-go/settings.json, it runs outside the sandbox" test -e "$case_dir/home/outside-repo"

REPO_SETUP="$probe"$'\n'"mkdir -p .claude && printf '%s' '$excluded' >.claude/settings.json" turn --allowedTools 'Bash(sh run.sh)'
check "listed only in the project's .claude/settings.json, it stays sandboxed" test -e "$case_dir/repo/ran-here" -a ! -e "$case_dir/home/outside-repo"

# The README and the mandatory skill tell users and the model that an excluded
# command leaves the sandbox only when it is the whole call.
FAKE_TOOL='{"name": "Bash", "input": {"command": "sh run.sh 2>/dev/null", "description": "run the probe"}}' \
REPO_SETUP="$probe" HOME_SETUP="$user_excludes" turn --allowedTools 'Bash(sh run.sh 2>/dev/null)'
check "with a redirect to /dev/null in the same call, the excluded command runs sandboxed" test -e "$case_dir/repo/ran-here" -a ! -e "$case_dir/home/outside-repo"

# Claude Code asks before a shell command creates a file, whatever the allow rules say, so this
# turn runs in acceptEdits mode: otherwise the probe would never start.
FAKE_TOOL='{"name": "Bash", "input": {"command": "sh run.sh >out.txt", "description": "run the probe"}}' \
REPO_SETUP="$probe" HOME_SETUP="$user_excludes" turn --permission-mode acceptEdits --allowedTools 'Bash(sh run.sh >out.txt)'
check "with a redirect to a file in the repository, the excluded command runs sandboxed" test -e "$case_dir/repo/ran-here" -a ! -e "$case_dir/home/outside-repo"

echo "== an excluded command still needs permission"
REPO_SETUP="$probe" HOME_SETUP="$user_excludes" turn --permission-mode dontAsk
check "not allowed, dontAsk refuses it" eval '[[ ! -e $case_dir/home/outside-repo && -n $(tool_result) ]]'

finish excluded
