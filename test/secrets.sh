#!/usr/bin/env bash
# Keys must not appear in process arguments (any local user can read those
# with ps), and install.sh and the apiKeyHelper must pass any key on exactly. Needs bash, curl and
# python3; no key or network (fakes stand in for Go and Claude Code).
#
# Usage: test/secrets.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${SECRETS_TEST_PORT:-4192}"
work="$(mktemp -d)"
pids=()
# shellcheck disable=SC2154  # p is the loop variable inside the trap string
trap 'for p in "${pids[@]}"; do kill "$p" 2>/dev/null; done; rm -rf "$work"' EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

go_key="sk-go-ARGV-CANARY-$$"
mkdir -p "$work/config/claude-go" "$work/fakebin" "$work/home"
printf 'OPENCODE_GO_API_KEY=%s\nOPENCODE_GO_BASE=http://127.0.0.1:%s\n' "$go_key" "$PORT" >"$work/config/claude-go/env"
chmod 600 "$work/config/claude-go/env"
printf '#!/bin/sh\nsleep 1\n' >"$work/fakebin/claude"; chmod +x "$work/fakebin/claude"

# One slow server plays Go, so each request is in flight long enough for ps to
# catch its arguments.
python3 - "$PORT" >/dev/null 2>&1 <<'PY' & pids+=($!)
import http.server, sys, time
class H(http.server.BaseHTTPRequestHandler):
    def reply(self):
        if not self.path.startswith("/health"): time.sleep(1.5)
        body = b'{"type": "message", "data": []}'
        self.send_response(200); self.send_header("content-length", str(len(body))); self.end_headers(); self.wfile.write(body)
    do_GET = do_POST = reply
    def log_message(self, *a): pass
http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
PY
for _ in $(seq 1 50); do curl -sf -o /dev/null "http://127.0.0.1:$PORT/health/x" && break; sleep 0.1; done

# watch <command...>: run it while sampling every process's arguments.
watch() {
  : >"$work/ps.log"
  env HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" CLAUDE_GO_CLAUDE_BIN="$work/fakebin/claude" \
    "$@" >/dev/null 2>&1 & local c=$!
  while kill -0 "$c" 2>/dev/null; do ps -eo args >>"$work/ps.log" 2>/dev/null; sleep 0.05; done
  wait "$c" 2>/dev/null
}
not_in_ps() { ! grep -qF -e "$go_key" "$work/ps.log"; }
seen_curl() { grep -q "curl .*127.0.0.1:$PORT" "$work/ps.log"; }

echo "== keys stay out of process arguments"
for cmd in doctor "test glm-5.3"; do
  # shellcheck disable=SC2086
  watch "$here/bin/claude-go-ctl" $cmd
  check "claude-go-ctl $cmd (curl was caught in flight: $(seen_curl && echo yes || echo no))" not_in_ps
done
watch "$here/bin/claude-go" -p hi
check "claude-go, and the claude it starts (curl was caught in flight: $(seen_curl && echo yes || echo no))" \
  eval 'not_in_ps && grep -q "fakebin/claude --settings" "$work/ps.log"'

echo "== install.sh stores the key exactly"
key="a'b&c|d\\e\$f g;h\`x\`"
env -i HOME="$work/home" PATH="$work/fakebin:$(dirname "$(command -v python3)"):/usr/bin:/bin" CLAUDE_GO_BIN_DIR="$work/home/bin" \
  OPENCODE_GO_API_KEY="$key" bash "$here/install.sh" --yes >/dev/null 2>&1
got="$(set -a; . "$work/home/.config/claude-go/env"; printf '%s' "$OPENCODE_GO_API_KEY")"
check "a key with ' & | \\ \$ space ; \` round-trips through the env file" eval '[[ $got == "$key" ]]'
got="$(env -u OPENCODE_GO_API_KEY "$here/lib/go-key.sh" "$work/home/.config/claude-go/env")"
check "...and comes out of lib/go-key.sh, Claude Code's apiKeyHelper, unchanged" eval '[[ $got == "$key" ]]'

echo
if [[ $fail == 0 ]]; then echo "all secrets checks passed"; else echo "SOME SECRETS CHECKS FAILED"; fi
exit $fail
