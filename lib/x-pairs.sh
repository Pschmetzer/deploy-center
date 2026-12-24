# shellcheck shell=bash
# lib/x-pairs.sh — `deploys pairs [--days 90] [--within 10m] [--min 3] [--json]`: projects that are often deployed
# together, as candidates for `deploys group`.
#
# From the journal: deploys (as `deploys digest` counts them) that follow each other with gaps of at most --within form one
# round. Two projects are a pair each time they are in the same round; a pair needs --min rounds together. "Together"
# is how many of the rounds of the rarer of the two had the other one too (100% = never one without the other).
# `deploys group` has to be filled by hand; this says what to put in. Read-only. Sourced by deploys; uses journal_file,
# INSIGHTS_JQ (lib/insights.sh), die and die_usage.
# x-command: pairs | projects that are often deployed together (within minutes), as candidates for deploys group | deploys pairs [--days 90] [--within 10m] [--min 3] [--json]

# pairs_from <now> <days> <within seconds> <min>: stdin is the journal.
pairs_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --argjson within "$3" --argjson min "$4" "$INSIGHTS_JQ"'
    [ lines($now; $days)[] | select(started) | {t, n: (.name // "" | clean)} | select(.n != "") ] | sort_by(.t)
    | reduce .[] as $e ({rounds: [], last: null};
        if .last != null and ($e.t - .last) <= $within then .rounds[-1] += [$e.n] else .rounds += [[$e.n]] end | .last = $e.t)
    | .rounds | map(unique) as $r
    | ([$r[][]] | group_by(.) | map({key: .[0], value: length}) | from_entries) as $seen
    | [ $r[] | select(length >= 2) | . as $s | range(0; length) as $i | range($i + 1; length) as $k | [$s[$i], $s[$k]] ]
    | group_by(.) | map({a: .[0][0], b: .[0][1], rounds: length})
    | map(select(.rounds >= $min) | . + {together: (((.rounds * 100) / ([$seen[.a], $seen[.b]] | min)) | round)})
    | sort_by([-.rounds, -.together, .a, .b]) as $rows
    | {days: $days, withinSeconds: $within, min: $min, rounds: ($r | length), pairs: $rows[0:20]}'
}

pairs_print() {
  jq -r '
    "Projects deployed together in the last \(.days) days (within \(.withinSeconds / 60 | floor) minutes, \(.min) times or more)",
    (if (.pairs | length) == 0 then "  none" else
      (.pairs[] | "  \(.a) + \(.b)  \(.rounds) times together (\(.together)% of the rounds of the rarer one)"),
      "  Deploy them in an order: deploys group add <name> \(.pairs[0].a) \(.pairs[0].b)" end)'
}

x_pairs_main() {
  local days=90 within=600 min=3 jf now out n
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --min) case "${2:-}" in ''|*[!0-9]*|0|1) die_usage "--min takes a number, 2 or more" ;; esac; min="$2"; shift ;;
      --within)
        case "${2:-}" in
          *m) n="${2%m}"; case "$n" in ''|*[!0-9]*|?????*) n="" ;; esac ;;
          *h) n="${2%h}"; case "$n" in ''|*[!0-9]*|???*) n="" ;; *) n=$((10#$n * 60)) ;; esac ;;
          *) n="" ;;
        esac
        case "${n//0/}" in '') die_usage "--within takes minutes or hours: 10m, 1h" ;; esac
        # 10#: "08" is eight, not a bad octal number.
        within=$((10#$n * 60)); shift ;;
      *) die_usage "Unknown option $1. Usage: deploys pairs [--days 90] [--within 10m] [--min 3] [--json]" ;;
    esac
    shift
  done
  [ "${#days}" -le 5 ] && [ "$days" -le 3650 ] || die_usage "--days: 3650 at most"
  [ "$within" -le 86400 ] || die_usage "--within: 24h at most"
  [ "${#min}" -le 5 ] || die_usage "--min: too large"
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  out="$(pairs_from "$now" "$days" "$within" "$min" < "$jf")" || die "Could not read the journal"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; else pairs_print <<<"$out"; fi
}
