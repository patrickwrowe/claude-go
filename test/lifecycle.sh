#!/usr/bin/env bash
# Proxy lifecycle test for bin/claude-go and lib/common.sh. No LiteLLM, Go key,
# network or Claude Code needed: a fake `litellm` (tiny HTTP server that, like
# uvicorn, installs its own SIGINT handler) and a fake `claude` stand in.
#
# Covers: start on demand and reuse, argument pass-through, --once teardown,
# own process group (terminal Ctrl-C doesn't kill the proxy), PID-file checks
# (recycled PIDs, env-shebang installs), and the no-setsid (macOS) path.
#
# Usage: test/lifecycle.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${LIFECYCLE_PORT:-4198}"
MOCK_PORT="${LIFECYCLE_MOCK_PORT:-4196}"
work="$(mktemp -d)"
state="$work/state/claude-go"

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

# ---------- fakes ----------
mkdir -p "$work/bin" "$work/config/claude-go" "$work/home"
py="$(command -v python3)"
# Direct interpreter shebang, like a pip/uv-installed console script.
cat >"$work/bin/litellm" <<EOF
#!$py
import http.server, signal, sys
signal.signal(signal.SIGINT, lambda *a: sys.exit(130))
port = int(sys.argv[sys.argv.index('--port') + 1])
import os; open(os.path.join(os.environ['HOME'], 'litellm.env'), 'w').write(''.join(f'{k}={v}\n' for k, v in os.environ.items()))
class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b'{"data": []}')
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', port), H).serve_forever()
EOF
# Same server behind '#!/usr/bin/env python3': the process runs as python3.
{ echo '#!/usr/bin/env python3'; tail -n +2 "$work/bin/litellm"; } >"$work/bin/litellm-env"
cat >"$work/bin/claude" <<'EOF'
#!/usr/bin/env bash
# claude-go's own leading flags are recorded rather than echoed, so the checks
# below still see exactly the arguments the user typed.
while [[ $# -ge 2 ]]; do
  case "$1" in
    --settings) printf '%s' "$2" >"$HOME/claude-settings.json" ;;
    --plugin-dir) printf '%s\n' "$2" >>"$HOME/claude-plugin-dirs" ;;
    *) break ;;
  esac
  shift 2
done
out=""; for a in "$@"; do out+="[$a]"; done
echo "claude args: $out"
env >"$HOME/claude.env"
[[ -n ${FAKE_CLAUDE_SLEEP:-} ]] && sleep "$FAKE_CLAUDE_SLEEP"
exit "${FAKE_CLAUDE_RC:-0}"
EOF
chmod +x "$work/bin/"*
# Written as a person might: a comment, export, an indented line. The file is sourced.
printf '# claude-go test config\nOPENCODE_GO_API_KEY=test\nexport LITELLM_MASTER_KEY=sk-test\nexport CLAUDE_GO_PORT=%s\n  CLAUDE_GO_COMPACT_WINDOW=120000\n' \
  "$PORT" >"$work/config/claude-go/env"
chmod 600 "$work/config/claude-go/env"

run() {
  env HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
    CLAUDE_GO_LITELLM_BIN="${LITELLM:-$work/bin/litellm}" CLAUDE_GO_CLAUDE_BIN="$work/bin/claude" \
    CLAUDE_GO_START_TIMEOUT=20 "$@"
}
up()       { curl -sf -m 2 -o /dev/null "http://127.0.0.1:$PORT/health/liveliness"; }
down()     { local i; for i in $(seq 1 20); do up || return 0; sleep 0.25; done; return 1; }
pidfile()  { cat "$state/proxy.pid" 2>/dev/null; }
# Also kill strays so one failed check can't leave a proxy that later cases reuse.
stop()     { run "$here/bin/claude-go-ctl" stop >/dev/null 2>&1; pkill -f "$work/bin/litellm" 2>/dev/null; down; }
# Run claude-go in its own process group (like a terminal's foreground job) with
# a long-running claude, wait until claude is up, then Ctrl-C the whole group.
ctrl_c() {
  ( set -m; FAKE_CLAUDE_SLEEP=30 run "$here/bin/claude-go" "$@" >"$work/ctrl_c.out" 2>&1 & echo $! >"$work/grp" )
  local i; for i in $(seq 1 80); do grep -q "claude args" "$work/ctrl_c.out" && break; sleep 0.25; done
  kill -INT -- "-$(cat "$work/grp")" 2>/dev/null
}

