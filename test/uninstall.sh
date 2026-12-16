#!/usr/bin/env bash
# install.sh / uninstall.sh must not delete or replace what claude-go doesn't
# own. Runs both in a throwaway HOME with a fake `uv` that records what it is
# asked to do, so nothing real is installed or removed. Needs bash only.
#
# Usage: test/uninstall.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
proxies=""
cleanup() { local proxy; for proxy in $proxies; do kill "$proxy" 2>/dev/null; done; rm -rf "$work"; }
trap cleanup EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

mkdir -p "$work/bin"
cat >"$work/bin/uv" <<'EOF'
#!/usr/bin/env bash
echo "uv $*" >>"$HOME/uv.log"
if [[ "$1 $2" == "tool list" && -n ${FAKE_LITELLM:-} ]]; then echo "litellm v$FAKE_LITELLM"; echo "- litellm"; fi
[[ "$1 $2" == "tool uninstall" ]] && exit "${FAKE_UV_UNINSTALL_RC:-0}"
exit 0
EOF
chmod +x "$work/bin/uv"

# fresh_home: a HOME with plain claude's ~/.claude and a claude-go install.
fresh_home() {
  H="$work/home$((++n))"
  mkdir -p "$H/.claude/projects" "$H/.claude-go" "$H/.config/claude-go" "$H/.local/state/claude-go"
  echo "subscription history" >"$H/.claude/projects/s.jsonl"
  printf 'OPENCODE_GO_API_KEY=x\nLITELLM_MASTER_KEY=y\n' >"$H/.config/claude-go/env"
  mkdir -p "$H/.local/bin"; ln -s "$here/bin/claude-go" "$H/.local/bin/claude-go"
  marker="$H/.local/state/claude-go/litellm-installed-by-claude-go"
}
n=0
# The doctor runs below must reach no real upstream and no proxy already on this machine.
in_home() {
  env -i HOME="$H" PATH="${HOME_PATH:-$work/bin:/usr/bin:/bin}" TMPDIR="${TMPDIR:-/tmp}" CLAUDE_GO_BIN_DIR="$H/.local/bin" \
    OPENCODE_GO_BASE=http://127.0.0.1:9 CLAUDE_GO_PORT=4194 "$@"
}
# fake_proxy: a process that claude-go takes for its proxy, recorded in the pid
# file. Started from a subshell that exits at once, so the process is not our
# child and is reaped as soon as it is killed.
fake_proxy() {
  ( (exec -a "litellm --port 4194" sleep 300) & echo $! >"$H/.local/state/claude-go/proxy.pid" )
  proxy_pid="$(cat "$H/.local/state/claude-go/proxy.pid")"; proxies+=" $proxy_pid"
}

echo "== arguments"
for arg in --help -h; do
  fresh_home
  in_home bash "$here/uninstall.sh" "$arg" >"$work/out" 2>&1; rc=$?
  check "$arg prints the usage and removes nothing" eval '[[ $rc == 0 ]] && grep -q -- --purge "$work/out" && [[ -L $H/.local/bin/claude-go ]]'
done
fresh_home
in_home bash "$here/uninstall.sh" --prge >"$work/out" 2>&1; rc=$?
check "an unknown argument is an error and removes nothing" eval '[[ $rc == 2 ]] && [[ -L $H/.local/bin/claude-go ]]'

echo "== uninstall --purge"
fresh_home
in_home CLAUDE_GO_CONFIG_DIR="$H/.claude" bash "$here/uninstall.sh" --purge >"$work/out" 2>&1; rc=$?
check "CLAUDE_GO_CONFIG_DIR=~/.claude: plain claude's ~/.claude survives" test -f "$H/.claude/projects/s.jsonl"
check "...the refusal is reported and the exit code says so" eval '[[ $rc != 0 ]] && grep -q REFUSED "$work/out"'
check "...claude-go's own config is still purged" test ! -e "$H/.config/claude-go"

