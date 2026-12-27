# shellcheck shell=bash
# Shared harness for tests that drive a real Claude Code through bin/claude-go.
# Source it from a test script; it needs `claude` on PATH (or CLAUDE_BIN) and
# python3, but no Go key or network: test/mock_go.py stands in for OpenCode Go
# and logs every request Claude Code sends, in full.
#
# Provides: $here $work $go_key, pass/bad/check, turn [claude args...],
# classifier_calls, tool_result, finish.

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${HARNESS_PORT:-4197}"
CLAUDE_BIN="${CLAUDE_BIN:-$(command -v claude || true)}"
[[ -n $CLAUDE_BIN ]] || { echo "skipping: claude (Claude Code) not found; set CLAUDE_BIN"; exit 0; }
# shellcheck source=realclaude.sh
. "$here/test/realclaude.sh"

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

go_key="sk-go-harness-$$"
mkdir -p "$work/config/claude-go"
printf 'OPENCODE_GO_API_KEY=%s\nOPENCODE_GO_BASE=http://127.0.0.1:%s\n' "$go_key" "$PORT" >"$work/config/claude-go/env"
chmod 600 "$work/config/claude-go/env"

# One headless turn (`claude-go -p go`) in a fresh git repo and a fresh HOME,
# with a clean environment so nothing from the calling shell (or a parent
# Claude Code) leaks in, against a fresh test/mock_go.py. $REPO_SETUP /
# $HOME_SETUP run first, in the repo / with HOME set; $FAKE_TOOL makes the model
# ask for that tool call (MOCK_TOOL in test/mock_go.py); the array turn_env adds
# NAME=value pairs to claude-go's environment; $TURN_PROMPT replaces the prompt.
# Sets $case_dir, $log (requests the mock saw) and $init (the session's
# permission mode, from Claude Code's stream-json init message).
case_n=0
turn_env=()
turn() {
  case_n=$((case_n + 1))
  case_dir="$work/case$case_n"
  mkdir -p "$case_dir/home" "$case_dir/repo"; git -C "$case_dir/repo" init -q
  [[ -n ${REPO_SETUP:-} ]] && (cd "$case_dir/repo" && eval "$REPO_SETUP")
  [[ -n ${HOME_SETUP:-} ]] && (HOME="$case_dir/home" && eval "$HOME_SETUP")
  log="$case_dir/requests.jsonl"
  MOCK_LOG="$log" MOCK_KEY="$go_key" MOCK_TOOL="${FAKE_TOOL:-}" python3 "$here/test/mock_go.py" "$PORT" \
    >"$case_dir/mock.out" 2>&1 & local mock_pid=$!
  local tries=0
  until curl -sf -m 1 -o /dev/null "http://127.0.0.1:$PORT/v1/models"; do
    tries=$((tries + 1)); [[ $tries -lt 40 ]] || { bad "test/mock_go.py did not start on port $PORT"; break; }
    sleep 0.25
  done
  # timeout comes before env -i: on macOS it is a shell function (test/realclaude.sh), which env cannot run.
  (cd "$case_dir/repo" && timeout "${CLAUDE_TURN_TIMEOUT:-60}" env -i PATH="$PATH" TERM=dumb HOME="$case_dir/home" IS_SANDBOX="${IS_SANDBOX:-}" \
    XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
    CLAUDE_GO_CLAUDE_BIN="$CLAUDE_BIN" CLAUDE_GO_QUIET=1 CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
    ${turn_env[@]+"${turn_env[@]}"} \
    "$here/bin/claude-go" -p "${TURN_PROMPT:-go}" \
      --output-format stream-json --verbose "$@" </dev/null >"$case_dir/out.jsonl" 2>"$case_dir/err.txt")
  kill "$mock_pid" 2>/dev/null; wait "$mock_pid" 2>/dev/null
  init="$(python3 -c '
import json, sys
for line in open(sys.argv[1]):
    try: o = json.loads(line)
    except ValueError: continue
    if o.get("type") == "system" and o.get("subtype") == "init": print(o.get("permissionMode")); break
' "$case_dir/out.jsonl")"
}

# Requests the auto-mode safety classifier received in the last turn.
classifier_calls() { python3 -c '
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
print(sum("security monitor" in r["system"] for r in rows))' "$log"; }

# What the last turn's tool call returned to the model (output or refusal).
tool_result() { python3 -c '
import json, os, sys
rows = [json.loads(l) for l in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
for r in rows:
    for m in r["messages"]:
        if "TOOL_RESULT:" in m["text"]:
            print(m["text"][m["text"].find("TOOL_RESULT:") + 12:]); sys.exit()' "$log"; }

finish() {
  echo
  if [[ $fail == 0 ]]; then echo "all $1 checks passed"; rm -rf "$work"; else echo "SOME $1 CHECKS FAILED (logs in $work)"; fi
  exit $fail
}
