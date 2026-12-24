# shellcheck shell=bash
# lib/x-pr-size.sh — `deploys pr-size`: how big the pull requests behind your deploys are, and do the big ones fail more?
#
#   deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]
#
# A start that names its pull requests in the journal (`deploys shipped`) is followed by its result line; every pull
# request it took along gets that build's result. Each pull request's size (lines added and deleted, files) comes from
# GitHub (gh api, once: merged pull requests no longer change, so it is kept in pr-size-cache.json). Then per size
# (S under 50 lines, M under 400, L under 1000, XL from 1000): pull requests, builds and the share that failed; the
# median size per repo, and the biggest pull requests. Reads only. Sourced by deploys; uses journal_file, die,
# die_usage, json, CONFIG_DIR, DEPLOYS_NOW (tests).
# x-command: pr-size | pull request sizes behind the deploys (S/M/L/XL), and how often each size's builds failed | deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]

# prsz_parts <now> <days> <project>: stdin is the journal; [{repo, n, title, project, failed}] per pull request and build. Pure.
prsz_parts() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg p "$3" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def ended: .result == "live" or .result == "forced" or .result == "failed" or .result == "preview";
    ($now - $days * 86400) as $since
    | [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
        | select($p == "" or ((.name // "") | tostring) == $p)] | sort_by(.t) as $all
    | [$all[] | select(.t >= $since and ended) | . as $e
        | ($all | map(select(.name == $e.name and .t <= $e.t and .t >= $e.t - 6 * 3600 and (.detail // "" | tostring | test("^Started")))) | last) as $s
        | select($s != null and ($s.repo // null) != null)
        | ($s.prs // [])[] | select((.n | type) == "number")
        | {repo: $s.repo, n, title: (.title // ""), project: $e.name, failed: ($e.result == "failed")}]'
}

# prsz_from <parts> <sizes {"owner/repo#n": {additions, deletions, files}}> <days> <top>: the report. Pure.
prsz_from() {
  jq -nc --argjson parts "$1" --argjson sizes "$2" --argjson days "$3" --argjson top "$4" '
    def bucket: if . < 50 then "S" elif . < 400 then "M" elif . < 1000 then "L" else "XL" end;
    def median: sort | if length == 0 then null elif length % 2 == 1 then .[length / 2 | floor] else ((.[length / 2 - 1] + .[length / 2]) / 2 | floor) end;
    def pct($a; $b): if $b == 0 then null else ($a * 100 / $b | round) end;
    [$parts | group_by("\(.repo)#\(.n)")[] | "\(.[0].repo)#\(.[0].n)" as $k | ($sizes[$k] // null) as $s
      | {repo: .[0].repo, number: .[0].n, title: (map(.title) | map(select(. != "")) | .[0] // ""), projects: (map(.project) | unique),
         builds: length, failedBuilds: (map(select(.failed)) | length),
         lines: (if $s then ($s.additions + $s.deletions) else null end), files: ($s.files // null)}
      | . + {size: (if .lines == null then null else (.lines | bucket) end)}] as $prs
    | [$prs[] | select(.size != null)] as $known
    | {days: $days, pullRequests: ($prs | length), unknown: ([$prs[] | select(.size == null)] | length),
       sizes: [["S", "under 50 lines"], ["M", "50 to 399"], ["L", "400 to 999"], ["XL", "1000 or more"]] | map(.[0] as $b | .[1] as $range
         | [$known[] | select(.size == $b)] as $in
         | {size: $b, range: $range, pullRequests: ($in | length), builds: ([$in[].builds] | add // 0), failedBuilds: ([$in[].failedBuilds] | add // 0)}
         | . + {failedPct: pct(.failedBuilds; .builds)}),
       repos: ($known | group_by(.repo) | map({repo: .[0].repo, pullRequests: length, medianLines: (map(.lines) | median)}) | sort_by(-.pullRequests, .repo)),
       biggest: ($known | sort_by(-.lines, .repo, .number) | if $top > 0 then .[0:$top] else . end)}
    | . + {verdict: (.sizes | map(select(.builds >= 3)) as $s
        | if ($s | length) < 2 then null
          else ($s[0]) as $small | ($s[-1]) as $big
            | if $small.size == $big.size or $small.failedPct == null or $big.failedPct == null then null
              elif $big.failedPct > $small.failedPct then {small: $small.size, big: $big.size, smallPct: $small.failedPct, bigPct: $big.failedPct}
              else null end end)}'
}

prsz_print() {
  local w="$1"
  if [ "$(jq .pullRequests <<<"$w")" = 0 ]; then
    echo "No build in the last $(jq -r .days <<<"$w") days names a pull request (deploy and deploy-changed write them into the journal)."
    return 0
  fi
  jq -r '
    def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    "Pull requests behind the builds, last \(.days) days: \(.pullRequests)" + (if .unknown > 0 then " (\(.unknown) whose size GitHub did not give)" else "" end),
    "",
    (.sizes[] | "  \(.size | . + "  "[0:(3 - length)]) \(.range | . + ("              "[0:(15 - length)]))  \(.pullRequests | n("PR")), \(.builds | n("build"))" + (if .builds > 0 then ", \(.failedPct)% failed" else "" end)),
    (if .verdict then "", "  \(.verdict.big) pull requests failed \(.verdict.bigPct)% of their builds, \(.verdict.small) ones \(.verdict.smallPct)%: smaller pull requests ship more safely." else empty end),
    (if (.repos | length) > 0 then "", "Median size per repo:", (.repos[] | "  \(.repo)  \(.medianLines) lines over \(.pullRequests | n("PR"))") else empty end),
    (if (.biggest | length) > 0 then "", "Biggest:", (.biggest[] | "  \(.repo)#\(.number)  \(.lines | n("line")), \(.files | n("file"))  \(.size)\(if .failedBuilds > 0 then "  \(.failedBuilds) of \(.builds) builds failed" else "" end)  \(.title)") else empty end)' <<<"$w"
}

x_pr_size_main() {
  local days=30 p="" top=5 jf now parts cf cache keys k repo n got sizes="{}" w usage="Usage: deploys pr-size [--days 30] [--project <p>] [--top 5] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days (1 or more)"; shift ;;
      --project|-p) p="${2:-}"; [ -n "$p" ] || die_usage "--project takes a project name"; shift ;;
      --top) top="${2:-}"; [[ "$top" =~ ^[0-9]+$ ]] || die_usage "--top takes a number (0: all)"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  jf="$(journal_all_file)"
  parts="$( { [ ! -s "$jf" ] || cat "$jf"; } | prsz_parts "$now" "$days" "$p")" || parts=""
  [ -n "$parts" ] || die "Could not read the journal $jf."
  cf="$CONFIG_DIR/pr-size-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  keys="$(jq -r --argjson c "$cache" '[.[] | "\(.repo)#\(.n)"] | unique[] | select($c[.] == null)' <<<"$parts")"
  if [ -n "$keys" ] && command -v gh >/dev/null 2>&1; then
    while IFS= read -r k; do
      [ -n "$k" ] || continue
      repo="${k%#*}"; n="${k##*#}"
      [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$n" =~ ^[0-9]+$ ]] || continue
      got="$(gh api "repos/$repo/pulls/$n" --jq '{additions, deletions, files: .changed_files, merged}' 2>/dev/null)" || continue
      jq -e '(.additions | type) == "number" and (.deletions | type) == "number"' <<<"$got" >/dev/null 2>&1 || continue
      # Only a merged pull request is final; an open one may still grow, so it is asked again next time.
      if jq -e '.merged == true' <<<"$got" >/dev/null 2>&1; then
        cache="$(jq -c --arg k "$k" --argjson v "$(jq -c 'del(.merged)' <<<"$got")" '. + {($k): $v}' <<<"$cache")"
      fi
      sizes="$(jq -c --arg k "$k" --argjson v "$(jq -c 'del(.merged)' <<<"$got")" '. + {($k): $v}' <<<"$sizes")"
    done <<<"$keys"
    mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" > "$cf.tmp" 2>/dev/null && mv -f "$cf.tmp" "$cf" 2>/dev/null
  fi
  sizes="$(jq -c --argjson s "$sizes" '. + $s' <<<"$cache")"
  w="$(prsz_from "$parts" "$sizes" "$days" "$top")"
  [ -n "$w" ] || die "Could not size the pull requests."
  if [ "${json:-0}" = 1 ]; then echo "$w"; return 0; fi
  prsz_print "$w"
}
