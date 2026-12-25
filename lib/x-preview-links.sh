# shellcheck shell=bash
# lib/x-preview-links.sh — `deploys preview-links`: the preview addresses of every project in one list, to click,
# to paste into a pull request or to send to whoever reviews.
#
#   deploys preview-links [--json]              the newest ready preview of each project, with its address
#   deploys preview-links --pr 42               the previews of that pull request, across every project of its repo
#   deploys preview-links --pr owner/name#42    the same when the projects have several repos (or --repo owner/name):
#                                               a number is only unique within one repo, so it asks which
#   deploys preview-links --branch feature-x    the same for a branch
#   deploys preview-links --all                 every preview each host keeps per pull request, not only the newest
#   deploys preview-links --markdown            as a Markdown list, ready to paste into a pull request
#   deploys preview-links --project web ...     only these projects (a name, or <platform>:<name>)
#
# It asks each project whose host has previews (Vercel, Netlify, Cloudflare Pages, Firebase preview channels, Render) with
# `deploys <platform> previews <project>`, the read the provider contract names (docs/PROVIDERS.md). Only previews
# that are ready are listed unless --pr or --branch asks for one. Reads only; starts nothing. Sourced by deploys;
# uses SELF, probe_par, die, die_usage, json (deploys list names only the platforms that are on). The projects are asked six at a time.
# x-command: preview-links | the preview address of every project in one list (--pr 42: that pull request everywhere; --markdown to paste) | deploys preview-links [--pr <n>|<owner/name>#<n>|--branch <b>] [--repo <owner/name>] [--all] [--project <p>]... [--markdown] [--json]

