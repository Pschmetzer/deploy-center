# shellcheck shell=bash
# lib/x-merges.sh — `deploys merges [--days 14] [--owner <o>]... [--refresh] [--json]`: pull requests merged a day,
# per GitHub owner and per repo, and how many of them went out in a deploy (the journal's PR lists, lib/x-shipped.sh).
#
# Counted with GitHub's search: `is:pr is:merged user:<owner> merged:<YYYY-MM-DD>` and its total_count (exact, though
# the search lists 1000 items at most; only the count is read). `user:` matches organisations too. Days are local (the
# search range carries the offset of that day). The owners and repos are not written here: they come from
#   vercel-repos.json (the Vercel projects, or the shared file), merges-repos.txt (each repo a deploy came from,
#   written by lib/x-shipped.sh), the local checkouts `deploys repos` reads (their origin on GitHub),
#   merges.json {"owners":["…"], "repos":["owner/repo"]} and --owner.
# Each day is cached in merges-cache.json: a day that ended more than six hours ago is final; today and a day just
# ended are asked again after 15 minutes (DEPLOYS_MERGES_TTL). The search allows 30 calls a minute, so calls are
# spaced (DEPLOYS_MERGES_PAUSE, 2 s); on its rate limit the run stops asking and says what is missing.
# Read-only on GitHub. Sourced by deploys; uses repos_json, repos_list (lib/repos.sh), journal_file, CONFIG_DIR, die.
# x-command: merges | pull requests merged a day per owner and repo, and how many went live | deploys merges [--days 14] [--owner <o>]... [--refresh] [--json]

MERGES_USAGE="Usage: deploys merges [--days 14] [--owner <o>]... [--refresh] [--json]"