cleanup() { stop; rm -rf "$work"; }
trap cleanup EXIT

up && { echo "port $PORT already in use; set LIFECYCLE_PORT"; exit 1; }

echo "== start on demand, reuse, pass-through"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "starts proxy on demand" up
check "claude gets args unchanged" grep -qF 'claude args: [-p][hi]' <<<"$out"
for bad in CLAUDE_GO_HAIKU_MODEL=qwen3.8-flsh CLAUDE_GO_MODEL=muse-spark-1.3-contributor CLAUDE_GO_SUBAGENT_MODEL=nope; do
  out="$(run env "$bad" "$here/bin/claude-go" -p hi 2>&1)"; rc=$?
  check "tier $bad (typo / disabled) is refused at launch" eval '[[ $rc != 0 ]] && grep -q "not an enabled model" <<<"$out" && ! grep -q "claude args" <<<"$out"'
done
out="$(run env CLAUDE_GO_MODEL=opus CLAUDE_GO_HAIKU_MODEL='glm-5.3-flash[1m]' "$here/bin/claude-go" -p hi 2>&1)"
check "aliases and [1m] suffixes are accepted" grep -qF 'claude args: [-p][hi]' <<<"$out"
out="$(run env CLAUDE_GO_HAIKU_MODEL=nope OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go-ctl" doctor 2>&1)"
check "doctor reports the bad tier" grep -q "CLAUDE_GO_HAIKU_MODEL=nope is not an enabled model" <<<"$out"
out="$(run env OPENCODE_GO_BASE=https://opencode.ai/zen/go "$here/bin/claude-go" -p hi 2>&1)"; rc=$?
check "the old upstream base URL is refused with the fix" eval '[[ $rc != 0 ]] && grep -q "delete that line" <<<"$out" && ! grep -q "claude args" <<<"$out"'
# test/mock_go.py's model list has minimax-m3 and not glm-5.3-flash, which the catalog enables.
MOCK_LOG="$work/mock.jsonl" python3 "$here/test/mock_go.py" "$MOCK_PORT" >/dev/null 2>&1 & mock_pid=$!
for _ in $(seq 1 40); do curl -sf -m 1 -o /dev/null "http://127.0.0.1:$MOCK_PORT/v1/models" && break; sleep 0.25; done
doctor_out="$(run env CLAUDE_GO_HAIKU_MODEL=glm-5.3-flash OPENCODE_GO_BASE="http://127.0.0.1:$MOCK_PORT" "$here/bin/claude-go-ctl" doctor 2>&1)"
# sync-models reads a public list: it needs no env file and no key.
out="$(run env CLAUDE_GO_ENV_FILE="$work/no-such-env" OPENCODE_GO_BASE="http://127.0.0.1:$MOCK_PORT" "$here/bin/claude-go-ctl" sync-models 2>&1)"
kill "$mock_pid" 2>/dev/null
check "sync-models runs with no env file" grep -q "^live Go text models: " <<<"$out"
check "doctor flags a tier whose model Go has retired" grep -q "CLAUDE_GO_HAIKU_MODEL=glm-5.3-flash is no longer offered by Go" <<<"$doctor_out"
check "...and not a tier Go still offers" eval '! grep -q "CLAUDE_GO_MODEL=minimax-m3 is no longer" <<<"$doctor_out"'
for model_arg in "--model glm-5.3x" --model=beam-contributor; do
  # shellcheck disable=SC2086
  out="$(run "$here/bin/claude-go" -p hi $model_arg 2>&1)"; rc=$?
  check "$model_arg (typo / disabled) is refused at launch" eval '[[ $rc != 0 ]] && grep -q "(--model) is not an enabled model" <<<"$out" && ! grep -q "claude args" <<<"$out"'
