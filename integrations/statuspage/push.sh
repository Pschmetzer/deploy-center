#!/bin/bash
# push.sh — set the component status on a hosted status page (Atlassian Statuspage or Instatus) from the newest builds.
#
#   integrations/statuspage/push.sh --config push.json            show what would be set (nothing is sent)
#   integrations/statuspage/push.sh --config push.json --yes      send it
#
# statuspage.sh makes a read-only page; this is the other way: a project whose newest build failed sets its
# component to a partial outage, a project that is live sets it back to operational. Only the projects named in the
# config are touched, and a project whose state is neither (building, unknown) is left alone. Nothing is deployed.
#
#   { "provider": "statuspage",            // or "instatus"
#     "page": "abc123",                    // the page id
#     "failed": "partial_outage",          // optional: what a failed build sets (default partial_outage; statuspage.io
#                                          //   also major_outage, degraded_performance; Instatus the same in its own spelling)
#     "components": { "app-web": "cmp1", "api": "cmp2" } }   // project name -> component id
#
# Env: STATUSPAGE_PUSH_KEY  the API key (Statuspage: the page's API key; Instatus: an API token). Read from the
#                           environment and handed to curl on stdin, never on its command line.
#      DEPLOYS              the CLI to call (default: deploys on PATH)
#      STATUSPAGE_PUSH_API  the API base, for a test server (default: the provider's own, https only)
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/projects.sh
. "$here/../lib/projects.sh"

config=""; yes=0
while [ $# -gt 0 ]; do
  case "$1" in
    --config) config="${2:?--config needs a file}"; shift ;;
    --yes) yes=1 ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option $1 (--config <file>, --yes)" >&2; exit 1 ;;
  esac
  shift
done
[ -n "$config" ] && [ -f "$config" ] || { echo "Need --config <file>; see the header of this script for its shape." >&2; exit 1; }
# A config that others can change could point the status at other components: refuse one that is group- or world-writable.
[ -z "$(find "$config" -maxdepth 0 \( -perm -020 -o -perm -002 \) 2>/dev/null)" ] \
  || { echo "$config is writable by others. Run: chmod go-w \"$config\"" >&2; exit 1; }
jq -e 'type == "object" and (.components | type == "object" and length > 0) and (.page | type == "string")' "$config" >/dev/null 2>&1 \
  || { echo "$config: needs \"page\" and a non-empty \"components\" object (project -> component id)." >&2; exit 1; }
provider="$(jq -r '.provider // "statuspage"' "$config")"
page="$(jq -r '.page' "$config")"
case "$provider" in statuspage|instatus) ;; *) echo "$config: provider must be statuspage or instatus" >&2; exit 1 ;; esac
# Ids end up in a URL: letters, digits, - and _ only.
bad="$(jq -r '[.page] + (.components | to_entries | map(.value | tostring)) | map(select(test("^[A-Za-z0-9_-]+$") | not)) | .[0] // empty' "$config")"
[ -z "$bad" ] || { echo "$config: ids may only hold letters, digits, - and _ (got \"$bad\")." >&2; exit 1; }

failed_as="$(jq -r '.failed // "partial_outage"' "$config")"
case "$failed_as" in partial_outage|major_outage|degraded_performance) ;; *) echo "$config: \"failed\" must be partial_outage, major_outage or degraded_performance" >&2; exit 1 ;; esac
# Instatus spells them without underscores, in capitals.
status_word() {  # status_word <operational|failed-kind>
  if [ "$provider" = instatus ]; then printf '%s' "$1" | tr -d '_' | tr '[:lower:]' '[:upper:]'; else printf '%s' "$1"; fi
}

list="$(all_projects)" || exit 1
# project<TAB>component<TAB>status for each configured project whose newest state is clear.
plan="$(jq -r --slurpfile c "$config" --arg f "$failed_as" '
  $c[0].components as $m
  | .[] | select($m[.name] != null)
  | ((.lastState // "") | ascii_downcase) as $s
  | (if ((.phase // "") == "failed") or ($s | test("fail|error")) then $f
     elif (.phase // "") == "building" or ($s | test("build|queue|init|deploy")) then empty
     elif $s | test("ready|live|success") then "operational" else empty end) as $st
  | [.name, $m[.name], $st] | @tsv' <<<"$list")"
if [ -z "$plan" ]; then echo "Nothing to set: no configured project has a live or failed newest build."; exit 0; fi

base="${STATUSPAGE_PUSH_API:-}"
if [ -z "$base" ]; then
  if [ "$provider" = instatus ]; then base="https://api.instatus.com/v1"; else base="https://api.statuspage.io/v1/pages"; fi
fi
case "$base" in https://*) ;; http://localhost*|http://127.0.0.1*) ;; *) echo "STATUSPAGE_PUSH_API must be https://" >&2; exit 1 ;; esac

rc=0
while IFS=$'\t' read -r name comp st; do
  word="$(status_word "$st")"
  if [ "$provider" = instatus ]; then
    url="$base/$page/components/$comp"; method=PUT; body="$(jq -nc --arg s "$word" '{status:$s}')"
  else
    url="$base/$page/components/$comp"; method=PATCH; body="$(jq -nc --arg s "$word" '{component:{status:$s}}')"
  fi
  if [ "$yes" != 1 ]; then echo "would set $name ($comp) to $word"; continue; fi
  [ -n "${STATUSPAGE_PUSH_KEY:-}" ] || { echo "Set STATUSPAGE_PUSH_KEY to send." >&2; exit 1; }
  # Only what could break out of the curl config line or the header: quotes, backslash, spaces and control characters.
  # (Instatus tokens are not limited to letters, digits and . _ -.)
  case "$STATUSPAGE_PUSH_KEY" in *[\"\\]*|*[[:space:]]*|*[[:cntrl:]]*) echo "STATUSPAGE_PUSH_KEY has characters a key cannot have (quote, backslash, space or control character)" >&2; exit 1 ;; esac
  if [ "$provider" = instatus ]; then auth="Authorization: Bearer $STATUSPAGE_PUSH_KEY"; else auth="Authorization: OAuth $STATUSPAGE_PUSH_KEY"; fi
  if { printf 'url = "%s"\nheader = "%s"\n' "$url" "$auth"; } \
      | curl -fsS -K - --connect-timeout 5 --max-time 20 -X "$method" -H 'Content-Type: application/json' --data-binary "$body" -o /dev/null; then
    echo "set $name to $word"
  else
    echo "$name: could not set the component" >&2; rc=1
  fi
done <<<"$plan"
exit "$rc"
