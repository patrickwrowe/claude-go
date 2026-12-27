#!/usr/bin/env bash
# bin/claude-go and bin/claude-go-ctl against a fake `claude` and test/mock_go.py
# standing in for OpenCode Go. No Go key, network or Claude Code needed.
#
# Covers: the environment and arguments claude receives (base URL, no token or
# key, tiers, headers, settings), the apiKeyHelper (lib/go-key.sh), every
# refusal, the model check against the model table (no table, a miss that a
# refresh fixes, a disabled model, an unreachable or unreadable list), and the
# commands models, test, doctor, env and update.
#
# Usage: test/launcher.sh
set -uo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PORT="${LAUNCHER_MOCK_PORT:-4196}"
OTHER_PORT="${LAUNCHER_OTHER_PORT:-4195}"   # a second mock, which names another model in its replies
work="$(mktemp -d)"
state="$work/state/claude-go"
table="$state/models.tsv"
tab=$'\t'
pids=()
cleanup() { local pid; for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null; done; rm -rf "$work"; }
trap cleanup EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

# ---------- fakes ----------
mkdir -p "$work/bin" "$work/config/claude-go" "$work/home"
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
echo $$ >"$HOME/claude.pid"
exit "${FAKE_CLAUDE_RC:-0}"
EOF
chmod +x "$work/bin/claude"
go_key="sk-go-launcher-test-$$"
base="http://127.0.0.1:$PORT"
env_file="$work/config/claude-go/env"
# Written as a person might: a comment, export, an indented line, the proxy key
# an older install wrote, and secrets of the user's own. The file is sourced.
printf '# claude-go test config\nOPENCODE_GO_API_KEY=%s\nLITELLM_MASTER_KEY=sk-old-proxy-key\nexport CLAUDE_GO_CONFIG_DIR=%s\n  CLAUDE_GO_COMPACT_WINDOW=120000\nSOME_SECRET=some-secret-canary\nexport OTHER_SECRET=other-secret-canary\n' \
  "$go_key" "$work/home/.claude-go" >"$env_file"
chmod 600 "$env_file"
cp "$here/test/fixtures/go-models.json" "$work/models.json"

curl -sf -m 1 -o /dev/null "$base/v1/models" && { echo "port $PORT already in use; set LAUNCHER_MOCK_PORT"; exit 1; }
start_mock() {   # start_mock <port> [NAME=value...]
  local port="$1" tries=0; shift
  env MOCK_LOG="$work/mock.jsonl" MOCK_KEY="$go_key" MOCK_MODELS="$work/models.json" "$@" \
    python3 "$here/test/mock_go.py" "$port" >/dev/null 2>&1 & pids+=($!)
  until curl -sf -m 1 -o /dev/null "http://127.0.0.1:$port/v1/models"; do
    tries=$((tries + 1)); [[ $tries -lt 40 ]] || { echo "test/mock_go.py did not start on port $port"; exit 1; }
    sleep 0.25
  done
}
start_mock "$PORT"

# OPENCODE_GO_BASE comes from the environment, so a case can point it elsewhere.
run() {
  env HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
    CLAUDE_GO_CLAUDE_BIN="$work/bin/claude" OPENCODE_GO_BASE="$base" "$@"
}
ran() { grep -q "claude args" <<<"$out"; }
# refused <name> <expected message> <command...>: exits non-zero, says why, never starts claude.
refused() {
  local name="$1" message="$2"; shift 2
  out="$(run "$@" 2>&1)"; rc=$?
  if [[ $rc != 0 ]] && grep -qF -- "$message" <<<"$out" && ! ran; then pass "$name"; else bad "$name (rc $rc: ${out:0:300})"; fi
}
claude_env() { grep -qx "$1" "$work/home/claude.env"; }
no_claude_env() { ! grep -q "^$1=" "$work/home/claude.env"; }

echo "== what claude receives"
out="$(run env ANTHROPIC_AUTH_TOKEN=anthropic-token ANTHROPIC_API_KEY=anthropic-key OPENCODE_GO_API_KEY=inherited \
  CLAUDE_CODE_OAUTH_TOKEN=oauth-token CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR=9 LITELLM_MASTER_KEY=inherited-proxy-key \
  CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_USE_VERTEX=1 CLAUDE_CODE_USE_FOUNDRY=1 "$here/bin/claude-go" -p hi 2>&1)"
check "claude gets the arguments unchanged" grep -qF 'claude args: [-p][hi]' <<<"$out"
check "ANTHROPIC_BASE_URL is Go's Anthropic endpoint" claude_env "ANTHROPIC_BASE_URL=$base/anthropic"
for name in ANTHROPIC_AUTH_TOKEN ANTHROPIC_API_KEY OPENCODE_GO_API_KEY CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_OAUTH_TOKEN_FILE_DESCRIPTOR LITELLM_MASTER_KEY \
            CLAUDE_CODE_USE_BEDROCK CLAUDE_CODE_USE_VERTEX CLAUDE_CODE_USE_FOUNDRY; do
  check "an inherited $name is not passed on" no_claude_env "$name"
