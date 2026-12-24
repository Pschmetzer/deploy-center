# shellcheck shell=bash
# lib/x-since-incident.sh — `deploys since-incident`: a customer reports a bug; what went live before it?
#
#   deploys since-incident <when> [--project <p>] [--hours 48] [--offline] [--json]
#
# <when>: "2026-12-20 14:30", "14:30" (today), a date (its end) or "3h" (three hours ago), in local time. From the
# journal: the deploys (and rollbacks) of the --hours before that moment, newest first, each with what it took live:
# the pull requests of the journal line, else the commits since the deploy before it (GitHub compare, not --offline).
# Reads only. Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: since-incident | which deploys and commits went live before a bug was reported (journal) | deploys since-incident <"YYYY-MM-DD HH:MM"|HH:MM|3h> [--project <p>] [--hours 48] [--offline] [--json]

SINCE_INCIDENT_USAGE='Usage: deploys since-incident <"YYYY-MM-DD HH:MM"|HH:MM|3h> [--project <p>] [--hours 48] [--offline] [--json]'

# incident_epoch <when> <now>: the moment as epoch seconds, or nothing.
incident_epoch() {
  jq -nr --arg w "$1" --argjson now "$2" '
    def local(s; f): s | try (strptime(f) | mktime) catch null;
    ($now | strflocaltime("%Y-%m-%d")) as $today
    | if ($w | test("^[0-9]{1,4}h$")) then $now - ($w[:-1] | tonumber) * 3600
      else (if ($w | test("^[0-9]{1,2}:[0-9]{2}$")) then "\($today) \($w)"
            elif ($w | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")) then "\($w) 23:59" else ($w | sub("T"; " ")) end) as $s
        | if ($s | test("^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{1,2}:[0-9]{2}$") | not) then empty
          else local($s; "%Y-%m-%d %H:%M") as $u
            # mktime reads the fields as UTC: take off the offset of that moment to get local time.
            | if $u == null then empty else $u - (($u | localtime | mktime) - $u) end end
      end'
}

# incident_from <at> <hours> <project or "">: stdin is the journal. {at, hours, deploys:[…]} newest first; each deploy
# with prev = the commit that was live before it.
incident_from() {
  jq -cRs --argjson at "$1" --argjson h "$2" --arg p "$3" "$INSIGHTS_JQ"'
    [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $at)
      | select(started or .result == "rollback") | select($p == "" or .name == $p) ]
    | group_by([.platform, .name])
    | map(sort_by(.t) as $e | range(0; $e | length) as $i | $e[$i] as $d | select($d.t >= $at - $h * 3600)
        | {platform: ($d.platform // "?" | clean), project: ($d.name // "?" | clean), at: $d.at, t: $d.t,
           kind: (if $d.result == "rollback" then "rollback" else "deploy" end),
           minutesBefore: (($at - $d.t) / 60 | floor), sha: ($d.sha // null), repo: ($d.repo // null),
           prev: ($d.fromSha // ([$e[0:$i][] | .sha | select(. != null and . != "")] | last) // null),
           prs: [($d.prs // [])[] | {n, title: (.title | clean)}], commits: []})
    | {at: ($at | todate), hours: $h, deploys: (sort_by(-.t) | map(del(.t)))}'
}

incident_print() {
  jq -r 'if (.deploys | length) == 0 then "Nothing went live in the \(.hours) h before \(.at)."
    else "Live before \(.at) (last \(.hours) h), newest first:",
      (.deploys[] | "  \(.minutesBefore) min before: \(.project) (\(.platform)) \(.kind)\(if .sha then " " + .sha[0:7] else "" end)",
        (.prs[] | "      #\(.n) \(.title)"), (.commits[] | "      \(.sha) \(.title)")) end'
}

x_since_incident_main() {
  local when="" p="" hours=48 offline=0 at now jf out i n repo from to cmp commits
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --offline) offline=1 ;;
      --project) [ -n "${2:-}" ] || die_usage "$SINCE_INCIDENT_USAGE"; p="$2"; shift ;;
      --hours) case "${2:-}" in ''|*[!0-9]*|0|?????*) die_usage "--hours takes a number, 1 to 9999" ;; esac; hours="$2"; shift ;;
      -*) die_usage "$SINCE_INCIDENT_USAGE" ;;
      *) when="${when:+$when }$1" ;;
    esac
    shift
  done
  now="${DEPLOYS_NOW:-}"; [ -n "$now" ] && [ "${DEPLOYS_TESTING:-}" = 1 ] || now="$(date +%s)"
  at="$(incident_epoch "$when" "$now" 2>/dev/null)" || at=""
  [ -n "$at" ] || die_usage "$SINCE_INCIDENT_USAGE"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  out="$(incident_from "${at%.*}" "$hours" "$p" < "$jf")" || die "Could not read the journal"
  if [ "$offline" = 0 ] && command -v gh >/dev/null 2>&1; then
    n="$(jq '.deploys | length' <<<"$out")"; i=0
    # The 20 newest without pull requests in their line: what they took live, asked from GitHub.
    while [ "$i" -lt "$n" ] && [ "$i" -lt 20 ]; do
      IFS=$'\t' read -r repo from to <<<"$(jq -r --argjson i "$i" '.deploys[$i] | select((.prs | length) == 0 and .kind == "deploy") | [.repo // "-", .prev // "-", .sha // "-"] | @tsv' <<<"$out")"
      if [[ "${repo:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "${from:-}" =~ ^[0-9a-f]{7,40}$ ]] && [[ "${to:-}" =~ ^[0-9a-f]{7,40}$ ]] \
        && cmp="$(gh api --cache 5m "repos/$repo/compare/$from...$to" 2>/dev/null)"; then
        commits="$(jq -c '[.commits[]? | {sha: .sha[0:7], title: (.commit.message | split("\n")[0] | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:100])}] | reverse | .[0:30]' <<<"$cmp" 2>/dev/null)" || commits='[]'
        out="$(jq -c --argjson i "$i" --argjson c "${commits:-[]}" '.deploys[$i].commits = $c' <<<"$out")"
      fi
      i=$((i + 1))
    done
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; else incident_print <<<"$out"; fi
}
