#!/usr/bin/env bash
# Claude Code's apiKeyHelper for claude-go sessions (config/claude-settings.json):
# prints the OpenCode Go key from the env file in $1, with no newline. Claude
# Code sends what this prints as the API key, so the key never has to be in
# Claude Code's environment, which every command a session runs inherits.
# Stdout carries the key and nothing else: the env file's own output is dropped.
unset OPENCODE_GO_API_KEY
# shellcheck disable=SC1090
. "$1" >/dev/null 2>&1
if [[ -z ${OPENCODE_GO_API_KEY:-} ]]; then
  printf 'claude-go: OPENCODE_GO_API_KEY missing from %s\n' "$1" >&2
  exit 1
fi
printf '%s' "$OPENCODE_GO_API_KEY"