done
out="$(run "$here/bin/claude-go" -p hi --model kimi-k3.1-pro 2>&1)"
check "an enabled --model passes through" grep -qF 'claude args: [-p][hi][--model][kimi-k3.1-pro]' <<<"$out"
for alias in opusplan default; do
  out="$(run "$here/bin/claude-go" -p hi --model "$alias" 2>&1)"
  check "--model $alias, an alias claude-go's tiers resolve, passes through" grep -qF "claude args: [-p][hi][--model][$alias]" <<<"$out"
done
out="$(run "$here/bin/claude-go" -p hi --model best 2>&1)"; rc=$?
check "--model best is refused as a Claude model" eval '[[ $rc != 0 ]] && grep -q "names a Claude model" <<<"$out" && ! grep -q "claude args" <<<"$out"'
out="$(run env CLAUDE_GO_HAIKU_MODEL=opusplan "$here/bin/claude-go" -p hi 2>&1)"; rc=$?
check "a tier set to opusplan is refused: that alias is for --model" eval '[[ $rc != 0 ]] && grep -q "not an enabled model" <<<"$out" && ! grep -q "claude args" <<<"$out"'
# The proxy is up on $PORT. With another port in the config, a start would leave it behind untracked.
sed "s/CLAUDE_GO_PORT=.*/CLAUDE_GO_PORT=$((PORT + 30))/" "$work/config/claude-go/env" >"$work/env.moved"; chmod 600 "$work/env.moved"
first="$(pidfile)"
out="$(run env CLAUDE_GO_ENV_FILE="$work/env.moved" "$here/bin/claude-go" -p hi 2>&1)"; rc=$?
check "with the port changed under a running proxy, a start is refused and names its pid" eval '[[ $rc != 0 && -n $first ]] && grep -q "kill $first" <<<"$out" && ! grep -q "claude args" <<<"$out"'
check "...and the running proxy is still the recorded one" eval 'up && [[ $(pidfile) == "$first" ]]'
stop
for refused in "--model glm-5.3x" "CLAUDE_GO_HAIKU_MODEL=nope"; do
  # shellcheck disable=SC2086
  case "$refused" in --*) out="$(run "$here/bin/claude-go" -p hi $refused 2>&1)" ;; *) out="$(run env "$refused" "$here/bin/claude-go" -p hi 2>&1)" ;; esac
  check "a refused ${refused%% *} starts no proxy" eval '! grep -q "starting LiteLLM" <<<"$out" && ! up'
done
# With no arguments, test sends one request to each model a tier uses: here the
# default tier and haiku are set, sonnet repeats the default, and opus keeps its default.
out="$(run env CLAUDE_GO_MODEL=glm-5.3 CLAUDE_GO_SONNET_MODEL=glm-5.3 'CLAUDE_GO_HAIKU_MODEL=hy4-flash[1m]' "$here/bin/claude-go-ctl" test 2>&1)"
got="$(awk '$1 == "OK" || $1 == "FAIL" {print $2}' <<<"$out" | tr '\n' ' ')"
check "test's default models are the tiers', each once (got: $got)" eval '[[ $got == "glm-5.3 kimi-k3.1-pro hy4-flash " ]]'
out="$(run "$here/bin/claude-go-ctl" env 2>&1)"
check "env prints the settings the file sets, exported or indented too, and no comment or key" \
  eval 'grep -qx "export CLAUDE_GO_PORT=$PORT" <<<"$out" && grep -qx "  CLAUDE_GO_COMPACT_WINDOW=120000" <<<"$out" && ! grep -qE "#|_KEY" <<<"$out"'
