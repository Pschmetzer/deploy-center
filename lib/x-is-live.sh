# shellcheck shell=bash
# lib/x-is-live.sh — `deploys is-live`: is this commit or pull request live yet, and where?
#
#   deploys is-live <commit> [--project <p>]... [--json]
#   deploys is-live '#42' [--repo owner/name | --project <p>] [--json]     a pull request (its merge commit)
#
# Exit 0 when every project that holds it has it live, else 1 (--exit-zero: 0 all the same, what the Mac app reads).
#
# For each project whose repo holds the commit, GitHub's compare of the commit with what is live (`lastSha` of
# `deploys list`) says whether the live deploy contains it. A live one names, from the journal, the first deploy of the
# project after the commit was made ("live since"); one that is not live names the command that would take it live.
# A pull request number needs one repo: --repo, a --project, or projects that all share one repo. Asks gh with
# `--cache 5m`. Reads only; starts nothing. Sourced by deploys; uses SELF, journal_file, die, die_usage, json.
# x-command: is-live | is this commit or pull request live yet, and on which projects (reads only) | deploys is-live <commit>|'#<pr>' [--repo <owner/name>] [--project <p>]... [--exit-zero] [--json]

# islive_compare <repo> <commit> <live sha>: "live <commit date>", "waiting <commit date> <behind by>", "gone" (the
# repo does not hold the commit) or "" (no answer).
islive_compare() {
  local out
  out="$(gh api --cache 5m "repos/$1/compare/$2...$3" 2>&1)" || {
    case "$out" in *"HTTP 404"*|*"No common ancestor"*|*"Not Found"*) echo gone ;; esac
    return 0
  }
  jq -r '(.base_commit.commit.committer.date // .base_commit.commit.author.date // "") as $d
    | if .status == "identical" or .status == "ahead" then "live \($d)"
      elif .status == "behind" or .status == "diverged" then "waiting \($d) \(.behind_by // 0)" else "" end' <<<"$out" 2>/dev/null
}

