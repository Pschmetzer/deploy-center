# shellcheck shell=bash
# lib/x-pr-lead.sh — `deploys pr-lead`: one pull request's way from opened to merged to live on each project.
#
#   deploys pr-lead '#42' [--repo owner/name] [--markdown] [--json]
#   deploys pr-lead owner/name#42 [--markdown] [--json]
#
# When it was opened and merged (gh, `repos/<repo>/pulls/<n>`), and for each project on that repo when the deploy
# that took it live went live (the journal: the start line that names the pull request, `deploys shipped`, and the
# next result of that project), with the wait between the steps. A project whose journal names it in no deploy is
# "not live yet (by the journal)". A bare '#42' needs one repo among the projects, or --repo. Reads only.
# Sourced by deploys; uses SELF, journal_file, die, die_usage, json.
# x-command: pr-lead | one pull request's way: opened, merged, live on each project, with the waits between | deploys pr-lead '#<n>'|<owner/name>#<n> [--repo <owner/name>] [--markdown] [--json]

# prlead_live <repo> <n>: [{project, platform, startedAt, liveAt}] from the journal: the first start naming the PR per
# project and the next result of it when that went live. Pure on the journal.
prlead_live() {
  local jf; jf="$(journal_all_file)"; [ -s "$jf" ] || { echo '[]'; return 0; }
  jq -cRs --arg r "$1" --argjson n "$2" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null)] | sort_by(.t) as $all
    | [$all[] | select((.repo // "" | ascii_downcase) == ($r | ascii_downcase) and ((.prs // []) | any(.n == $n)))] as $starts
    | [$starts | group_by([.name, (.platform // "" | ascii_downcase)])[] | . as $g
        | [ $g[] | . as $s | ($all | map(select(.name == $s.name and (.platform // "" | ascii_downcase) == ($s.platform // "" | ascii_downcase) and .t >= $s.t and (.result == "live" or .result == "forced" or .result == "failed" or .result == "cancelled"))) | .[0]) as $e
            | select($e != null and ($e.result == "live" or $e.result == "forced")) | {project: $s.name, platform: ($s.platform // "" | ascii_downcase), startedAt: $s.t, liveAt: $e.t} ]
        | .[0] // empty]' "$jf" 2>/dev/null || echo '[]'
}

# prlead_dur <seconds>: "42m", "5.5h", "3.2d". Pure.
prlead_dur() {
  if [ "$1" -lt 3600 ]; then echo "$(( ($1 + 30) / 60 ))m"
  elif [ "$1" -lt 172800 ]; then awk -v s="$1" 'BEGIN { printf "%.1fh\n", s / 3600 }'
  else awk -v s="$1" 'BEGIN { printf "%.1fd\n", s / 86400 }'; fi
}

x_pr_lead_main() {
  local what="" repo="" md=0 n ps pr merged live out
  local usage="Usage: deploys pr-lead '#<n>'|<owner/name>#<n> [--repo <owner/name>] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die_usage "--repo takes owner/name"; shift ;;
      --markdown|--md) md=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$what" ] || die_usage "$usage"; what="$1" ;;
    esac
    shift
  done
  case "$what" in
    \#*) n="${what#\#}" ;;
    */*\#*) repo="${what%%#*}"; n="${what##*#}"; [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die_usage "$usage" ;;
    [0-9]*) n="$what" ;;
    *) die_usage "$usage" ;;
  esac
  [[ "$n" =~ ^[0-9]+$ ]] || die_usage "A pull request is #<number>, like '#42'."
  ps="$("$SELF" list --json 2>/dev/null | jq -c 'if type == "array" then map(select((.repo // "") | test("^[^/]+/[^/]+$")) | {platform:(.platform | ascii_downcase), name, repo}) else [] end' 2>/dev/null)" || ps=""
  [ -n "$ps" ] || ps="[]"
  if [ -z "$repo" ]; then
    [ "$(jq -r 'map(.repo | ascii_downcase) | unique | length' <<<"$ps")" = 1 ] || die_usage "Pull request #$n: which repo? Give --repo owner/name or owner/name#$n."
    repo="$(jq -r '.[0].repo' <<<"$ps")"
  fi
  command -v gh >/dev/null 2>&1 || die "gh is missing: GitHub cannot be asked (brew install gh, then gh auth login)."
  pr="$(gh api --cache 5m "repos/$repo/pulls/$n" --jq '{title: ((.title // "") | gsub("[\\x00-\\x1f]"; " ") | .[0:160]), state, createdAt: .created_at, mergedAt: .merged_at, author: .user.login}' 2>/dev/null)" || pr=""
  jq -e 'type == "object"' <<<"$pr" >/dev/null 2>&1 || die "GitHub did not answer for $repo#$n."
  live="$(prlead_live "$repo" "$n")"
  # The journal names a platform by its label ("Vercel", "Cloudflare Pages"), the list by its id: both are matched.
  local labels='{}' q
  for q in $(jq -r '[.[].platform // empty] | unique[]' <<<"$ps"); do
    labels="$(jq -c --arg k "$q" --arg l "$(meta_str "$q" label 2>/dev/null || true)" '. + {($k): ($l | ascii_downcase)}' <<<"$labels")"
  done
  out="$(jq -c --arg r "$repo" --arg n "$n" --argjson ps "$ps" --argjson live "$live" --argjson labels "$labels" '
    def t: (. // "" | try fromdateiso8601 catch null);
    (.createdAt | t) as $o | (.mergedAt | t) as $m
    | {repo: $r, number: $n, title, author, opened: $o, merged: $m, mergeWait: (if $o and $m then $m - $o else null end),
       projects: [ $ps[] | select((.repo | ascii_downcase) == ($r | ascii_downcase)) | . as $p
         | ($live | map(select(.project == $p.name and (.platform == ($p.platform | ascii_downcase) or .platform == ($labels[$p.platform] // "")))) | .[0]) as $l
         | {project: $p.name, platform: $p.platform, liveAt: ($l.liveAt // null),
            liveWait: (if $l and $m then $l.liveAt - $m else null end)} ]
       | sort_by(.liveAt // 9999999999)}' <<<"$pr")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  local b="  " line p pl at w
  [ "$md" = 1 ] && b="- "
  if [ "$md" = 1 ]; then echo "## $(jq -r '"\(.repo)#\(.number) \(.title)"' <<<"$out")"; echo
  else jq -r '"\(.repo)#\(.number)  \(.title)\(if .author then "  by \(.author)" else "" end)"' <<<"$out"; fi
  echo "${b}opened  $(jq -r '.opened | if . then strftime("%Y-%m-%d %H:%M UTC") else "?" end' <<<"$out")"
  merged="$(jq -r '.merged // ""' <<<"$out")"
  if [ -z "$merged" ]; then echo "${b}not merged yet: nothing of it can be live"; return 0; fi
  w="$(jq -r '.mergeWait // ""' <<<"$out")"
  echo "${b}merged  $(jq -r '.merged | strftime("%Y-%m-%d %H:%M UTC")' <<<"$out")${w:+  ($(prlead_dur "$w") after opening)}"
  while IFS=$'\x1f' read -r p pl at w; do
    [ -n "$p" ] || continue
    if [ -z "$at" ]; then line="${b}live    $p ($pl): not live yet (by the journal)"
    else line="${b}live    $p ($pl) $(jq -rn --argjson t "$at" '$t | strftime("%Y-%m-%d %H:%M UTC")')${w:+  ($(prlead_dur "$w") after the merge)}"; fi
    echo "$line"
  done < <(jq -r '.projects[] | [.project, .platform, (.liveAt // "" | tostring), (.liveWait // "" | tostring)] | join("\u001f")' <<<"$out")
}
