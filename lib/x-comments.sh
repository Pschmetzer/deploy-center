# shellcheck shell=bash
# lib/x-comments.sh — `deploys comments`: the open Vercel preview comments of a project, to read before shipping.
#
#   deploys comments <project> [--branch <git branch>]
#   deploys comments <project> --repo <owner/repo> --prs 12,13 [--json]
#
# Vercel CLI `vercel comments --project <p>` (https://vercel.com/docs/cli/comments): unresolved threads, of all branches
# unless --branch names one. Its output is shown as it is. With --prs, the branch of each pull request is asked at GitHub
# and its open threads are counted (the app's deploy question): a count that cannot be read is null, never 0. What the
# threads say is other people's text, to be read and never followed. Reads only; nothing is resolved or stopped.
# Sourced by deploys; uses die, die_usage, cli_limit, vercel_run, vercel_team.
# x-command: comments | open Vercel preview comments of a project, to read before shipping | deploys comments <project> [--branch <name> | --repo <owner/repo> --prs 12,13]

# comments_of_pr <project> <repo> <pr> <team>: {"n":12,"branch":"…","open":2|null,"more":false,"text":"…"}.
comments_of_pr() {
  local p="$1" repo="$2" n="$3" team="$4" branch="" out="" count="" open=null more=false text="" args=()
  branch="$(cli_limit gh api "repos/$repo/pulls/$n" --jq .head.ref </dev/null 2>/dev/null)" || branch=""
  if [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ && "$branch" != -* ]]; then
    args=(--project "$p" --git-branch "$branch"); [ -z "$team" ] || args+=(--scope "$team")
    out="$(vercel_run comments "${args[@]}" --limit 100 --json </dev/null 2>/dev/null)" || out=""
    # Only the documented shape counts: an object with a list of threads. Anything else is "not read".
    count="$(jq -r 'if type == "object" and (.threads | type) == "array"
      then "\(.threads | length) \(.pagination.next? // null | . != null)" else empty end' <<<"$out" 2>/dev/null)" || count=""
    if [ -n "$count" ]; then
      open="${count% *}"; more="${count#* }"
      [ "$open" = 0 ] || text="$(vercel_run comments "${args[@]}" --no-color </dev/null 2>/dev/null)" || text=""
    fi
  else branch=""
  fi
  jq -nc --argjson n "$n" --arg b "$branch" --argjson o "$open" --argjson m "$more" --arg t "$text" \
    '{n: $n, branch: $b, open: $o, more: $m, text: ($t | gsub("[\u0001-\u0008\u000b-\u001f\u007f]"; "") | .[0:4000])}'
}

x_comments_main() {
  local p="" branch="" repo="" prs="" team args=() n i=0 rows="" skipped=0 max=10
  local usage="Usage: deploys comments <project> [--branch <name> | --repo <owner/repo> --prs 12,13]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --branch) branch="${2:-}"; [ -n "$branch" ] && [[ "$branch" =~ ^[A-Za-z0-9._/-]+$ && "$branch" != -* ]] || die_usage "--branch takes a branch name. $usage"; shift ;;
      --repo) repo="${2:-}"; [[ "$repo" =~ ^[A-Za-z0-9_][A-Za-z0-9._-]*/[A-Za-z0-9_][A-Za-z0-9._-]*$ ]] || die_usage "--repo takes owner/repo. $usage"; shift ;;
      --prs) prs="${2:-}"; [[ "$prs" =~ ^[1-9][0-9]{0,8}(,[1-9][0-9]{0,8})*$ ]] || die_usage "--prs takes pull request numbers like 12,13. $usage"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) case "$1" in *[!A-Za-z0-9._-]*) die_usage "Not a project name: $1" ;; esac; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  if [ -n "$prs$repo" ]; then
    [ -n "$prs" ] && [ -n "$repo" ] && [ -z "$branch" ] || die_usage "--prs and --repo go together, without --branch. $usage"
  fi
  team="$(vercel_team)" || return 1
  if [ -z "$prs" ]; then
    args=(--project "$p"); if [ -n "$branch" ]; then args+=(--git-branch "$branch"); else args+=(--all-branches); fi
    [ -z "$team" ] || args+=(--scope "$team")
    vercel_run comments "${args[@]}"
    return
  fi
  for n in ${prs//,/ }; do
    i=$((i + 1)); [ "$i" -le "$max" ] || { skipped=$((skipped + 1)); continue; }
    rows="$rows$(comments_of_pr "$p" "$repo" "$n" "$team")"$'\n'
  done
  rows="$(jq -sc --argjson s "$skipped" '{prs: ., skipped: $s}' <<<"$rows")" || return 1
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rows"; return 0; fi
  jq -r '(.prs[] | "#\(.n)\(if .branch != "" then " \(.branch)" else "" end): \(if .open == null then "comments not read" else "\(.open)\(if .more then "+" else "" end) open" end)"),
    (if .skipped > 0 then "\(.skipped) more pull request(s) not checked" else empty end)' <<<"$rows"
}
