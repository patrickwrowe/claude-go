#!/usr/bin/env bash
# A real Claude Code, started by bin/claude-go, talks to OpenCode Go directly:
# test/mock_go.py stands in for Go at OPENCODE_GO_BASE. Checks what reaches it:
# the path, the key (the Go key from the env file, sent by apiKeyHelper, and
# never an inherited Anthropic token, on a POST or a GET or HEAD), the model
# of the tier or of --model, and the headers (CLAUDE_GO_CUSTOM_HEADERS, but not
# an inherited ANTHROPIC_CUSTOM_HEADERS). Then that /model inside a session
# refuses a disabled model, and that a command the session runs does not get
# the key in its environment. Needs `claude` and python3; see
# test/claude_harness.sh.
#
# Usage: test/direct.sh
set -uo pipefail
# shellcheck source=claude_harness.sh
. "$(dirname "${BASH_SOURCE[0]}")/claude_harness.sh"

# requests_hold <python expression over r, one logged request>: true when the
# last turn sent at least one POST and the expression holds for every request,
# whatever its method. The log also holds the GETs of Go's model list that the
# harness and the launcher send, and whatever GET or HEAD Claude Code sends
# (a preconnect, a model discovery). The expression may use key (the Go key),
# models (the set of models sent) and credential (the key the request carries
# as a Bearer token or in x-api-key, or None).
requests_hold() { python3 -c '
import json, os, sys
rows = [json.loads(line) for line in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
key, models = sys.argv[3], {row["model"] for row in rows if row["path"] == "/anthropic/v1/messages"}
def credential(row):
    authorization = row["headers"].get("authorization", "")
    return authorization[len("Bearer "):] if authorization.startswith("Bearer ") else row["headers"].get("x-api-key")
names = {"json": json, "key": key, "models": models}
sys.exit(0 if any(row["method"] == "POST" for row in rows)
         and all(eval(sys.argv[2], {**names, "r": row, "credential": credential(row)}) for row in rows) else 1)' "$log" "$1" "$go_key"; }
# The models the last turn sent requests for, for the check names.
models_sent() { python3 -c '
import json, os, sys
rows = [json.loads(line) for line in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
print(" ".join(sorted({row["model"] for row in rows if row["path"] == "/anthropic/v1/messages"})))' "$log"; }

echo "== a session reaches Go's Messages endpoint with the Go key ($("$CLAUDE_BIN" --version 2>/dev/null))"
turn_env=(ANTHROPIC_AUTH_TOKEN=anthropic-token-canary ANTHROPIC_API_KEY=anthropic-key-canary
          CLAUDE_CODE_OAUTH_TOKEN=anthropic-oauth-canary
          "ANTHROPIC_CUSTOM_HEADERS=x-corp-gateway-token: corp-header-canary"
          "CLAUDE_GO_CUSTOM_HEADERS=x-for-go: go-header-canary")
turn
check "every POST goes to /anthropic/v1/messages, and every GET or HEAD to Go's model list or under /anthropic/" \
  requests_hold 'r["path"].startswith("/anthropic/v1/messages") if r["method"] == "POST" else r["path"] == "/v1/models" or r["path"].startswith("/anthropic/")'
check "every POST carries the Go key from the env file, and every GET or HEAD the Go key or no credential" \
  requests_hold 'credential == key or (r["method"] != "POST" and credential is None)'
check "no request carries the inherited Anthropic token, OAuth token or key" \
  requests_hold 'not any(canary in json.dumps(r) for canary in ("anthropic-token-canary", "anthropic-oauth-canary", "anthropic-key-canary"))'
check "CLAUDE_GO_CUSTOM_HEADERS reaches Go with every POST" requests_hold 'r["method"] != "POST" or r["headers"].get("x-for-go") == "go-header-canary"'
check "an inherited ANTHROPIC_CUSTOM_HEADERS does not" requests_hold '"corp-header-canary" not in json.dumps(r)'
sent="$(models_sent)"
check "the session runs on the default tier's model, glm-5.3 (sent: $sent)" \
  requests_hold '"glm-5.3" in models and models <= {"glm-5.3", "hy4-flash"}'
turn_env=()

turn --model kimi-k3.1-pro
sent="$(models_sent)"
check "--model kimi-k3.1-pro is the model sent (sent: $sent)" \
  requests_hold '"kimi-k3.1-pro" in models and models <= {"kimi-k3.1-pro", "hy4-flash"}'

turn_env=(CLAUDE_GO_SONNET_MODEL=minimax-m3)
turn --model sonnet
sent="$(models_sent)"
check "--model sonnet sends the sonnet tier's model (sent: $sent)" \
  requests_hold '"minimax-m3" in models and models <= {"minimax-m3", "hy4-flash"}'
turn_env=()

echo "== /model inside a session"
# What Claude Code answered to the last turn's prompt.
turn_result() { python3 -c '
import json, sys
for line in open(sys.argv[1]):
    try: message = json.loads(line)
    except ValueError: continue
    if message.get("type") == "result": print(message.get("result"))' "$case_dir/out.jsonl"; }
# The enabled model comes first: if Claude Code rewords its answer, this check fails, and the
# refusal below cannot pass for that reason.
TURN_PROMPT="/model kimi-k3.1-pro" turn
check "/model <an enabled model> switches to it" grep -qF 'Set model to `kimi-k3.1-pro`' <<<"$(turn_result)"
TURN_PROMPT="/model beam-contributor" turn
answer="$(turn_result)"
check "/model <a model that trains on requests> is refused, and no request names it (answer: $answer)" \
  eval '[[ -n $answer && $answer != *"Set model to"* ]] && ! grep -q beam-contributor "$log"'

echo "== a command the session runs does not get the key"
FAKE_TOOL='{"name": "Bash", "input": {"command": "env", "description": "print the environment"}}' turn --allowedTools 'Bash(env)'
seen="$(tool_result)"
check "the command ran (its output names HOME)" grep -q 'HOME=' <<<"$seen"
check "its environment holds neither the Go key nor OPENCODE_GO_API_KEY" \
  eval '[[ -n $seen && $seen != *"$go_key"* && $seen != *OPENCODE_GO_API_KEY* ]]'

finish direct