# plinks_from <rows: [{platform, name, previews:[{id, pr, branch, url, phase, at}]}]> <pr> <branch> <all 0|1>:
# [{project, platform, repo, pr, branch, url, phase, at}], newest first. Pure.
plinks_from() {
  jq -c --arg pr "$2" --arg br "$3" --arg all "$4" '
    def prnum: if . == null then null else tostring | ltrimstr("#") end;
    def chanpr: if .pr == null and ((.id // "") | test("^pr[0-9]+")) then ((.id | capture("^pr(?<n>[0-9]+)")).n) else (.pr | prnum) end;
    [.[] | .platform as $p | .name as $n | .repo as $r | (.previews // [])
      | map(. + {pr: chanpr} | select(.url != null and .url != ""))
      | map(select(if $pr != "" then .pr == $pr elif $br != "" then .branch == $br else .phase == "ready" end))
      | sort_by(-(.at // 0))
      | (if $all == "1" or $pr != "" or $br != "" then . else .[0:1] end)
      | .[] | {project:$n, platform:$p, repo:$r, pr, branch, url, phase, at}]
    | sort_by(-(.at // 0))' <<<"$1"
}

# plinks_ago <epoch s> <now>: "3h ago" and the like. Pure.
plinks_ago() {
  local d=$(( $2 - $1 ))
  if [ "$1" = 0 ] || [ "$d" -lt 0 ]; then echo ""
  elif [ "$d" -lt 3600 ]; then echo "$(( d / 60 ))m ago"
  elif [ "$d" -lt 172800 ]; then echo "$(( d / 3600 ))h ago"
  else echo "$(( d / 86400 ))d ago"; fi
}

# plinks_print <list> <markdown 0|1> <what>: text or Markdown for people.
plinks_print() {
  local n now; n="$(jq length <<<"$1")"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ "$n" = 0 ]; then echo "No preview $3."; return 0; fi
  if [ "$2" = 1 ]; then
    echo "**Previews** $3:"; echo
    jq -r '.[] | "- **\(.project)** (\(.platform)): \(.url)\(if .pr then " — PR #\(.pr)" elif .branch then " — `\(.branch)`" else "" end)\(if .phase != "ready" then " (\(.phase))" else "" end)"' <<<"$1"
    return 0
  fi
  echo "Previews $3 ($n):"
  local line p pl url pr br ph at ago
  while IFS=$'\x1f' read -r p pl url pr br ph at; do
    ago="$(plinks_ago "${at:-0}" "$now")"
    line="  $p ($pl)"
    [ -z "$pr" ] || line="$line  PR #$pr"
    [ -z "$br" ] || line="$line  $br"
    [ "$ph" = ready ] || line="$line  [$ph]"
    [ -z "$ago" ] || line="$line  $ago"
    printf '%s\n    %s\n' "$line" "$url"
  done < <(jq -r '.[] | [.project, .platform, .url, (.pr // ""), (.branch // ""), (.phase // ""), (.at // 0 | tostring)] | map(tostring) | join("\u001f")' <<<"$1")
}

# plinks_projects [<name>...]: the projects `deploys list` shows, [{platform, name, repo}], only the named ones when
# names are given (a name, or <platform>:<name>).
plinks_projects() {
  local ps
  ps="$("$SELF" list --json 2>/dev/null | jq -c 'if type == "array" then map({platform:(.platform | ascii_downcase), name, repo:(.repo // null)}) else [] end' 2>/dev/null)" || ps=""
  [ -n "$ps" ] || ps="[]"
  if [ "$#" -gt 0 ]; then
    ps="$(jq -c --argjson o "$(printf '%s\n' "$@" | jq -R . | jq -sc .)" \
      'map(select(.name as $n | "\(.platform):\(.name)" as $q | $o | index($n) != null or index($q) != null))' <<<"$ps")"
  fi
  echo "$ps"
}

# plinks_rows <projects JSON>: asks each project on a host with previews, six at a time; [{platform, name, repo, previews:[…]}].
# A project whose answer cannot be read is named on stderr and left out.
plinks_rows() {
  PLINKS_ALL="$1"
  jq -r '.[] | [.platform, .name] | @tsv' <<<"$1" | probe_par 6 plinks_one | jq -sc .
}

# plinks_one <platform\tname>: the row of one project, or nothing; run by probe_par, so six projects at a time (PLINKS_ALL
# from plinks_rows). Asked one after the other, many projects ran into the app's 120 s and showed no result at all.
plinks_one() {
  local pl nm prev
  IFS=$'\t' read -r pl nm <<<"$1"
  [ -n "$pl" ] && [ -n "$nm" ] || return 0
  declare -F "${pl}_cli_previews" >/dev/null || return 0
  prev="$("$SELF" "$pl" previews "$nm" 2>/dev/null)" || prev=""
  jq -e 'type == "array"' <<<"$prev" >/dev/null 2>&1 || { echo "Could not read the previews of $pl:$nm." >&2
    [ -z "${PLINKS_UNREADABLE:-}" ] || echo "$pl:$nm" >>"$PLINKS_UNREADABLE"; return 0; }
  jq -c --arg p "$pl" --arg n "$nm" --argjson all "$PLINKS_ALL" '{platform:$p, name:$n, repo:(first($all[] | select(.platform == $p and .name == $n) | .repo) // null), previews:.}' <<<"$prev"
}

x_preview_links_main() {
  local pr="" br="" repo="" all=0 md=0 only=() ps rows list what usage count=0 PLINKS_UNREADABLE=""
  usage="Usage: deploys preview-links [--pr <n>|<owner/name>#<n> | --branch <b>] [--repo <owner/name>] [--all] [--project <p>]... [--markdown] [--json [--count-unreadable]]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --pr) pr="${2:-}"; case "$pr" in */*\#*) repo="${pr%%#*}"; pr="${pr##*#}" ;; esac; pr="${pr#\#}"
        [[ "$pr" =~ ^[0-9]+$ ]] || die_usage "--pr takes the number of a pull request"; shift ;;
      --repo) repo="${2:-}"; [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die_usage "--repo takes owner/name"; shift ;;
      --branch) br="${2:-}"; case "$br" in ''|-*|*[!A-Za-z0-9._/-]*) die_usage "--branch takes a branch name" ;; esac; shift ;;
      --all) all=1 ;;
      --markdown|--md) md=1 ;;
      --count-unreadable) count=1 ;;
      --project|-p) [ -n "${2:-}" ] || die_usage "--project takes a project name"; only+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  [ -z "$pr" ] || [ -z "$br" ] || die_usage "--pr or --branch, not both"
  ps="$(plinks_projects ${only[@]+"${only[@]}"})"
  if [ -n "$repo" ]; then
    [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die_usage "--repo takes owner/name"
    ps="$(jq -c --arg r "$repo" 'map(select(.repo // "" | ascii_downcase == ($r | ascii_downcase)))' <<<"$ps")"
  fi
  [ "$count" = 0 ] || PLINKS_UNREADABLE="$(mktemp)" || PLINKS_UNREADABLE=""
  rows="$(plinks_rows "$ps")"
  list="$(plinks_from "$rows" "$pr" "$br" "$all")"
  if [ -n "$pr" ] && [ -z "$repo" ] && [ "$(jq 'map(.repo // "" | ascii_downcase) | unique | length' <<<"$list")" -gt 1 ]; then
    die_usage "Pull request #$pr has previews from several repos ($(jq -r 'map(.repo // "a project without a repo") | unique | join(", ")' <<<"$list")): which one? Give --repo owner/name or owner/name#$pr."
  fi
  # --json alone stays the plain list (the MCP server reads it); --count-unreadable wraps it for the app.
  if [ "$count" = 1 ] && [ "${json:-0}" = 1 ]; then
    count=0; [ -z "$PLINKS_UNREADABLE" ] || { count="$(grep -c . "$PLINKS_UNREADABLE")"; rm -f "$PLINKS_UNREADABLE"; }
    jq -c --argjson n "${count:-0}" '{links: ., unreadable: $n}' <<<"$list"; return 0
  fi
  [ -z "$PLINKS_UNREADABLE" ] || rm -f "$PLINKS_UNREADABLE"
  if [ "${json:-0}" = 1 ]; then echo "$list"; return 0; fi
  if [ -n "$pr" ]; then what="of PR #$pr"; elif [ -n "$br" ]; then what="of branch $br"; else what="ready"; fi
  plinks_print "$list" "$md" "$what"
}
