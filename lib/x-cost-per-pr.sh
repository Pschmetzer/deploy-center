# shellcheck shell=bash
# lib/x-cost-per-pr.sh — `deploys cost-per-pr`: what the builds behind each pull request cost.
#
#   deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--by-author] [--json]
#   deploys cost-per-pr --pr <n> [--days 30] [--project <p>] [--by-author] [--json]   one pull request, build by build
#
# A start that names its pull requests in the journal (`deploys shipped`) is followed by its result line with the
# build seconds; those seconds (failed builds too: they cost the same) are split evenly over the pull requests it
# took along, and priced with your price of a build minute (`deploys price`, DEPLOYS_<P>_USD_PER_MIN) where one is
# set. Builds that name no pull request are counted apart. The dearest pull requests first (by minutes without a
# price); --top shows that many (0: all). --by-author asks GitHub who wrote each of them (kept for a week by gh) and adds
# the sums for agents and for people: an agent is a bot account, a login, a co-author, a label or a branch of the lists
# DEPLOYS_AGENT_AUTHORS, DEPLOYS_AGENT_LABELS and DEPLOYS_AGENT_BRANCHES (the rules of integrations/digest/classify.sh,
# compared by tests/x/cost-per-pr.sh). A pull request GitHub does not show counts as unknown.
# Claude: the sessions on this Mac whose transcript links a pull request (pr-link lines) add their tokens and estimated
# cost (API list prices, as `deploys claude-usage`), split evenly over the pull requests each one linked. Sessions of
# the --days and the two weeks before them; cloud sessions and other Macs are not seen. A pull request no session here
# linked has no Claude figure. Reads only. Sourced by deploys; uses journal_file, sv_rates_by_host, cu_records, cu_report,
# cu_projects (lib/x-claude-usage.sh), die_usage, json, load_savings, DEPLOYS_NOW (tests).
# x-command: cost-per-pr | build and Claude cost behind each pull request, the dearest first, from the journal | deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--pr <n>] [--by-author] [--json]

