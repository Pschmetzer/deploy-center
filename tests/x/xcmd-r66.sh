#!/bin/bash
# Round 66 (docs/IDEEN-66.md): pipes that end early under pipefail (verify: tests/x/verify-checks.sh), the secret
# check, rollback-prs, provider-check, ci-rerun. Stand-ins only; nothing is deployed or pushed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# The secret check of rescue: a file full of keys (over 4 KB of matches) is a file with keys.
i=0; while [ $i -lt 2000 ]; do echo "API_KEY_$i=abcdefghijklmnopqrstuvwxyz0123456789"; i=$((i+1)); done > "$tmp/many.env"
expect "secret check: many keys are found" "$(strict 'stranded_has_secret < "$1" && echo found || echo none' "$tmp/many.env")" "found"
expect "secret check: plain text is none" "$(printf 'hello\n' | strict 'stranded_has_secret && echo found || echo none')" "none"
expect "secret check: a local database address is none" "$(printf 'postgres://me:secretpw1234@localhost:5432\n' | strict 'stranded_has_secret && echo found || echo none')" "none"

# rollback-prs: digits with no such deploy number are a commit prefix.
now="$(jq -nr '"2026-12-14T00:00:00Z" | fromdateiso8601')"
printf '%s\n' '{"at":"2026-12-10T10:00:00Z","platform":"Vercel","name":"web","result":"live","sha":"2024abcdef1"}' \
  '{"at":"2026-12-12T10:00:00Z","platform":"Vercel","name":"web","result":"live","sha":"beef0000001","prs":[{"n":7,"title":"x"}]}' > "$tmp/rb.jsonl"
expect "rollback-prs --to 2024: the commit" "$(strict 'rollback_prs_from web "$1" 2024 < "$2" | jq -c "[.to.sha, .to.n]"' "$now" "$tmp/rb.jsonl")" '["2024abc",2]'
expect "rollback-prs --to 2: the deploy number" "$(strict 'rollback_prs_from web "$1" 2 < "$2" | jq -c "[.to.sha, .to.n]"' "$now" "$tmp/rb.jsonl")" '["2024abc",2]'

# provider-check: one null entry is named, the others are still checked.
o="$(printf '[null,{"name":"web"}]' | strict 'pc_check vercel')"
expect "provider-check: a null entry is named" "$(jq -c '[.projects, (.problems[] | select(startswith("entry")))]' <<<"$o")" '[2,"entry 1 is not an object"]'
has "provider-check: the next one is checked" "$(jq -r '.problems | join(";")' <<<"$o")" "web: missing"

# ci-rerun: no branch in the list is the default branch, not "main".
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"old\",\"repo\":\"o/old\"}]"; }
  require_write() { :; }; default_branch() { echo master; }
  gh() { echo "gh $*" >&2; [ "$2" != list ] || echo "[]"; }
  x_ci_rerun_main old --yes' 2>&1)"
has "ci-rerun: the default branch" "$o" "--branch master"

[ "$fails" -eq 0 ] && echo "All round 66 tests passed." || { echo "$fails failed"; exit 1; }