done
check "the Go key is nowhere in claude's environment" eval '! grep -qF "$go_key" "$work/home/claude.env"'
check "the env file's other variables, exported there or not, are not passed on" \
  eval '! grep -qE "sk-old-proxy-key|some-secret-canary|other-secret-canary" "$work/home/claude.env"'
check "the default tiers are glm-5.3, glm-5.3, kimi-k3.1-pro and hy4-flash" eval 'claude_env ANTHROPIC_MODEL=glm-5.3 && claude_env ANTHROPIC_DEFAULT_OPUS_MODEL=glm-5.3 \
  && claude_env ANTHROPIC_DEFAULT_SONNET_MODEL=kimi-k3.1-pro && claude_env ANTHROPIC_DEFAULT_HAIKU_MODEL=hy4-flash'
check "the compact window from the env file is passed on" claude_env CLAUDE_CODE_AUTO_COMPACT_WINDOW=120000
check "CLAUDE_GO=1, and the compatibility settings" eval 'claude_env CLAUDE_GO=1 && claude_env CLAUDE_CODE_DISABLE_EXPERIMENTAL_BETAS=1 && claude_env CLAUDE_CODE_ATTRIBUTION_HEADER=0'
check "Claude Code's config dir is claude-go's own" claude_env "CLAUDE_CONFIG_DIR=$work/home/.claude-go"
check "no session header and no CLAUDE_GO_SESSION" eval 'no_claude_env ANTHROPIC_CUSTOM_HEADERS && no_claude_env CLAUDE_GO_SESSION'
# Every setting of config/env.example, set in the env file, reaches claude in the form claude-go gives it.
printf 'OPENCODE_GO_API_KEY=%s\nOPENCODE_GO_BASE=%s/\nCLAUDE_GO_MODEL=kimi-k3.1-pro\nCLAUDE_GO_OPUS_MODEL=glm-5.4\nCLAUDE_GO_SONNET_MODEL=minimax-m3\nCLAUDE_GO_HAIKU_MODEL=qwen3.8-flash\nCLAUDE_GO_SUBAGENT_MODEL=glm-5.3\nCLAUDE_GO_COMPACT_WINDOW=90000\nCLAUDE_GO_CONFIG_DIR=%s\nCLAUDE_GO_CUSTOM_HEADERS="x-for-go: 2"\n' \
  "$go_key" "$base" "$work/home/.claude-go-alt" >"$work/all-settings.env"; chmod 600 "$work/all-settings.env"
run env -u OPENCODE_GO_BASE CLAUDE_GO_ENV_FILE="$work/all-settings.env" "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "every setting the env file documents reaches claude" eval 'claude_env "ANTHROPIC_BASE_URL=$base/anthropic" && claude_env ANTHROPIC_MODEL=kimi-k3.1-pro \
  && claude_env ANTHROPIC_DEFAULT_OPUS_MODEL=glm-5.4 && claude_env ANTHROPIC_DEFAULT_SONNET_MODEL=minimax-m3 \
  && claude_env ANTHROPIC_DEFAULT_HAIKU_MODEL=qwen3.8-flash && claude_env CLAUDE_CODE_SUBAGENT_MODEL=glm-5.3 \
  && claude_env CLAUDE_CODE_AUTO_COMPACT_WINDOW=90000 && claude_env "CLAUDE_CONFIG_DIR=$work/home/.claude-go-alt" \
  && claude_env "ANTHROPIC_CUSTOM_HEADERS=x-for-go: 2"'
out="$(run env "ANTHROPIC_CUSTOM_HEADERS=x-corp-gateway-token: CORP-SECRET" "$here/bin/claude-go" -p hi 2>&1)"
check "an inherited ANTHROPIC_CUSTOM_HEADERS is dropped, with a notice" \
  eval '! grep -q CORP-SECRET "$work/home/claude.env" && grep -q "not sending ANTHROPIC_CUSTOM_HEADERS" <<<"$out"'
run env "ANTHROPIC_CUSTOM_HEADERS=x-corp: 1" "CLAUDE_GO_CUSTOM_HEADERS=x-for-go: 1" "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "CLAUDE_GO_CUSTOM_HEADERS becomes ANTHROPIC_CUSTOM_HEADERS, alone" claude_env "ANTHROPIC_CUSTOM_HEADERS=x-for-go: 1"
# Not through run: a backgrounded function is a subshell, whose pid is not claude-go's.
FAKE_CLAUDE_RC=3 env HOME="$work/home" XDG_CONFIG_HOME="$work/config" XDG_STATE_HOME="$work/state" \
  CLAUDE_GO_CLAUDE_BIN="$work/bin/claude" OPENCODE_GO_BASE="$base" "$here/bin/claude-go" -p hi >/dev/null 2>&1 & launched=$!