# cpp_from <now> <days> <project> <rates JSON {"vercel": usd/min}> <top> [<pr number>]: stdin is the journal. With a
# number only the pull requests of that number, each with its builds (oldest first). Pure.
cpp_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg p "$3" --argjson rate "$4" --argjson top "$5" --argjson pr "${6:-0}" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def r2: . * 100 | round / 100;
    def ended: .result == "live" or .result == "forced" or .result == "failed" or .result == "cancelled" or .result == "preview";
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
        | select($p == "" or ((.name // "") | tostring) == $p)] | sort_by(.t) as $all
    | [$all[] | select(.t >= $since)] as $in
    # each build that ended with seconds, and the start before it (same project) with its pull requests
    | [$in[] | select(ended and (.seconds | type) == "number" and .seconds > 0) | . as $e
        | ($all | map(select(.name == $e.name and .t <= $e.t and .t >= $e.t - 6 * 3600 and (.detail // "" | tostring | test("^Started")))) | last) as $s
        | {name: $e.name, at: $e.at, platform: ($e.platform // "" | ascii_downcase), seconds: $e.seconds, failed: ($e.result == "failed"),
           repo: ($s.repo // null), prs: (($s.prs // []) | map({n, title: (.title // "")}))}] as $builds
    | [$builds[] | . as $b | ($rate[$b.platform] // null) as $r
        | ($b.prs | length) as $k | select($k > 0 and $b.repo != null)
        | $b.prs[] | select($pr == 0 or .n == $pr)
        | {key: "\($b.repo)#\(.n)", repo: $b.repo, n, title, minutes: ($b.seconds / 60 / $k), at: $b.at, seconds: $b.seconds, sharedBy: $k,
                      usd: (if $r == null then null else ($b.seconds / 60 / $k * $r) end), failed: $b.failed, project: $b.name}] as $parts
    | ($parts | group_by(.key) | map({repo: .[0].repo, number: .[0].n, title: (map(.title) | map(select(. != "")) | .[0] // ""),
        builds: length, failedBuilds: (map(select(.failed)) | length), projects: (map(.project) | unique),
        minutes: (map(.minutes) | add | r2), usd: (if any(.usd == null) then null else (map(.usd) | add | r2) end)}
        + (if $pr == 0 then {} else {detail: map({at, project, seconds, sharedBy, failed, minutes: (.minutes | r2),
            usd: (if .usd == null then null else (.usd | r2) end)})} end))
        # a price for only some platforms would put every priced one on top: then by minutes
        | if any(.[]; .usd == null) then sort_by(-.minutes) else sort_by([-.usd, -.minutes]) end) as $prs
    | [$builds[] | select((.prs | length) == 0 or .repo == null)] as $loose
    | {days: $days, project: (if $p == "" then null else $p end), priced: (($rate | length) > 0),
       pullRequests: ($prs | length),
       minutes: ($prs | map(.minutes) | add // 0 | r2),
       usd: (if ($prs | length) == 0 or any($prs[]; .usd == null) then null else ($prs | map(.usd) | add | r2) end),
       perPullRequest: {minutes: (if ($prs | length) == 0 then null else (($prs | map(.minutes) | add) / ($prs | length) | r2) end),
                        usd: (if ($prs | length) == 0 or any($prs[]; .usd == null) then null else (($prs | map(.usd) | add) / ($prs | length) | r2) end)},
       withoutPullRequest: {builds: ($loose | length), minutes: ($loose | map(.seconds / 60) | add // 0 | r2)},
       list: (if $top > 0 then $prs[0:$top] else $prs end)}'
}

# cpp_claude <report> <days>: the report with claude per pull request ({usd, tokens, sessions}, null without a session) and
# the sum over all of them. usd null: a model without a known price.
cpp_claude() {
  local days="$2" root use links
  root="$(cu_projects 2>/dev/null)"
  if ! declare -F cu_records >/dev/null || [ ! -d "$root" ]; then printf '%s\n' "$1"; return 0; fi
  days=$((days > 985 ? 999 : days + 14))
  links="$(find "$root" -name '*.jsonl' -type f -mtime "-$((days + 1))" -print0 2>/dev/null | xargs -0 grep -h '"pr-link"' 2>/dev/null \
    | jq -Rnc '[inputs | fromjson? | objects | select(.type == "pr-link" and (.sessionId | type) == "string" and (.prRepository | type) == "string" and (.prNumber | type) == "number")
        | {s: .sessionId, k: "\(.prRepository | ascii_downcase)#\(.prNumber)"}] | unique')" || links='[]'
  if [ -z "$links" ] || [ "$links" = '[]' ]; then printf '%s\n' "$1"; return 0; fi
  use="$(cu_records "$days" | cu_report "$days" 100000 "" "" | jq -c '.sessions')" || use='[]'
  jq -c --slurpfile l <(printf '%s' "$links") --slurpfile u <(printf '%s' "${use:-[]}") '
    def r2: . * 100 | round / 100;
    ($u[0] | map({key: .session, value: .}) | from_entries) as $use
    | ($l[0] | group_by(.s) | map(select($use[.[0].s] != null) | length as $n | .[] | {k, s, usd: ($use[.s].usd | if . == null then null else . / $n end), tokens: ($use[.s].tokens / $n)})) as $parts
    | ($parts | group_by(.k) | map({key: .[0].k, value: {usd: (if any(.usd == null) then null else (map(.usd) | add) end),
        tokens: (map(.tokens) | add | round), sessions: length}}) | from_entries) as $by
    | .list |= map(. + {claude: ($by["\(.repo | ascii_downcase)#\(.number)"] | if . == null then null else .usd |= (if . == null then null else r2 end) end)})
    | [.list[].claude | values] as $c
    | if ($c | length) == 0 then . else .claude = {pullRequests: ($c | length), tokens: ($c | map(.tokens) | add),
        usd: (if any($c[]; .usd == null) then null else ($c | map(.usd) | add | r2) end)} end' <<<"$1"
}

# Who counts as an agent: the same defaults as integrations/digest/classify.sh.
CPP_AGENT_AUTHORS='*[bot] claude claude-code cursor cursoragent cursor-agent devin devin-ai-integration codex chatgpt-codex-connector copilot copilot-swe-agent *@anthropic.com claude?opus* claude?sonnet* claude?haiku* *copilot*@users.noreply.github.com cursoragent@cursor.com aider aider-chat openhands openhands-agent sweep-ai gemini-code-assist google-labs-jules amazon-q-developer amazonq codegen-sh factory-droid'
CPP_AGENT_LABELS='agent ai-generated ai claude codex cursor devin copilot'
CPP_AGENT_BRANCHES='claude/ cursor/ codex/ copilot/ devin/'
cpp_list() { printf '%s' "$1" | tr ',' ' ' | jq -Rsc 'ascii_downcase | [splits("[[:space:]]+") | select(length > 0)]'; }

# cpp_kind <authors> <labels> <branches> (JSON lists): stdin is {pr: <pull request>, commits: [<commit>]} as GitHub
# answers; prints agent or human, or unknown when commits are missing (GitHub lists at most 250). Pure.
cpp_kind() {
  jq -r --argjson authors "$1" --argjson labels "$2" --argjson branches "$3" '
    def glob_re: "^" + (gsub("(?<c>[.+^$(){}|\\[\\]\\\\])"; "\\\(.c)") | gsub("\\*"; ".*") | gsub("\\?"; ".")) + "$";
    ($authors | map(select(contains("@") | not) | glob_re)) as $names | ($authors | map(select(contains("@")) | glob_re)) as $emails
    | def hit($res): (. // "" | ascii_downcase) as $l | $l != "" and any($res[]; . as $r | $l | test($r));
    .pr as $pr | (.commits // []) as $c
    | if ($pr.user.type == "Bot") or any($c[]; .author.type? == "Bot") then "agent"
      elif ($pr.user.login | hit($names)) or any($c[]; .author.login? | hit($names)) then "agent"
      elif any($c[] | .commit.message // "" | capture("(?im)^co-authored-by:[ \\t]*(?<n>[^<\\n]*?)[ \\t]*<(?<e>[^>\\n]*)>"; "g"); (.n | hit($names)) or (.e | hit($emails))) then "agent"
      elif any(($pr.labels // [])[]; (.name // "" | ascii_downcase) as $x | $labels | index($x)) then "agent"
      elif (($pr.head.ref // "" | ascii_downcase) as $b | any($branches[]; . as $x | $b | startswith($x))) then "agent"
      elif ($pr.commits | type) == "number" and $pr.commits > ($c | length) then "unknown"
      else "human" end'
}

# cpp_authors <repo> <n>: "<repo>#<n><tab>agent|human|unknown". Runs in the parallel readers (xargs bash -c).
cpp_authors() {
  local pr c k="" repo="$1" n="$2"
  if [[ "$repo" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]] && [[ "$n" =~ ^[0-9]+$ ]] \
     && pr="$(gh api --cache 168h "repos/$repo/pulls/$n" 2>/dev/null </dev/null)" \
     && c="$(gh api --paginate --cache 168h "repos/$repo/pulls/$n/commits?per_page=100" 2>/dev/null </dev/null)"; then
    k="$(printf '%s\n%s' "$pr" "$c" | jq -cs '{pr: .[0], commits: (.[1:] | add // [])}' 2>/dev/null | cpp_kind "$CPP_A" "$CPP_L" "$CPP_B" 2>/dev/null)" || k=""
  fi
  printf '%s#%s\t%s\n' "$repo" "$n" "${k:-unknown}"
}

# cpp_by_author <report with every pull request>: the same with author per pull request and byAuthor, the sums.
cpp_by_author() {
  local who
  CPP_A="$(cpp_list "${DEPLOYS_AGENT_AUTHORS:-$CPP_AGENT_AUTHORS}")"; CPP_L="$(cpp_list "${DEPLOYS_AGENT_LABELS:-$CPP_AGENT_LABELS}")"
  CPP_B="$(cpp_list "${DEPLOYS_AGENT_BRANCHES:-$CPP_AGENT_BRANCHES}")"
  export CPP_A CPP_L CPP_B; par_fn cpp_authors cpp_kind   # xargs_par: with the time limit of gh
  who="$(jq -r '.list[] | "\(.repo) \(.number)"' <<<"$1" | xargs_par -P 6 -n 2 bash -c 'cpp_authors "$1" "$2"' _)" || true
  jq -c --arg who "$who" '
    def r2: . * 100 | round / 100;
    ($who | split("\n") | map(split("\t") | select(length == 2) | {key: .[0], value: .[1]}) | from_entries) as $k
    | .list |= map(. + {author: ($k["\(.repo)#\(.number)"] // "unknown")})
    | .minutes as $all | .byAuthor = ([("agent", "human", "unknown") as $a | [.list[] | select(.author == $a)] | select(length > 0)
        | {author: $a, pullRequests: length, minutes: (map(.minutes) | add | r2),
           share: (if ($all // 0) > 0 then ((map(.minutes) | add) * 100 / $all | round) else null end),
           usd: (if any(.usd == null) then null else (map(.usd) | add | r2) end)}])' <<<"$1"
}

# cpp_print_pr <report of one number>: each pull request of that number with its builds.
cpp_print_pr() {
  jq -r 'def money: if . == null then "" else " · $\(. * 100 | round / 100)" end;
    def s($n; $w): "\($n) \($w)\(if $n == 1 then "" else "s" end)";
    def cents: (. * 100 | round) as $c | "$\($c / 100 | floor).\($c % 100 | tostring | if length < 2 then "0" + . else . end)";
    (if .days == 1 then "last day" else "last \(.days) days" end) as $span
    | .list[] | "\(.repo)#\(.number)  \(.title)",
      (if (.claude.usd // null) != null then
         "  This change cost about \(.claude.usd | cents) of Claude (\(s(.claude.sessions; "session"))) and \(if .usd == null then "\(.minutes) build minutes" else "\(.usd | cents) of builds" end)."
       else empty end),
      "  \(s(.builds; "build")), \(.failedBuilds) failed, \(.minutes) min\(.usd | money) (\($span))\(if .author then ", author: \(.author)" else "" end)",
      (.detail[] | "  \(.at | .[0:16] | sub("T"; " ")) UTC  \(.project)  \(.seconds / 60 * 100 | round / 100) min build"
        + (if .sharedBy > 1 then ", shared by \(.sharedBy) pull requests: \(.minutes) min" else "" end) + (.usd | money)
        + (if .failed then "  failed" else "" end))' <<<"$1"
}

cpp_print() {
  local w="$1" n; n="$(jq .pullRequests <<<"$w")"
  if [ -n "${2:-}" ]; then
    if [ "$n" = 0 ]; then jq -r --arg n "$2" '"No build in \(if .days == 1 then "the last day" else "the last \(.days) days" end) names pull request #\($n)."' <<<"$w"
    else cpp_print_pr "$w"; fi
    return 0
  fi
  if [ "$n" = 0 ]; then
    echo "No build in $(jq -r 'if .days == 1 then "the last day" else "the last \(.days) days" end' <<<"$w") names a pull request (deploy and deploy-changed write them into the journal)."
    return 0
  fi
  jq -r '
    def money: if . == null then "" else " · $\(. * 100 | round / 100)" end;
    def claude: if (.usd // null) == null then "" else " · Claude about $\(.usd)" end;
    "Builds behind \(.pullRequests) pull request\(if .pullRequests == 1 then "" else "s" end), \(if .days == 1 then "last day" else "last \(.days) days" end): \(.minutes) min\(.usd | money)",
    "  per pull request: \(.perPullRequest.minutes) min\(.perPullRequest.usd | money)",
    ((.byAuthor // [])[] | "  \({agent: "by agents", human: "by people", unknown: "author unknown"}[.author]): \(.pullRequests) pull request\(if .pullRequests == 1 then "" else "s" end), \(.minutes) min\(if .share == null then "" else " (\(.share)%)" end)\(.usd | money)"),
    (if (.claude.usd // null) != null then "  Claude, sessions on this Mac: about $\(.claude.usd) for \(.claude.pullRequests) of them (an estimate at API list prices)" else empty end),
    (if .withoutPullRequest.builds > 0 then "  builds that name no pull request: \(.withoutPullRequest.builds), \(.withoutPullRequest.minutes) min" else empty end),
    "",
    (.list[] | "  \(.repo)#\(.number)  \(.minutes) min\(.usd | money)  \(.builds) build\(if .builds == 1 then "" else "s" end)\(if .failedBuilds > 0 then " (\(.failedBuilds) failed)" else "" end)  \(.title)\(.claude // {} | claude)"),
    (if .priced | not then "", "No price of a build minute is set: deploys price set vercel 0.008 (or DEPLOYS_VERCEL_USD_PER_MIN)." else empty end)' <<<"$w"
}

x_cost_per_pr_main() {
  local days=30 p="" top=10 pr="" by=0 jf now rates="{}" w usage="Usage: deploys cost-per-pr [--days 30] [--project <p>] [--top 10] [--pr <n>] [--by-author] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --top) top="${2:-}"; [[ "$top" =~ ^[0-9]+$ ]] || die_usage "--top takes a number (0: all)"; shift ;;
      --pr) pr="${2:-}"; pr="${pr#\#}"; [[ "$pr" =~ ^[1-9][0-9]{0,8}$ ]] || die_usage "--pr takes a pull request number"; shift ;;
      --by-author) by=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  declare -F sv_rates_by_host >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null   # lib/savings.sh, loaded on demand
  ! declare -F sv_rates_by_host >/dev/null || rates="$(sv_rates_by_host)"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  [ -z "$pr" ] || top=0
  jf="$(journal_all_file)"
  w="$( { [ ! -s "$jf" ] || cat "$jf"; } | cpp_from "$now" "$days" "$p" "$rates" 0 "${pr:-0}")" || w=""
  [ -n "$w" ] || die "Could not read the journal $jf."
  w="$(cpp_claude "$w" "$days")" || die "Could not read the Claude Code transcripts."
  [ "$by" = 1 ] || [ "$top" = 0 ] || w="$(jq -c --argjson top "$top" '.list |= .[0:$top]' <<<"$w")"
  if [ "$by" = 1 ]; then
    command -v gh >/dev/null 2>&1 || die "--by-author asks GitHub who wrote each pull request: gh is missing (brew install gh)."
    w="$(cpp_by_author "$w" | jq -c --argjson top "$top" 'if $top > 0 then .list |= .[0:$top] else . end')" || w=""
    [ -n "$w" ] || die "Could not sum up the authors."
  fi
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  cpp_print "$w" "$pr"
}
