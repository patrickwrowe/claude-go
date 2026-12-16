#!/usr/bin/env bash
# Run the tests of one or more tiers, then name the scripts that failed. A test
# that skips counts as a failure: a tier is asked for because the machine meets
# its requirements.
#
#   test/all.sh hermetic   needs bash, curl, git and python3
#   test/all.sh claude     also Claude Code and, on Linux, bubblewrap and socat
#   test/all.sh offline    also the LiteLLM that install.sh installs
#   test/all.sh            all three
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
hermetic="release catalog pin uninstall secrets lifecycle"
claude="guard settings bypass skill sandbox deny attribution instructions excluded"
offline="offline"

[[ $# -gt 0 ]] || set -- hermetic claude offline
log="$(mktemp)"
trap 'rm -f "$log"' EXIT
failed=""
for tier in "$@"; do
  case "$tier" in hermetic|claude|offline) ;; *) echo "unknown tier: $tier (hermetic, claude or offline)" >&2; exit 2 ;; esac
  for name in ${!tier}; do
    echo "=== test/$name.sh"
    bash "$here/test/$name.sh" 2>&1 | tee "$log"
    if [[ ${PIPESTATUS[0]} != 0 ]]; then failed+=" $name"
    elif grep -q 'skipping' "$log"; then failed+=" $name(skipped)"; fi
  done
done
echo
if [[ -z $failed ]]; then echo "all tests passed: $*"; else echo "FAILED:$failed"; exit 1; fi