wait "$launched"; rc=$?
check "claude-go execs claude: same process, claude's exit status" eval '[[ $rc == 3 && $(cat "$work/home/claude.pid") == "$launched" ]]'
out="$(run "$here/bin/claude-go" --once -p hi 2>&1)"
check "--once is an argument for claude" grep -qF 'claude args: [--once][-p][hi]' <<<"$out"
out="$(run "$here/bin/claude-go" --help 2>&1)"
check "--help goes to claude" grep -qF 'claude args: [--help]' <<<"$out"

echo "== settings and the key helper"
settings="$work/home/claude-settings.json"
check "claude gets config/claude-settings.json via --settings, auto mode disabled" python3 -c '
import json, sys
settings = json.load(open(sys.argv[1]))
sys.exit(settings["permissions"]["disableAutoMode"] != "disable")' "$settings"
check "/model is limited to the models the table enables and the session's own, and the picker lists the enabled ones" python3 -c '
import json, sys
settings = json.load(open(sys.argv[1]))
allowed, picker = settings["availableModels"], settings["modelPicker"]
rows = [row["model"] for row in picker["options"]]
sys.exit(not ({"glm-5.3", "kimi-k3.1-pro", "hy4-flash"} <= set(allowed) and "beam-contributor" not in allowed
              and picker["replaceBuiltInOptions"] is True and "glm-5.3" in rows and "beam-contributor" not in rows))' "$settings"
run "$here/bin/claude-go" --model 'glm-5.3[1m]' -p hi >/dev/null 2>&1
check "a --model with a suffix is in the list as typed, so Claude Code does not replace it" python3 -c '
import json, sys
sys.exit("glm-5.3[1m]" not in json.load(open(sys.argv[1]))["availableModels"])' "$settings"
run "$here/bin/claude-go" -p hi >/dev/null 2>&1
helper="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["apiKeyHelper"])' "$settings")"
check "apiKeyHelper runs lib/go-key.sh on the env file (got: $helper)" test "$helper" = "'$here/lib/go-key.sh' '$env_file'"
check "apiKeyHelper, run by /bin/sh as Claude Code does, prints the key and nothing else" \
  eval '[[ $(env -u OPENCODE_GO_API_KEY /bin/sh -c "$helper" | od -An -c | tr -d " \n") == $(printf "%s" "$go_key" | od -An -c | tr -d " \n") ]]'
check "the sandbox denies the Go key, Anthropic tokens and the old proxy key to commands" python3 -c '
import json, sys
names = {entry["name"] for entry in json.load(open(sys.argv[1]))["sandbox"]["credentials"]["envVars"] if entry["mode"] == "deny"}
sys.exit(names != {"OPENCODE_GO_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "LITELLM_MASTER_KEY"})' "$settings"
check "claude gets claude-go's plugins via --plugin-dir" eval '[[ -f $(tail -1 "$work/home/claude-plugin-dirs")/claude-go/skills/claude-go/SKILL.md ]]'
printf "echo noise\necho more noise >&2\nOPENCODE_GO_API_KEY='a b\$c\"d'\n" >"$work/noisy.env"
out="$(OPENCODE_GO_API_KEY=inherited "$here/lib/go-key.sh" "$work/noisy.env" 2>/dev/null)"
check "the helper prints only the key, however noisy the env file" test "$out" = 'a b$c"d'
printf 'CLAUDE_GO_MODEL=glm-5.3\n' >"$work/keyless.env"
out="$(OPENCODE_GO_API_KEY=inherited "$here/lib/go-key.sh" "$work/keyless.env" 2>"$work/err")"; rc=$?
check "with no key in the env file it prints nothing, fails and says why (an inherited key does not count)" \
  eval '[[ $rc != 0 && -z $out ]] && grep -q "OPENCODE_GO_API_KEY missing from $work/keyless.env" "$work/err"'
out="$("$here/lib/go-key.sh" "$work/no-such.env" 2>"$work/err")"; rc=$?
check "with no env file it prints nothing, fails and names the file" eval '[[ $rc != 0 && -z $out ]] && grep -q "$work/no-such.env" "$work/err"'
printf 'OPENCODE_GO_API_KEY=%s\r\n' "$go_key" >"$work/crlf.env"
check "a key on a line ending in CR LF comes out without the CR" eval '[[ $("$here/lib/go-key.sh" "$work/crlf.env") == "$go_key" ]]'
# The syntax error comes first: a sh that reads on after one (bash as sh on macOS) keeps a key set before it.
printf 'if then\nOPENCODE_GO_API_KEY=%s\n' "$go_key" >"$work/broken.env"
out="$("$here/lib/go-key.sh" "$work/broken.env" 2>"$work/err")"; rc=$?
check "an env file with a syntax error before the key: it prints nothing, fails and says why" eval '[[ $rc != 0 && -z $out ]] && grep -q "missing from $work/broken.env" "$work/err"'
printf 'echo FROM_BASH_ENV\n' >"$work/bash-env.sh"
check "the helper prints only the key with BASH_ENV set" eval '[[ $(BASH_ENV="$work/bash-env.sh" /bin/sh -c "$helper") == "$go_key" ]]'
mkdir -p "$work/it's"; cp "$env_file" "$work/it's/env"
refused "an env file path with ' is refused (it would break apiKeyHelper's quoting)" "cannot put a path containing" \
  env CLAUDE_GO_ENV_FILE="$work/it's/env" "$here/bin/claude-go" -p hi

curl -s -o /dev/null -I "$base/anthropic/api/hello"; : >"$work/mock.jsonl"
check "the mock answers HEAD with 200" eval '[[ $(curl -s -o /dev/null -w "%{http_code}" -I "$base/anthropic/api/hello") == 200 ]]'
curl -s -o /dev/null "$base/anthropic/v1/models?limit=1000"
check "...and logs every request, whatever its method" python3 -c '
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1])]
sys.exit([(row["method"], row["path"]) for row in rows] != [("HEAD", "/anthropic/api/hello"), ("GET", "/anthropic/v1/models")])' "$work/mock.jsonl"

