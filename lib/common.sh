# shellcheck shell=bash
# Shared helpers for bin/claude-go and bin/claude-go-ctl. Source, don't execute.

# ---------- paths ----------
CG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/claude-go"
CG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}/claude-go"
CG_ENV_FILE="${CLAUDE_GO_ENV_FILE:-$CG_CONFIG_HOME/env}"
# Go's model list as a table (id, enabled yes/no, note; TAB separated), written
# by cg_models_refresh.
CG_MODELS_FILE="$CG_STATE_HOME/models.tsv"

# The settings that each name a model, in the order they are shown.
CG_TIER_VARS="CLAUDE_GO_MODEL CLAUDE_GO_OPUS_MODEL CLAUDE_GO_SONNET_MODEL CLAUDE_GO_HAIKU_MODEL CLAUDE_GO_SUBAGENT_MODEL"

cg_err()  { printf 'claude-go: %s\n' "$*" >&2; }
cg_info() { [[ -n ${CLAUDE_GO_QUIET:-} ]] || printf 'claude-go: %s\n' "$*" >&2; }

# Is $1 one of Claude Code's model aliases that resolve through claude-go's tiers?
cg_tier_alias() {
  case "$1" in opus|sonnet|haiku|opusplan|default) return 0 ;; esac
  return 1
}

# ---------- models ----------
# Writes the model table from Go's public model list (no key needed) for the
# checkout in $1. The table is replaced only by a complete new one: a failed
# fetch or an unreadable list leaves it as it was, and says so.
cg_models_refresh() {
  local repo="$1" list tmp
  if ! list="$(curl -sSf --connect-timeout 5 -m 20 "$OPENCODE_GO_BASE/v1/models")"; then
    cg_err "could not fetch OpenCode Go's model list from $OPENCODE_GO_BASE/v1/models; the model table ($CG_MODELS_FILE) is unchanged"
    return 1
  fi
  if ! tmp="$( { mkdir -p "$CG_STATE_HOME" && mktemp "$CG_MODELS_FILE.XXXXXX"; } 2>&1)"; then
    cg_err "cannot write the model table in $CG_STATE_HOME: ${tmp##*: }"
    return 1
  fi
  if ! python3 "$repo/scripts/models-table.py" <<<"$list" >"$tmp"; then
    rm -f "$tmp"
    cg_err "could not read OpenCode Go's model list from $OPENCODE_GO_BASE/v1/models; the model table ($CG_MODELS_FILE) is unchanged"
    return 1
  fi
  mv "$tmp" "$CG_MODELS_FILE"
}

# Is the model table missing, or more than a day old? Go can mark a model as
# training on requests at any time.
cg_models_due() {
  [[ ! -f $CG_MODELS_FILE || -n $(find "$CG_MODELS_FILE" -mtime +0) ]]
}

# Prints why model $1, the value of setting $2, cannot be used, from the model
# table, or nothing when it can. A "[1m]"-style suffix is dropped. opus, sonnet
# and haiku resolve through the three tier settings, so they are accepted
# anywhere but in those: Claude Code sends a tier's value to Go as it is, and Go
# has no model of that name. opusplan and default are for --model. Call only
# when the table exists.
cg_model_reason() {
  local id="${1%%\[*}" mid enabled note
  case "$id" in
    opus|sonnet|haiku)
      case "${2:-}" in
        CLAUDE_GO_OPUS_MODEL|CLAUDE_GO_SONNET_MODEL|CLAUDE_GO_HAIKU_MODEL)
          echo "names a tier, and a tier must name a model; see: claude-go-ctl models" ;;
      esac
      return 0 ;;
  esac
  while IFS=$'\t' read -r mid enabled note; do
    [[ $mid == "$id" ]] || continue
    [[ $enabled == yes ]] || echo "is listed by OpenCode Go but disabled in claude-go: $note"
    return 0
  done <"$CG_MODELS_FILE"
  echo "is not a model OpenCode Go lists; see: claude-go-ctl models"
}

