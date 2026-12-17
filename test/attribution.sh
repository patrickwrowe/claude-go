#!/usr/bin/env bash
# Commit / PR attribution against a real Claude Code: work done under claude-go
# must say it came from claude-go and which Go model, not from Claude.
# Needs `claude` and python3; see test/claude_harness.sh.
#
# Usage: test/attribution.sh
set -uo pipefail
# shellcheck source=claude_harness.sh
. "$(dirname "${BASH_SOURCE[0]}")/claude_harness.sh"

# Did the first request of the last turn carry this text?
first_request_has() { python3 -c '
import json, sys
rows = [row for row in map(json.loads, open(sys.argv[1])) if row["method"] == "POST"]
sys.exit(0 if rows and sys.argv[2] in json.dumps(rows[0], ensure_ascii=False) else 1)' "$log" "$1"; }
version="$(cat "$here/VERSION")"

echo "== attribution names claude-go and the Go model ($("$CLAUDE_BIN" --version 2>/dev/null))"
turn
check "commits are signed by claude-go and the default model" first_request_has "Generated-by: claude-go $version (Claude Code on OpenCode Go; session started on glm-5.3)"
check "PRs say claude-go and the default model" first_request_has "Generated with claude-go $version: Claude Code on OpenCode Go, session started on glm-5.3"
check "nothing claims an Anthropic co-author" eval '! first_request_has "Co-Authored-By: Claude"'
# A session can start on a Claude model that Go serves, such as claude-haiku-5-5.
check "nothing says the model is not a Claude model" eval '! first_request_has "not a Claude model"'

turn --model kimi-k3.1-pro
check "--model is reflected" first_request_has "session started on kimi-k3.1-pro"

finish attribution
