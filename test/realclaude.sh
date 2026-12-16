# shellcheck shell=bash
# Sourced by the tests that run a real Claude Code (test/claude_harness.sh and
# test/offline.sh). Sets $work to a new, empty directory that Claude Code
# treats like any other, and provides timeout(1) where the system has none.

work="$(mktemp -d)" || exit 1
# Claude Code keeps its own temporary files under /tmp/claude-<uid> (and sets
# TMPDIR there for every command it runs). Its sandbox lets commands write
# there, and a CLAUDE.md there does not load, so a test repository or a fake
# home inside it fails checks that have nothing wrong with them.
case "$(cd -P "$work" && pwd)/" in
  /tmp/claude/*|/private/tmp/claude/*|"/tmp/claude-$(id -u)"/*|"/private/tmp/claude-$(id -u)"/*)
    rmdir "$work"
    echo "TMPDIR=${TMPDIR:-} is inside Claude Code's own temporary directory, where these checks fail falsely." >&2
    echo "Run this test from a shell outside Claude Code, or with TMPDIR set to a directory outside it." >&2
    exit 1 ;;
esac

# macOS ships no timeout(1). SIGALRM ends the command, as timeout's SIGTERM would.
command -v timeout >/dev/null || timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }
