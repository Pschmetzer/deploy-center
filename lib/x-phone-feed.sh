# shellcheck shell=bash
# lib/x-phone-feed.sh — `deploys phone-feed`: what the iPhone app cannot read itself, as one small versioned JSON. The Mac
# app hands it to the phone with the autopilot state (iCloud Keychain, shared/PhoneLink.swift). Sourced by deploys.
# Reads only; starts nothing. The format: docs/phone-feed.schema.json and shared/DeploySnapshotPhoneFeed.swift.
# x-command: phone-feed | deploys of today and the week, freeze, on call, Claude sessions, savings and TLS for the iPhone app (reads only) | deploys phone-feed [--json] [--mask] [--refresh]

# Version of the format. A reader takes any version: every field is optional, unknown is null (never 0), and a change
# that a reader of minReader could misread renames the field instead. minReader goes up only then.
PHONE_FEED_VERSION=1
PHONE_FEED_MIN_READER=1
# The parts that need the network (savings, certificates) are kept this long; older ones are unknown (null).
PHONE_FEED_KEEP=$((48 * 3600))
# iCloud Keychain carries small items well: the feed stays under 4 KB (tests/phone-feed-tests.sh checks it).

phone_feed_cache() { echo "$CONFIG_DIR/phone-feed-cache.json"; }