out="$(run "$here/bin/claude-go" --help 2>&1)"
check "second run reuses proxy" eval '! grep -q "starting LiteLLM" <<<"$out"'
check "--help goes to claude" grep -qF 'claude args: [--help]' <<<"$out"
# The proxy reads the env file only at start: a later edit (say, a rotated key) must be flagged.
sleep 1; touch "$work/config/claude-go/env"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "a proxy older than the env file is flagged" grep -q "claude-go-ctl restart" <<<"$out"
run "$here/bin/claude-go-ctl" restart >/dev/null 2>&1
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "...and not after a restart" eval '! grep -q "claude-go-ctl restart" <<<"$out"'
# claude-go 0.1.0 recorded no version; a proxy it started must be flagged too.
for recorded in 0.1.0 none; do
  if [[ $recorded == none ]]; then rm -f "$state/proxy.version"; else echo "$recorded" >"$state/proxy.version"; fi
  out="$(run "$here/bin/claude-go" -p hi 2>&1)"
  check "a proxy started by another claude-go version (recorded: $recorded) is flagged" grep -q "another version of claude-go; run: claude-go-ctl restart" <<<"$out"
done
run "$here/bin/claude-go-ctl" restart >/dev/null 2>&1
# stop must work with a config the other commands refuse, so uninstall.sh can stop the proxy.
printf 'CLAUDE_GO_PORT=%s\n' "$PORT" >"$work/no-keys.env"; chmod 600 "$work/no-keys.env"
for refused in OPENCODE_GO_BASE=https://opencode.ai/zen/go CLAUDE_GO_ENV_FILE="$work/no-keys.env"; do
  run "$here/bin/claude-go" -p hi >/dev/null 2>&1
  out="$(run env "$refused" "$here/bin/claude-go-ctl" stop 2>&1)"
  check "stop works with ${refused%%=*} set to a config claude-go refuses" eval 'grep -q "stopped proxy" <<<"$out" && down'
done
run "$here/bin/claude-go" -p hi >/dev/null 2>&1
out="$(run "$here/bin/claude-go" -p --once 2>&1)"
check "non-leading --once goes to claude" grep -qF 'claude args: [-p][--once]' <<<"$out"
check "no --once: proxy keeps running" up

echo "== settings layer"
check "claude gets config/claude-settings.json via --settings" python3 -c '
import json, sys
s = json.load(open(sys.argv[1]))
sys.exit(s["permissions"]["disableAutoMode"] != "disable")' "$work/home/claude-settings.json"
check "claude gets claude-go's plugins via --plugin-dir" eval '[[ -f $(tail -1 "$work/home/claude-plugin-dirs")/claude-go/skills/claude-go/SKILL.md ]]'
for flag in --bare --safe-mode; do
  out="$(run "$here/bin/claude-go" -p hi "$flag" 2>&1)"; rc=$?
  check "$flag is refused (it drops hooks, plugins and CLAUDE.md)" eval '[[ $rc == 2 ]] && ! grep -q "claude args" <<<"$out"'
done
for v in CLAUDE_CODE_SIMPLE CLAUDE_CODE_SAFE_MODE; do
  out="$(run env "$v=1" "$here/bin/claude-go" -p hi 2>&1)"; rc=$?
  check "$v=1 in the environment is refused" eval '[[ $rc == 2 ]] && ! grep -q "claude args" <<<"$out"'
done
out="$(run "$here/bin/claude-go" --settings '{}' -p hi 2>&1)"; rc=$?
check "a user --settings is refused (it would replace ours)" eval '[[ $rc == 2 ]] && ! grep -q "claude args" <<<"$out"'
check "claude gets the destructive-command guard via --plugin-dir" eval '[[ -f $(tail -1 "$work/home/claude-plugin-dirs")/claude-go-guard/hooks/hooks.json ]]'
out="$(run "$here/bin/claude-go" -p -- --settings 2>&1)"
check "--settings after -- is just text for claude" grep -qF 'claude args: [-p][--][--settings]' <<<"$out"
for flags in --dangerously-skip-permissions --allow-dangerously-skip-permissions \
             "--permission-mode bypassPermissions" --permission-mode=bypassPermissions; do
  # shellcheck disable=SC2086
  out="$(run "$here/bin/claude-go" -p hi $flags 2>&1)"; rc=$?
  check "bypass mode is refused: $flags" eval '[[ $rc == 2 ]] && grep -q "bypassPermissions mode is disabled" <<<"$out" && ! grep -q "claude args" <<<"$out"'