echo "== refusals"
for flag in --bare --safe-mode; do
  refused "$flag is refused (it drops hooks, plugins and CLAUDE.md)" "turns off hooks" "$here/bin/claude-go" -p hi "$flag"
done
for name in CLAUDE_CODE_SIMPLE CLAUDE_CODE_SAFE_MODE; do
  refused "$name=1 in the environment is refused" "$name is set" env "$name=1" "$here/bin/claude-go" -p hi
done
refused "a user --settings is refused (it would replace ours)" "already passes --settings" "$here/bin/claude-go" --settings '{}' -p hi
out="$(run "$here/bin/claude-go" -p -- --settings 2>&1)"
check "--settings after -- is just text for claude" grep -qF 'claude args: [-p][--][--settings]' <<<"$out"
for flags in --dangerously-skip-permissions --allow-dangerously-skip-permissions \
             "--permission-mode bypassPermissions" --permission-mode=bypassPermissions; do
  # shellcheck disable=SC2086
  refused "bypass mode is refused: $flags" "bypassPermissions mode is disabled" "$here/bin/claude-go" -p hi $flags
done
for flags in "--permission-mode auto" --permission-mode=auto; do
  # shellcheck disable=SC2086
  refused "auto mode is refused: $flags" "auto mode is disabled" "$here/bin/claude-go" -p hi $flags
done
out="$(run "$here/bin/claude-go" -p hi --permission-mode default 2>&1)"
check "other permission modes pass through" grep -qF 'claude args: [-p][hi][--permission-mode][default]' <<<"$out"
refused "the old upstream base URL is refused with the fix" "delete that line" env OPENCODE_GO_BASE=https://opencode.ai/zen/go "$here/bin/claude-go" -p hi
refused "no env file is refused" "Run install.sh" env CLAUDE_GO_ENV_FILE="$work/no-such-env" "$here/bin/claude-go" -p hi
printf 'CLAUDE_GO_MODEL=glm-5.3\n' >"$work/keyless-launch.env"; chmod 600 "$work/keyless-launch.env"
refused "an env file with no key is refused" "OPENCODE_GO_API_KEY missing" \
  env CLAUDE_GO_ENV_FILE="$work/keyless-launch.env" OPENCODE_GO_API_KEY=inherited "$here/bin/claude-go" -p hi
mkdir -p "$work/noskill"; cp -R "$here/bin" "$here/lib" "$here/config" "$here/scripts" "$here/VERSION" "$work/noskill/"
refused "a checkout without the claude-go skill is refused" "the mandatory claude-go skill" "$work/noskill/bin/claude-go" -p hi

echo "== the model check"
rm -rf "$state"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "with no model table, a launch writes it from Go's list and starts claude" eval 'ran && grep -q "^glm-5.3${tab}yes${tab}" "$table"'
check "...whose rows are id, enabled and note, for text models only" eval '[[ $(awk -F"\t" "NF != 3" "$table") == "" ]] && ! grep -q embedding "$table"'
printf 'cached-only\tyes\tnot on Go\n' >>"$table"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "when every model is in the table, it is not refreshed" eval 'ran && grep -q "^cached-only" "$table"'
grep -v "^glm-5.4${tab}" "$table" >"$work/stale.tsv"; cp "$work/stale.tsv" "$table"
out="$(run "$here/bin/claude-go" -p hi --model glm-5.4 2>&1)"
check "a model Go added since the table was written: one refresh, and it starts" eval 'ran && grep -q "^glm-5.4${tab}yes${tab}" "$table" && ! grep -q "^cached-only" "$table"'
refused "a typo in a tier is refused, saying Go does not list it" "hy4-flsh (CLAUDE_GO_HAIKU_MODEL) is not a model OpenCode Go lists" \
  env CLAUDE_GO_HAIKU_MODEL=hy4-flsh "$here/bin/claude-go" -p hi