# The repos (owner/repo, one a line, sorted) and owners (one a line) to count.
merges_repos() {
  {
    { repos_json 2>/dev/null || true; } | jq -r 'if type == "object" then .[] else empty end
      | select(type == "object" and (.org | type) == "string" and (.repo | type) == "string" and (.type // "github") == "github")
      | "\(.org)/\(.repo)"' 2>/dev/null
    [ ! -f "$CONFIG_DIR/merges-repos.txt" ] || cat "$CONFIG_DIR/merges-repos.txt"
    [ ! -f "$CONFIG_DIR/merges.json" ] || jq -r '.repos[]? | strings' "$CONFIG_DIR/merges.json" 2>/dev/null
    if declare -F repos_list >/dev/null && [ -z "${DEPLOYS_MERGES_NO_CHECKOUTS:-}" ]; then
      repos_list 2>/dev/null | while IFS= read -r d; do
        git -C "$d" remote get-url origin 2>/dev/null | sed -E -n 's#^(https://|git@|ssh://git@)github\.com[:/]([^/]+/[^/]+)$#\2#p' | sed 's/\.git$//'
      done
    fi
  } | { grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' || true; } | sort -u
}
merges_owners() {  # merges_owners <repos> <extra owners>
  { printf '%s\n' "$1" | cut -d/ -f1
    [ ! -f "$CONFIG_DIR/merges.json" ] || jq -r '.owners[]? | strings' "$CONFIG_DIR/merges.json" 2>/dev/null
    printf '%s\n' "$2"
  } | { grep -E '^[A-Za-z0-9_.-]+$' || true; } | sort -uf
}

# merges_counts <query>...: one GraphQL call with an alias per query; "<index> <count>" lines on stdout.
# Return 2 on GitHub's rate limit, 1 on any other failure.
merges_counts() {
  local out q i=0 vars="" body=""
  local -a args=()
  for q in "$@"; do
    args[${#args[@]}]=-f; args[${#args[@]}]="q$i=$q"
    vars="$vars\$q$i:String!,"; body="$body a$i:search(query:\$q$i,type:ISSUE){issueCount}"
    i=$((i + 1))
  done
  if out="$(gh api graphql -f query="query(${vars%,}){$body }" "${args[@]}" --jq '.data | to_entries[] | "\(.key[1:]) \(.value.issueCount)"' 2>&1)"; then
    printf '%s\n' "$out"; return 0
  fi
  case "$out" in *[Rr]"ate limit"*|*"RATE_LIMIT"*|*"HTTP 429"*|*"secondary rate"*) return 2 ;; esac
  return 1
}

# The local day: MERGES_OFF is the offset from UTC in seconds at its start, MERGES_Z the same as +hh:mm and MERGES_ZE the
# one at its end (they differ on the day the clock changes).
# merges_range <date>: the search range of that local day (the plain date in UTC).
merges_range() {
  if [ "${MERGES_OFF:-0}" = 0 ] && [ "${MERGES_ZE:-+00:00}" = +00:00 ]; then printf '%s' "$1"; else printf '%sT00:00:00%s..%sT23:59:59%s' "$1" "$MERGES_Z" "$1" "${MERGES_ZE:-$MERGES_Z}"; fi
}
merges_zone() {  # merges_zone <epoch>: sets MERGES_OFF and MERGES_Z for the local zone at that time
  local z; z="$(date -r "$1" +%z 2>/dev/null || date -d "@$1" +%z 2>/dev/null)" || z=""
  case "$z" in [+-][0-9][0-9][0-9][0-9]) ;; *) z="+0000" ;; esac
  MERGES_Z="${z:0:3}:${z:3:2}"
  MERGES_OFF=$(( (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) * ${z:0:1}1 ))
}

# merges_local_day <date YYYY-MM-DD>: sets MERGES_OFF, MERGES_Z, MERGES_ZE for that day and MERGES_START, its local midnight.
merges_local_day() {
  local utc; utc="$(jq -nr --arg d "$1" '"\($d)T00:00:00Z" | fromdateiso8601')"
  merges_zone "$utc"; merges_zone $((utc - MERGES_OFF + 86399)); MERGES_ZE="$MERGES_Z"
  merges_zone $((utc - MERGES_OFF)); MERGES_START=$((utc - MERGES_OFF))
}

# merges_day <date YYYY-MM-DD> <day start epoch> <now> <keys>: the day's counts in the cache, asked where missing or stale.
# <keys> are "o:<owner>" and "r:<owner/repo>", one a line. Sets merges_limited=1 when the rate limit stopped it.
merges_day() {
  local d="$1" start="$2" now="$3" keys="$4" cached at final k j out rc ttl="${DEPLOYS_MERGES_TTL:-900}" add=""
  local -a ks=() qs=()
  cached="$(jq -c --arg d "$d" '.[$d] // {}' "$MERGES_CACHE" 2>/dev/null)" || cached='{}'
  [ -n "$cached" ] || cached='{}'
  at="$(printf '%s' "$cached" | jq -r '.at // 0')"
  # Final: asked six hours or more after the day ended (late merges show up in the search index for a while).
  final=0; [ "$at" -ge $((start + 86400 + 21600)) ] && final=1
  if [ "$final" = 0 ] && [ $((now - at)) -ge "$ttl" ]; then cached='{}'; fi
  [ -z "${MERGES_REFRESH:-}" ] || [ "$final" = 1 ] || cached='{}'
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    case "$k" in
      o:*) ks[${#ks[@]}]="$k"; qs[${#qs[@]}]="is:pr is:merged user:${k#o:} merged:$(merges_range "$d")" ;;
      r:*) ks[${#ks[@]}]="$k"; qs[${#qs[@]}]="is:pr is:merged repo:${k#r:} merged:$(merges_range "$d")" ;;
    esac
  done <<< "$(printf '%s\n' "$keys" | jq -rR --argjson c "$cached" 'select(length > 0) | select(($c.n // {})[.] == null)')"
  j=0
  while [ "$j" -lt "${#ks[@]}" ] && [ "${merges_limited:-0}" = 0 ]; do
    [ "${merges_calls:-0}" = 0 ] || sleep "${DEPLOYS_MERGES_PAUSE:-2}"
    merges_calls=$(( ${merges_calls:-0} + 1 ))
    rc=0; out="$(merges_counts "${qs[@]:$j:20}")" || rc=$?
    if [ "$rc" = 2 ]; then merges_limited=1; break; fi
    if [ "$rc" != 0 ]; then merges_failed=1; j=$((j + 20)); continue; fi
    local idx n
    while read -r idx n; do
      case "$idx$n" in ''|*[!0-9]*) merges_failed=1; continue ;; esac
      [ -n "$n" ] || { merges_failed=1; continue; }
      add="$add$(jq -nc --arg k "${ks[$((j + idx))]}" --argjson n "$n" '{($k): $n}')"$'\n'
    done <<< "$out"
    j=$((j + 20))
  done
  [ -n "$add" ] || return 0
  # Read again and written under a lock: the evening report and a run by hand keep each other's days.
  local locked=0; ! declare -F file_lock >/dev/null || { ! file_lock "$MERGES_CACHE" 30 || locked=1; }
  printf '%s' "$add" | jq -s -c --arg d "$d" --argjson now "$now" --argjson old "$cached" --slurpfile c "$MERGES_CACHE" '
    ($c[0] // {}) + {($d): {at: $now, n: (($old.n // {}) + add)}}' | atomic_write "$MERGES_CACHE"
  rc=$?
  [ "$locked" = 0 ] || file_unlock "$MERGES_CACHE"
  return "$rc"
}

# merges_window <since epoch> <until epoch>: the merges of that span per owner, shaped like .today of the report
# (`deploys evening --hours N`). Not cached: the span moves with every run. Fails when not every owner was counted.
merges_window() {
  local range owners o j=0 out idx n add=""
  local -a os=() qs=()
  command -v gh >/dev/null 2>&1 || return 1
  range="$(jq -nr --argjson a "$1" --argjson b "$2" 'def t: todate | sub("Z$"; "+00:00"); "\($a | t)..\($b | t)"')"
  owners="$(merges_owners "$(merges_repos)" "")"
  [ -n "$owners" ] || return 1
  while IFS= read -r o; do os[${#os[@]}]="$o"; qs[${#qs[@]}]="is:pr is:merged user:$o merged:$range"; done <<< "$owners"
  while [ "$j" -lt "${#os[@]}" ]; do
    [ "$j" = 0 ] || sleep "${DEPLOYS_MERGES_PAUSE:-2}"
    out="$(merges_counts "${qs[@]:$j:20}")" || return 1
    while read -r idx n; do
      case "$idx" in ''|*[!0-9]*) return 1 ;; esac
      case "$n" in ''|*[!0-9]*) return 1 ;; esac
      add="$add${os[$((j + idx))]} $n"$'\n'
    done <<< "$out"
    j=$((j + 20))
  done
  printf '%s' "$add" | jq -cRs --argjson want "${#os[@]}" '[split("\n")[] | select(length > 0) | split(" ") | {owner: .[0], merged: (.[1] | tonumber)}]
    | if length == $want then {today: {date: null, total: (map(.merged) | add), owners: .}} else error("not every owner") end' 2>/dev/null
}

# merges_report <now> <days> <repos> <owners>: the JSON answer from the cache and the journal.
merges_report() {
  local jf; jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  jq -cRs --argjson now "$1" --argjson days "$2" --arg repos "$3" --arg owners "$4" --slurpfile c "$MERGES_CACHE" '
    ($c[0] // {}) as $c | ($repos | split("\n") | map(select(length > 0))) as $R | ($owners | split("\n") | map(select(length > 0))) as $O
    # The PRs a deploy took out, per local day and repo, each PR once (a start that was tried twice counts once).
    | [split("\n")[] | select(length > 0) | (try fromjson catch null) | select(type == "object" and (.prs | type) == "array" and (.repo | type) == "string")
        | select(.result != "failed" and .result != "cancelled" and .result != "skipped" and .result != "rollback")
        | (try (.at | fromdateiso8601) catch null) as $t | select($t != null)
        | {d: ($t | strflocaltime("%Y-%m-%d")), r: .repo, n: .prs[].n}] | unique as $live
    # Noon of the local date of now, so going back whole days never lands on another date.
    | (($now | strflocaltime("%Y-%m-%d")) + "T12:00:00Z" | fromdateiso8601) as $today
    | [range(0; $days) as $i | ($today - $i * 86400 | todate[0:10]) as $d
       | ($c[$d].n // {}) as $n
       | {date: $d,
          total: (if ($O | all(. as $o | $n | has("o:" + $o))) then ([$O[] | $n["o:" + .]] | add // 0) else null end),
          owners: [$O[] | {owner: ., merged: $n["o:" + .]}],
          repos: [$R[] as $x | {repo: $x, merged: $n["r:" + $x], live: ([$live[] | select(.d == $d and .r == $x)] | length)}]
                 | map(select(.merged != 0 or .live != 0)) | sort_by(-(.merged // 0)),
          live: ([$live[] | select(.d == $d)] | length),
          complete: (($O | all(. as $o | $n | has("o:" + $o))) and ($R | all(. as $r | $n | has("r:" + $r)))),
          askedAt: ($c[$d].at // null)}
       ] as $rows
    | {days: $days, owners: $O, repos: $R, today: $rows[0], rows: $rows}' < "$jf" 2>/dev/null
}

x_merges_main() {
  local days=14 extra="" repos owners now today keys i d start
  merges_limited=0; merges_failed=0; merges_calls=0; MERGES_REFRESH=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --owner) case "${2:-}" in ''|*[!A-Za-z0-9_.-]*) die_usage "--owner takes a GitHub user or organisation" ;; esac; extra="$extra$2"$'\n'; shift ;;
      --refresh) MERGES_REFRESH=1 ;;
      *) die "Unknown option $1. $MERGES_USAGE" ;;
    esac
    shift
  done
  [ "$days" -le 90 ] || die_usage "--days: 90 at most (one GitHub call a day of history)"
  command -v gh >/dev/null 2>&1 || die "merges counts with GitHub's search and needs gh (brew install gh; gh auth login)."
  MERGES_CACHE="$CONFIG_DIR/merges-cache.json"
  mkdir -p "$CONFIG_DIR"; [ -s "$MERGES_CACHE" ] && jq -e 'type == "object"' "$MERGES_CACHE" >/dev/null 2>&1 || echo '{}' | atomic_write "$MERGES_CACHE"
  repos="$(merges_repos)"; owners="$(merges_owners "$repos" "$extra")"
  [ -n "$owners" ] || die "No GitHub owner to count: none in vercel-repos.json, merges-repos.txt or the local checkouts. Name one: --owner <o>, or merges.json {\"owners\":[\"…\"]}."
  keys="$(printf '%s\n' "$owners" | sed 's/^/o:/'; [ -z "$repos" ] || printf '%s\n' "$repos" | sed 's/^/r:/')"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"; merges_zone "$now"; today=$(( (now + MERGES_OFF) / 86400 * 86400 ))   # the local date of now, as UTC midnight
  # Newest day first: on a rate limit, today is what is known.
  i=0
  while [ "$i" -lt "$days" ] && [ "$merges_limited" = 0 ]; do
    d="$(jq -nr --argjson s "$((today - i * 86400))" '$s | todate[0:10]')"
    merges_local_day "$d"
    merges_day "$d" "$MERGES_START" "$now" "$keys"
    i=$((i + 1))
  done
  local rep; rep="$(merges_report "$now" "$days" "$repos" "$owners")" || die "Could not read $MERGES_CACHE."
  rep="$(printf '%s' "$rep" | jq -c --argjson l "$merges_limited" --argjson f "$merges_failed" '. + {rateLimited: ($l == 1), failed: ($f == 1)}')"
  [ "$merges_limited" = 0 ] || echo "GitHub's rate limit was reached: some days are not counted yet. Run it again in a minute; what was counted is kept." >&2
  [ "$merges_failed" = 0 ] || echo "Some counts could not be read from GitHub (signed in? gh auth status); they show as ?." >&2
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rep" | jq .; return 0; fi
  printf '%s\n' "$rep" | jq -r '
    def num: if . == null then "?" else tostring end;
    "Pull requests merged a day (local days, newest first); live: in a deploy that started",
    (.rows[] | "  \(.date)  \(.total | num | (" " * (5 - length)) + .) merged  \((.live | tostring | (" " * (4 - length)) + .)) live   \([.owners[] | "\(.owner) \(.merged | num)"] | join(" · "))"),
    (if (.today.repos | length) > 0 then "Today per repo (merged / live):", (.today.repos[0:15][] | "  \(.repo)  \(.merged | num) / \(.live)") else empty end)'
}