done
for flags in "--permission-mode auto" --permission-mode=auto; do
  # shellcheck disable=SC2086
  out="$(run "$here/bin/claude-go" -p hi $flags 2>&1)"; rc=$?
  check "auto mode is refused: $flags" eval '[[ $rc == 2 ]] && grep -q "auto mode is disabled" <<<"$out" && ! grep -q "claude args" <<<"$out"'
done
out="$(run "$here/bin/claude-go" -p hi --permission-mode default 2>&1)"
check "other permission modes pass through" grep -qF 'claude args: [-p][hi][--permission-mode][default]' <<<"$out"

echo "== process group"
pid="$(pidfile)"
check "pid file names the proxy" eval '[[ -n $pid ]] && ps -o args= -p "$pid" | grep -q litellm'
check "proxy leads its own process group" eval '[[ $(ps -o pgid= -p "$pid" | tr -d " ") == "$pid" ]]'
# Ctrl-C in a terminal signals the whole foreground group: claude-go, claude,
# and (without its own group) a proxy that this claude-go started.
stop; ctrl_c -p hi; sleep 1
check "SIGINT to claude-go's group leaves proxy up" up
kill -HUP "$(pidfile)" 2>/dev/null; sleep 1
check "SIGHUP to the proxy leaves it up" up

echo "== secrets"
run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "claude does not get OPENCODE_GO_API_KEY" eval '! grep -q "^OPENCODE_GO_API_KEY=" "$work/home/claude.env"'
check "claude does not get LITELLM_MASTER_KEY" eval '! grep -q "^LITELLM_MASTER_KEY=" "$work/home/claude.env"'
check "claude still authenticates to the proxy" grep -qx "ANTHROPIC_AUTH_TOKEN=sk-test" "$work/home/claude.env"
stop
CLAUDE_GO_STOP_ON_EXIT=1 run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "a proxy claude-go starts still gets the key (and --once still stops it)" eval 'grep -qx "OPENCODE_GO_API_KEY=test" "$work/home/litellm.env" && down'
run "$here/bin/claude-go" -p hi >/dev/null 2>&1   # leave a proxy running, as the next section expects

echo "== --once"
out="$(run "$here/bin/claude-go" --once -p hi 2>&1)"
check "--once leaves an already-running proxy alone" up
check "--once is not passed to claude" grep -qF 'claude args: [-p][hi]' <<<"$out"
stop
FAKE_CLAUDE_RC=3 run "$here/bin/claude-go" --once -p hi >/dev/null 2>&1; rc=$?
check "--once propagates claude's exit code" eval '[[ $rc == 3 ]]'
check "--once stops the proxy it started" down
CLAUDE_GO_STOP_ON_EXIT=1 run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "CLAUDE_GO_STOP_ON_EXIT=1 stops the proxy" down
CLAUDE_GO_STOP_ON_EXIT=1 run "$here/bin/claude-go" --no-once -p hi >/dev/null 2>&1
check "--no-once overrides CLAUDE_GO_STOP_ON_EXIT" up
stop
ctrl_c --once -p hi
check "--once stops the proxy when interrupted" down

echo "== custom headers"
# The proxy forwards every x-* header to Go, so the user's Anthropic headers must not ride along.
ANTHROPIC_CUSTOM_HEADERS="x-corp-gateway-token: CORP-SECRET" run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "an inherited ANTHROPIC_CUSTOM_HEADERS is not sent on" eval '! grep -q CORP-SECRET "$work/home/claude.env"'
check "x-opencode-session is still set" grep -q "^ANTHROPIC_CUSTOM_HEADERS=x-opencode-session: " "$work/home/claude.env"
CLAUDE_GO_CUSTOM_HEADERS="x-for-go: 1" run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "CLAUDE_GO_CUSTOM_HEADERS is added" grep -qx "x-for-go: 1" "$work/home/claude.env"
stop

