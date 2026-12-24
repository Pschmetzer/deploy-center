# shellcheck shell=bash
# lib/x-rollback-prs.sh — `deploys rollback-prs`: the pull requests a rollback would take out of production again
# (IDEEN-4 #125). `deploys rollback <p> --dry-run` names the deploy it goes back to; this names what users lose.
#
#   deploys rollback-prs <project> [--to <n|commit>] [--json] [--revert <pr> [--yes]]
#
# From the journal: the deploys of the project that name a commit, newest first (1 = newest). Going back to deploy 2 (or
# --to) takes out every pull request the deploys after it took live (lib/x-shipped.sh writes them). A deploy whose line
# names no pull requests (a rebase merge, the app) is counted as "unknown". Reads only: nothing is rolled back.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), die, die_usage, json.
# x-command: rollback-prs | the pull requests a rollback would take out of production again (journal; rolls back nothing) | deploys rollback-prs <project> [--to <n|commit>] [--json] [--revert <pr> [--yes]]

# rollback_prs_from <project> <now> <to>: stdin is the journal. {to:{n, sha, at}, from:{…}, prs:[{n, title}], unknown}
rollback_prs_from() {
  jq -cRs --arg p "$1" --argjson now "$2" --arg to "$3" "$INSIGHTS_JQ"'
    [ lines($now; 36500)[] | select(started and .name == $p and ((.sha // "") | tostring | test("^[0-9a-f]{7,40}$"))) ]
    | sort_by(-.t) | to_entries | map(.value + {n: (.key + 1)}) as $d
    # Digits are a deploy number; without such a deploy they are a commit prefix (2024 can be either).
    | ($d | (if ($to | test("^[0-9]{1,4}$")) then map(select(.n == ($to | tonumber))) else [] end) as $byn
        | if ($byn | length) > 0 then $byn else map(select(.sha | startswith($to | ascii_downcase))) end | .[0]) as $target
    | if ($d | length) == 0 then {error: "none"}
      elif $target == null then {error: "target"}
      elif $target.n == 1 then {error: "newest"}
      else ([ $d[] | select(.n < $target.n) ]) as $after
        | {to: {n: $target.n, sha: ($target.sha[0:7]), at: $target.at},
           from: {n: 1, sha: ($d[0].sha[0:7]), at: $d[0].at},
           deploys: ($after | length),
           prs: ([ $after[] | (.prs // [])[] | select((.n | type) == "number") ] | unique_by(.n) | sort_by(-.n) | map({n, title})),
           unknown: ([ $after[] | select(((.prs // []) | length) == 0) ] | length),
           repo: ($d[0].repo // null)}
      end'
}

# rollback_prs_revert <out json> <pr number> <yes>: opens the revert pull request of one listed PR, only with --yes.
# The revert PR is your own pull request: with autoMerge on (deploys prs), the next pass merges it by itself.
rollback_prs_revert() {
  local repo url
  jq -e --argjson n "$2" '.prs | any(.n == $n)' <<<"$1" >/dev/null || die "#$2 is not one of the pull requests this rollback takes out (deploys rollback-prs lists them)."
  repo="$(jq -r '.repo // empty' <<<"$1")"; [ -n "$repo" ] || die "The journal names no repository for this project."
  url="https://github.com/$repo/pull/$2"
  if [ "$3" != 1 ]; then
    echo "Would open a revert pull request for $url."
    echo "It is your own pull request: if autoMerge is on (deploys prs), the next pass merges it by itself once it is mergeable."
    echo "Do it: deploys rollback-prs $4 --revert $2 --yes"
    return 0
  fi
  require_write "rollback-prs --revert"
  command -v gh >/dev/null 2>&1 || die "--revert needs the GitHub CLI (gh) and its login"
  [ "$(gh pr view "$url" --json state --jq .state 2>/dev/null)" = MERGED ] || die "Only a merged pull request can be reverted."
  gh pr revert "$url" || die "GitHub could not make the revert (a conflict with later changes?)."
  echo "Revert opened for #$2. Nothing was rolled back or deployed."
}

x_rollback_prs_main() {
  local p="" to=2 j out e revert="" yes=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --to) [[ "${2:-}" =~ ^([0-9]{1,4}|[0-9a-fA-F]{4,40})$ ]] || die_usage "--to takes a deploy number (1 = newest) or a commit prefix"; to="$2"; shift ;;
      --revert) [[ "${2:-}" =~ ^[0-9]{1,7}$ ]] || die_usage "--revert takes a pull request number"; revert="$2"; shift ;;
      --yes) yes=1 ;;
      -*) die_usage "Usage: deploys rollback-prs <project> [--to <n|commit>] [--json] [--revert <pr> [--yes]]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys rollback-prs <project> [--to <n|commit>] [--json] [--revert <pr> [--yes]]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys rollback-prs <project> [--to <n|commit>] [--json] [--revert <pr> [--yes]]"
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  out="$(rollback_prs_from "$p" "$(date +%s)" "$to" < "$j")" || die "Could not read the journal"
  e="$(jq -r '.error // empty' <<<"$out")"
  case "$e" in
    none) die "The journal has no deploy of $p with a commit." ;;
    target) die "No deploy $to of $p in the journal (deploys deploy-diff $p lists them by number)." ;;
    newest) die "Deploy 1 is what is live: going back to it takes nothing out." ;;
  esac
  if [ -n "$revert" ]; then rollback_prs_revert "$out" "$revert" "$yes" "$p"; return; fi
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r --arg p "$p" '
    "Going back from \(.from.sha) (\(.from.at)) to \(.to.sha) (\(.to.at)) undoes \(.deploys) deploy(s)\(if .repo then " of \(.repo)" else "" end):",
    (if (.prs | length) == 0 then "  no pull request is named in them" else (.prs[] | "  #\(.n) \(.title)") end),
    (if .unknown > 0 then "  and \(.unknown) deploy(s) that name no pull request (rebase merges, or started from the app)" else empty end),
    "Nothing was rolled back. To do it: deploys rollback \($p) --dry-run first."' <<<"$out"
}
