# shellcheck shell=bash
# Shared helpers for bin/claude-go and bin/claude-go-ctl. Source, don't execute.

# ---------- paths ----------
CG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/claude-go"
CG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}/claude-go"
CG_ENV_FILE="${CLAUDE_GO_ENV_FILE:-$CG_CONFIG_HOME/env}"
CG_PID_FILE="$CG_STATE_HOME/proxy.pid"
CG_PROXY_VERSION_FILE="$CG_STATE_HOME/proxy.version"   # the claude-go VERSION that started it
CG_LOG_FILE="$CG_STATE_HOME/proxy.log"
CG_LOCK_DIR="$CG_STATE_HOME/start.lock"

# The settings that each name a model, in the order they are shown.
CG_TIER_VARS="CLAUDE_GO_MODEL CLAUDE_GO_OPUS_MODEL CLAUDE_GO_SONNET_MODEL CLAUDE_GO_HAIKU_MODEL CLAUDE_GO_SUBAGENT_MODEL"

cg_err()  { printf 'claude-go: %s\n' "$*" >&2; }
cg_info() { [[ -n ${CLAUDE_GO_QUIET:-} ]] || printf 'claude-go: %s\n' "$*" >&2; }

# Is $1 one of Claude Code's model aliases that resolve through claude-go's tiers?
cg_tier_alias() {
  case "$1" in opus|sonnet|haiku|opusplan|default) return 0 ;; esac
  return 1
}

# Is $2 an enabled model in the catalog in $1, or the alias of a tier? A tier
# setting may name another tier, but not opusplan or default: those are for --model.
cg_model_enabled() {
  local id="${2%%\[*}" mid proto enabled rest   # drop a "[1m]"-style suffix
  case "$id" in opus|sonnet|haiku) return 0 ;; esac
  while IFS=$'\t' read -r mid proto enabled rest; do
    [[ $mid == "$id" && $enabled == yes ]] && return 0
  done <"$1/config/models.tsv"
  return 1
}

# ---------- configuration ----------
# The settings that need no key: the env file when there is one, then the
# upstream, port and default tiers. It refuses nothing, so stop, logs, env and
# sync-models still work with a config that cg_load_env refuses.
cg_load_settings() {
  if [[ -f $CG_ENV_FILE ]]; then
    set -a
    # shellcheck disable=SC1090
    . "$CG_ENV_FILE"
    set +a
  fi
  OPENCODE_GO_BASE="${OPENCODE_GO_BASE:-https://opencode.ai/inference/go}"
  OPENCODE_GO_BASE="${OPENCODE_GO_BASE%/}"
  # Go serves each API under its own prefix. LiteLLM's anthropic provider appends
  # /v1/messages itself; the OpenAI client wants the /v1 root.
  export CLAUDE_GO_ANTHROPIC_BASE="$OPENCODE_GO_BASE/anthropic"
  export CLAUDE_GO_OPENAI_BASE="$OPENCODE_GO_BASE/openai/v1"
  # The default tiers, stated once: config/env.example and the README repeat
  # them for people, and test/release.sh holds the three equal.
  CLAUDE_GO_MODEL="${CLAUDE_GO_MODEL:-minimax-m3}"
  CLAUDE_GO_OPUS_MODEL="${CLAUDE_GO_OPUS_MODEL:-kimi-k3.1-pro}"
  CLAUDE_GO_SONNET_MODEL="${CLAUDE_GO_SONNET_MODEL:-minimax-m3}"
  CLAUDE_GO_HAIKU_MODEL="${CLAUDE_GO_HAIKU_MODEL:-qwen3.8-flash}"
  CLAUDE_GO_PORT="${CLAUDE_GO_PORT:-4141}"
  CG_URL="http://127.0.0.1:$CLAUDE_GO_PORT"
}

# What starting or using the proxy needs on top: the env file with both keys,
# and an upstream that serves the paths above.
cg_load_env() {
  if [[ ! -f $CG_ENV_FILE ]]; then
    cg_err "no config at $CG_ENV_FILE. Run install.sh from the claude-go repo first."
    return 1
  fi
  local perms
  perms="$(ls -l "$CG_ENV_FILE" | cut -c5-10)"
  if [[ $perms != "------" ]]; then
    cg_err "warning: $CG_ENV_FILE is readable by other users (fix: chmod 600 '$CG_ENV_FILE')"
  fi
  cg_load_settings
  : "${OPENCODE_GO_API_KEY:?OPENCODE_GO_API_KEY missing from $CG_ENV_FILE}"
  : "${LITELLM_MASTER_KEY:?LITELLM_MASTER_KEY missing from $CG_ENV_FILE}"
  if [[ $OPENCODE_GO_BASE == */zen/go ]]; then
    cg_err "OPENCODE_GO_BASE=$OPENCODE_GO_BASE is Go's old base URL, which does not serve the paths claude-go now uses."
    cg_err "delete that line from $CG_ENV_FILE (the default is https://opencode.ai/inference/go)."
    return 1
  fi
}