echo "== pid file checks"
sleep 300 & other=$!
echo "$other" >"$state/proxy.pid"
out="$(run "$here/bin/claude-go-ctl" stop 2>&1)"
check "unrelated process in pid file is not ours" grep -q "not running" <<<"$out"
check "...and is not killed" kill -0 "$other"
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
# A recycled pid can land on a process that only mentions LiteLLM, such as an editor on its config.
bash -c 'sleep 300' litellm.yaml & other=$!
echo "$other" >"$state/proxy.pid"
out="$(run "$here/bin/claude-go-ctl" stop 2>&1)"; rc=$?
check "a process that only mentions litellm is not taken for the proxy" eval '[[ $rc == 0 ]] && grep -q "not running" <<<"$out"'
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
LITELLM="$work/bin/litellm-env" run "$here/bin/claude-go" -p hi >/dev/null 2>&1; rc=$?
check "env-shebang litellm starts" eval '[[ $rc == 0 ]] && up'
out="$(run "$here/bin/claude-go-ctl" stop 2>&1)"
check "env-shebang litellm is stopped by claude-go-ctl" eval 'grep -q "stopped proxy" <<<"$out" && down'

echo "== plain claude's ~/.claude"
mkdir -p "$work/home/.claude" "$work/home/.claude-go"
echo "my global rule" >"$work/home/.claude/CLAUDE.md"
echo '{"permissions": {"deny": ["Bash(rm:*)"]}}' >"$work/home/.claude/settings.json"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "launch says ~/.claude does not apply" grep -q "does not apply to claude-go sessions" <<<"$out"
out="$(run env OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go-ctl" doctor 2>&1)"
check "doctor names the unseen CLAUDE.md" grep -qF "~/.claude/CLAUDE.md is not seen by claude-go" <<<"$out"
check "doctor names the unapplied permissions" grep -qF '"permissions" in ~/.claude/settings.json does not apply' <<<"$out"
ln -s "$work/home/.claude/CLAUDE.md" "$work/home/.claude-go/CLAUDE.md"
echo '{"permissions": {"deny": ["Bash(rm:*)"]}}' >"$work/home/.claude-go/settings.json"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "silent once linked and copied" eval '! grep -q "does not apply" <<<"$out"'
rm -rf "$work/home/.claude" "$work/home/.claude-go"
stop

echo "== without setsid (macOS)"
nosetsid="$work/nosetsid"; mkdir -p "$nosetsid"
for t in bash env python3 curl cat ps mkdir rmdir date sleep tail seq rm ls cut tr od dirname readlink nohup pwd head grep sed; do
  p="$(command -v "$t")" && ln -s "$p" "$nosetsid/$t"
done
PATH="$nosetsid" run "$here/bin/claude-go" -p hi >/dev/null 2>&1; rc=$?
pid="$(pidfile)"
check "starts without setsid" eval '[[ $rc == 0 ]] && up'
check "proxy still leads its own process group" eval '[[ -n $pid && $(ps -o pgid= -p "$pid" | tr -d " ") == "$pid" ]]'
stop; PATH="$nosetsid" ctrl_c -p hi; sleep 1
check "SIGINT to claude-go's group leaves proxy up" up
kill -HUP "$(pidfile)" 2>/dev/null; sleep 1
check "SIGHUP to the proxy leaves it up" up
stop

