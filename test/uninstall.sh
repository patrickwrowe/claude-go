#!/usr/bin/env bash
# install.sh and uninstall.sh in throwaway homes: what install needs, writes and
# keeps, and that uninstall removes what claude-go made and never what it does
# not own. A fake `claude` stands in for Claude Code, and a fake `uv` records
# any call, which neither script may make. Needs bash and python3.
#
# Usage: test/uninstall.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

mkdir -p "$work/bin"
printf '#!/bin/sh\necho "uv $*" >>"$HOME/uv.log"\n' >"$work/bin/uv"
printf '#!/bin/sh\necho "2.1.0 (Claude Code)"\n' >"$work/bin/claude"
chmod +x "$work/bin/uv" "$work/bin/claude"
python_dir="$(dirname "$(command -v python3)")"
q="'"

# fresh_home: a HOME with plain claude's ~/.claude and a claude-go install.
fresh_home() {
  H="$work/home$((++n))"
  mkdir -p "$H/.claude/projects" "$H/.claude-go" "$H/.config/claude-go" "$H/.local/state/claude-go"
  echo "subscription history" >"$H/.claude/projects/s.jsonl"
  printf 'OPENCODE_GO_API_KEY=x\n' >"$H/.config/claude-go/env"
  printf 'glm-5.3\tyes\tnote\n' >"$H/.local/state/claude-go/models.tsv"
  mkdir -p "$H/.local/bin"
  ln -s "$here/bin/claude-go" "$H/.local/bin/claude-go"; ln -s "$here/bin/claude-go-ctl" "$H/.local/bin/claude-go-ctl"
}
n=0
# The doctor runs below must reach no real upstream.
in_home() {
  env -i HOME="$H" PATH="${HOME_PATH:-$work/bin:$python_dir:/usr/bin:/bin}" TMPDIR="${TMPDIR:-/tmp}" CLAUDE_GO_BIN_DIR="$H/.local/bin" \
    OPENCODE_GO_BASE=http://127.0.0.1:9 "$@"
}

echo "== uninstall: arguments"
for arg in --help -h; do
  fresh_home
  in_home bash "$here/uninstall.sh" "$arg" >"$work/out" 2>&1; rc=$?
  check "$arg prints the usage and removes nothing" eval '[[ $rc == 0 ]] && grep -q -- --purge "$work/out" && [[ -L $H/.local/bin/claude-go ]]'
done
fresh_home
in_home bash "$here/uninstall.sh" --prge >"$work/out" 2>&1; rc=$?
check "an unknown argument is an error and removes nothing" eval '[[ $rc == 2 ]] && [[ -L $H/.local/bin/claude-go ]]'

echo "== uninstall"
fresh_home
in_home bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "removes both command links and says so" \
  eval '[[ $rc == 0 && ! -e $H/.local/bin/claude-go && ! -e $H/.local/bin/claude-go-ctl ]] && [[ $(grep -c "^removed $H/.local/bin/claude-go" "$work/out") == 2 ]]'
check "...keeps the key, the state and the sessions, and says how to delete them" \
  eval '[[ -f $H/.config/claude-go/env && -f $H/.local/state/claude-go/models.tsv && -d $H/.claude-go ]] && grep -q "use --purge" "$work/out"'
check "...and runs no uv" test ! -e "$H/uv.log"
in_home bash "$here/uninstall.sh" >"$work/out" 2>&1; rc=$?
check "a second uninstall says there are no links" eval '[[ $rc == 0 ]] && grep -q "no claude-go command links" "$work/out"'
fresh_home; rm "$H/.local/bin/claude-go"; echo "someone else's" >"$H/.local/bin/claude-go"
in_home bash "$here/uninstall.sh" >/dev/null 2>&1
check "a claude-go in the bin dir that is not a link is left alone" grep -q "someone else's" "$H/.local/bin/claude-go"

# The files 0.1.0's LiteLLM proxy left: the warning doctor gives, before anything is removed.
for purge in "" --purge; do
  fresh_home
  touch "$H/.local/state/claude-go/proxy.pid" "$H/.local/state/claude-go/proxy.log" "$H/.local/state/claude-go/litellm-installed-by-claude-go"
  in_home bash "$here/uninstall.sh" $purge >"$work/out" 2>&1; rc=$?
  check "uninstall ${purge:-without --purge} warns about the LiteLLM proxy's files, naming them, before removing anything, and still uninstalls" \
    eval '[[ $rc == 0 && ! -e $H/.local/bin/claude-go ]] && grep -q "no longer uses LiteLLM" "$work/out" \
          && grep -qF "$H/.local/state/claude-go/proxy.pid $H/.local/state/claude-go/proxy.log $H/.local/state/claude-go/litellm-installed-by-claude-go" "$work/out" \
          && [[ $(grep -n "no longer uses LiteLLM" "$work/out" | cut -d: -f1) == 1 ]]'
done

