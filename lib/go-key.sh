#!/bin/sh
# Claude Code's apiKeyHelper for claude-go sessions (config/claude-settings.json):
# prints the OpenCode Go key from the env file in $1, with no newline. Claude
# Code sends what this prints as the API key, so the key never has to be in
# Claude Code's environment, which every command a session runs inherits.
# Stdout carries the key and nothing else: the env file's own output is dropped.
# POSIX sh, so that BASH_ENV, which bash would run first, cannot add output.
env_file="$1"
case "$env_file" in /*) ;; *) env_file="./$env_file" ;; esac
if [ ! -f "$env_file" ]; then
  printf 'claude-go: no env file at %s\n' "$1" >&2
  exit 1
fi
unset OPENCODE_GO_API_KEY
# In a subshell, so that a syntax error in the env file, which ends a POSIX sh,
# ends only that, and a key not yet set counts as missing.
# shellcheck disable=SC1090
key="$(. "$env_file" >/dev/null 2>&1; printf '%s' "${OPENCODE_GO_API_KEY:-}")"
carriage_return="$(printf '\r')"
key="${key%"$carriage_return"}"
if [ -z "$key" ]; then
  printf 'claude-go: OPENCODE_GO_API_KEY missing from %s\n' "$1" >&2
  exit 1
fi
printf '%s' "$key"