echo "== doctor"
# A copy of the checkout whose catalog can be edited.
mkdir -p "$work/repo"; cp -R "$here/bin" "$here/lib" "$here/config" "$here/scripts" "$here/claude" "$here/VERSION" "$work/repo/"
touch -t 203001010000 "$work/repo/config/models.tsv"
out="$(run env OPENCODE_GO_BASE=http://127.0.0.1:9 "$work/repo/bin/claude-go-ctl" doctor 2>&1)"
check "doctor: a catalog newer than litellm.yaml, but generating it, needs no regen" eval '! grep -q "claude-go-ctl regen" <<<"$out"'
printf 'new-model\tchat\tyes\tnote\n' >>"$work/repo/config/models.tsv"
out="$(run env OPENCODE_GO_BASE=http://127.0.0.1:9 "$work/repo/bin/claude-go-ctl" doctor 2>&1)"
check "doctor: a catalog that generates something else needs a regen" grep -q "litellm.yaml is not what config/models.tsv generates" <<<"$out"
if [[ $(uname -s) == Linux ]]; then
  # bwrap stand-ins: one fails as bubblewrap does under Ubuntu's AppArmor restriction.
  mkdir -p "$work/bwrap-fails" "$work/bwrap-works"
  printf '#!/bin/sh\necho "bwrap: setting up uid map: Permission denied" >&2\nexit 1\n' >"$work/bwrap-fails/bwrap"
  printf '#!/bin/sh\nexit 0\n' >"$work/bwrap-works/bwrap"
  chmod +x "$work/bwrap-fails/bwrap" "$work/bwrap-works/bwrap"
  out="$(run env PATH="$work/bwrap-fails:$PATH" OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go-ctl" doctor 2>&1)"
  check "doctor fails when bubblewrap cannot build a sandbox, with the cause and both remedies" \
    eval 'grep -q "FAIL.*bubblewrap cannot build a sandbox here (bwrap: setting up uid map: Permission denied)" <<<"$out" \
          && grep -q "AppArmor profile for bubblewrap" <<<"$out" && grep -q "apparmor_restrict_unprivileged_userns=0" <<<"$out"'
  out="$(run env PATH="$work/bwrap-works:$PATH" OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go-ctl" doctor 2>&1)"
  check "...and not when it can" eval '! grep -q "cannot build a sandbox" <<<"$out"'
fi
stop

echo "== update"
# A checkout and the repository it pulls from, whose next commit changes regen.
upstream="$work/upstream"; mkdir -p "$upstream"
cp -R "$here/bin" "$here/lib" "$here/config" "$here/scripts" "$here/claude" "$here/VERSION" "$here/install.sh" "$upstream/"
git_quiet() { git -c user.name=test -c user.email=test@example.invalid -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
git_quiet -C "$upstream" init && git_quiet -C "$upstream" add -A && git_quiet -C "$upstream" commit -m one
git_quiet clone "$upstream" "$work/clone"
sed -e 's/^cmd_regen() {$/cmd_regen() { echo "regen by the pulled code"/' "$upstream/bin/claude-go-ctl" >"$work/ctl.new"
cat "$work/ctl.new" >"$upstream/bin/claude-go-ctl"
git_quiet -C "$upstream" commit -am two
out="$(run "$work/clone/bin/claude-go-ctl" update 2>&1)"
check "update regenerates with the code it pulled" grep -q "regen by the pulled code" <<<"$out"
stop

echo "== start lock"
stop
sleep 0 & dead=$!; wait "$dead"
mkdir -p "$state/start.lock"; echo "$dead" >"$state/start.lock/pid"
t0=$(date +%s); out="$(run "$here/bin/claude-go" -p hi 2>&1)"; took=$(( $(date +%s) - t0 ))
check "a lock left by a dead claude-go is broken at once (took ${took}s)" eval '(( took < 8 )) && up && grep -q "removing stale lock" <<<"$out"'
check "...and released after the start" test ! -e "$state/start.lock"
stop
sleep 300 & alive=$!
mkdir -p "$state/start.lock"; echo "$alive" >"$state/start.lock/pid"
( sleep 3; rm -f "$state/start.lock/pid"; rmdir "$state/start.lock" ) &
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "a live holder's lock is waited for, not broken" eval '! grep -q "removing stale lock" <<<"$out" && up'
kill "$alive" 2>/dev/null; wait "$alive" 2>/dev/null
stop

echo
if [[ $fail == 0 ]]; then echo "all lifecycle checks passed"; else echo "SOME LIFECYCLE CHECKS FAILED"; fi
exit $fail