refused "a tier on a model that trains on requests is refused, with Go's reason" \
  "beam-contributor (CLAUDE_GO_MODEL) is listed by OpenCode Go but disabled in claude-go: TRAINS ON YOUR DATA" \
  env CLAUDE_GO_MODEL=beam-contributor "$here/bin/claude-go" -p hi
refused "a free-tier --model is refused, with the reason" \
  "subq-savant-1.4-free (--model) is listed by OpenCode Go but disabled in claude-go: free tier" "$here/bin/claude-go" -p hi --model=subq-savant-1.4-free
refused "a --model typo is refused" "glm-5.3x (--model) is not a model OpenCode Go lists" "$here/bin/claude-go" -p hi --model glm-5.3x
refused "CLAUDE_GO_SUBAGENT_MODEL is checked too" "nope (CLAUDE_GO_SUBAGENT_MODEL)" env CLAUDE_GO_SUBAGENT_MODEL=nope "$here/bin/claude-go" -p hi
refused "a tier set to opusplan is refused: that alias is for --model" "opusplan (CLAUDE_GO_HAIKU_MODEL)" \
  env CLAUDE_GO_HAIKU_MODEL=opusplan "$here/bin/claude-go" -p hi
for model in best fable; do
  refused "--model $model is refused as a Claude model" "names a Claude model" "$here/bin/claude-go" -p hi --model "$model"
done
refused "a tier set to another tier's name is refused: Go has no model of that name" "sonnet (CLAUDE_GO_HAIKU_MODEL) names a tier" \
  env CLAUDE_GO_HAIKU_MODEL=sonnet "$here/bin/claude-go" -p hi
out="$(run env CLAUDE_GO_MODEL=opus CLAUDE_GO_HAIKU_MODEL='glm-5.3-flash[1m]' "$here/bin/claude-go" -p hi 2>&1)"
check "an alias as the startup model and a [1m] suffix on a tier are accepted" grep -qF 'claude args: [-p][hi]' <<<"$out"
check "...and /model's list holds the tier's value as set, and no alias (one would allow a whole family)" python3 -c '
import json, sys
allowed = json.load(open(sys.argv[1]))["availableModels"]
sys.exit("glm-5.3-flash[1m]" not in allowed or "opus" in allowed)' "$work/home/claude-settings.json"
cp "$table" "$work/table.before"
printf 'pair\tyes\tnote\npair-free\tno\tfree tier; disabled\n' >>"$table"
run "$here/bin/claude-go" -p hi >/dev/null 2>&1
check "an enabled model whose id begins a disabled model's id is left out of /model: Claude Code matches by prefix" python3 -c '
import json, sys
settings = json.load(open(sys.argv[1]))
rows = [row["model"] for row in settings["modelPicker"]["options"]]
sys.exit("pair" in settings["availableModels"] or "pair" in rows or "glm-5.3" not in rows)' "$work/home/claude-settings.json"
cp "$work/table.before" "$table"
out="$(run "$here/bin/claude-go" -p hi --model kimi-k3.1-pro 2>&1)"
check "an enabled --model passes through" grep -qF 'claude args: [-p][hi][--model][kimi-k3.1-pro]' <<<"$out"
for alias in opusplan default sonnet 'opus[1m]'; do
  out="$(run "$here/bin/claude-go" -p hi --model "$alias" 2>&1)"
  check "--model $alias, an alias claude-go's tiers resolve, passes through" grep -qF "claude args: [-p][hi][--model][$alias]" <<<"$out"
done
cp "$table" "$work/table.before"
refused "an unreachable list with a table that lacks the model: refused" "glm-5.3x (--model) is not a model OpenCode Go lists" \
  env OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go" -p hi --model glm-5.3x
check "...saying the table is unchanged, and it is" eval 'grep -q "could not fetch.*is unchanged" <<<"$out" && cmp -s "$table" "$work/table.before"'
# A table more than a day old is refreshed at launch.
old_table() { cp "$work/table.before" "$table"; touch -t 202001010000 "$table"; }
old_table
python3 -c '
import json, sys
models = json.load(open(sys.argv[1]))
for model in models["data"]:
    if model["id"] == "glm-5.3":
        model["go"]["training"] = True
json.dump(models, open(sys.argv[1], "w"))' "$work/models.json"
refused "a table over a day old is refreshed: a tier Go has since marked as training is refused" \
  "glm-5.3 (CLAUDE_GO_MODEL) is listed by OpenCode Go but disabled in claude-go: TRAINS ON YOUR DATA" "$here/bin/claude-go" -p hi
cp "$here/test/fixtures/go-models.json" "$work/models.json"
old_table
out="$(run env OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go" -p hi 2>&1)"
check "a table over a day old and an unreachable list: claude starts on the old table, with one warning" \
  eval 'ran && [[ $(grep -c "could not fetch.*is unchanged" <<<"$out") == 1 ]] && cmp -s "$table" "$work/table.before"'
rm -f "$table"
out="$(run env OPENCODE_GO_BASE=http://127.0.0.1:9 "$here/bin/claude-go" -p hi 2>&1)"
check "an unreachable list and no table: a warning that models are not checked, and claude starts" \
  eval 'ran && grep -q "models this session uses are not checked" <<<"$out" && [[ ! -e $table ]]'