fresh_home
echo 'CLAUDE_GO_CONFIG_DIR=$HOME/.cg-sessions' >>"$H/.config/claude-go/env"; mkdir -p "$H/.cg-sessions"
in_home bash "$here/uninstall.sh" --purge >/dev/null 2>&1
check "a CLAUDE_GO_CONFIG_DIR set in the env file is the one purged" test ! -e "$H/.cg-sessions"

fresh_home
rmdir "$H/.claude-go"; ln -s "$H/.claude" "$H/.claude-go"
in_home bash "$here/uninstall.sh" --purge >/dev/null 2>&1
check "~/.claude-go as a link to ~/.claude: only the link goes" eval '[[ ! -L $H/.claude-go && -f $H/.claude/projects/s.jsonl ]]'

fresh_home
in_home CLAUDE_GO_CONFIG_DIR="$H" bash "$here/uninstall.sh" --purge >/dev/null 2>&1
check "CLAUDE_GO_CONFIG_DIR=\$HOME: home survives" test -f "$H/.claude/projects/s.jsonl"

echo "== LiteLLM claude-go did not install"
fresh_home
in_home FAKE_LITELLM=1.80.0 bash "$here/uninstall.sh" >/dev/null 2>&1
check "uninstall leaves someone else's LiteLLM alone" eval '! grep -q "tool uninstall" "$H/uv.log"'
fresh_home
in_home FAKE_LITELLM=1.80.0 bash "$here/install.sh" --litellm-only --yes >/dev/null 2>&1; rc=$?
check "install --yes does not replace it (and fails, saying why)" eval '[[ $rc != 0 ]] && ! grep -q "tool install" "$H/uv.log"'

echo "== LiteLLM claude-go installed"
fresh_home
in_home bash "$here/install.sh" --litellm-only --yes >/dev/null 2>&1
check "install records that it installed LiteLLM" test -f "$H/.local/state/claude-go/litellm-installed-by-claude-go"
in_home FAKE_LITELLM=1.80.0 bash "$here/install.sh" --litellm-only --yes >/dev/null 2>&1; rc=$?
check "a later pin change replaces its own LiteLLM" eval '[[ $rc == 0 ]] && [[ $(grep -c "tool install" "$H/uv.log") == 2 ]]'
in_home FAKE_LITELLM="$(cat "$here/config/LITELLM_VERSION")" bash "$here/uninstall.sh" >/dev/null 2>&1
check "uninstall removes the LiteLLM it installed" grep -q "tool uninstall litellm" "$H/uv.log"

fresh_home; echo 1 >"$marker"
in_home FAKE_LITELLM=1.80.0 bash "$here/uninstall.sh" >/dev/null 2>&1
check "...and forgets that it did, so a later uninstall keeps the user's own LiteLLM" test ! -e "$marker"
for purge_arg in "" --purge; do
  fresh_home; echo 1 >"$marker"
  # shellcheck disable=SC2086
  in_home FAKE_LITELLM=1.80.0 FAKE_UV_UNINSTALL_RC=2 bash "$here/uninstall.sh" $purge_arg >"$work/out" 2>&1; rc=$?
  check "uv tool uninstall fails${purge_arg:+ ($purge_arg)}: uninstall says so, exits non-zero, and keeps the marker" \
    eval '[[ $rc != 0 ]] && grep -q "LiteLLM left installed" "$work/out" && [[ -f $marker ]]'
done

