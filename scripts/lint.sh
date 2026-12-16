#!/usr/bin/env bash
# Lint: ShellCheck for every shell script and actionlint for the workflows. Both come
# from the pixi environment: pixi run lint.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
shellcheck --severity=warning install.sh uninstall.sh bin/claude-go bin/claude-go-ctl lib/common.sh \
  scripts/*.sh test/*.sh claude/plugins/*/hooks/*.sh
actionlint
echo "lint: clean"