check "...and with no table, /model is not limited" python3 -c '
import json, sys
settings = json.load(open(sys.argv[1]))
sys.exit("availableModels" in settings or "modelPicker" in settings)' "$settings"
mkdir -p "$work/state-file"; : >"$work/state-file/claude-go"
out="$(run env XDG_STATE_HOME="$work/state-file" "$here/bin/claude-go" -p hi 2>&1)"
check "a state directory that cannot be written: one message naming it and the cause, and claude starts" \
  eval 'ran && [[ $(grep -c "$work/state-file/claude-go" <<<"$out") == 1 ]] \
        && grep -qE "cannot write the model table in $work/state-file/claude-go: .*(File exists|Not a directory)" <<<"$out"'

echo "== claude-go-ctl models"
out="$(run env CLAUDE_GO_ENV_FILE="$work/no-such-env" "$here/bin/claude-go-ctl" models 2>&1)"; rc=$?
check "models needs no env file or key, refreshes the table and prints it" \
  eval '[[ $rc == 0 && -f $table ]] && grep -qE "^glm-5.3 +Go allowance \\\$200/month; zero data retention$" <<<"$out"'
check "...marking disabled models" grep -qE '^beam-contributor +TRAINS ON YOUR DATA; disabled  \[disabled\]$' <<<"$out"
check "...and the tier mapping" eval 'grep -qE "^  sonnet +kimi-k3.1-pro$" <<<"$out" && grep -qE "^  haiku +hy4-flash$" <<<"$out"'
cp "$table" "$work/table.before"
echo 'not json' >"$work/models.json"
out="$(run "$here/bin/claude-go-ctl" models 2>&1)"; rc=$?
check "an unreadable list: models exits 1, says the table is unchanged, and prints the one kept" \
  eval '[[ $rc == 1 ]] && grep -q "could not read.*is unchanged" <<<"$out" && grep -q "^glm-5.3 " <<<"$out" && cmp -s "$table" "$work/table.before"'
check "...and leaves no temporary file" test "$(ls "$state")" = models.tsv
echo '{"data": [{"id": "text-embedding-3-small", "type": "embedding"}]}' >"$work/models.json"
run "$here/bin/claude-go-ctl" models >/dev/null 2>&1; rc=$?
check "a list with no text model does not replace the table" eval '[[ $rc == 1 ]] && cmp -s "$table" "$work/table.before"'
cp "$here/test/fixtures/go-models.json" "$work/models.json"

echo "== claude-go-ctl test"
: >"$work/mock.jsonl"
out="$(run env CLAUDE_GO_OPUS_MODEL=kimi-k3.1-pro CLAUDE_GO_SONNET_MODEL=glm-5.3 'CLAUDE_GO_HAIKU_MODEL=hy4-flash[1m]' "$here/bin/claude-go-ctl" test 2>&1)"; rc=$?
got="$(awk '$1 == "OK" || $1 == "FAIL" {print $2}' <<<"$out" | tr '\n' ' ')"
check "test's default models are the tiers', each once (got: $got)" test "$got" = "glm-5.3 kimi-k3.1-pro hy4-flash "
check "...each OK, naming the model Go answered with" eval '[[ $rc == 0 ]] && grep -qE "^  OK +glm-5.3 +Go answered with glm-5.3 " <<<"$out"'
check "...sent straight to Go's Messages endpoint with the key as a Bearer token and a session header" python3 -c '
import json, sys
rows = [json.loads(line) for line in open(sys.argv[1])]
sys.exit(not (len(rows) == 3 and all(row["path"] == "/anthropic/v1/messages" and row["headers"].get("authorization") == "Bearer " + sys.argv[2]
                                     and row["headers"].get("x-opencode-session") for row in rows)))' "$work/mock.jsonl" "$go_key"
start_mock "$OTHER_PORT" MOCK_REPLY_MODEL=some-other-model
out="$(run env OPENCODE_GO_BASE="http://127.0.0.1:$OTHER_PORT" "$here/bin/claude-go-ctl" test glm-5.3 2>&1)"; rc=$?
check "a reply from another model is a FAIL naming both" \
  eval '[[ $rc == 1 ]] && grep -qE "^  FAIL +glm-5.3 +asked for glm-5.3, Go answered with some-other-model$" <<<"$out"'
printf 'OPENCODE_GO_API_KEY=sk-wrong-key-123\n' >"$work/wrong.env"; chmod 600 "$work/wrong.env"
out="$(run env CLAUDE_GO_ENV_FILE="$work/wrong.env" "$here/bin/claude-go-ctl" test glm-5.3 2>&1)"; rc=$?
check "a rejected key is a FAIL with Go's error text, and without the key Go echoed" \
  eval '[[ $rc == 1 ]] && grep -qE "^  FAIL +glm-5.3 +authentication_error: bad key " <<<"$out" && ! grep -q sk-wrong-key-123 <<<"$out"'
