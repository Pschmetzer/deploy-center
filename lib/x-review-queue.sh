# shellcheck shell=bash
# lib/x-review-queue.sh — `deploys review-queue`: the open pull requests of your projects' repos that have a ready
# preview, newest first, each with the address of every preview it has, so whoever reviews clicks through.
#
#   deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]
#
# The open pull requests come from gh (`repos/<repo>/pulls?state=open`, cached 5 minutes) for each project whose repo
# is on GitHub; the previews from the hosts that have them (lib/x-preview-links.sh). --all lists open pull requests
# without a ready preview too ("no preview yet"); --no-drafts leaves drafts out. Reads only. Sourced by deploys; uses
# SELF, die_usage, json, githost_of, plinks_projects, plinks_rows, plinks_ago.
# x-command: review-queue | open pull requests with a ready preview, newest first, each with its preview addresses | deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]

# rq_open_prs <owner/repo>: [{number, title, author, draft, updatedAt, url}] of its open pull requests; [] for
# a repo that is not on GitHub. Returns 1 (with []) when it cannot be asked (no gh, no answer).
rq_open_prs() {
  local out
  [ "$(githost_of "$1" 2>/dev/null || echo github)" = github ] || { echo '[]'; return 0; }
  command -v gh >/dev/null 2>&1 || { echo '[]'; return 1; }
  # Every page: newest first, so an older pull request with a ready preview is past the first hundred.
  out="$(gh api --paginate --cache 5m "repos/$1/pulls?state=open&per_page=100" 2>/dev/null)" || { echo '[]'; return 1; }
  out="$(jq -cs 'map(if type == "array" then .[] else empty end)' <<<"$out" 2>/dev/null)" || out=""
  [ -n "$out" ] || { echo '[]'; return 1; }
  jq -c 'if type == "array" then map({number: (.number | tostring), title: ((.title // "") | gsub("[\\x00-\\x1f]"; " ") | .[0:120]),
      author: (.user.login // null), draft: (.draft == true), updatedAt: (.updated_at // null), url: (.html_url // null)}) else [] end' <<<"$out" 2>/dev/null || echo '[]'
}

# rq_from <rows with previews and prs: [{platform, name, repo, previews:[…], prs:[…]}]> <all 0|1> <drafts 0|1>:
# [{repo, number, title, author, draft, updatedAt, url, previews:[{project, platform, url}]}], newest first. Pure.
rq_from() {
  jq -c --arg all "$2" --arg drafts "$3" '
    def ts: (. // "" | try fromdateiso8601 catch 0);
    [ .[] | select(.repo != null and .repo != "") ] as $rows
    | [ $rows[] | .repo as $r | (.prs // [])[] | . + {repo: $r} ] | unique_by([(.repo | ascii_downcase), .number]) as $prs
    | [ $prs[] | . as $pr
        | [ $rows[] | select((.repo | ascii_downcase) == ($pr.repo | ascii_downcase)) | .platform as $p | .name as $n
            | (.previews // [])[] | select(((.pr // "") | tostring) == $pr.number and .phase == "ready" and (.url // "") != "")
            | {project: $n, platform: $p, url, at} ]
        | group_by([.platform, .project]) | map(max_by(.at // 0) | del(.at)) as $pv
        | select($all == "1" or ($pv | length) > 0)
        | select($drafts == "1" or ($pr.draft | not))
        | $pr + {previews: $pv} ]
    | sort_by(-(.updatedAt | ts))' <<<"$1"
}

rq_print() {
  local n md="$2"; n="$(jq length <<<"$1")"
  if [ "$n" = 0 ]; then echo "Nothing to review: no open pull request has a ready preview."; return 0; fi
  if [ "$md" = 1 ]; then
    echo "**Review queue** ($n):"; echo
    jq -r '.[] | "- [\(.repo)#\(.number)](\(.url // "")) \(.title)\(if .draft then " (draft)" else "" end)\(if .author then " — @\(.author)" else "" end)",
      (if (.previews | length) == 0 then "  - no preview yet" else (.previews[] | "  - \(.project): \(.url)") end)' <<<"$1"
    return 0
  fi
  echo "Review queue ($n):"
  jq -r '.[] | "  \(.repo)#\(.number)  \(.title)\(if .draft then "  [draft]" else "" end)\(if .author then "  by \(.author)" else "" end)",
    (if (.previews | length) == 0 then "    no preview yet" else (.previews[] | "    \(.project) (\(.platform))  \(.url)") end)' <<<"$1"
}

x_review_queue_main() {
  local unread="" all=0 drafts=1 md=0 only=() rows i n repo prs cache_r="" cache_p=() k r found list lr
  local usage="Usage: deploys review-queue [--all] [--no-drafts] [--project <p>]... [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --no-drafts) drafts=0 ;;
      --markdown|--md) md=1 ;;
      --project|-p) [ -n "${2:-}" ] || die_usage "--project takes a project name"; only+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  rows="$(plinks_rows "$(plinks_projects ${only[@]+"${only[@]}"})")"
  # The open pull requests, asked once per repo.
  n="$(jq length <<<"$rows")"; i=0
  while [ "$i" -lt "$n" ]; do
    repo="$(jq -r --argjson i "$i" '.[$i].repo // ""' <<<"$rows")"
    if [ -n "$repo" ]; then
      found=""; k=0
      lr="$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')"   # Acme/Web and acme/web are one repo, asked once
      for r in $cache_r; do [ "$r" = "$lr" ] && { found="${cache_p[$k]}"; break; }; k=$((k + 1)); done
      if [ -n "$found" ]; then prs="$found"
      else
        prs="$(rq_open_prs "$repo")" || unread="$unread$repo "
        cache_r="$cache_r $lr"; cache_p+=("$prs")
      fi
      rows="$(jq -c --argjson i "$i" --argjson p "$prs" '.[$i].prs = $p' <<<"$rows")"
    fi
    i=$((i + 1))
  done
  list="$(rq_from "$rows" "$all" "$drafts")"
  if [ "${json:-0}" = 1 ]; then echo "$list"
  elif [ -z "$unread" ] || [ "$(jq length <<<"$list")" != 0 ]; then rq_print "$list" "$md"; fi
  [ -z "$unread" ] || { echo "Not readable: ${unread% } (gh did not answer; this is not an empty queue)." >&2; return 1; }
}
