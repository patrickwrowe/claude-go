#!/usr/bin/env bash
# Remove claude-go from this machine.
#   ./uninstall.sh           remove the command links
#   ./uninstall.sh --purge   also delete claude-go's config (key), state (model table) and Claude Code dir (sessions)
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

# shellcheck source=/dev/null  # the user's env file
# claude-go's Claude Code config dir, as bin/claude-go sees it: the env file may set it.
CLAUDE_GO_HOME="$( set +eu; [[ -f $CG_ENV_FILE ]] && . "$CG_ENV_FILE" >/dev/null 2>&1
                   printf '%s' "${CLAUDE_GO_CONFIG_DIR:-$HOME/.claude-go}" )"

leftovers="$(cg_litellm_leftovers_warning)"
[[ -z $leftovers ]] || echo "warning: $leftovers" >&2

removed=0
for c in claude-go claude-go-ctl; do
  if [[ -L $BIN_DIR/$c ]]; then rm "$BIN_DIR/$c"; echo "removed $BIN_DIR/$c"; removed=1; fi
done
[[ $removed == 1 ]] || echo "no claude-go command links in $BIN_DIR"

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

rc=0
if [[ $PURGE == 1 ]]; then
  for d in "$CG_CONFIG_HOME" "$CG_STATE_HOME" "$CLAUDE_GO_HOME"; do purge "$d" || rc=1; done
else
  echo "kept $CG_CONFIG_HOME (key) and $CLAUDE_GO_HOME (sessions); use --purge to delete"
fi
exit $rc