# phone_feed_from <now epoch> <window JSON> <on call JSON> <control count JSON or null> <cache JSON> <readonly true|false> <mask true|false>;
# stdin: the journal. Prints the feed. Pure: the tests feed it directly. Days are local days (TZ).
phone_feed_from() {
  jq -cRs --argjson now "$1" --argjson w "$2" --argjson oc "$3" --argjson ctl "$4" --argjson cache "$5" \
     --argjson ro "$6" --argjson mask "$7" --argjson keep "$PHONE_FEED_KEEP" \
     --argjson v "$PHONE_FEED_VERSION" --argjson minr "$PHONE_FEED_MIN_READER" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def day: strflocaltime("%Y-%m-%d");
    def int: if type == "number" then floor else null end;
    def fresh($at): ($at | type) == "number" and ($now - $at) <= $keep and ($now - $at) >= -300;
    def iso: todate;
    ($now | day) as $today
    | [range(6; -1; -1) | ($now - . * 86400) | day] as $days
    | [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t <= $now)
        | . + {d: (.t | day)} | select(.d >= $days[0])] as $l
    | def count($d; $r): [$l[] | select(.d == $d and .result == $r)] | length;
    {version: $v, minReader: $minr, at: ($now | iso),
     deploys: {day: $today, live: count($today; "live"), failed: count($today; "failed"),
               week: [$days[] | {day: ., live: count(.; "live"), failed: count(.; "failed")}]},
     freeze: (if ($w.configured // false) | not then null
              else {active: ($w.denied // false), reason: (if $w.denied == true and ($mask | not) then ($w.reason // null | if . == null then null else tostring | .[0:80] end) else null end),
                    until: (if $w.denied == true then ($w.rule.to // "24:00") else null end), rules: ($w.rules // null | int)} end),
     oncall: (if ($oc.now // null) == null and ($oc.next // null) == null then null
              else {now: (if $mask and $oc.now != null then "someone" else $oc.now end),
                    next: (if $mask and $oc.next != null then "someone" else $oc.next end), nextFrom: ($oc.nextFrom // null)} end),
     claude: (if $ctl == null then null
              else {live: ($ctl.live | int), stuck: ($ctl.stuck | int), asking: ($ctl.asking | int), waiting: ($ctl.waiting | int)} end),
     cost: (if fresh($cache.costAt) and ($cache.cost | type) == "object" then
              ($cache.cost | {savedUsd: (.total.usd // null), skipped: (.total.skipped | int), since: (.since // null),
                              days: (.days // null), complete: (.total.usdComplete // null), asOf: ($cache.costAt | iso)})
            else null end),
     tls: (if fresh($cache.tlsAt) and ($cache.tls | type) == "object" then
             ($cache.tls | {warnDays: (.warnDays | int), problems: (.problems | int),
               soonest: ([(.domains // [])[] | select(.kind == "custom" and (.daysLeft | type) == "number")] | sort_by(.daysLeft) | .[0:3]
                         | to_entries | map(.key as $i | .value
                         | {host: (if $mask then "domain \($i + 1)" else (.host | tostring | .[0:80]) end),
                            project: (if $mask then "project \($i + 1)" else (.name | tostring | .[0:60]) end),
                            daysLeft: (.daysLeft | int)})),
               asOf: ($cache.tlsAt | iso)})
           else null end),
     readonly: $ro}'
}

# phone_feed_oncall: {now, next, nextFrom} from the rota, a swap of today counted; {} without a rota.
phone_feed_oncall() {
  local t; t="$(oncall_today)"
  oncall_load | jq -c --arg t "$t" --argjson s "$(oncall_swaps)" '
    {now: ($s[$t] // ([.[] | select(.from <= $t)] | last | .name) // null),
     next: ([.[] | select(.from > $t)] | first | .name // null), nextFrom: ([.[] | select(.from > $t)] | first | .from // null)}' 2>/dev/null || echo '{}'
}

# phone_feed_refresh: the parts that need the network, into the cache (savings ledger, certificates). A part that
# fails keeps its older copy.
phone_feed_refresh() {
  local f c now cost tls; f="$(phone_feed_cache)"; now="$(date +%s)"
  c="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || c='{}'
  [ -n "$c" ] || c='{}'
  cost="$("$SELF" ledger --json 2>/dev/null)" || cost=""
  if printf '%s' "$cost" | jq -e 'type == "object" and (.total | type) == "object"' >/dev/null 2>&1; then
    c="$(jq -c --argjson x "$cost" --argjson at "$now" '. + {cost: ($x | {since, days, total: (.total | {usd, skipped, usdComplete})}), costAt: $at}' <<<"$c")"
  fi
  # deploys domains exits 1 when a certificate is close to its end: the answer is what counts.
  tls="$("$SELF" domains --json 2>/dev/null)" || true
  if printf '%s' "$tls" | jq -e 'type == "object" and (.domains | type) == "array"' >/dev/null 2>&1; then
    c="$(jq -c --argjson x "$tls" --argjson at "$now" '. + {tls: ($x | {warnDays, problems, domains: [.domains[] | {name, host, kind, daysLeft}]}), tlsAt: $at}' <<<"$c")"
  fi
  printf '%s\n' "$c" | atomic_write "$f" || echo "Warning: could not keep the network parts in $f" >&2
}

x_phone_feed_main() {
  local mask=false refresh="" w ctl ro=false cache out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --mask) mask=true ;;
      --refresh) refresh=1 ;;
      *) die_usage "Usage: deploys phone-feed [--json] [--mask] [--refresh]" ;;
    esac
    shift
  done
  [ -z "$refresh" ] || phone_feed_refresh
  w="$(window_json 2>/dev/null)" || w='{}'
  nonblank "$w" || w='{}'
  # The number of deny rules, for "2 freeze rules" on the phone.
  [ ! -f "$WINDOW" ] || w="$(jq -c --argjson n "$(jq '(.deny // []) | length' "$WINDOW" 2>/dev/null || echo null)" '. + {rules: $n}' <<<"$w")"
  ctl="$("$SELF" control count --json 2>/dev/null)" || ctl=""
  printf '%s' "$ctl" | jq -e 'type == "object" and (.live | type) == "number"' >/dev/null 2>&1 || ctl=null
  [ ! -e "$CONFIG_DIR/readonly" ] || ro=true
  cache="$(jq -c 'if type == "object" then . else {} end' "$(phone_feed_cache)" 2>/dev/null)" || cache='{}'
  nonblank "$cache" || cache='{}'
  out="$( { cat "$(journal_file)" 2>/dev/null || true; } | phone_feed_from "$(date +%s)" "$w" "$(phone_feed_oncall)" "$ctl" "$cache" "$ro" "$mask")" \
    || die "The feed could not be put together."
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'def n: if . == null then "unknown" else tostring end;
    "Deploys today:  \(.deploys.live) live, \(.deploys.failed) failed (week: \([.deploys.week[] | .live + .failed] | map(tostring) | join(" ")))",
    "Freeze:         \(if .freeze == null then "no deploy window set" elif .freeze.active then "closed until \(.freeze.until)\(if .freeze.reason then " (\(.freeze.reason))" else "" end)" else "open" end)",
    "On call:        \(if .oncall == null then "nobody set" else "\(.oncall.now | n)\(if .oncall.next then ", then \(.oncall.next) from \(.oncall.nextFrom)" else "" end)" end)",
    "Claude:         \(if .claude == null then "unknown" else "\(.claude.live | n) live, \(.claude.waiting | n) waiting, \(.claude.asking | n) asking, \(.claude.stuck | n) stuck" end)",
    "Saved:          \(if .cost == null then "unknown (deploys phone-feed --refresh)" else "$\(.cost.savedUsd | n) since \(.cost.since | n), \(.cost.skipped | n) builds skipped" end)",
    "Certificates:   \(if .tls == null then "unknown (deploys phone-feed --refresh)" elif (.tls.soonest | length) == 0 then "no custom domain" else (.tls.soonest | map("\(.host) \(.daysLeft) d") | join(", ")) end)",
    "Mode:           \(if .readonly then "observer (the phone cannot deploy through this Mac)" else "normal" end)"' <<<"$out"
}
