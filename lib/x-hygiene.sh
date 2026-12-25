# shellcheck shell=bash
# lib/x-hygiene.sh — `deploys hygiene`: one score for what needs tidying, gathered from the commands that know it:
#   projects  project-hygiene: no deploy for 90 days, no owner, no approval rule, failing for days (offline)
#   keys      keys review: the access review is due, or a key is older than 90 days (offline)
#   branches  branch-protection: the default branch of a project's repo is not protected (--online: asks GitHub)
#   previews  stale-previews --days 30: previews of merged or closed pull requests, or untouched for 30 days (--online)
# The score is the share of the looked-at sections without a finding (100: all tidy). The iPhone app's hygiene report
# has the same sections. Reads only; nothing is changed or deleted.
#
#   deploys hygiene [--online] [--min-score <n>] [--json]     exit 1 below --min-score; else 0
#
# Sourced by deploys; uses SELF, die_usage, json.
# x-command: hygiene | one score for what needs tidying: projects (no deploy, no owner, no approval rule, failing), keys due, unprotected branches and old previews (--online) | deploys hygiene [--online] [--min-score <n>] [--json]

# hygiene_from <projects JSON|""> <keys JSON|""> <branches JSON|""> <previews JSON|"">: {score, sections:[{id, findings, items, looked}]}.
hygiene_from() {
  jq -nc --arg p "$1" --arg k "$2" --arg b "$3" --arg v "$4" '
    def parse: if . == "" then null else (try fromjson catch null) end;
    ($p | parse) as $p | ($k | parse) as $k | ($b | parse) as $b | ($v | parse) as $v
    | [ {id:"projects", looked:($p != null),
         items:(if $p then [$p.projects[]? | select((.findings | length) > 0) | "\(.name): \([.findings[].id] | join(", "))"] else [] end)},
        {id:"keys", looked:($k != null),
         items:(if $k then ((if $k.due then ["the access review is due (deploys keys review)"] else [] end)
           + [($k.old // [])[] | "\(.) key older than \($k.maxAge // 90) days" ]) else [] end)},
        {id:"branches", looked:($b != null),
         items:(if $b then [$b.repos[]? | select(.state == "unprotected") | "\(.repo): \(.branch // "default branch") not protected"] else [] end)},
        {id:"previews", looked:($v != null),
         items:(if $v then [$v[]? | select(.why != "unknown") | "\(.project): \(if .why == "merged" or .why == "closed" then "PR #\(.pr) \(.why)" else "untouched for 30 days" end)"] else [] end)} ]
    | map(. + {findings:(.items | length)}) as $s
    | ($s | map(select(.looked))) as $l
    | {score:(if ($l | length) == 0 then null else (($l | map(select(.findings == 0)) | length) * 100 / ($l | length) | floor) end), sections:$s}'
}

x_hygiene_main() {
  local online="" min="" p k b="" v="" r usage="Usage: deploys hygiene [--online] [--min-score <n>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --online) online=1 ;;
      --min-score) min="${2:-}"; [[ "$min" =~ ^[0-9]+$ ]] && [ "$min" -le 100 ] || die_usage "--min-score takes 0 to 100"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  p="$("$SELF" project-hygiene --json </dev/null 2>/dev/null)" || p=""
  k="$("$SELF" keys review --json --exit-zero </dev/null 2>/dev/null)" || k=""
  if [ -n "$online" ]; then
    # A platform it could not read: its repos are missing, so the section was not looked at.
    local err; err="$(mktemp)"
    b="$("$SELF" branch-protection --json --exit-zero </dev/null 2>"$err")" || b=""
    if grep '^Error: could not read' "$err" >&2; then b=""; fi
    rm -f "$err"
    v="$("$SELF" stale-previews --days 30 --json </dev/null 2>/dev/null)" || v=""
  fi
  r="$(hygiene_from "$p" "$k" "$b" "$v")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
  else
    jq -r --arg online "$online" '(if .score == null then "Hygiene: no score (no section could be looked at)" else "Hygiene: score \(.score) (the share of tidy sections)" end),
      (.sections[] | if .looked | not then "  \(.id): not looked at\(if .id == "branches" or .id == "previews" then " (--online asks GitHub and the hosts)" else "" end)"
        elif .findings == 0 then "  \(.id): tidy" else "  \(.id): \(.findings)", (.items[0:10][] | "    " + .), (if .findings > 10 then "    …" else empty end) end),
      "Reads only: nothing was changed."' <<<"$r"
  fi
  [ -z "$min" ] || jq -e --argjson m "$min" '.score != null and .score >= $m' <<<"$r" >/dev/null || return 1
}
