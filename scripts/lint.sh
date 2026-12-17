#!/usr/bin/env bash
# Lint: ShellCheck for every shell script, actionlint for the workflows, and a search for
# GNU-only regular expressions. ShellCheck and actionlint come from the pixi environment:
# pixi run lint.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
shell_files=(install.sh uninstall.sh bin/claude-go bin/claude-go-ctl lib/common.sh lib/go-key.sh scripts/*.sh test/*.sh claude/plugins/*/hooks/*.sh)
# ShellCheck 0.11.0 built for macOS reports SC2218 (a function used before its definition) for
# functions that are defined earlier in the same file. The Linux build does not, so Linux keeps
# the rule.
exclude=(); [[ $(uname) != Darwin ]] || exclude=(--exclude=SC2218)
shellcheck --severity=warning ${exclude[@]+"${exclude[@]}"} "${shell_files[@]}"
actionlint
# \| and \+ are GNU extensions to basic regular expressions; BSD grep and sed on macOS
# need grep -E / sed -E with | and +.
if grep -nE '(^|[^[:alnum:]_])(grep|sed)[[:space:]][^#]*[\\][|+]' "${shell_files[@]}"; then
  echo "lint: GNU-only \\| or \\+ in a grep or sed pattern (above); use grep -E or sed -E" >&2
  exit 1
fi
echo "lint: clean"
