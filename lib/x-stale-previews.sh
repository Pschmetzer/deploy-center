# shellcheck shell=bash
# lib/x-stale-previews.sh — `deploys stale-previews`: previews nobody needs any more, as candidates to tidy up.
#
#   deploys stale-previews [--days 14] [--project <p>]... [--json]
#
# A preview counts when its pull request is merged or closed (asked with gh, for a project whose repo is on GitHub)
# or when its newest deploy is older than --days (14 by default) and its pull request is not open. Only the hosts
# with previews are asked (Vercel, Netlify, Cloudflare Pages, Firebase preview channels; lib/x-preview-links.sh).
# Reads only: it deletes nothing and names where to tidy up. Sourced by deploys; uses SELF, die_usage, json,
# githost_of, plinks_projects, plinks_rows, plinks_ago.
# x-command: stale-previews | previews whose pull request is merged or closed, or that nobody touched for days (reads only) | deploys stale-previews [--days 14] [--project <p>]... [--json]

# stale_pr_state <owner/repo> <number>: "merged", "closed", "open" or "" (not GitHub, gh missing, no answer).
stale_pr_state() {
  [ "$(githost_of "$1" 2>/dev/null || echo github)" = github ] || return 0
  command -v gh >/dev/null 2>&1 || return 0
  gh api --cache 1h "repos/$1/pulls/$2" --jq 'if .merged then "merged" elif .state == "closed" then "closed" elif .state == "open" then "open" else "" end' 2>/dev/null | head -n 1 || true   # a 404 or rate limit is "" (no answer)
}

# stale_repo_states <owner/repo>: "<number> merged|closed|open" for the 100 pull requests touched last, in ONE call (a
# project with many previews asked one call per pull request before and ran into the app's timeout). Nothing when not
# GitHub, gh is missing or there is no answer; the caller then asks for the single ones it still lacks.
stale_repo_states() {
  [ "$(githost_of "$1" 2>/dev/null || echo github)" = github ] || return 0
  command -v gh >/dev/null 2>&1 || return 0
  gh api --cache 1h "repos/$1/pulls?state=all&per_page=100&sort=updated&direction=desc" \
    --jq '.[] | "\(.number) \(if .merged_at != null then "merged" elif .state == "closed" then "closed" else "open" end)"' 2>/dev/null || true
}

# stale_from <rows with previews[].prState> <now> <days>: [{project, platform, pr, branch, url, at, why, days}],
# oldest first. why: merged, closed or old. Pure.
stale_from() {
  jq -c --argjson now "$2" --argjson d "$3" '
    [.[] | .platform as $p | .name as $n | (.previews // [])[]
      | (if .at then (($now - .at) / 86400 | floor) else null end) as $age
      | (if .prState == "merged" then "merged" elif .prState == "closed" then "closed"
         elif .prState != "open" and $age != null and $age >= $d then
           (if .pr != null and (.prState // "") == "" then "unknown" else "old" end) else null end) as $why
      | select($why != null)
      | {project:$n, platform:$p, pr:(if .pr == null then null else (.pr | tostring) end), branch, url, at, why:$why, days:$age}]
    | sort_by(.at // 0)' <<<"$1"
}

stale_print() {
  local n now="$2"; n="$(jq length <<<"$1")"
  if [ "$n" = 0 ]; then echo "No stale preview: every one belongs to an open pull request or is newer than $3 day$([ "$3" = 1 ] || echo s)."; return 0; fi
  echo "Previews to tidy up ($n):"
  local p pl pr br url at why line ago
  while IFS=$'\x1f' read -r p pl pr br url at why; do
    case "$why" in
      merged) line="PR #$pr is merged" ;;
      closed) line="PR #$pr is closed" ;;
      unknown) line="PR #$pr: state unknown (gh could not say), it may still be open" ;;
      *) ago="$(plinks_ago "${at:-0}" "$now")"; line="untouched${ago:+ since $ago}" ;;
    esac
    printf '  %s (%s)%s  %s\n    %s\n' "$p" "$pl" "${br:+  $br}" "$line" "${url:-no address}"
  done < <(jq -r '.[] | [.project, .platform, (.pr // ""), (.branch // ""), (.url // ""), (.at // 0 | tostring), .why] | map(tostring) | join("\u001f")' <<<"$1")
  echo "Nothing was deleted: tidy them up in each host's dashboard (Firebase: firebase hosting:channel:delete)."
}

x_stale_previews_main() {
  local days=14 only=() rows now list usage="Usage: deploys stale-previews [--days 14] [--project <p>]... [--json]"
  local i j n repo pr st cache=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      --project|-p) [ -n "${2:-}" ] || die_usage "--project takes a project name"; only+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  rows="$(plinks_rows "$(plinks_projects ${only[@]+"${only[@]}"})")"
  # The state of each pull request: one call per repo for the lot, a single call only for one it did not list.
  n="$(jq length <<<"$rows")"; i=0
  while IFS= read -r repo; do
    [ -n "$repo" ] || continue
    while read -r pr st; do
      [ -z "$st" ] || cache="$cache|$repo#$pr=$st|"
    done < <(stale_repo_states "$repo")
  done < <(jq -r '[.[] | select((.previews | length) > 0) | .repo // empty] | unique | .[]' <<<"$rows")
  while [ "$i" -lt "$n" ]; do
    repo="$(jq -r --argjson i "$i" '.[$i].repo // ""' <<<"$rows")"
    if [ -n "$repo" ]; then
      j=0
      while IFS= read -r pr; do
        if [[ "$pr" =~ ^[0-9]+$ ]]; then
          case "$cache" in
            *"|$repo#$pr="*) st="${cache#*|"$repo"#"$pr"=}"; st="${st%%|*}" ;;
            *) st="$(stale_pr_state "$repo" "$pr")"; cache="$cache|$repo#$pr=$st|" ;;
          esac
          rows="$(jq -c --argjson i "$i" --argjson j "$j" --arg s "$st" '.[$i].previews[$j].prState = $s' <<<"$rows")"
        fi
        j=$((j + 1))
      done < <(jq -r --argjson i "$i" '.[$i].previews[] | .pr // "" | tostring' <<<"$rows")
    fi
    i=$((i + 1))
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  list="$(stale_from "$rows" "$now" "$days")"
  if [ "${json:-0}" = 1 ]; then echo "$list"; return 0; fi
  stale_print "$list" "$now" "$days"
}