# islive_since <project> <commit date ISO> [platform id]: the first deploy of the project that went live at or after
# that time, from the journal ("2026-12-10 14:02 UTC"), or nothing. With a platform, only its lines (the journal
# names it by label, "Vercel"; older lines by id): a project of the same name elsewhere does not count.
islive_since() {
  local jf; jf="$(journal_all_file)"; [ -s "$jf" ] || return 0
  jq -rRs --arg n "$1" --arg d "$2" --arg p "${3:-}" --arg l "$( [ -z "${3:-}" ] || meta_str "$3" label 2>/dev/null || true)" '
    def ts: (. // "" | tostring | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null);
    ($d | ts) as $c | [split("\n")[] | fromjson? | select(type == "object" and .name == $n
        and ($p == "" or (((.platform // $p) | ascii_downcase) as $x | $x == ($p | ascii_downcase) or $x == ($l | ascii_downcase)))
        and (.result == "live" or .result == "forced" or .result == "rollback"))
      | (.at | ts) as $t | select($t != null and $c != null and $t >= $c) | $t] | min // empty | strftime("%Y-%m-%d %H:%M UTC")' "$jf" 2>/dev/null
}

x_is_live_main() {
  local what="" repo="" only=() ps sha="" pr="" rows="[]" pl nm r live res st d behind since n
  local zero=0 usage="Usage: deploys is-live <commit>|'#<pr>' [--repo <owner/name>] [--project <p>]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] || die_usage "--repo takes owner/name"; shift ;;
      --project|-p) [ -n "${2:-}" ] || die_usage "--project takes a project name"; only+=("$2"); shift ;;
      --pr) [ -n "${2:-}" ] || die_usage "--pr takes a number"; what="#$2"; shift ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$what" ] || die_usage "$usage"; what="$1" ;;
    esac
    shift
  done
  [ -n "$what" ] || die_usage "$usage"
  case "$what" in
    \#*) pr="${what#\#}"; [[ "$pr" =~ ^[0-9]+$ ]] || die_usage "A pull request is #<number>, like '#42'." ;;
    *) [[ "$what" =~ ^[0-9a-fA-F]{7,40}$ ]] || die_usage "Not a commit (7 to 40 hex characters) or a pull request ('#42'): $what"
       sha="$(printf '%s' "$what" | tr '[:upper:]' '[:lower:]')" ;;
  esac
  command -v gh >/dev/null 2>&1 || die "gh is missing: GitHub cannot be asked (brew install gh, then gh auth login)."
  # A list that could not be read (network, expired login) is not "no project": said apart, with what list said.
  local raw err why lrc=0
  err="$(mktemp)"; raw="$("$SELF" list --json 2>"$err")" || lrc=$?
  why="$(grep '^Error' "$err" | tail -n 1 | sed 's/^Error: //' | cut -c1-200)" || why=""; rm -f "$err"
  jq -e 'type == "array"' <<<"${raw:-x}" >/dev/null 2>&1 || lrc=1
  ps="$(jq -c 'if type == "array" then map(select((.repo // "") | test("^[^/]+/[^/]+$")) | {platform:(.platform | ascii_downcase), name, repo, lastSha:(.lastSha // null), rollout:(.rollout // null)}) else [] end' <<<"$raw" 2>/dev/null)" || ps=""
  [ -n "$ps" ] || ps="[]"
  if [ "${#only[@]}" -gt 0 ]; then
    ps="$(jq -c --argjson o "$(printf '%s\n' "${only[@]}" | jq -R . | jq -sc .)" \
      'map(select(.name as $n | "\(.platform):\(.name)" as $q | $o | index($n) != null or index($q) != null))' <<<"$ps")"
  fi
  [ -z "$repo" ] || ps="$(jq -c --arg r "$repo" 'map(select((.repo | ascii_downcase) == ($r | ascii_downcase)))' <<<"$ps")"
  if [ "$lrc" != 0 ]; then
    [ "$(jq length <<<"$ps")" != 0 ] || die "Could not read the projects (deploys list)${why:+: $why}. Check: deploys doctor"
    echo "Not all projects could be read (deploys list)${why:+: $why}. One may be missing here. Check: deploys doctor" >&2
    x_partial
  fi
  [ "$(jq length <<<"$ps")" != 0 ] || die "No project with a GitHub repo to look at$( [ -z "$repo" ] || echo " in $repo")."
  if [ -n "$pr" ]; then
    n="$(jq -r 'map(.repo | ascii_downcase) | unique | length' <<<"$ps")"
    [ "$n" = 1 ] || die_usage "Pull request #$pr: which repo? The projects use $n repos: give --repo owner/name or --project."
    r="$(jq -r '.[0].repo' <<<"$ps")"
    res="$(gh api --cache 5m "repos/$r/pulls/$pr" --jq '"\(.merged) \(.merge_commit_sha // "")"' 2>/dev/null)" || die "GitHub did not answer for $r#$pr."
    case "$res" in
      "true "?*) sha="${res#true }" ;;
      *) if [ "${json:-0}" = 1 ]; then jq -nc --arg r "$r" --arg p "$pr" '{commit:null, repo:$r, pr:$p, merged:false, projects:[]}'
         else echo "$r#$pr is not merged: nothing of it can be live."; fi
         [ "$zero" = 1 ] && return 0; return 1 ;;
    esac
  fi
  while IFS=$'\t' read -r pl nm r live; do
    [ -n "$nm" ] || continue
    if [ -z "$live" ] || [ "$live" = null ]; then st="unknown"; d=""; behind=""
    else
      res="$(islive_compare "$r" "$sha" "$live")"
      st="${res%% *}"; d=""; behind=""
      case "$st" in
        live) d="${res#live }" ;;
        waiting) res="${res#waiting }"; d="${res%% *}"; behind="${res##* }" ;;
        gone) continue ;;   # another repo's commit
        *) st="unknown" ;;
      esac
    fi
    since=""; [ "$st" != live ] || since="$(islive_since "$nm" "$d" "$pl")"
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg r "$r" --arg s "$st" --arg d "$d" --arg b "$behind" --arg since "$since" --arg l "$live" \
      --argjson ro "$(jq -c --arg p "$pl" --arg n "$nm" 'first(.[] | select(.platform == $p and .name == $n)) | .rollout' <<<"$ps")" \
      '. + [{project:$n, platform:$p, repo:$r, state:$s, liveSha:(if $l == "" or $l == "null" then null else $l end),
             committedAt:(if $d == "" then null else $d end), behindBy:(if $b == "" then null else ($b | tonumber) end),
             liveSince:(if $since == "" then null else $since end)} + ($ro | if . then {rollout:.} else {} end)]' <<<"$rows")"
  done < <(jq -r '.[] | [.platform, .name, .repo, (.lastSha // "")] | @tsv' <<<"$ps")
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg s "$sha" --arg p "$pr" '{commit:$s, pr:(if $p == "" then null else $p end), projects:.}' <<<"$rows"
  else
    if [ "$(jq length <<<"$rows")" = 0 ]; then echo "No project's repo holds ${what}."; [ "$zero" = 1 ]; return; fi
    echo "${pr:+#$pr, }commit ${sha:0:7}:"
    jq -r '.[] | "  \(.project) (\(.platform))  " + (if .state == "live" then "LIVE\(if .liveSince then " since \(.liveSince)" else "" end)"
      elif .state == "waiting" then "not live yet — waits: deploys deploy \(.platform):\(.project)"
      else "unknown (no live commit known, or GitHub did not answer)" end)
      + (.rollout | if . then " — a rolling release runs: Rollout \(.percent) %\(if .stage then ", stage \(.stage)/\(.stages)" else "" end)\(if .paused then ", paused" else "" end)" else "" end)' <<<"$rows"
  fi
  # exit 0 only when a project holds it and every one that does has it live (the same with --json)
  [ "$zero" = 1 ] || [ "$(jq 'length > 0 and ([.[] | select(.state != "live")] | length) == 0' <<<"$rows")" = true ]
}
