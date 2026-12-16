#!/usr/bin/env bash
# config/models.tsv -> config/litellm.yaml: the committed YAML must match the
# catalog, and a malformed catalog row must stop generation instead of being
# skipped or turned into a second deployment. scripts/sync-models.py must turn
# Go's live model list (test/fixtures/go-models.json, Go's own answer of
# 2026-12-16 cut to the fields the script reads) into the right rows, name
# every way a catalog can differ from it, and fail only when the catalog is
# wrong, not when Go has added a model. Needs bash, awk and python3.
#
# Usage: test/catalog.sh
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

fail=0
pass() { printf '  \033[32mPASS\033[0m %s\n' "$1"; }
bad()  { printf '  \033[31mFAIL\033[0m %s\n' "$1"; fail=1; }

echo "== the committed config matches the catalog"
bash "$here/scripts/gen-config.sh" "$here/config/models.tsv" "$work/litellm.yaml" >/dev/null 2>&1
if cmp -s "$work/litellm.yaml" "$here/config/litellm.yaml"; then pass "config/litellm.yaml is up to date (else: claude-go-ctl regen)"
else bad "config/litellm.yaml differs from what config/models.tsv generates (run: claude-go-ctl regen)"; fi
# A running proxy counts as stale once litellm.yaml is newer than it, so a run
# that would write the same content must leave the file alone.
touch -t 200001010000 "$work/litellm.yaml"; touch -t 200001010001 "$work/reference"
bash "$here/scripts/gen-config.sh" "$here/config/models.tsv" "$work/litellm.yaml" >/dev/null 2>&1
if [[ $work/litellm.yaml -nt $work/reference ]]; then bad "regenerating the same content rewrites config/litellm.yaml"
else pass "regenerating the same content leaves config/litellm.yaml untouched"; fi

echo "== malformed rows stop generation"
# reject <description> <row> <expected message>
reject() {
  { cat "$here/config/models.tsv"; printf '%s\n' "$2"; } >"$work/cat.tsv"
  rm -f "$work/out.yaml"
  if ! out="$(bash "$here/scripts/gen-config.sh" "$work/cat.tsv" "$work/out.yaml" 2>&1)" \
     && [[ ! -e $work/out.yaml ]] && grep -q "$3" <<<"$out"; then
    pass "$1"
  else
    bad "$1 (got: ${out:0:200})"
  fi
}
reject "spaces instead of tabs"        'new-model messages yes note'                  'spaces instead of tabs'
reject "enabled other than yes/no"     $'new-model\tmessages\tYes\tnote'             'enabled must be yes or no'
reject "duplicate id"                  $'minimax-m3\tchat\tyes\tagain'               'duplicate model id'
reject "duplicate id, even disabled"   $'kimi-k3\tchat\tno\tagain'                   'duplicate model id'
reject "unknown protocol"              $'new-model\tmesages\tyes\tnote'              'unknown protocol'
reject "unknown protocol, disabled row" $'new-model\tresponse\tno\tnote'             'unknown protocol'
reject "id that would break the YAML"  $'bad: id\tmessages\tyes\tnote'               'may only use letters'

echo "== sync-models derives catalog rows from Go's live model list"
live="$here/test/fixtures/go-models.json"
sync() { python3 "$here/scripts/sync-models.py" "$1" <"$live"; }
rows="$(sync /dev/null)"
# has_row <description> <row>: the exact line sync-models prints for a new model
has_row() { if grep -qxF "$2" <<<"$rows"; then pass "$1"; else bad "$1 (no line: $2)"; fi; }
has_row "a Messages model is forwarded as it is"          $'qwen3.8-flash\tmessages\tyes\tGo allowance $30/month; zero data retention'
has_row "a Chat Completions model is translated"          $'kimi-k3.1-pro\tchat\tyes\tGo allowance $60/month; zero data retention'
has_row "a Responses model is translated"                 $'gpt-5.6-luna\tresponses\tyes\tGo allowance $15/month; not ZDR, see Go\'s privacy table'
has_row "Messages wins when Go serves a model both ways"  $'minimax-m4\tmessages\tyes\tGo allowance $15/month; not ZDR, see Go\'s privacy table'
has_row "a model LiteLLM cannot speak to goes to Messages" $'gemini-4-argon\tmessages\tyes\tGo allowance $15/month; not ZDR, see Go\'s privacy table'
has_row "a model that trains on requests is disabled"     $'beam-contributor\tchat\tno\tTRAINS ON YOUR DATA; disabled by default'
has_row "a free-tier model is disabled"                   $'subq-savant-1.4-free\tresponses\tno\tfree tier, which Go serves to OpenCode only; disabled'
if grep -Eq 'embedding|decision|jev-' <<<"$rows"; then bad "embedding and decision models are left out"; else pass "embedding and decision models are left out"; fi

