#!/bin/bash
# audit-gate.sh — `npm audit --omit=dev --audit-level=high`, except for advisories listed in
# audit-allow.txt (one GHSA id per line, "#" comments). An allowed advisory needs a reason there.
# A GHSA id alone on a line is allowed only with a comment that names it and says why ("# GHSA-… why").
# An id may carry an expiry: "GHSA-… until 2027-03-01". From that day the id is no longer allowed and the gate fails,
# so an exception is looked at again instead of staying for ever.
# Everything else at high or critical still fails. The allowance goes away by itself when the line
# is deleted; delete it when a patched version exists.
set -euo pipefail
cd "$(dirname "$0")"
allow="$(grep -v '^[[:space:]]*#' audit-allow.txt 2>/dev/null | grep -oE 'GHSA(-[a-z0-9]{4}){3}' | sort -u || true)"
for id in $allow; do
  grep -qE "^[[:space:]]*#[[:space:]]*${id}[[:space:]]+[^[:space:]]" audit-allow.txt || { echo "audit-allow.txt: $id has no reason (a comment line \"# $id why\")." >&2; exit 1; }
done
today="${AUDIT_GATE_TODAY:-$(date +%Y-%m-%d)}"
while IFS= read -r line; do
  [[ "$line" =~ ^[[:space:]]*(GHSA(-[a-z0-9]{4}){3})[[:space:]]+until[[:space:]]+([0-9]{4}-[0-9]{2}-[0-9]{2})[[:space:]]*$ ]] || continue
  id="${BASH_REMATCH[1]}"; until_day="${BASH_REMATCH[3]}"
  [[ "$until_day" > "$today" ]] || { echo "audit-allow.txt: the allowance for $id ended on $until_day. Update the dependency, or look at it again and set a new date." >&2; exit 1; }
done < <(grep -v '^[[:space:]]*#' audit-allow.txt 2>/dev/null || true)
report="$(npm audit --omit=dev --json 2>/dev/null || true)"
# A registry that did not answer gives an error object or nothing: that is no clean bill of health.
jq -es 'length == 1 and (.[0] | type == "object" and (has("vulnerabilities") or has("metadata")))' >/dev/null 2>&1 <<<"$report" \
  || { echo "npm audit did not run (no report from the registry); nothing was checked." >&2; exit 1; }
bad="$(jq -r --arg allow "$allow" '
  ($allow | split("\n") | map(select(. != ""))) as $ok
  | [ .vulnerabilities // {} | to_entries[] | .value
      | select(.severity == "high" or .severity == "critical")
      | . as $v
      # a package is covered only when every advisory it carries is allowed (a package that is
      # only "via" another package is judged by that package)
      | ([ .via[] | select(type == "object") | (.url | split("/") | last) ] ) as $ids
      | select(($ids | length) > 0 and ($ids | all(. as $i | $ok | index($i))) | not)
      | select(($ids | length) > 0)
      | "\($v.name) (\($ids | join(", ")))" ] | unique | .[]' <<<"$report")"
if [ -n "$bad" ]; then
  echo "npm audit found high or critical advisories that are not allowed:" >&2
  echo "$bad" >&2
  exit 1
fi
echo "npm audit: no high or critical advisories beyond audit-allow.txt"
