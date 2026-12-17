#!/usr/bin/env bash
# Install (or repair) claude-go on this machine. Safe to re-run.
#
#   ./install.sh                  interactive
#   ./install.sh --yes            accept defaults
#   OPENCODE_GO_API_KEY=... ./install.sh --yes      non-interactive key
set -euo pipefail

REPO="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${CLAUDE_GO_BIN_DIR:-$HOME/.local/bin}"
CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}/claude-go"
ENV_FILE="$CONFIG_HOME/env"
CLAUDE_GO_HOME="${CLAUDE_GO_CONFIG_DIR:-$HOME/.claude-go}"
YES=0
for a in "$@"; do
  case "$a" in
    -y|--yes) YES=1 ;;
    -h|--help) sed -n 2,6p "$0"; exit 0 ;;
    *) echo "unknown option $a"; exit 2 ;;
  esac
done

say()  { printf '\033[1m==>\033[0m %s\n' "$*"; }
note() { printf '    %s\n' "$*"; }
die()  { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
ask()  { # ask "question" default -> echoes answer
  local q="$1" d="${2:-}" a
  if [[ $YES -eq 1 || ! -t 0 ]]; then echo "$d"; return; fi
  read -r -p "    $q ${d:+[$d] }" a; echo "${a:-$d}"
}

# ---------- 1. prerequisites ----------
say "checking prerequisites"
for b in curl git python3; do command -v "$b" >/dev/null || die "$b is required"; done
command -v claude >/dev/null || die "Claude Code (claude) is required: install it first (https://code.claude.com/docs)"
case "$(uname -s)" in Linux|Darwin) ;; *) die "unsupported OS $(uname -s) (use WSL on Windows)";; esac

# ---------- 2. secrets / config ----------
say "configuring $ENV_FILE"
mkdir -p "$CONFIG_HOME"; chmod 700 "$CONFIG_HOME"
if [[ -f $ENV_FILE ]]; then
  note "existing config kept (edit it directly to change the key or tiers)"
else
  key="${OPENCODE_GO_API_KEY:-}"
  if [[ -z $key ]]; then
    [[ -t 0 ]] || die "no TTY: pass the key as OPENCODE_GO_API_KEY=... ./install.sh --yes"
    read -r -s -p "    OpenCode Go API key (from https://opencode.ai/auth): " key; echo
  fi
  [[ -n $key ]] || die "an OpenCode Go API key is required"
  # Builtins only, so the key never appears in a process's arguments, and
  # single-quoted, so any character in it survives `. env` unchanged.
  shq() { local q="'\\''"; printf "'%s'" "${1//\'/$q}"; }
  (umask 077
   while IFS= read -r line; do
     case "$line" in
       OPENCODE_GO_API_KEY=*) printf 'OPENCODE_GO_API_KEY=%s\n' "$(shq "$key")" ;;
       *) printf '%s\n' "$line" ;;
     esac
   done <"$REPO/config/env.example" >"$ENV_FILE")
  note "wrote $ENV_FILE (mode 600)"
fi
chmod 600 "$ENV_FILE"

# ---------- 3. commands on PATH ----------
say "linking commands into $BIN_DIR"
mkdir -p "$BIN_DIR"
chmod +x "$REPO/lib/go-key.sh"   # Claude Code runs it as its apiKeyHelper
for c in claude-go claude-go-ctl; do
  chmod +x "$REPO/bin/$c"
  ln -sfn "$REPO/bin/$c" "$BIN_DIR/$c"
  note "$BIN_DIR/$c -> $REPO/bin/$c"
done
bin_on_path=1
case ":$PATH:" in *":$BIN_DIR:"*) ;; *) bin_on_path=0; note "add $BIN_DIR to your PATH (e.g. in ~/.bashrc or ~/.zshrc)";; esac

# ---------- 4. isolated Claude Code config dir ----------
say "preparing Claude Code config dir $CLAUDE_GO_HOME"
note "claude-go keeps its own sessions/settings so /model picks never leak into plain claude."
mkdir -p "$CLAUDE_GO_HOME"
if [[ -d $HOME/.claude ]]; then
  for item in CLAUDE.md skills agents commands; do
    src="$HOME/.claude/$item"; dst="$CLAUDE_GO_HOME/$item"
    [[ -e $src && ! -e $dst && ! -L $dst ]] || continue
    if [[ "$(ask "share ~/.claude/$item with claude-go via symlink? (y/n)" y)" == y ]]; then
      ln -s "$src" "$dst"; note "linked $item"
    fi
  done
fi

# ---------- 5. verify ----------
say "running doctor"
# A failing doctor does not fail the install: what it finds (a rejected key, no
# network) is fixed outside this script, and the install itself is complete.
doctor_ok=1
PATH="$BIN_DIR:$PATH" "$REPO/bin/claude-go-ctl" doctor || doctor_ok=0
echo
if [[ $doctor_ok == 1 ]]; then echo "Done. Next:"
else
  echo "The install finished, but doctor found the problems listed above."
  echo "Fix them and run claude-go-ctl doctor again. Next:"
fi
[[ $bin_on_path == 1 ]] || printf '  export PATH="%s:$PATH"   # %s is not on your PATH yet\n' "$BIN_DIR" "$BIN_DIR"
cat <<EOF
  claude-go-ctl test            # one request to Go per model your tiers use (a few tokens)
  claude-go                     # Claude Code on Go models (default model: see claude-go-ctl models)
  claude-go --model <id>        # any id from claude-go-ctl models
  claude-go-ctl models          # everything available + tier mapping
EOF