echo "== uv not on PATH"
fresh_home; echo 1 >"$marker"; cp "$work/bin/uv" "$H/.local/bin/uv"
HOME_PATH=/usr/bin:/bin in_home FAKE_LITELLM=1.80.0 bash "$here/uninstall.sh" >/dev/null 2>&1
check "uv in ~/.local/bin only: uninstall still removes the LiteLLM it installed" grep -q "tool uninstall litellm" "$H/uv.log"
fresh_home; echo 1 >"$marker"
HOME_PATH=/usr/bin:/bin in_home bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "no uv at all: uninstall says LiteLLM was left installed, exits non-zero, and keeps the marker" eval '[[ $rc != 0 ]] && grep -q "LiteLLM left installed" "$work/out" && [[ -f $marker ]]'
fresh_home; echo 1 >"$marker"
HOME_PATH=/usr/bin:/bin in_home bash "$here/uninstall.sh" --purge >"$work/out" 2>&1; rc=$?
check "...and --purge says so, keeps the marker, purges the rest, and exits non-zero" \
  eval '[[ $rc != 0 ]] && grep -q "LiteLLM left installed" "$work/out" && [[ -f $marker && ! -e $H/.config/claude-go ]]'
fresh_home
HOME_PATH=/usr/bin:/bin in_home bash "$here/bin/claude-go-ctl" doctor >"$work/out" 2>&1; rc=$?
check "no uv at all: doctor says so and still reaches its summary" eval '[[ $rc != 0 ]] && grep -q "uv not found" "$work/out" && grep -q "^doctor: problems found" "$work/out"'
fresh_home; rm -rf "$H/.config/claude-go"; cp "$work/bin/uv" "$H/.local/bin/uv"
HOME_PATH=/usr/bin:/bin in_home CLAUDE_GO_BIN_DIR="$H/bin" OPENCODE_GO_API_KEY=not-a-key bash "$here/install.sh" --yes >"$work/out" 2>&1; rc=$?
check "uv in ~/.local/bin only: install's doctor finds it" grep -q "ok.*uv ($H/.local/bin/uv)" "$work/out"
check "a doctor that fails: install exits 0 and says so instead of Done" \
  eval '[[ $rc == 0 ]] && grep -q "^doctor: problems found" "$work/out" && grep -q "doctor found the problems" "$work/out" && ! grep -q "^Done" "$work/out"'
check "bin dir not on PATH: the first next step is the export line" \
  eval 'grep -A1 "Next:" "$work/out" | tail -1 | grep -qF "export PATH=\"$H/bin:\$PATH\""'

echo "== a running proxy"
fresh_home; echo 'OPENCODE_GO_BASE=https://opencode.ai/zen/go' >>"$H/.config/claude-go/env"; fake_proxy
in_home bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "with a config claude-go refuses to run on, uninstall still stops the proxy" eval '[[ $rc == 0 ]] && ! kill -0 "$proxy_pid" 2>/dev/null'
fresh_home; echo 'x=(' >>"$H/.config/claude-go/env"; echo 1 >"$marker"; fake_proxy
in_home FAKE_LITELLM=1.80.0 bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "a stop that fails: uninstall says so, exits non-zero, and removes nothing" \
  eval '[[ $rc != 0 ]] && grep -q "could not stop the proxy" "$work/out" && [[ -L $H/.local/bin/claude-go ]] && ! grep -q "tool uninstall" "$H/uv.log" 2>/dev/null'
kill "$proxy_pid" 2>/dev/null
fresh_home; echo 'CLAUDE_GO_PORT=4195' >>"$H/.config/claude-go/env"; echo 1 >"$marker"; fake_proxy
in_home FAKE_LITELLM=1.80.0 bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "a proxy on a port the env file no longer names: uninstall exits non-zero and removes nothing" \
  eval '[[ $rc != 0 ]] && kill -0 "$proxy_pid" && [[ -L $H/.local/bin/claude-go && -f $H/.local/state/claude-go/proxy.pid ]] && ! grep -q "tool uninstall" "$H/uv.log" 2>/dev/null'
kill "$proxy_pid" 2>/dev/null

echo
if [[ $fail == 0 ]]; then echo "all install/uninstall checks passed"; else echo "SOME INSTALL/UNINSTALL CHECKS FAILED"; fi
exit $fail