grep $'\t' <<<"$rows" >"$work/synced.tsv"
if out="$(sync "$work/synced.tsv")" && grep -q 'catalog is in sync' <<<"$out"; then pass "a catalog made of those rows is in sync (exit 0)"
else bad "a catalog made of those rows is in sync (got: ${out:0:200})"; fi

# A model Go added harms nobody: its line is printed, and the exit status is 0.
grep -v $'^qwen4-max\t' "$work/synced.tsv" >"$work/added.tsv"
out="$(sync "$work/added.tsv")"; rc=$?
[[ $rc == 0 ]] && grep -q $'^qwen4-max\tmessages\tyes' <<<"$out" && pass "a model Go added alone prints its line and exits 0" \
  || bad "a model Go added alone prints its line and exits 0 (got $rc)"
# Each way the catalog can be wrong exits 1 on its own: a retired id, a stale
# protocol, a model that now trains on requests but is still enabled.
for wrong in retired protocol training; do
  case "$wrong" in
    retired)  { cat "$work/synced.tsv"; printf 'kimi-k2.7-code\tchat\tyes\tretired\n'; } >"$work/wrong.tsv" ;;
    protocol) sed -e $'s/^glm-5.3\tchat/glm-5.3\tmessages/' "$work/synced.tsv" >"$work/wrong.tsv" ;;
    training) sed -e $'s/^beam-contributor\tchat\tno/beam-contributor\tchat\tyes/' "$work/synced.tsv" >"$work/wrong.tsv" ;;
  esac
  sync "$work/wrong.tsv" >/dev/null; rc=$?
  [[ $rc == 1 ]] && pass "a catalog with a $wrong row exits 1" || bad "a catalog with a $wrong row exits 1 (got $rc)"
done
# All at once, with a model Go added: each is named.
{ grep -v $'^qwen4-max\t' "$work/synced.tsv" | sed -e $'s/^glm-5.3\tchat/glm-5.3\tmessages/' -e $'s/^beam-contributor\tchat\tno/beam-contributor\tchat\tyes/'
  printf 'kimi-k2.7-code\tchat\tyes\tretired\n'; } >"$work/stale.tsv"
out="$(sync "$work/stale.tsv")"; rc=$?
[[ $rc == 1 ]] && pass "a catalog that is wrong exits 1" || bad "a catalog that is wrong exits 1 (got $rc)"
grep -q $'^qwen4-max\tmessages\tyes' <<<"$out" && pass "...and prints the row of a model Go added" || bad "...and prints the row of a model Go added"
grep -q '^  - kimi-k2.7-code$' <<<"$out" && pass "...names a model Go retired" || bad "...names a model Go retired"
grep -q '^  glm-5.3: messages -> chat$' <<<"$out" && pass "...names a protocol that changed" || bad "...names a protocol that changed"
grep -q '^  beam-contributor: TRAINS ON YOUR DATA' <<<"$out" && pass "...names an enabled model that trains on requests" || bad "...names an enabled model that trains on requests"

echo
if [[ $fail == 0 ]]; then echo "all catalog checks passed"; else echo "SOME CATALOG CHECKS FAILED"; fi
exit $fail
