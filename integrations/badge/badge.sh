#!/bin/bash
# badge.sh — one SVG status badge per project, e.g. "deploy | 2026-12-01 · 4 commits waiting".
#
#   integrations/badge/badge.sh [out-dir]              read every project through `deploys`
#   integrations/badge/badge.sh [out-dir] list.json    read a saved list instead (- for stdin)
#   integrations/badge/badge.sh --lang de [...]        German badge texts (also DEPLOYS_LANG=de)
#
# The list is any JSON array that `deploys` prints for projects: `vercel list --json`,
# `render list --json` (all projects, each with a `changed` field) or `changed --json`
# (only those with changes). Without a list both platform lists are read, so up-to-date
# projects get a badge too. Nothing is deployed, nothing is served: commit the SVGs, put
# them on any static host, or open them locally.
#
# Next to each <name>.svg goes <name>.json, a shields.io endpoint (schemaVersion 1), so a README can show
# it live: https://img.shields.io/endpoint?url=<where the JSON is served>.
#
# Env: DEPLOYS  the CLI to call (default: deploys on PATH)
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
# shellcheck source=../lib/projects.sh
. "$(dirname "$0")/../lib/projects.sh"
lang="${DEPLOYS_LANG:-en}"
if [ "${1:-}" = --lang ]; then lang="${2:?--lang de|en}"; shift 2; fi
de=false; case "$lang" in de*) de=true ;; esac
out="${1:-badges}"
from="${2:-}"
mkdir -p "$out"

# Only a full read of every project may remove badges of projects that are gone (a given list may be a part,
# and a provider that could not be read leaves its projects out).
complete=0
if [ -z "$from" ]; then
  warn="$(mktemp)"
  list="$(all_projects 2>"$warn")" || { cat "$warn" >&2; rm -f "$warn"; exit 1; }
  if [ -s "$warn" ]; then cat "$warn" >&2; else complete=1; fi
  rm -f "$warn"
elif [ "$from" = - ]; then list="$(cat)"
else list="$(cat "$from")"
fi

# name<TAB>right-hand text<TAB>colour, one line per project. Times: seconds since 1970 (UTC).
lines="$(echo "$list" | jq -r --argjson de "$de" '
  def L($e; $d): if $de then $d else $e end;
  # A date, not "3 d ago": the SVG is a file and is read long after it was written.
  def age: strftime(L("%Y-%m-%d"; "%d.%m.%Y"));
  (map(select(.name) | .name) | group_by(.) | map(select(length > 1) | .[0])) as $twice
  | .[] | select(.name)
  # The commit that is live (Render: liveAt), not the newest attempt, which may have failed.
  | ((.liveAt // .lastAt // 0) | if . > 0 then age else "" end) as $when
  # The newest build, as the status page reads it: building, or failed (Render: an older one is
  # still live). A failed or running build is never shown as a green "up to date".
  | ((.lastState // "") | ascii_downcase) as $s
  | (if .building or (.phase // "") == "building" then "building"
     elif (.phase // "") == "failed" or ($s | test("fail|error|crash|unhealthy|degraded|abandon|reject")) then "failed" else "" end) as $build
  # The live deploy or the branch head could not be read (the CLI: UNKNOWN_RULE): neither "up to date" nor never deployed.
  | (.fetchError != null or (.noRepo == null and (.headError != null
      or ((.deployable // false) and ((.paused // false) | not) and .headSha == null and .headAt == null)))) as $unknown
  | (if $build == "building" then L("building"; "baut")
     elif $build == "failed" then L("build failed"; "Build fehlgeschlagen")
     elif $unknown then L("unknown"; "unbekannt")
     elif .changed then
       (if .pendingCommits then L("\(.pendingCommits) commit\(if .pendingCommits == 1 then "" else "s" end) waiting"; "\(.pendingCommits) Commit\(if .pendingCommits == 1 then " wartet" else "s warten" end)")
        else L("changes waiting"; "Änderungen warten") end)
     # Nothing was ever live: not "up to date".
     elif $when == "" then ""
     else L("up to date"; "aktuell") end) as $what
  # A name on two platforms gets the platform in its file name (vercel-web.svg), so one badge
  # does not overwrite the other; every other name keeps <name>.svg.
  | [(if (.name as $n | $twice | index($n)) and .platform then "\(.platform)-\(.name)" else .name end), (if $when != "" then "\($when) · \($what)" elif $unknown and $build == "" then $what elif $what == "" then L("not yet"; "noch nie") else "\(L("not yet"; "noch nie")) · \($what)" end),
     (if $build == "failed" then "#c0392b" elif $build == "building" then "#007ec6"
      elif $unknown or (.liveAt // .lastAt // 0) == 0 then "#6e6e6e" elif .changed then "#9a6700" else "#2e7d32" end),
     (.platform // "")]
  | @tsv')"

# Colours: white text on each one reaches 4.5:1 (WCAG AA); shields.io's yellow and green do not. The SVG, its width
# and the shields.io endpoint come from svg.sh (write_badge), the same as stats.sh.
# shellcheck source=svg.sh
. "$(dirname "$0")/svg.sh"

n=0 written=$'\n' stems=""
while IFS=$'\t' read -r name text colour platform; do
  [ -n "$name" ] || continue
  left="deploy"   # the same word in English and German: "deployed" and "live" said different things for one state
  stem="$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '_')"
  # Two projects that come out as the same file (a/b and a_b, or one name on two platforms):
  # the second one gets its platform in front, instead of overwriting the first.
  # Compared in lower case: Web.svg and web.svg are one file on APFS and NTFS.
  lc="$(printf '%s' "$stem" | tr 'A-Z' 'a-z')"
  case "$written" in *$'\n'"$lc"$'\n'*) stem="$(printf '%s' "${platform:-other}" | tr -c 'A-Za-z0-9._-' '_')_$stem"; lc="$(printf '%s' "$stem" | tr 'A-Z' 'a-z')" ;; esac
  written="$written$lc"$'\n'
  stems="$stems$stem"$'\n'
  write_badge "$out" "$stem" "$left" "$text" "$colour" "$name: $left $text"
  n=$((n + 1))
done <<< "$lines"
# Badges this script wrote earlier for projects that are no longer listed would show their last state for ever:
# removed, by the list of its own file names (nothing else in the folder is touched).
manifest="$out/.badges"
if [ "$complete" = 1 ] && [ "$n" -gt 0 ]; then
  if [ -f "$manifest" ]; then
    while IFS= read -r old; do
      case "$old" in ''|*[!A-Za-z0-9._-]*) continue ;; esac
      lc="$(printf '%s' "$old" | tr 'A-Z' 'a-z')"
      case "$written" in *$'\n'"$lc"$'\n'*) ;; *) rm -f "$out/$old.svg" "$out/$old.json" ;; esac
    done < "$manifest"
  fi
  printf '%s' "$stems" > "$manifest"
elif [ -n "$stems" ]; then
  # A partial run: what it wrote is added to the list.
  { [ ! -f "$manifest" ] || cat "$manifest"; printf '%s' "$stems"; } | sort -u > "$manifest.tmp.$$" && mv -f "$manifest.tmp.$$" "$manifest"
fi
echo "$n badge(s) in $out/"