: >"$work/mock.jsonl"
out="$(run "$here/bin/claude-go-ctl" test beam-contributor nope 2>&1)"; rc=$?
check "test refuses a disabled model and one Go does not list, with the launcher's reasons" \
  eval '[[ $rc == 1 ]] && grep -qE "^  FAIL +beam-contributor +is listed by OpenCode Go but disabled in claude-go: TRAINS ON YOUR DATA" <<<"$out" \
        && grep -qE "^  FAIL +nope +is not a model OpenCode Go lists" <<<"$out"'
check "...and sends no request for either" eval '! grep -q "\"POST\"" "$work/mock.jsonl"'
cp "$table" "$work/table.before"
printf 'odd"id\tyes\tnote\n' >>"$table"
out="$(run "$here/bin/claude-go-ctl" test 'odd"id' 2>&1)"; rc=$?
check "test sends a model id with a quote as valid JSON" eval '[[ $rc == 0 ]] && grep -qE "^  OK +odd\"id " <<<"$out"'
cp "$work/table.before" "$table"
out="$(run env CLAUDE_GO_MODEL=opus CLAUDE_GO_OPUS_MODEL=sonnet CLAUDE_GO_SONNET_MODEL=haiku CLAUDE_GO_HAIKU_MODEL=opus "$here/bin/claude-go-ctl" test 2>&1)"; rc=$?
check "with every tier an alias, test says there is nothing to test" eval '[[ $rc == 1 ]] && grep -q "no model to test" <<<"$out"'

echo "== claude-go-ctl doctor"
mkdir -p "$work/bwrap-fails" "$work/bwrap-works"
printf '#!/bin/sh\necho "bwrap: setting up uid map: Permission denied" >&2\nexit 1\n' >"$work/bwrap-fails/bwrap"
printf '#!/bin/sh\nexit 0\n' >"$work/bwrap-works/bwrap"
chmod +x "$work/bwrap-fails/bwrap" "$work/bwrap-works/bwrap"
doctor() { run env PATH="$work/bwrap-works:$work/bin:$PATH" "$@" "$here/bin/claude-go-ctl" doctor 2>&1; }
out="$(doctor)"; rc=$?
check "doctor: all good against Go (rc $rc)" eval '[[ $rc == 0 ]] && grep -q "^doctor: all good" <<<"$out"'
check "...checks python3, the key, the table and each tier" \
  eval 'grep -q "ok.*python3" <<<"$out" && grep -q "key accepted" <<<"$out" && grep -q "model table refreshed" <<<"$out" && grep -q "ok.*CLAUDE_GO_HAIKU_MODEL hy4-flash" <<<"$out"'
check "...and says nothing of uv, LiteLLM or a proxy" eval '! grep -qiE "litellm|proxy|uv " <<<"$out"'
out="$(doctor CLAUDE_GO_ENV_FILE="$work/wrong.env")"; rc=$?
check "doctor: a wrong key is rejected (Go answers 401 to it)" eval '[[ $rc == 1 ]] && grep -q "FAIL.*rejected the key (HTTP 401)" <<<"$out"'
out="$(doctor OPENCODE_GO_BASE=http://127.0.0.1:9)"; rc=$?
check "doctor: an unreachable Go" eval '[[ $rc == 1 ]] && grep -q "FAIL.*cannot reach" <<<"$out" && grep -q "FAIL.*could not refresh the model table" <<<"$out"'
out="$(doctor CLAUDE_GO_HAIKU_MODEL=nope CLAUDE_GO_MODEL=beam-contributor)"; rc=$?
check "doctor: a tier Go does not list, and a disabled one" \
  eval '[[ $rc == 1 ]] && grep -q "FAIL.*CLAUDE_GO_HAIKU_MODEL=nope is not a model OpenCode Go lists" <<<"$out" \
        && grep -q "FAIL.*CLAUDE_GO_MODEL=beam-contributor is listed by OpenCode Go but disabled in claude-go: TRAINS ON YOUR DATA" <<<"$out"'
printf 'OPENCODE_GO_API_KEY=\n' >"$work/empty-key.env"; chmod 600 "$work/empty-key.env"
for key_file in empty-key.env keyless-launch.env; do
  out="$(doctor CLAUDE_GO_ENV_FILE="$work/$key_file")"; rc=$?
  check "doctor: an empty or missing key ($key_file) is a failed check, and the summary still prints" \
    eval '[[ $rc == 1 ]] && grep -q "FAIL.*OPENCODE_GO_API_KEY looks empty" <<<"$out" && grep -q "^doctor: problems found" <<<"$out"'
done
out="$(doctor OPENCODE_GO_BASE=http://127.0.0.1:9/zen/go)"; rc=$?
check "doctor: the old base URL is a failed check naming the fix, and the summary still prints" \
  eval '[[ $rc == 1 ]] && grep -q "FAIL.*OPENCODE_GO_BASE=http://127.0.0.1:9/zen/go is Go.s old base URL" <<<"$out" && grep -q "^doctor: problems found" <<<"$out"'