# ---------- configuration ----------
# The settings that need no key: the env file when there is one, then the
# upstream and default tiers. It refuses nothing, so env and models still work
# with a config that cg_load_env refuses. The key comes from the env file only:
# Claude Code's apiKeyHelper (lib/go-key.sh) reads it from there.
# The file's variables stay in this shell: a name it exports is unexported
# again, so only what the launcher exports by name reaches Claude Code.
cg_load_settings() {
  unset OPENCODE_GO_API_KEY
  if [[ -f $CG_ENV_FILE ]]; then
    local exported name
    exported=" $(compgen -e | tr '\n' ' ') "
    # shellcheck disable=SC1090
    . "$CG_ENV_FILE"
    for name in $(compgen -e); do
      case "$exported" in *" $name "*) ;; *) export -n "${name?}" ;; esac
    done
  fi
  OPENCODE_GO_BASE="${OPENCODE_GO_BASE:-https://opencode.ai/inference/go}"
  OPENCODE_GO_BASE="${OPENCODE_GO_BASE%/}"
  # The default tiers, stated once: config/env.example and the README repeat
  # them for people, and test/release.sh holds the three equal.
  CLAUDE_GO_MODEL="${CLAUDE_GO_MODEL:-glm-5.3}"
  CLAUDE_GO_OPUS_MODEL="${CLAUDE_GO_OPUS_MODEL:-glm-5.3}"
  CLAUDE_GO_SONNET_MODEL="${CLAUDE_GO_SONNET_MODEL:-kimi-k3.1-pro}"
  CLAUDE_GO_HAIKU_MODEL="${CLAUDE_GO_HAIKU_MODEL:-hy4-flash}"
}

# What talking to Go needs on top: the env file with the key, and an upstream
# that serves the paths claude-go uses.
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
# cg_load_env. The paths go into JSON strings, and apiKeyHelper's command line
# puts two of them inside single quotes for /bin/sh, so a path that would break
# either quoting (or the sed below) is refused.
cg_claude_settings() {
  local repo="$1" f="$1/config/claude-settings.json" v
  local cfg="${CLAUDE_CONFIG_DIR:-${CLAUDE_GO_CONFIG_DIR:-$HOME/.claude-go}}"
  local model="${CG_SESSION_MODEL:-unknown}" version; version="$(cat "$repo/VERSION")"
  [[ -f $f ]] || { cg_err "missing $f"; return 1; }
  for v in "$repo" "$CG_ENV_FILE" "$cfg"; do
    case "$v" in *[\"\\\|\&\']*) cg_err "cannot put a path containing \" \\ | & or ' into claude-go's settings: $v"; return 1 ;; esac
  done
  [[ $model =~ ^[A-Za-z0-9._:/@+-]+$ ]] || model="unknown"
  sed -e "s|@CG_REPO@|$repo|g" -e "s|@CG_ENV_FILE@|$CG_ENV_FILE|g" -e "s|@CLAUDE_CONFIG_DIR@|$cfg|g" \
      -e "s|@CG_VERSION@|$version|g" -e "s|@CG_MODEL@|$model|g" "$f" |
    if [[ -f $CG_MODELS_FILE ]]; then
      # /model inside the session offers and accepts the models the table enables,
      # and the session's own, which the launcher has checked. An alias is left
      # out: Claude Code reads one in this list as a whole family of models.
      local setting value session_models=()
      for setting in CG_SESSION_MODEL $CG_TIER_VARS; do
        value="${!setting:-}"
        if [[ -n $value ]] && ! cg_tier_alias "${value%%\[*}"; then session_models+=("$value"); fi
      done
      python3 "$repo/scripts/model-settings.py" "$CG_MODELS_FILE" ${session_models[@]+"${session_models[@]}"} ||
        { cg_err "could not add the model table ($CG_MODELS_FILE) to the settings; rebuild it with: claude-go-ctl models"; return 1; }
    else
      cat
    fi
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

# The warning about files that the LiteLLM proxy of claude-go 0.1.0 left in the
# state directory, or nothing when there are none.
cg_litellm_leftovers_warning() {
  local leftovers="" f
  for f in proxy.pid proxy.log litellm-installed-by-claude-go; do
    if [[ -e $CG_STATE_HOME/$f ]]; then leftovers+=" $CG_STATE_HOME/$f"; fi
  done
  [[ -z $leftovers ]] || echo "claude-go no longer uses LiteLLM. Delete$leftovers, stop any LiteLLM proxy still running, and remove LiteLLM with: uv tool uninstall litellm"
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
