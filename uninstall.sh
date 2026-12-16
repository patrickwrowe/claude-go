#!/usr/bin/env bash
# Remove claude-go from this machine.
#   ./uninstall.sh           stop proxy, remove command links, uninstall LiteLLM if claude-go installed it
#   ./uninstall.sh --purge   also delete claude-go's config (keys), state and Claude Code dir (sessions)
set -euo pipefail
PURGE=0
for a in "$@"; do
  case "$a" in
    --purge) PURGE=1 ;;
    -h|--help) sed -n 2,4p "$0"; exit 0 ;;
    *) echo "unknown option $a (see: $0 --help)" >&2; exit 2 ;;
  esac
done

REPO="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${CLAUDE_GO_BIN_DIR:-$HOME/.local/bin}"
# shellcheck source=lib/common.sh
. "$REPO/lib/common.sh"
LITELLM_OWNER="$CG_STATE_HOME/litellm-installed-by-claude-go"

# Removing LiteLLM under a running proxy would leave that proxy serving from a
# deleted install. stop fails while the pid file names a live LiteLLM, on any port.
if ! "$REPO/bin/claude-go-ctl" stop; then
  cg_err "could not stop the proxy. Nothing was removed."
  cg_err "stop it, then run uninstall.sh again."
  exit 1
fi
# shellcheck source=/dev/null  # the user's env file
# claude-go's Claude Code config dir, as bin/claude-go sees it: the env file may set it.
CLAUDE_GO_HOME="$( set +eu; [[ -f $CG_ENV_FILE ]] && . "$CG_ENV_FILE" >/dev/null 2>&1
                   printf '%s' "${CLAUDE_GO_CONFIG_DIR:-$HOME/.claude-go}" )"

for c in claude-go claude-go-ctl; do
  if [[ -L $BIN_DIR/$c ]]; then rm "$BIN_DIR/$c"; echo "removed $BIN_DIR/$c"; fi
done
litellm_left=0
if [[ -f $LITELLM_OWNER ]] && ! uv_bin="$(cg_uv 2>/dev/null)"; then
  litellm_left=1
  cg_err "LiteLLM left installed: claude-go installed it, but uv is not on PATH or in ~/.local/bin to remove it."
  cg_err "run 'uv tool uninstall litellm' once uv is on your PATH."
elif uv_bin="$(cg_uv 2>/dev/null)" && "$uv_bin" tool list 2>/dev/null | grep -q '^litellm '; then
  if [[ -f $LITELLM_OWNER ]]; then
    if "$uv_bin" tool uninstall litellm; then
      rm -f "$LITELLM_OWNER"; echo "uninstalled LiteLLM"
    else
      litellm_left=1
      cg_err "LiteLLM left installed: uv tool uninstall litellm failed."
    fi
  else
    echo "kept LiteLLM: claude-go did not install it (uv tool uninstall litellm removes it)"
  fi
fi

# rm -rf one of claude-go's directories, unless it is (or contains) a home
# directory or plain claude's ~/.claude, e.g. CLAUDE_GO_CONFIG_DIR=~/.claude.
purge() {
  local dir="$1" real home
  if [[ -L $dir ]]; then rm "$dir"; echo "removed link $dir"; return; fi
  [[ -e $dir ]] || return 0
  real="$(cd -P "$dir" && pwd)"; home="$(cd -P "$HOME" && pwd)"
  if [[ $real == / || $real == "$home" || $real == "$home/.claude" || $home == "$real"/* ]]; then
    echo "REFUSED to delete $dir: it is (or contains) your home directory or plain claude's ~/.claude" >&2
    return 1
  fi
  rm -rf "$dir"; echo "deleted $dir"
}

# A LiteLLM left behind above makes the exit status say so, and keeps the state
# directory: it holds the record that claude-go installed it, which a later
# uninstall needs to remove it.
rc=$litellm_left
if [[ $PURGE == 1 ]]; then
  dirs=("$CG_CONFIG_HOME" "$CLAUDE_GO_HOME")
  if [[ $litellm_left == 1 ]]; then echo "kept $CG_STATE_HOME: LiteLLM is still installed"
  else dirs+=("$CG_STATE_HOME"); fi
  for d in "${dirs[@]}"; do purge "$d" || rc=1; done
else
  echo "kept $CG_CONFIG_HOME (keys) and $CLAUDE_GO_HOME (sessions); use --purge to delete"
fi
exit $rc