echo "== uninstall --purge"
fresh_home
in_home bash "$here/uninstall.sh" --purge >"$work/out" 2>&1; rc=$?
check "deletes the config, the state and the sessions dir, and says so" \
  eval '[[ $rc == 0 && ! -e $H/.config/claude-go && ! -e $H/.local/state/claude-go && ! -e $H/.claude-go ]] && [[ $(grep -c "^deleted " "$work/out") == 3 ]]'
check "...and leaves plain claude's ~/.claude" test -f "$H/.claude/projects/s.jsonl"

fresh_home
in_home CLAUDE_GO_CONFIG_DIR="$H/.claude" bash "$here/uninstall.sh" --purge >"$work/out" 2>&1; rc=$?
check "CLAUDE_GO_CONFIG_DIR=~/.claude: plain claude's ~/.claude survives" test -f "$H/.claude/projects/s.jsonl"
check "...the refusal is reported and the exit code says so" eval '[[ $rc != 0 ]] && grep -q REFUSED "$work/out"'
check "...claude-go's own config and state are still purged" eval '[[ ! -e $H/.config/claude-go && ! -e $H/.local/state/claude-go ]]'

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

echo "== install"
# empty_home: a HOME with plain claude's ~/.claude and no claude-go.
empty_home() { H="$work/home$((++n))"; mkdir -p "$H/.claude/skills"; }
empty_home
in_home CLAUDE_GO_BIN_DIR="$H/bin" OPENCODE_GO_API_KEY=sk-new-install-key bash "$here/install.sh" --yes >"$work/out" 2>&1; rc=$?
env_file="$H/.config/claude-go/env"
check "writes the env file, mode 600, with the key and no proxy key" \
  eval '[[ $(ls -l "$env_file" | cut -c1-10) == -rw------- ]] && grep -qx "OPENCODE_GO_API_KEY=${q}sk-new-install-key${q}" "$env_file" && ! grep -q LITELLM "$env_file"'
check "...links both commands" eval '[[ $(readlink "$H/bin/claude-go") == "$here/bin/claude-go" && $(readlink "$H/bin/claude-go-ctl") == "$here/bin/claude-go-ctl" ]]'
check "...shares ~/.claude/skills with the sessions dir" eval '[[ $(readlink "$H/.claude-go/skills") == "$H/.claude/skills" ]]'
check "...runs no uv" test ! -e "$H/uv.log"
check "a doctor that fails: install exits 0 and says so instead of Done" \
  eval '[[ $rc == 0 ]] && grep -q "^doctor: problems found" "$work/out" && grep -q "doctor found the problems" "$work/out" && ! grep -q "^Done" "$work/out"'
check "bin dir not on PATH: the first next step is the export line" \
  eval 'grep -A1 "Next:" "$work/out" | tail -1 | grep -qF "export PATH=\"$H/bin:\$PATH\""'

printf '# mine\nOPENCODE_GO_API_KEY=old\nLITELLM_MASTER_KEY=from-an-older-install\n' >"$env_file"; cp "$env_file" "$work/env.before"
in_home CLAUDE_GO_BIN_DIR="$H/bin" OPENCODE_GO_API_KEY=sk-other-key bash "$here/install.sh" --yes >"$work/out" 2>&1; rc=$?
check "an existing env file is kept as it is" eval '[[ $rc == 0 ]] && cmp -s "$env_file" "$work/env.before" && grep -q "existing config kept" "$work/out"'

empty_home
in_home CLAUDE_GO_BIN_DIR="$H/bin" bash "$here/install.sh" --yes </dev/null >"$work/out" 2>&1; rc=$?
check "no key and no TTY: install fails, saying how to pass the key, and writes nothing" \
  eval '[[ $rc != 0 ]] && grep -q "OPENCODE_GO_API_KEY=... ./install.sh --yes" "$work/out" && [[ ! -e $H/.config/claude-go/env ]]'

mkdir -p "$work/noclaude"
for tool in bash env dirname uname curl git python3 sed ln mkdir chmod cat readlink; do
  tool_path="$(command -v "$tool")" && ln -sf "$tool_path" "$work/noclaude/$tool"
done
for missing in claude python3; do
  empty_home
  rm -rf "$work/without"; cp -R "$work/noclaude" "$work/without"; rm -f "$work/without/$missing"
  [[ $missing == python3 ]] && ln -s "$work/bin/claude" "$work/without/claude"
  HOME_PATH="$work/without" in_home CLAUDE_GO_BIN_DIR="$H/bin" OPENCODE_GO_API_KEY=k bash "$here/install.sh" --yes >"$work/out" 2>&1; rc=$?
  check "no $missing: install fails, saying it is required, and writes nothing" \
    eval '[[ $rc != 0 ]] && grep -q "$missing.* is required" "$work/out" && [[ ! -e $H/.config/claude-go && ! -e $H/bin ]]'
done

echo
if [[ $fail == 0 ]]; then echo "all install/uninstall checks passed"; else echo "SOME INSTALL/UNINSTALL CHECKS FAILED"; fi
exit $fail
