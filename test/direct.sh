#!/usr/bin/env bash
# A real Claude Code, started by bin/claude-go, talks to OpenCode Go directly:
# test/mock_go.py stands in for Go at OPENCODE_GO_BASE. Checks what reaches it:
# the path, the key (the Go key from the env file, sent by apiKeyHelper, and
# never an inherited Anthropic token), the model of the tier or of --model, and
# the headers (CLAUDE_GO_CUSTOM_HEADERS, but not an inherited
# ANTHROPIC_CUSTOM_HEADERS). Then that a command the session runs does not get
# the key in its environment. Needs `claude` and python3; see
# test/claude_harness.sh.
#
# Usage: test/direct.sh
set -uo pipefail
# shellcheck source=claude_harness.sh
. "$(dirname "${BASH_SOURCE[0]}")/claude_harness.sh"

# requests_hold <python expression over r, one logged request>: true when the
# last turn sent at least one request and the expression holds for every one.
# The expression may use key (the Go key) and models (the set of models sent).
requests_hold() { python3 -c '
import json, os, sys
rows = [json.loads(line) for line in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
key, models = sys.argv[3], {row["model"] for row in rows if row["path"] == "/anthropic/v1/messages"}
sys.exit(0 if rows and all(eval(sys.argv[2], {"json": json, "r": row, "key": key, "models": models}) for row in rows) else 1)' "$log" "$1" "$go_key"; }
# The models the last turn sent requests for, for the check names.
models_sent() { python3 -c '
import json, os, sys
rows = [json.loads(line) for line in open(sys.argv[1])] if os.path.exists(sys.argv[1]) else []
print(" ".join(sorted({row["model"] for row in rows if row["path"] == "/anthropic/v1/messages"})))' "$log"; }

echo "== a session reaches Go's Messages endpoint with the Go key ($("$CLAUDE_BIN" --version 2>/dev/null))"
turn_env=(ANTHROPIC_AUTH_TOKEN=anthropic-token-canary ANTHROPIC_API_KEY=anthropic-key-canary
          "ANTHROPIC_CUSTOM_HEADERS=x-corp-gateway-token: corp-header-canary"
          "CLAUDE_GO_CUSTOM_HEADERS=x-for-go: go-header-canary")
turn
check "every request goes to /anthropic/v1/messages" requests_hold 'r["path"].startswith("/anthropic/v1/messages")'
check "every request carries the Go key from the env file" \
  requests_hold 'r["headers"].get("authorization") == "Bearer " + key or r["headers"].get("x-api-key") == key'
check "no request carries the inherited Anthropic token or key" \
  requests_hold '"anthropic-token-canary" not in json.dumps(r) and "anthropic-key-canary" not in json.dumps(r)'
check "CLAUDE_GO_CUSTOM_HEADERS reaches Go" requests_hold 'r["headers"].get("x-for-go") == "go-header-canary"'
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

echo "== a command the session runs does not get the key"
FAKE_TOOL='{"name": "Bash", "input": {"command": "env", "description": "print the environment"}}' turn --allowedTools 'Bash(env)'
seen="$(tool_result)"
check "the command ran (its output names HOME)" grep -q 'HOME=' <<<"$seen"
check "its environment holds neither the Go key nor OPENCODE_GO_API_KEY" \
  eval '[[ -n $seen && $seen != *"$go_key"* && $seen != *OPENCODE_GO_API_KEY* ]]'

finish direct
