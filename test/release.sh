#!/usr/bin/env bash
# What a release must hold equal. The version is the VERSION file: both plugin
# manifests repeat it, and CHANGELOG.md's newest release is that version, so
# .github/workflows/release.yml tags a commit only when its notes exist. The
# default tiers and upstream are stated in lib/common.sh: config/env.example
# and the README repeat them for people, and each default tier, like each
# model the examples name, is enabled in the table of Go's model list
# (test/fixtures/go-models.json). Needs bash and python3.
#
# Usage: test/release.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }
check() { local name="$1"; shift; if "$@"; then pass "$name"; else bad "$name"; fi; }

version="$(cat "$here/VERSION")"
echo "== version $version"
check "VERSION is MAJOR.MINOR.PATCH" eval '[[ $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]'
for plugin in claude-go claude-go-guard; do
  check "claude/plugins/$plugin states it" grep -qF "\"version\": \"$version\"" "$here/claude/plugins/$plugin/.claude-plugin/plugin.json"
done
newest="$(sed -n 's/^## \[\([0-9][^]]*\)\].*/\1/p' "$here/CHANGELOG.md" | head -1)"
check "CHANGELOG.md's newest release is $version (found: ${newest:-none})" test "$newest" = "$version"

echo "== defaults"
printf 'OPENCODE_GO_API_KEY=k\n' >"$work/env"; chmod 600 "$work/env"
# A clean environment, so the caller's own CLAUDE_GO_* settings are not read as the defaults.
defaults="$(env -i PATH="$PATH" HOME="$work" CLAUDE_GO_ENV_FILE="$work/env" bash -c '
  . "$1/lib/common.sh"; cg_load_env || exit 1
  printf "%s\n" "CLAUDE_GO_MODEL=$CLAUDE_GO_MODEL" "CLAUDE_GO_OPUS_MODEL=$CLAUDE_GO_OPUS_MODEL" \
    "CLAUDE_GO_SONNET_MODEL=$CLAUDE_GO_SONNET_MODEL" "CLAUDE_GO_HAIKU_MODEL=$CLAUDE_GO_HAIKU_MODEL" \
    "OPENCODE_GO_BASE=$OPENCODE_GO_BASE"' _ "$here")"
check "lib/common.sh states five defaults" eval '[[ $(grep -c "=." <<<"$defaults") == 5 ]]'
# shellcheck source=../lib/common.sh
. "$here/lib/common.sh"
python3 "$here/scripts/models-table.py" <"$here/test/fixtures/go-models.json" >"$work/models.tsv"
CG_MODELS_FILE="$work/models.tsv"
enabled() { [[ -z $(cg_model_reason "$1") ]]; }
while IFS='=' read -r name value; do
  check "config/env.example shows $name=$value" awk -v want="# $name=$value" \
    '$0 == want || index($0, want " ") == 1 { found = 1 } END { exit !found }' "$here/config/env.example"
  check "README.md shows $name as $value" grep -qF "| \`$name\` | \`$value\` |" "$here/README.md"
  [[ $name == OPENCODE_GO_BASE ]] || check "$value is enabled in Go's model list" enabled "$value"
done <<<"$defaults"

echo "== models named in examples"
# Every id passed to --model or `claude-go-ctl test` in the README, install.sh's
# closing message and bin/claude-go's usage.
examples="$(cd "$here" && grep -ohE '(claude-go --model|claude-go-ctl test)( [a-z0-9][a-z0-9._-]*)+' README.md install.sh bin/claude-go \
  | sed -E 's/^(claude-go --model|claude-go-ctl test) //' | tr ' ' '\n' | sort -u)"
check "the examples name at least one model" test -n "$examples"
for model in $examples; do
  check "$model is enabled in Go's model list" enabled "$model"
done

echo "== every test runs in a tier"
# test/tiers lists the tests of each tier of test/all.sh, and the helpers they source.
known_tiers="$(sed -n 's/.*case "\$tier" in \([a-z|]*\)).*/\1/p' "$here/test/all.sh" | tr '|' ' ')"
check "test/all.sh names its tiers (found: $known_tiers)" test -n "$known_tiers"
while read -r tier names; do
  case "$tier" in ""|"#"*) continue ;; esac
  if [[ $tier == helpers ]]; then
    for helper in $names; do
      sourced_by="$(grep -lE "^[[:space:]]*\. .*/$helper\.sh\"?\$" "$here"/test/*.sh | grep -v "/$helper\.sh\$")"
      check "test/$helper.sh, a helper, is sourced by a test" test -n "$sourced_by"
    done
  else
    check "test/tiers' tier \"$tier\" is one test/all.sh runs" eval '[[ " $known_tiers " == *" $tier "* ]]'
  fi
done <"$here/test/tiers"
listed="$(awk '!/^#/ && NF > 1 { $1 = ""; print }' "$here/test/tiers" | tr ' ' '\n')"
for script in "$here"/test/*.sh; do
  name="$(basename "$script" .sh)"
  [[ $name == all ]] && continue
  check "test/$name.sh is listed once in test/tiers" test "$(grep -cxF "$name" <<<"$listed")" = 1
done

echo
if [[ $fail == 0 ]]; then echo "all release checks passed"; else echo "SOME RELEASE CHECKS FAILED"; fi
exit $fail
