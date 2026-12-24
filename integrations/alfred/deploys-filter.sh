#!/bin/bash
# deploys-filter.sh — an Alfred Script Filter: what is waiting, building or failed, from
# `deploys status --json --no-github` and `deploys changed --json`. Read-only: it deploys nothing.
#
#   integrations/alfred/deploys-filter.sh [query]
#
# ↵ shows the project in Deploy Center (deploycenter://select?project=…), ⌘↵ opens its site
# (the arg is "open <platform>:<name>" for deploys-open.sh), ⌥↵ on a failed build copies its first error
# (the arg is "error <platform>:<name>" for deploys-error.sh), ⌃↵ on a waiting project copies its release notes
# (the arg is "notes <platform>:<name>" for deploys-notes.sh). Set up in Alfred: a Script Filter (bash,
# "with input as argv") that runs this file with "$1", then an Open URL action for ↵ and a Run
# Script action with deploys-open.sh for ⌘. See README.md.
#
# Env: DEPLOYS  the CLI (default: the app bundle, then deploys on PATH)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
query="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"

# shellcheck source=find-cli.sh
. "$(dirname "$0")/find-cli.sh"
bin="$(alfred_cli)"
say() { jq -nc --arg t "$1" --arg s "$2" '{items:[{title:$t, subtitle:$s, valid:false}]}'; exit 0; }
command -v jq >/dev/null 2>&1 || { printf '{"items":[{"title":"jq is missing","subtitle":"brew install jq","valid":false}]}\n'; exit 0; }
if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
  say "deploys not found" "Install Deploy Center, or set DEPLOYS in the workflow's environment"
fi

# Building and failed from `status --json --no-github` (no GitHub calls); what waits from `changed --json`, which leaves
# ignored and snoozed projects out (status --json alone counts them as changed). Either exits 1 when some project could
# not be read; the list it printed still counts. Without a waiting list, nothing is called waiting
# or up to date.
src=0; out="$("$bin" status --json --no-github </dev/null 2>/dev/null)" || src=$?
# An empty list with a failed exit is "nothing could be read" (an expired token), not "all live".
jq -e --argjson rc "$src" 'type == "array" and (length > 0 or $rc == 0)' >/dev/null 2>&1 <<<"$out" || say "Could not read the projects" "Run deploys status in a terminal to see why"
wrc=0; waiting="$("$bin" changed --json </dev/null 2>/dev/null)" || wrc=$?
# A failed exit leaves projects of unknown state out of the list: missing from it then means nothing.
known=true; [ "$wrc" = 0 ] || known=false
jq -e 'type == "array"' >/dev/null 2>&1 <<<"$waiting" || { waiting='[]'; known=false; }
# Per waiting project the time of its oldest waiting commit (null when unknown).
waiting="$(jq -c 'map(select(type == "object") | {key: "\(.platform)/\(.name)", value: {since: (.oldestPendingAt // null), commits: (.pendingCommits // null)}}) | from_entries' <<<"$waiting")"

jq -c --arg q "$query" --argjson waiting "$waiting" --argjson known "$known" --argjson now "$(date +%s)" '
  # The shared phase first (IDEEN-12 E #7), the state text only where a CLI gives no phase.
  def failed: if .failed != null then .failed elif .phase then .phase == "failed" else (.state // "") | test("error|fail"; "i") end;
  def busy: if .phase then .phase == "building" else .building == true end;
  # The query matches the name or platform:name, as the rollback filter does (IDEEN-12 E #6).
  map(select($q == "" or (.name | ascii_downcase | contains($q)) or ("\(.platform):\(.name)" | ascii_downcase | contains($q))))
  | map("\(.platform)/\(.name)" as $k | .changed = ($waiting | has($k)) | .since = $waiting[$k].since | .commits = $waiting[$k].commits | .building = busy)
  | map(. + {rank: (if .building then 0 elif failed then 1 elif .changed then 2 else 3 end)})
  # Waiting ones: the longest wait first.
  | sort_by(.rank, (if .rank == 2 then .since // $now else 0 end), .name)
  | (any(.[]; .building)) as $busy
  # cache: Alfred runs this at every key press; it reuses the answer for 30 s and refreshes in the
  # background. rerun: while a build runs the list refreshes itself every 5 s.
  | {cache: {seconds: 30, loose_reload: true}}
    + (if $busy then {rerun: 5} else {} end)
    + {items: (if length == 0 then [{title: "No project matches", valid: false}] else map({
      # skipknowledge: Alfred must not re-order by use; a failed build stays above a favourite.
      skipknowledge: true,
      title: .name,
      subtitle: ((if .building then "Building" elif failed then "Newest deploy failed (\(.state))" elif .changed then (if .commits then "\(.commits) commit\(if .commits == 1 then "" else "s" end) waiting" else "Changes waiting" end) + (if .since then (($now - .since) / 3600 | floor) as $h
            | if $h >= 48 then " for \($h / 24 | floor) d" elif $h >= 1 then " for \($h) h" else "" end else "" end) elif $known then "Up to date" else "Waiting state unknown" end) + " · \(.platform)"),
      arg: "deploycenter://select?project=\("\(.platform):\(.name)" | @uri)",
      autocomplete: .name,
      mods: {cmd: {arg: "open \(.platform):\(.name)", subtitle: "Open the site"},
             # ⌥↵ copies the first error of a failed build (deploys-error.sh), ready for Claude Code, Cursor or a chat.
             alt: (if failed then {arg: "error \(.platform):\(.name)", subtitle: "Copy the build error for Claude Code, Cursor or a chat", valid: true}
                   else {subtitle: "Only a failed build has an error to copy", valid: false} end),
             # ⌃↵ copies the release notes of what waits (deploys-notes.sh).
             ctrl: (if .changed then {arg: "notes \(.platform):\(.name)", subtitle: "Copy the release notes of what waits", valid: true}
                    else {subtitle: "Nothing waits: no release notes to copy", valid: false} end)}
    }) end)}' <<<"$out"
