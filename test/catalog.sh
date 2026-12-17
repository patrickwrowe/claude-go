#!/usr/bin/env bash
# scripts/models-table.py must turn Go's model list (test/fixtures/go-models.json,
# Go's own answer of 2026-12-16 cut to the fields the script reads) into the
# right table rows, and must print nothing and fail on an answer that is not a
# model list, so that claude-go keeps the table it has. Needs bash and python3.
#
# Usage: test/catalog.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }

echo "== the table of Go's model list"
rows="$(python3 "$here/scripts/models-table.py" <"$here/test/fixtures/go-models.json")"
# has_row <description> <row>: the exact line the script prints for a model
has_row() { if grep -qxF "$2" <<<"$rows"; then pass "$1"; else bad "$1 (no line: $2)"; fi; }
has_row "an allowed model with zero data retention"   $'qwen3.8-flash\tyes\tGo allowance $30/month; zero data retention'
has_row "an allowed model without"                    $'gpt-5.6-luna\tyes\tGo allowance $15/month; not ZDR, see Go\'s privacy table'
has_row "a model that trains on requests is disabled" $'beam-contributor\tno\tTRAINS ON YOUR DATA; disabled'
has_row "a free-tier model is disabled"               $'subq-savant-1.4-free\tno\tfree tier, which Go serves to OpenCode only; disabled'
chat_models="$(python3 -c 'import json, sys; print(sum(model["type"] == "chat" for model in json.load(open(sys.argv[1]))["data"]))' \
  "$here/test/fixtures/go-models.json")"
if [[ $(awk -F'\t' 'NF == 3' <<<"$rows" | wc -l | tr -d ' ') == "$chat_models" && $(wc -l <<<"$rows" | tr -d ' ') == "$chat_models" ]]; then
  pass "one row of three columns per text model ($chat_models)"
else bad "one row of three columns per text model ($chat_models)"; fi
if grep -Eq 'embedding|decision|jev-' <<<"$rows"; then bad "embedding and decision models are left out"; else pass "embedding and decision models are left out"; fi

echo "== rows the list does not state in full, and ids that are not plain"
model() { printf '{"id": "%s", "type": "chat", "go": %s}' "$1" "$2"; }
answer="{\"data\": [$(model unstated '{"trains_on_data": true, "monthly_usage": {"go": 10}}'), $(model 'evil\tyes' '{"training": false, "monthly_usage": {"go": 10}}'),
  $(model 'line\nbreak' '{"training": false, "monthly_usage": {"go": 10}}'), $(model 'kimi-k3.1:pro/x@y+z' '{"training": false, "monthly_usage": {"go": 10}}')]}"
err_file="$(mktemp)"
rows="$(python3 "$here/scripts/models-table.py" <<<"$answer" 2>"$err_file")"; err="$(cat "$err_file")"; rm -f "$err_file"
has_row "a model whose entry does not state training is disabled, saying so" \
  $'unstated\tno\tGo\'s list does not say whether it trains on requests; disabled'
has_row "an id of letters, digits and . _ : / @ + - is kept" $'kimi-k3.1:pro/x@y+z\tyes\tGo allowance $10/month; not ZDR, see Go\'s privacy table'
if [[ $(wc -l <<<"$rows" | tr -d ' ') == 2 ]]; then pass "ids with a tab or a newline get no row"; else bad "ids with a tab or a newline get no row (got: $rows)"; fi
if [[ $(grep -c 'skipped' <<<"$err") == 2 ]]; then pass "...and each is named on stderr"; else bad "...and each is named on stderr (got: $err)"; fi

echo "== an answer that is not a model list"
for answer in 'not json' '[]' '{"object": "list"}' '{"data": "x"}' '{"data": [{"id": "text-embedding-3-small", "type": "embedding"}]}'; do
  out="$(python3 "$here/scripts/models-table.py" <<<"$answer" 2>/dev/null)"; rc=$?
  if [[ $rc == 1 && -z $out ]]; then pass "exits 1 and prints nothing: $answer"; else bad "exits 1 and prints nothing: $answer (rc $rc: ${out:0:100})"; fi
done

echo
if [[ $fail == 0 ]]; then echo "all catalog checks passed"; else echo "SOME CATALOG CHECKS FAILED"; fi
exit $fail
