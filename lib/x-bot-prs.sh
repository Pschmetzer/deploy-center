# shellcheck shell=bash
# lib/x-bot-prs.sh — `deploys bot-prs`: the open Dependabot and Renovate pull requests of each project's repo.
#
#   deploys bot-prs [--stale 30] [--json]
#
# For every project with a GitHub repo (`deploys list`), the open pull requests are read once with gh; those opened
# by a bot account (Dependabot, Renovate and other [bot] users) are kept, and for each the checks of its head commit
# (check runs) are summed up: green (all passed or skipped), failing, pending, or none. Per repo, the oldest first;
# a pull request open longer than --stale days counts as stale. A repo whose pull requests cannot be read is listed.
# Nothing is merged or closed: the green ones are the cheap wins to merge in GitHub. Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: bot-prs | open Dependabot and Renovate pull requests per repo: age, checks green or failing, stale | deploys bot-prs [--stale 30] [--json]

# bp_ci <conclusions and statuses, one per line>: green, failing, pending or none. Pure.
bp_ci() {
  awk 'NF { n++; s = tolower($0)
        if (s ~ /^(failure|cancelled|timed_out|action_required|startup_failure|stale|error)$/) f = 1
        else if (s !~ /^(success|skipped|neutral)$/) p = 1 }
       END { print (n == 0 ? "none" : f ? "failing" : p ? "pending" : "green") }' <<<"$1"
}

# bp_from <rows: [{repo, projects, prs: [{number, title, bot, created, draft, url, ci}]|null}]> <now> <stale days>: the report. Pure.
bp_from() {
  jq -c --argjson now "$2" --argjson stale "$3" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    [ .[] | select(.prs != null and (.prs | length) > 0)
      | {repo, projects,
         prs: ([.prs[] | . + {ageDays: (if (.created | t) then ((($now - (.created | t)) / 86400) | floor) else null end)}
                | . + {stale: ((.ageDays // 0) > $stale)}] | sort_by(-(.ageDays // 0), .number))}
      | . + {open: (.prs | length), green: ([.prs[] | select(.ci == "green" and (.draft | not))] | length),
             failing: ([.prs[] | select(.ci == "failing")] | length), stale: ([.prs[] | select(.stale)] | length),
             oldestDays: ([.prs[].ageDays | select(. != null)] | max)} ] as $repos
    | {staleDays: $stale,
       repos: ($repos | sort_by(-.open, .repo)),
       open: ([$repos[].open] | add // 0), green: ([$repos[].green] | add // 0),
       failing: ([$repos[].failing] | add // 0), stale: ([$repos[].stale] | add // 0),
       unreadable: [.[] | select(.prs == null and (.repo // "") != "") | .repo],
       noRepo: ([.[] | select((.repo // "") == "")] | length)}' <<<"$1"
}

bp_print() {
  if [ "$(jq .open <<<"$1")" = 0 ]; then
    echo "No open Dependabot or Renovate pull request in the projects' repos."
  else
    jq -r '
      def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
      "Open bot pull requests: \(.open)" + ([(if .green > 0 then "\(.green) green" else empty end), (if .failing > 0 then "\(.failing) failing" else empty end), (if .stale > 0 then "\(.stale) older than \(.staleDays) days" else empty end)] | if length > 0 then " (" + join(", ") + ")" else "" end),
      (.repos[] | "", "  \(.repo)  \(.open | n("pull request"))\(if .oldestDays != null then ", oldest \(.oldestDays | n("day"))" else "" end)  (\(.projects | join(", ")))",
        (.prs[] | "    #\(.number)  \(if .ageDays != null then "\(.ageDays)d" else "?" end)  \(.ci)\(if .draft then " draft" else "" end)\(if .stale then " STALE" else "" end)  \(.title)  [\(.bot | sub("\\[bot\\]$"; ""))]"))' <<<"$1"
  fi
  jq -r 'if (.unreadable | length) > 0 then "Not readable (no access): \(.unreadable | join(", "))" else empty end' <<<"$1"
  [ "$(jq .green <<<"$1")" = 0 ] || echo "The green ones pass their checks: merge them in GitHub (gh pr merge <n> --repo <repo>). Nothing was changed here."
}

x_bot_prs_main() {
  local stale=30 all repos rows="[]" r ps list prs n sha ci now out usage="Usage: deploys bot-prs [--stale 30] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --stale) stale="${2:-}"; [[ "$stale" =~ ^[0-9]+$ ]] || die_usage "--stale takes a number of days"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  repos="$(jq -c 'def gh: (.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$");
    [(map(select(gh)) | group_by(.repo)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}),
     (.[] | select(gh | not) | {repo: "", projects: ["\(.platform):\(.name)"]})]' <<<"$all")"
  if jq -e 'any(.[]; .repo != "")' <<<"$repos" >/dev/null && ! command -v gh >/dev/null 2>&1; then
    die "deploys bot-prs reads the pull requests with gh: install it and run gh auth login"
  fi
  while IFS=$'\x1f' read -r r ps; do
    prs="null"
    if [ -n "$r" ]; then
      # Every page: a Renovate backlog runs past 100 open pull requests.
      list="$(gh api --paginate "repos/$r/pulls?state=open&per_page=100" --jq '.[] | select(.user.type == "Bot" or (.user.login // "" | test("\\[bot\\]$|^dependabot|^renovate"; "i")))
          | {number, title: (.title // "" | .[0:200]), bot: .user.login, created: .created_at, draft: (.draft // false), url: .html_url, sha: .head.sha}' 2>/dev/null | jq -cs .)" || list=""
      if jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1; then
        prs="[]"
        while IFS=$'\x1f' read -r n sha; do
          [ -n "$n" ] || continue
          ci=none
          if [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]]; then
            # Check runs and commit statuses (a host's preview build reports through the status API).
            local runs stat read=1
            runs="$(gh api --paginate "repos/$r/commits/$sha/check-runs?per_page=100" --jq '.check_runs[] | (.conclusion // .status // "pending")' 2>/dev/null)" || read=""
            stat="$(gh api --paginate "repos/$r/commits/$sha/status?per_page=100" --jq '.statuses[]?.state' 2>/dev/null)" || read=""
            ci="$(bp_ci "$runs"$'\n'"$stat")"
            # Half an answer is not "green": only a failure that was read still counts.
            [ -n "$read" ] || [ "$ci" = failing ] || ci=unknown
          fi
          prs="$(jq -c --argjson n "$n" --arg ci "$ci" --argjson l "$list" '. + [$l[] | select(.number == $n) | del(.sha) + {ci: $ci}]' <<<"$prs")"
        done < <(jq -r '.[] | [(.number | tostring), (.sha // "")] | join("\u001f")' <<<"$list")
      fi
    fi
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson p "$prs" '. + [{repo: $r, projects: $ps, prs: $p}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$repos")
  out="$(bp_from "$rows" "$now" "$stale")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else bp_print "$out"; fi
}