# ---------- Claude Code settings layer ----------
# config/claude-settings.json goes to every claude-go session as --settings.
# Flag settings outrank user (~/.claude-go/settings.json) and project
# (.claude/settings*.json) settings, so a cloned repository can't undo them.
# Placeholders: @CG_REPO@ (this checkout), @CG_ENV_FILE@ (the key file),
# @CLAUDE_CONFIG_DIR@ (claude-go's Claude Code config dir), @CG_VERSION@ and
# @CG_MODEL@ (the model the session starts on, $CG_SESSION_MODEL); call after
# cg_load_env.
cg_claude_settings() {
  local repo="$1" f="$1/config/claude-settings.json" v
  local cfg="${CLAUDE_CONFIG_DIR:-${CLAUDE_GO_CONFIG_DIR:-$HOME/.claude-go}}"
  local model="${CG_SESSION_MODEL:-unknown}" version; version="$(cat "$repo/VERSION")"
  [[ -f $f ]] || { cg_err "missing $f"; return 1; }
  for v in "$repo" "$CG_ENV_FILE" "$cfg"; do
    case "$v" in *[\"\\\|\&]*) cg_err "cannot put a path containing \" \\ | or & into settings JSON: $v"; return 1 ;; esac
  done
  [[ $model =~ ^[A-Za-z0-9._:/@+-]+$ ]] || model="unknown"
  sed -e "s|@CG_REPO@|$repo|g" -e "s|@CG_ENV_FILE@|$CG_ENV_FILE|g" -e "s|@CLAUDE_CONFIG_DIR@|$cfg|g" \
      -e "s|@CG_VERSION@|$version|g" -e "s|@CG_MODEL@|$model|g" "$f"
}

cg_litellm_bin() {
  local b="${CLAUDE_GO_LITELLM_BIN:-}"
  [[ -z $b ]] && b="$(command -v litellm 2>/dev/null || true)"
  [[ -z $b && -x $HOME/.local/bin/litellm ]] && b="$HOME/.local/bin/litellm"
  [[ -n $b ]] || { cg_err "litellm not found; re-run install.sh"; return 1; }
  printf '%s\n' "$b"
}

# uv on PATH, else where uv's installer puts it, which is often not on PATH yet.
cg_uv() {
  local uv_bin
  uv_bin="$(command -v uv 2>/dev/null || true)"
  [[ -z $uv_bin && -x $HOME/.local/bin/uv ]] && uv_bin="$HOME/.local/bin/uv"
  [[ -n $uv_bin ]] || { cg_err "uv not found on PATH or in ~/.local/bin"; return 1; }
  printf '%s\n' "$uv_bin"
}

# A Python for claude-go's own scripts: python3 on PATH, else the interpreter of
# the uv-installed LiteLLM, which every install has.
cg_python() {
  local py tooldir uv_bin
  py="$(command -v python3 || true)"
  if [[ -z $py ]] && uv_bin="$(cg_uv 2>/dev/null)"; then
    tooldir="$("$uv_bin" tool dir 2>/dev/null || true)"
    [[ -n $tooldir && -x $tooldir/litellm/bin/python ]] && py="$tooldir/litellm/bin/python"
  fi
  [[ -n $py ]] || { cg_err "no python3 found (install python3, or re-run install.sh)"; return 1; }
  printf '%s\n' "$py"
}

cg_uuid() {
  if [[ -r /proc/sys/kernel/random/uuid ]]; then cat /proc/sys/kernel/random/uuid
  elif command -v uuidgen >/dev/null; then uuidgen | tr 'A-Z' 'a-z'
  else od -An -tx1 -N16 /dev/urandom | tr -d ' \n'; echo
  fi
}

# curl with "Authorization: Bearer <key>" read from stdin rather than given as
# an argument: any local user can read a process's arguments with ps.
cg_curl_auth() {
  local key="$1"; shift
  curl -H @- "$@" <<<"Authorization: Bearer $key"
}

# ---------- proxy lifecycle ----------
# Healthy = our proxy answers on the port AND accepts our master key.
cg_proxy_healthy() {
  curl -sf -m 3 -o /dev/null "$CG_URL/health/liveliness" || return 1
  cg_curl_auth "$LITELLM_MASTER_KEY" -sf -m 5 -o /dev/null "$CG_URL/v1/models"
}

# The pid in the pid file when that process is alive and is a LiteLLM, on
# whatever port. kill -0 succeeds for any PID the OS may have recycled since our
# last write, so check the command line too. Match args rather than comm: comm
# is the interpreter (python3) for env-shebang installs and a full path on macOS.
cg_proxy_recorded_pid() {
  [[ -f $CG_PID_FILE ]] || return 1
  local pid args; pid="$(cat "$CG_PID_FILE")"
  kill -0 "$pid" 2>/dev/null || return 1
  # A proxy that died under a parent that never waits for it stays in the process
  # table: claude-go execs claude, so Claude Code is that parent.
  [[ $(ps -o stat= -p "$pid" 2>/dev/null) != Z* ]] || return 1
  args="$(ps -o args= -p "$pid" 2>/dev/null)" || return 1
  [[ $args == *litellm*--port* ]] || return 1
  printf '%s\n' "$pid"
}

# The recorded proxy, when it serves the port the config names.
cg_proxy_pid() {
  local pid; pid="$(cg_proxy_recorded_pid)" || return 1
  [[ $(ps -o args= -p "$pid" 2>/dev/null) == *"--port ${CLAUDE_GO_PORT:-}"* ]] && printf '%s\n' "$pid"
}

# The proxy reads the env file (keys, upstream) and litellm.yaml only when it
# starts. Say so when either changed since, e.g. a rotated key or a new upstream
# that the running proxy is not using, or when another claude-go version
# started it. The pid and version files are written at start.
cg_proxy_stale_warning() {
  local repo="$1" f
  [[ -f $CG_PID_FILE ]] || return 0
  if [[ $(cat "$CG_PROXY_VERSION_FILE" 2>/dev/null) != "$(cat "$repo/VERSION")" ]]; then
    cg_err "the running proxy was started by another version of claude-go; run: claude-go-ctl restart"
    return 0
  fi
  for f in "$CG_ENV_FILE" "$repo/config/litellm.yaml"; do
    if [[ $f -nt $CG_PID_FILE ]]; then
      cg_err "the running proxy still uses the $(basename "$f") from before your last change; run: claude-go-ctl restart"
      return 0
    fi
  done
}

# Sets CG_PROXY_STARTED=1 when this call launched the proxy (vs. reusing one).
cg_proxy_start() {
  local repo="$1" timeout="${CLAUDE_GO_START_TIMEOUT:-90}"
  CG_PROXY_STARTED=0
  if cg_proxy_healthy; then cg_proxy_stale_warning "$repo"; return 0; fi
  mkdir -p "$CG_STATE_HOME"

  # Serialize concurrent starts (e.g. several claude-go sessions launched at once).
  # The holder's pid goes in the lock, so a lock left by a claude-go that was
  # killed mid-start (kill -9, OOM, reboot: it lives in ~/.local/state) is
  # broken at once instead of after the whole timeout.
  local waited=0 holder
  until mkdir "$CG_LOCK_DIR" 2>/dev/null; do
    holder="$(cat "$CG_LOCK_DIR/pid" 2>/dev/null || true)"
    if [[ -n $holder ]] && ! kill -0 "$holder" 2>/dev/null || (( waited > timeout )); then
      cg_err "removing stale lock $CG_LOCK_DIR${holder:+ (pid $holder)}"
      rm -f "$CG_LOCK_DIR/pid"; rmdir "$CG_LOCK_DIR" 2>/dev/null
      waited=0; continue
    fi
    sleep 1; waited=$((waited + 1))
    cg_proxy_healthy && return 0
  done
  echo $$ >"$CG_LOCK_DIR/pid"
  local rc=0
  _cg_proxy_start_locked "$repo" "$timeout" || rc=$?
  rm -f "$CG_LOCK_DIR/pid"; rmdir "$CG_LOCK_DIR" 2>/dev/null
  return $rc
}

_cg_proxy_start_locked() {
  local repo="$1" timeout="$2"
  cg_proxy_healthy && return 0
  if curl -sf -m 2 -o /dev/null "$CG_URL/health/liveliness"; then
    cg_err "port $CLAUDE_GO_PORT is in use by something that rejects our key (another LiteLLM?)."
    cg_err "set CLAUDE_GO_PORT in $CG_ENV_FILE or stop the other process."
    return 1
  fi
  # A second proxy would take over the pid file and leave the first one running
  # where stop and uninstall.sh no longer find it.
  local earlier
  if earlier="$(cg_proxy_recorded_pid)"; then
    cg_err "a proxy that claude-go started earlier (pid $earlier) is still running and does not answer on port $CLAUDE_GO_PORT:"
    cg_err "the port changed since it started? stop it first with: kill $earlier"
    return 1
  fi

  local litellm; litellm="$(cg_litellm_bin)" || return 1
  cg_info "starting LiteLLM proxy on 127.0.0.1:$CLAUDE_GO_PORT (log: $CG_LOG_FILE)"
  printf '\n=== %s start (claude-go %s)\n' "$(date '+%F %T')" "$(cat "$repo/VERSION")" >>"$CG_LOG_FILE"
  # Give the proxy its own process group so signals aimed at the terminal's
  # foreground group (Ctrl-C during `claude-go -p`) don't reach it: uvicorn
  # installs its own SIGINT handler, which overrides nohup/background SIG_IGN.
  # macOS has no setsid(1); job control (set -m) gives the same new group.
  # nohup on both paths ignores SIGHUP, as the proxy did before this change.
  local cmd=(nohup "$litellm" --config "$repo/config/litellm.yaml" --host 127.0.0.1 --port "$CLAUDE_GO_PORT")
  if command -v setsid >/dev/null 2>&1; then
    # A background job of a non-interactive shell isn't a group leader, so
    # setsid(1) execs in place without forking and $! is the proxy's PID.
    LITELLM_LOCAL_MODEL_COST_MAP=True setsid "${cmd[@]}" >>"$CG_LOG_FILE" 2>&1 </dev/null &
    echo $! >"$CG_PID_FILE"
  else
    ( set -m
      LITELLM_LOCAL_MODEL_COST_MAP=True "${cmd[@]}" >>"$CG_LOG_FILE" 2>&1 </dev/null &
      echo $! >"$CG_PID_FILE" )
  fi
  cp "$repo/VERSION" "$CG_PROXY_VERSION_FILE"
  CG_PROXY_STARTED=1

  local i
  for ((i = 0; i < timeout; i++)); do
    if cg_proxy_healthy; then cg_info "proxy ready after ${i}s"; return 0; fi
    if ! cg_proxy_pid >/dev/null; then
      cg_err "proxy exited during startup; last log lines:"; tail -20 "$CG_LOG_FILE" >&2; return 1
    fi
    sleep 1
  done
  cg_err "proxy not healthy after ${timeout}s; see $CG_LOG_FILE"
  return 1
}

# Forgets the pid file only once no LiteLLM it names is alive: uninstall.sh
# relies on that before it removes LiteLLM.
cg_proxy_stop() {
  local pid
  if pid="$(cg_proxy_pid)"; then
    kill "$pid" 2>/dev/null
    for _ in $(seq 1 20); do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null
      for _ in 1 2 3 4; do kill -0 "$pid" 2>/dev/null || break; sleep 0.5; done
    fi
    if kill -0 "$pid" 2>/dev/null; then cg_err "proxy (pid $pid) did not exit"; return 1; fi
    echo "stopped proxy (pid $pid)"
  elif pid="$(cg_proxy_recorded_pid)"; then
    cg_err "$CG_PID_FILE names a running LiteLLM (pid $pid) that is not on port $CLAUDE_GO_PORT:"
    cg_err "the port changed since it started? stop it with: kill $pid (if no such process is left, remove $CG_PID_FILE)"
    return 1
  else
    echo "proxy not running (no live pid in $CG_PID_FILE)"
  fi
  rm -f "$CG_PID_FILE" "$CG_PROXY_VERSION_FILE"
}

# ---------- plain claude's ~/.claude ----------
# claude-go sessions use their own Claude Code config dir ($1), so plain
# claude's ~/.claude is invisible to them unless install.sh linked it in.
# Prints each instructions/tooling item of ~/.claude that a session can't see.
cg_unshared_claude_items() {
  local cfg="$1" item
  for item in CLAUDE.md skills agents commands; do
    if [[ -e $HOME/.claude/$item && ! -e $cfg/$item ]]; then printf '%s\n' "$item"; fi
  done
}

# Top-level keys of ~/.claude/settings.json that change what a session may do
# but are missing from claude-go's own settings.json (never shared: it also
# holds the Anthropic model choice).
cg_unshared_claude_settings() {
  local cfg="$1" key
  [[ -f $HOME/.claude/settings.json ]] || return 0
  for key in permissions hooks sandbox; do
    if grep -q "\"$key\"[[:space:]]*:" "$HOME/.claude/settings.json" \
       && ! grep -q "\"$key\"[[:space:]]*:" "$cfg/settings.json" 2>/dev/null; then printf '%s\n' "$key"; fi
  done
}