touch "$state/proxy.pid" "$state/litellm-installed-by-claude-go"
out="$(doctor)"; rc=$?
check "doctor: one warning for the files of the LiteLLM era, naming them and how to remove LiteLLM" \
  eval '[[ $rc == 0 && $(grep -c "no longer uses LiteLLM" <<<"$out") == 1 ]] && grep -q "$state/proxy.pid $state/litellm-installed-by-claude-go" <<<"$out" && grep -q "uv tool uninstall litellm" <<<"$out"'
rm -f "$state/proxy.pid" "$state/litellm-installed-by-claude-go"
if [[ $(uname -s) == Linux ]]; then
  out="$(run env PATH="$work/bwrap-fails:$work/bin:$PATH" "$here/bin/claude-go-ctl" doctor 2>&1)"
  check "doctor fails when bubblewrap cannot build a sandbox, with the cause and both remedies" \
    eval 'grep -q "FAIL.*bubblewrap cannot build a sandbox here (bwrap: setting up uid map: Permission denied)" <<<"$out" \
          && grep -q "AppArmor profile for bubblewrap" <<<"$out" && grep -q "apparmor_restrict_unprivileged_userns=0" <<<"$out"'
fi
out="$(run env PATH=/usr/bin:/bin "$here/bin/claude-go-ctl" doctor 2>&1)"
check "doctor: claude not on PATH" grep -q "FAIL.*claude not on PATH" <<<"$out"

echo "== plain claude's ~/.claude"
mkdir -p "$work/home/.claude" "$work/home/.claude-go"
echo "my global rule" >"$work/home/.claude/CLAUDE.md"
echo '{"permissions": {"deny": ["Bash(rm:*)"]}}' >"$work/home/.claude/settings.json"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "launch says ~/.claude does not apply" grep -q "does not apply to claude-go sessions" <<<"$out"
out="$(doctor)"
check "doctor names the unseen CLAUDE.md" grep -qF "~/.claude/CLAUDE.md is not seen by claude-go" <<<"$out"
check "doctor names the unapplied permissions" grep -qF '"permissions" in ~/.claude/settings.json does not apply' <<<"$out"
ln -s "$work/home/.claude/CLAUDE.md" "$work/home/.claude-go/CLAUDE.md"
echo '{"permissions": {"deny": ["Bash(rm:*)"]}}' >"$work/home/.claude-go/settings.json"
out="$(run "$here/bin/claude-go" -p hi 2>&1)"
check "silent once linked and copied" eval '! grep -q "does not apply" <<<"$out"'
rm -rf "$work/home/.claude" "$work/home/.claude-go"

echo "== claude-go-ctl env, help, update"
out="$(run "$here/bin/claude-go-ctl" env 2>&1)"
check "env prints the settings the file sets, exported or indented too, and no comment or key" \
  eval 'grep -qx "export CLAUDE_GO_CONFIG_DIR=$work/home/.claude-go" <<<"$out" && grep -qx "  CLAUDE_GO_COMPACT_WINDOW=120000" <<<"$out" && ! grep -qE "#|_KEY|sk-" <<<"$out"'
check "...then the upstream, and no port" eval 'grep -qx "upstream: $base" <<<"$out" && ! grep -q "^port" <<<"$out"'
for command in start stop restart status logs sync-models regen; do
  out="$(run "$here/bin/claude-go-ctl" "$command" 2>&1)"; rc=$?
  check "claude-go-ctl $command is an unknown command" eval '[[ $rc == 2 ]] && grep -q "unknown command" <<<"$out"'
done
# A checkout and the repository it pulls from, whose next commit changes doctor.
upstream="$work/upstream"; mkdir -p "$upstream"
cp -R "$here/bin" "$here/lib" "$here/config" "$here/scripts" "$here/claude" "$here/VERSION" "$upstream/"
git_quiet() { git -c user.name=test -c user.email=test@example.invalid -c init.defaultBranch=main "$@" >/dev/null 2>&1; }
git_quiet -C "$upstream" init && git_quiet -C "$upstream" add -A && git_quiet -C "$upstream" commit -m one
git_quiet clone "$upstream" "$work/clone"
sed -e 's/^cmd_doctor() {$/cmd_doctor() { echo "doctor by the pulled code"; return 0/' "$upstream/bin/claude-go-ctl" >"$work/ctl.new"
cat "$work/ctl.new" >"$upstream/bin/claude-go-ctl"
git_quiet -C "$upstream" commit -am two
out="$(run "$work/clone/bin/claude-go-ctl" update 2>&1)"; rc=$?
check "update pulls, then runs the doctor it pulled" eval '[[ $rc == 0 ]] && grep -q "doctor by the pulled code" <<<"$out"'

echo
if [[ $fail == 0 ]]; then echo "all launcher checks passed"; else echo "SOME LAUNCHER CHECKS FAILED"; fi
exit $fail
