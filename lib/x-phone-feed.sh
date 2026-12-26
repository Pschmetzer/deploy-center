# shellcheck shell=bash
# lib/x-phone-feed.sh — `deploys phone-feed`: what the iPhone app cannot read itself, in one small versioned JSON document the
# Mac app hands to the phone (iCloud Keychain item "phonefeed", docs/IDEEN-72-ios.md "Offen für Mac (Brücke)").
#
#   deploys phone-feed [--json]                    from this Mac's files and the parts kept from the last refresh
#   deploys phone-feed --refresh [--json]          first asks again for the parts that are due (budget, savings, domains, DNS, claude, secrets, health)
#   deploys phone-feed --refresh-all [--json]      asks again for every part (--part <name>: only that one)
#   deploys phone-feed status [--json]             each kept part: fresh, due, too old, never read; the feed's size
#
# Read from local files every time (fast, no network): deploys today and failed (local day), deploys a day for 14 days
# (a sparkline), build minutes and cost of the last 7 days (the journal, priced with `deploys price`), the deploy window
# (window.json: closed now, why, the rules), who is on call (`deploys oncall`), with a goal set by `deploys slo set` how
# each project's deploys of the last 30 days stand against it (`slo`, the worst 20; null without a goal) and observer mode (`readonly`: on, and by env,
# file or team). Kept between refreshes in
# <config>/phone-feed/<part>.json, each with its time: the budget (`deploys budget --json`, and the project and team lines of
# `deploys project-budget` and `deploys team-budget` that are near or over, every 6 h), the savings since
# auto-deploy went off (`deploys ledger --json`, daily), certificate and registration expiry of the custom domains
# (`deploys domains --json`, `deploys domains-expiry --json`, daily), the custom domains whose DNS does not point at
# their host (`deploys dns-check --json`, daily; only those, never "ok") and the Claude session counts (`deploys
# desktop-sessions --json`, every 10 min) and, for each waiting project (`deploys changed --json`, at most 20), how many added
# lines look like a secret (`deploys secrets <project> --json`, hourly; the count and file names, never the line), and the health scores
# of `deploys health --no-ci --json` (hourly: the average, the worst 20 projects, open failures), and the Actions audit of
# `deploys actions-audit --json --exit-zero` (daily: how many workflows have `permissions: write-all`, how many actions are not pinned
# to a commit; counts and repo names, never a workflow's content). A part that was never read, failed or is too old (2 × its interval, at least
# an hour) is null: unknown, never 0. Only counts, dates, names of projects and domains and the window's own reasons go
# in: no key, no token, no env value, no commit text, no session title. Starts nothing. Every field: the golden file
# ios/Tests/fixtures/phonefeed-v1.json (a newer version only adds fields; a change that breaks must raise "version").
# Sourced by deploys; uses SELF, CONFIG_DIR, WINDOW, window_json, journal_file, load_savings, sv_rate, atomic_write, die_usage, json.
# Tests (DEPLOYS_TESTING=1 only): DEPLOYS_PHONE_FEED_NOW (epoch), DEPLOYS_PHONE_FEED_SELF (a stand-in for deploys).
# x-command: phone-feed | what the iPhone app cannot read itself (deploys today, costs, window, on call, budget, savings, domains, DNS, Claude, secrets in waiting changes) as versioned JSON | deploys phone-feed [--refresh|--refresh-all] [--part <name>] [--json] | status [--json]

PF_FORMAT="deploy-center-phone-feed"
PF_VERSION=1
PF_PARTS="budget savings domains dns claude secrets health actions"

pf_dir() { echo "$CONFIG_DIR/phone-feed"; }
pf_testing() { [ "${DEPLOYS_TESTING:-}" = 1 ]; }
pf_now() { if pf_testing && [ -n "${DEPLOYS_PHONE_FEED_NOW:-}" ]; then echo "$DEPLOYS_PHONE_FEED_NOW"; else date +%s; fi; }
pf_self() { if pf_testing && [ -n "${DEPLOYS_PHONE_FEED_SELF:-}" ]; then echo "$DEPLOYS_PHONE_FEED_SELF"; else echo "$SELF"; fi; }

# pf_offset <epoch> [<time zone>]: the offset from UTC at that moment, in seconds (+0100 → 3600), of the local or the named
# time zone. GNU and BSD date.
pf_offset() {
  local z s h m
  z="$( [ -z "${2:-}" ] || export TZ="$2"
    date -r "$1" +%z 2>/dev/null || date -d "@$1" +%z 2>/dev/null)" || z=""   # no case in $( ): bash 3.2 cannot parse it
  [[ "$z" =~ ^[+-][0-9]{4}$ ]] || { echo 0; return 0; }
  s="${z:0:1}"; h=$((10#${z:1:2})); m=$((10#${z:3:2}))
  if [ "$s" = - ]; then echo $(( -(h * 3600 + m * 60) )); else echo $(( h * 3600 + m * 60 )); fi
}

# pf_interval <part>: seconds between two refreshes of a part.
pf_interval() { case "$1" in budget) echo 21600 ;; claude) echo 600 ;; secrets|health) echo 3600 ;; *) echo 86400 ;; esac; }

# pf_local_from <now> <rates JSON {"vercel": usd/min}> [<cost centers JSON {"shop-*": "marketing"}>]: stdin is the journal.
# Pure but for the time zone (TZ). {deploys:{day, total, live, failed, perDay[14], failedPerDay[14]}, costs:{days, builds,
# minutes, usd, complete, priced, currency, failedMinutes, failedUsd, perDayUsd[14], days30:{builds, minutes, usd}, prev30 (the 30 days before),
# top:[{name, center, builds, failed, minutes, usd, failedUsd}] (5, dearest first), projects30:[{name, platform, builds, usd}]
# (30 days, at most 100), centers}} (IDEEN-74 M). A sum over a
# platform without a price is null (unknown), never 0; the centers are the map of cost-centers.json (at most 100).
# A deploy is a line that ended (live, forced, failed, cancelled), as `deploys fail-cost` counts; days are local, oldest first.
# Each time gets the offset of its own date (strflocaltime), not that of now: across a change of summer time a deploy
# just after midnight stays on its day.
pf_local_from() {
  local ccs="${3:-}"; [ -n "$ccs" ] || ccs='{}'
  jq -cRs --argjson now "$1" --argjson rate "$2" --argjson cc "$ccs" "$PRMERGE_JQ"'
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    def r2: . * 100 | round / 100;
    def ended: .result == "live" or .result == "forced" or .result == "failed" or .result == "cancelled";
    def dayno: strflocaltime("%Y-%m-%d") + "T00:00:00Z" | fromdateiso8601 / 86400 | floor;
    # The price of a list of events: null when one of them built on a platform without a price.
    def usd: if any(.[]; .sec > 0 and $rate[.platform] == null) then null else (map(.sec / 60 * ($rate[.platform] // 0)) | add // 0 | r2) end;
    def center($n): $cc[$n] // ([$cc | to_entries[] | select(.key | endswith("*")) | select(.key[:-1] as $p | $n | startswith($p))]
      | max_by(.key | length) | .value?) // null;
    ($now | dayno) as $today | ($today - 13) as $start
    | [split("\n")[] | fromjson? | select(type == "object" and (.platform | IN("cli", "claude", "disk") | not) and ended) | select(prmerge_failed | not) | . + {t: ts}
        | select(.t != null and .t <= $now) | . + {d: (.t | dayno)} | select(.d >= $today - 60)
        | {d, t, ok: (.result == "live" or .result == "forced"), failed: (.result == "failed"),
           name: ((.name // "") | tostring | .[0:80]), platform: ((.platform // "") | tostring | ascii_downcase),
           sec: (if (.seconds | type) == "number" and .seconds > 0 then .seconds else 0 end)}] as $all
    | [$all[] | select(.d >= $start)] as $ev
    | [$ev[] | select(.d == $today)] as $day
    | [$ev[] | select(.t >= $now - 7 * 86400)] as $week
    | ($week | map(select(.sec > 0)) | group_by(.platform) | map({p: .[0].platform, sec: (map(.sec) | add)})) as $byp
    | ($byp | map(select($rate[.p] != null) | .sec / 60 * $rate[.p]) | add) as $usd
    | [$all[] | select(.t >= $now - 30 * 86400)] as $month
    | [$all[] | select(.t >= $now - 60 * 86400 and .t < $now - 30 * 86400)] as $before
    | {deploys: {day: ($today * 86400 | strftime("%Y-%m-%d")), total: ($day | length),
                 live: ($day | map(select(.ok)) | length), failed: ($day | map(select(.failed)) | length),
                 perDay: [range($start; $today + 1) as $d | $ev | map(select(.d == $d)) | length],
                 failedPerDay: [range($start; $today + 1) as $d | $ev | map(select(.d == $d and .failed)) | length]},
       costs: {days: 7, builds: ($week | length), minutes: (($week | map(.sec) | add // 0) / 60 | r2),
               usd: (if $usd == null then null else ($usd | r2) end),
               complete: all($byp[]; $rate[.p] != null), priced: (($rate | length) > 0), currency: "USD",
               failedMinutes: ($week | map(select(.failed) | .sec) | add // 0 | . / 60 | r2), failedUsd: ($week | map(select(.failed)) | usd),
               perDayUsd: [range($start; $today + 1) as $d | $ev | map(select(.d == $d)) | usd],
               days30: {builds: ($month | length), minutes: (($month | map(.sec) | add // 0) / 60 | r2), usd: ($month | usd)},
               prev30: {builds: ($before | length), minutes: (($before | map(.sec) | add // 0) / 60 | r2), usd: ($before | usd)},
               top: ($week | map(select(.name != "")) | group_by(.name)
                 | map({name: .[0].name, center: center(.[0].name), builds: length, failed: (map(select(.failed)) | length),
                        minutes: ((map(.sec) | add // 0) / 60 | r2), usd: usd, failedUsd: (map(select(.failed)) | usd)})
                 | sort_by([-(.usd // -1), -.minutes, .name]) | .[0:5]),
               projects30: ($month | map(select(.name != "")) | group_by([.platform, .name])
                 | map({name: .[0].name, platform: .[0].platform, builds: length, usd: usd})
                 | sort_by([-(.usd // -1), -.builds, .name, .platform]) | .[0:100]),
               centers: ($cc | to_entries | .[0:100] | from_entries)}}'
}

# pf_freeze <now>: {configured, closedNow, reason, changesAt, nextReason, rules:[{days, dates, from, to, reason, projects}]} of
# window.json (at most 30 rules, 20 dates and 20 projects each), or {configured:false}. changesAt: when the window for all
# projects next opens (closed now) or closes (open now), within 8 days, else null; nextReason: why it closes then. Reads only.
pf_freeze() {
  [ -n "${WINDOW:-}" ] && [ -f "$WINDOW" ] || { echo '{"configured":false,"closedNow":false,"reason":null,"changesAt":null,"nextReason":null,"rules":[]}'; return 0; }
  local w tz next; w="$( (window_json) 2>/dev/null)" || w=""
  tz="$(jq -r '.tz // empty | strings' "$WINDOW" 2>/dev/null)" || tz=""
  [[ -z "$tz" || "$tz" =~ ^[A-Za-z0-9_+/-]+$ ]] && case "$tz" in /*|*..*) false ;; esac || tz=""
  next="$(pf_freeze_next "$1" "$(pf_offset "$1" "$tz")" < "$WINDOW" 2>/dev/null)" || next=""
  jq -c --argjson w "${w:-null}" --argjson n "${next:-null}" '
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:120];
    def list($n): if type == "array" then map(clean) | .[0:$n] else null end;
    {configured: true, closedNow: (if ($w | type) == "object" then $w.denied else null end), reason: (if $w.denied == true then ($w.reason | clean) else null end),
     changesAt: ($n.at // null), nextReason: (if $n.reason == null then null else ($n.reason | clean) end),
     rules: [(.deny // [])[] | objects | {days: (.days | list(7)), dates: (.dates | list(20)), from: (.from // "00:00" | clean),
             to: (.to // "24:00" | clean), reason: (if .reason == null then null else (.reason | clean) end), projects: (.projects | list(20))}] | .[0:30]}' \
    "$WINDOW" 2>/dev/null || echo '{"configured":true,"closedNow":null,"reason":null,"changesAt":null,"nextReason":null,"rules":[]}'
}

# pf_freeze_next <now> <offset of the window's time zone>: stdin is window.json. {at, reason} of the first moment within 8 days
# at which the deploy window (all projects, as `deploys freeze` reads it: WINDOW_RULE) is not as it is now, or null. Only the
# rules' own times are looked at (and midnight): the window can change at no other minute. A daylight saving change inside
# the 8 days is not followed (the times may then be an hour off).
pf_freeze_next() {
  jq -c --argjson now "$1" --argjson off "$2" --arg proj "" '
    def hm: split(":") | (.[0] | tonumber) * 60 + ((.[1] // "0") | tonumber);
    def ok: type == "string" and test("^([01][0-9]|2[0-3]):[0-5][0-9]$");
    . as $doc | (($now + $off) / 86400 | floor) as $lday
    | ((["00:00"] + [(.deny // [])[] | objects | .from, .to | select(ok)]) | unique) as $times
    | ($now + $off | strftime("%H:%M")) as $nowtime
    | [ {t: $now, local: ($now + $off), time: $nowtime},
        (range(0; 9) as $d | (($lday + $d) * 86400) as $b | $times[] | ($b + hm * 60) as $l
          | select($l - $off > $now) | {t: ($l - $off), local: $l, time: .}) ]
    | sort_by(.t)
    | map(. as $c | ($c.local | strftime("%Y-%m-%d")) as $date | ($c.local | strftime("%a") | ascii_downcase) as $day | $c.time as $time
          | $doc | ('"$WINDOW_RULE"') | {t: $c.t, denied, reason})
    | .[0] as $first | (.[1:] | map(select(.denied != $first.denied)) | .[0]) as $x
    | if $x == null then null else {at: ($x.t | todate), reason: (if $x.denied then $x.reason else null end)} end'
}

# pf_oncall: {name, since, until, swap} of today (until: the day the next person takes over, or null), or null (nobody, or no lib/x-oncall.sh).
pf_oncall() {
  declare -F x_oncall_main >/dev/null || { echo null; return 0; }
  local o; o="$( (json=1; x_oncall_main now) 2>/dev/null)" || o=""
  jq -c 'if (.name | type) == "string" then {name: .name, since: .since, until: (.until // null), swap: (.swap // false)} else null end' <<<"${o:-null}" 2>/dev/null || echo null
}

# pf_todo: {open, list:[{id, kind, text, project, url}]} of "Your list" (deploys todo, at most 20, texts masked once more
# as some come from logs), or null when the list cannot be read. The iPhone ticks one off with the remote command todo.tick.
pf_todo() {
  declare -F todo_state >/dev/null || { echo null; return 0; }
  local o; o="$( (todo_state) 2>/dev/null | jq --argjson all false "$TODO_ROWS"' | {open: length, list: [.[0:20][]
      | {id, kind, text: (.text // "" | tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160]), project: (.project // null),
         url: (.url // null | if type == "string" and startswith("https://") then .[0:300] else null end)}]}' 2>/dev/null | af_mask)" || o=""
  jq -ce 'select(.open | type == "number")' <<<"${o:-null}" 2>/dev/null || echo null
}

# pf_shape <part>: stdin is the command's JSON (several documents for domains); out the part as the feed carries it, or
# nothing when it does not read. Pure.
pf_shape() {
  case "$1" in
    # The shared budget ({shared: <deploys budget --json>}), then the lines per project and per Vercel team when they exist:
    # only the ones near or over their line go on.
    budget) jq -cs '
      ([.[] | objects | select(has("shared"))][0] // error("no budget")).shared as $b
      | ([.[] | objects | (.projects? // empty) | arrays | .[] | objects | {kind: "project", name: (.project // "" | tostring)} + .]
         + [.[] | objects | (.teams? // empty) | arrays | .[] | objects | {kind: "team", name: (.name // .team // "" | tostring)} + .]
         | map({kind, name: (.name | .[0:80]), monthlyUsd, projectedUsd: (.projectedUsd // null), percent: (.percent // null), warning: (.warning // null)})) as $lines
      | (if $b == null then {configured: false}
         elif ($b.monthlyUsd | type) == "number" then {configured: true, monthlyUsd: $b.monthlyUsd, spentUsd: ($b.spentUsd // null),
           percent: (if ($b.spentUsd | type) == "number" and $b.monthlyUsd > 0 then ($b.spentUsd * 100 / $b.monthlyUsd | round) else null end),
           over: (if ($b.spentUsd | type) == "number" then $b.spentUsd > $b.monthlyUsd else null end)}
         else error("no budget") end)
      + {lines: ($lines | map(select(.warning == "over" or .warning == "near")) | sort_by([(if .warning == "over" then 0 else 1 end), -(.percent // 0), .name]) | .[0:10]),
         linesTotal: ($lines | length)}' ;;
    # 0 of an incomplete total means no saving had a price: unknown, not $0. A partial sum above 0 stays (complete false).
    savings) jq -c 'if (.total | type) == "object" then {since: (.since // null), skipped: (.total.skipped // 0),
        usd: (if .total.usd == 0 and .total.usdComplete == false then null else (.total.usd // null) end),
        complete: (.total.usdComplete // false)} else error("no ledger") end' ;;
    # A certificate list with a host that could not be listed (complete false) is no reading: the missing host would drop
    # its warning. The kept part stays until a whole list comes.
    domains) jq -cs '
      ([.[] | select(type == "object" and (.domains | type) == "array")]
       | if length == 0 then error("no domains") elif any(.[]; .complete == false) then error("a partial list") else . end) as $docs
      | [ $docs[] | .domains[] | objects
          | if has("host") and (has("domain") | not) then select(.kind == "custom") | {host, kind: "tls", daysLeft, state}
            else {host: .domain, kind: "registration", daysLeft, state} end ]
      | unique_by([.kind, .host]) | sort_by([(.daysLeft // 999999), .host])
      | {problems: ([.[] | select(.state == "warn" or .state == "expired")] | length), total: length, list: .[0:10]}' ;;
    # Only the domains that do not point at their host: a proxy ("unknown") is no problem, and a lookup that failed says
    # nothing. No lookup at all that worked is no reading.
    dns) jq -c '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      if (.domains | type) != "array" then error("no dns")
      elif (.domains | length) > 0 and (.unchecked // 0) >= (.domains | length) then error("no lookup")
      else [.domains[] | select(.state == "elsewhere" or .state == "none")
             | {host: (.host | clean), platform: (.platform | clean), state, pointsTo: [.pointsTo[]? | clean]}] as $bad
        | {problems: ($bad | length), total: (.domains | length), list: $bad[0:10]} end' ;;
    claude) jq -c 'if (.totals | type) == "object" then
        {running: .totals.running, waiting: .totals.waiting, done: .totals.done, stopped: .totals.stopped, open: .totals.open,
         cloudOpen: (.cloud.totals.open // null), cloudDone: (.cloud.totals.done // null),
         waiting30: ([.accounts[]?.sessions[]? | select(.state == "waiting" and (.idleMin // 0) >= 30)] | length)}
        else error("no sessions") end' ;;
    # One document per waiting project: {platform, name, id, scan: <deploys secrets --json> or null}. Only the count and the
    # file names go on: the masked line itself stays on the Mac.
    secrets) jq -cs '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      [.[] | objects | select((.name | type) == "string")
        | {platform: (.platform // "" | clean), name: (.name | clean), id: (.id // null),
           found: (if (.scan.found | type) == "number" then .scan.found else null end),
           files: (if (.scan.hits | type) == "array" then [.scan.hits[] | .file // empty | clean] | unique | .[0:5] else [] end),
           partial: (.scan.partial // false)}]
      | {scanned: (map(select(.found != null)) | length), found: (map(.found // 0) | add // 0),
         projects: (sort_by([-(.found // -1), .name]) | .[0:20])}' ;;
    # `deploys health --no-ci --json`: the average and the worst 20 projects with their score, rating and an open failure.
    health) jq -c '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      if (.projects | type) == "array" then
        {average: (.average // null), days: (.days // null), openOutages: ([.projects[] | select(.openOutage == true)] | length),
         projects: [.projects[0:20][] | {platform: (.platform // "" | clean), name: (.name // "" | clean), score: (.score // null),
                                         rating: (.rating // null), openOutage: (.openOutage // false)}]}
      else error("no health") end' ;;
    # `deploys actions-audit --json`: how many workflows grant `permissions: write-all` (a warning on the phone) and how many
    # third-party actions are not pinned to a commit. Counts and repo names only; the worst 10 repos. Unreadable repos are
    # counted, not guessed at: a feed without any readable repo is no reading.
    actions) jq -c '
      def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
      if (.repos | type) == "array" and (.unreadable | type) == "array" and ((.repos | length) + (.unreadable | length)) > 0 then
        [.repos[] | objects | {repo: (.repo // "" | clean),
           workflows: ((.workflows // []) | length),
           writeAll: ([(.workflows // [])[] | select(any(.problems[]?; . == "permissions: write-all"))] | length),
           unpinned: ([(.workflows // [])[] | .warnings[]? | select(endswith("is not pinned to a commit"))] | length)}] as $r
        | {repos: ($r | length), unreadable: (.unreadable | length), workflows: ([$r[].workflows] | add // 0),
           writeAll: ([$r[].writeAll] | add // 0), unpinned: ([$r[].unpinned] | add // 0),
           list: ([$r[] | select(.writeAll > 0 or .unpinned > 0) | {repo, writeAll, unpinned}] | sort_by([-.writeAll, -.unpinned, .repo]) | .[0:10])}
      else error("no actions audit") end' ;;
  esac
}

# pf_secrets_rows <deploys>: the waiting projects (`deploys changed --json`, at most 20) with the scan of each
# (`deploys secrets <platform>:<name> --json`, which reads GitHub's compare of live and the branch). Nothing when the list
# does not read.
pf_secrets_rows() {
  local rows pl nm id sc
  rows="$(bash "$1" changed --json 2>/dev/null | jq -r 'if type == "array" then .[0:20][] | [(.platform // ""), (.name // ""), (.id // "")] | @tsv else error("no list") end' 2>/dev/null)" || return 0
  while IFS=$'\t' read -r pl nm id; do
    [ -n "$nm" ] || continue
    sc="$(bash "$1" secrets "${pl:+$pl:}$nm" --json 2>/dev/null)" || true
    jq -e 'type == "object"' <<<"${sc:-null}" >/dev/null 2>&1 || sc=null
    jq -nc --arg p "$pl" --arg n "$nm" --arg i "$id" --argjson s "$sc" '{platform: $p, name: $n, id: (if $i == "" then null else $i end), scan: $s}'
  done <<<"$rows"
  [ -n "$rows" ] || echo '{}'
}

# pf_fetch <part>: the part read anew through deploys itself (the network for all but claude), shaped; nothing on failure.
pf_fetch() {
  local s; s="$(pf_self)"
  case "$1" in
    budget) bash "$s" budget --json 2>/dev/null | jq -c '{shared: .}' 2>/dev/null
      [ ! -s "$CONFIG_DIR/project-budgets.json" ] || bash "$s" project-budget --json 2>/dev/null
      [ ! -s "$CONFIG_DIR/team-budgets.json" ] || bash "$s" team-budget --json 2>/dev/null ;;
    savings) bash "$s" ledger --json 2>/dev/null ;;
    domains) bash "$s" domains --json 2>/dev/null; bash "$s" domains-expiry --json --exit-zero 2>/dev/null ;;
    dns) bash "$s" dns-check --exit-zero --json 2>/dev/null ;;
    claude) bash "$s" desktop-sessions --json 2>/dev/null ;;
    secrets) pf_secrets_rows "$s" ;;
    health) bash "$s" health --no-ci --json 2>/dev/null ;;
    actions) bash "$s" actions-audit --json --exit-zero 2>/dev/null ;;
  esac | pf_shape "$1" 2>/dev/null
}

# pf_refresh <now> <force 0|1>: reads again the parts that are due (or all); a failed read keeps the old file.
pf_refresh() {
  local p f at d
  mkdir -p "$(pf_dir)" 2>/dev/null && chmod 700 "$(pf_dir)" 2>/dev/null || return 0
  for p in $PF_PARTS; do
    f="$(pf_dir)/$p.json"
    at="$(jq -r '.at // 0 | numbers' "$f" 2>/dev/null)" || at=0; [[ "${at:-}" =~ ^[0-9]+$ ]] || at=0
    [ "$2" = 1 ] || [ $(( $1 - at )) -ge "$(pf_interval "$p")" ] || continue
    d="$(pf_fetch "$p")" || d=""
    [ -n "$d" ] || continue
    jq -c --argjson at "$1" '{at: $at, data: .}' <<<"$d" 2>/dev/null | atomic_write "$f" 2>/dev/null || true
  done
}

# pf_cached <part> <now>: the kept part with its time ({asOf} added), or null when missing, unreadable or too old.
pf_cached() {
  local max; max=$(( $(pf_interval "$1") * 2 )); [ "$max" -ge 3600 ] || max=3600
  jq -c --argjson now "$2" --argjson max "$max" 'if (.at | type) == "number" and (.data | type) == "object" and ($now - .at) <= $max and .at <= $now + 300
    then .data + {asOf: (.at | todate)} else null end' "$(pf_dir)/$1.json" 2>/dev/null || echo null
}

pf_rates() {
  local rates="{}" pl r
  declare -F sv_rate >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
  declare -F sv_rate >/dev/null || { echo "$rates"; return 0; }
  for pl in vercel render; do
    r="$(sv_rate "$pl")"
    [[ "$r" =~ ^[0-9]+([.][0-9]+)?$ ]] || continue
    rates="$(jq -c --arg p "$pl" --argjson r "$r" '. + {($p): $r}' <<<"$rates")"
  done
  echo "$rates"
}

# pf_readonly: observer mode as `deploys` enforces it (require_write): {on, by} with by "env" (DEPLOYS_READONLY), "file"
# (`deploys readonly on`) or "team" (the shared observers list), so the iPhone can say why it should not deploy either.
# Where it comes from, never the path or the list.
pf_readonly() {
  local by="" w
  w="$(readonly_from)"
  case "$w" in "") ;; DEPLOYS_READONLY*) by="env" ;; *) by="file" ;; esac
  if [ -z "$by" ] && team_on && [ -n "$(team_observer_from 2>/dev/null)" ]; then by=team; fi
  if [ -n "$by" ]; then printf '{"on":true,"by":"%s"}' "$by"; else printf '{"on":false,"by":null}'; fi
}

# pf_slo <now>: stdin is the journal. {days, goalPercent, below, rows:[{project, deploys, failures, successPercent, met}]}
# (the worst 20, project as "Host/name") as `deploys slo` counts, or null without a goal of `deploys slo set`.
pf_slo() {
  local goal; goal="$(declare -F slo_saved_goal >/dev/null && slo_saved_goal)" || goal=""
  # Read the journal anyway: with pipefail, a `cat` cut off here (141) ends the whole feed.
  [ -n "$goal" ] || { cat >/dev/null; echo null; return 0; }
  slo_from "$1" 30 "$goal" 2>/dev/null | jq -c '{days, goalPercent, below, rows: (.rows | .[0:20] | map(.project |= .[0:120]))}' 2>/dev/null || echo null
}

# pf_build <now>: the whole feed.
pf_build() {
  local now="$1" jf local_ parts="{}" p cc slo
  jf="$(journal_all_file)"
  cc="$(jq -c '(.centers // {}) | if type == "object" then with_entries(select((.value | type) == "string" and (.key | length) <= 80) | .value |= .[0:60]) else {} end' \
    "$CONFIG_DIR/cost-centers.json" 2>/dev/null)" || cc=""
  [ -n "$cc" ] || cc='{}'
  local_="$( { [ ! -s "$jf" ] || cat "$jf"; } | pf_local_from "$now" "$(pf_rates)" "$cc")" || local_=""
  [ -n "$local_" ] || local_='{"deploys":null,"costs":null}'
  slo="$( { [ ! -s "$jf" ] || cat "$jf"; } | pf_slo "$now")"
  for p in $PF_PARTS; do parts="$(jq -c --arg p "$p" --argjson v "$(pf_cached "$p" "$now")" '. + {($p): $v}' <<<"$parts")"; done
  jq -c --arg f "$PF_FORMAT" --argjson v "$PF_VERSION" --argjson now "$now" --argjson fr "$(pf_freeze "$now")" --argjson oc "$(pf_oncall)" \
    --argjson ro "$(pf_readonly)" --argjson parts "$parts" --argjson slo "${slo:-null}" \
    --argjson td "$(pf_todo)" \
    '{format: $f, version: $v, at: ($now | todate)} + . + {freeze: $fr, oncall: $oc, readonly: $ro, slo: $slo, todo: $td} + $parts' <<<"$local_"
}

pf_print() {
  jq -r '
    def money: if . == null then "?" else "$\(. * 100 | round / 100)" end;
    def bar: . as $a | ($a | max) as $m | [$a[] | if . == 0 then "·" elif $m == 0 then "·"
      else ["▁","▂","▃","▄","▅","▆","▇","█"][((. * 8 / $m) | ceil) - 1 | if . < 0 then 0 elif . > 7 then 7 else . end] end] | join("");
    "For the iPhone (\(.at)):",
    (if .deploys then "  Deploys today: \(.deploys.total) (\(.deploys.failed) failed)  14 days: \(.deploys.perDay | bar)" else "  Deploys: unknown" end),
    (if .costs then "  Builds, 7 days: \(.costs.minutes) min, \(.costs.usd | money)\(if .costs.complete | not then " (not every platform has a price: deploys price)" else "" end)" else empty end),
    "  Deploy window: \(if .freeze.configured | not then "none" elif .freeze.closedNow then "closed now (\(.freeze.reason))" else "open now, \(.freeze.rules | length) rule(s)" end)",
    "  On call: \(.oncall.name // "nobody")",
    (if .slo then "  Deploy goal \(.slo.goalPercent)% (\(.slo.days) days): \(if .slo.below == 0 then "every project meets it" else "\(.slo.below) below: deploys slo" end)" else empty end),
    "  Observer mode: \(if .readonly.on then "on (\(.readonly.by)): the iPhone should not deploy either" else "off" end)",
    "  Budget: \(if .budget == null then "unknown" elif .budget.configured | not then "none" else "\(.budget.spentUsd | money) of \(.budget.monthlyUsd | money)" end)\(if (.budget.lines // []) | length > 0 then ", near or over a line: \(.budget.lines | map(.name) | join(", "))" else "" end)",
    "  Savings: \(if .savings == null then "unknown" else "\(.savings.usd | money), \(.savings.skipped) builds skipped since \(.savings.since // "?")" end)",
    "  Domains: \(if .domains == null then "unknown" else "\(.domains.total) checked, \(.domains.problems) to renew soon" end)",
    "  DNS: \(if .dns == null then "unknown" elif .dns.problems == 0 then "no problem in \(.dns.total) domain(s)" else "\(.dns.problems) of \(.dns.total) domain(s) do not point at their host: deploys dns-check" end)",
    "  Claude: \(if .claude == null then "unknown" else "\(.claude.running) running, \(.claude.waiting) waiting on you, \(.claude.done) done" end)",
    "  Secrets in waiting changes: \(if .secrets == null then "unknown" elif .secrets.found == 0 then "none found in \(.secrets.scanned) project(s)" else "\(.secrets.found) line(s) look like a secret: deploys secrets <project>" end)",
    "  Workflow permissions: \(if .actions == null then "unknown" elif .actions.writeAll == 0 then "no write-all in \(.actions.workflows) workflow(s)" else "\(.actions.writeAll) workflow(s) with permissions: write-all: deploys actions-audit" end)\(if (.actions.unpinned // 0) > 0 then ", \(.actions.unpinned) action(s) not pinned to a commit" else "" end)",
    (if [.budget, .savings, .domains, .dns, .claude, .secrets, .actions] | any(. == null) then "  Unknown parts are read with: deploys phone-feed --refresh" else empty end)'
}

# pf_status <now>: each kept part with its time, its interval and whether it is fresh, due, too old (shown as unknown),
# never read or damaged, and the size of the whole feed in bytes. Reads only.
pf_status() {
  local p f max rows="[]" at
  for p in $PF_PARTS; do
    f="$(pf_dir)/$p.json"; max=$(( $(pf_interval "$p") * 2 )); [ "$max" -ge 3600 ] || max=3600
    if [ ! -e "$f" ]; then at=never
    else at="$(jq -r 'if (.at | type) == "number" and (.data | type) == "object" then .at else "damaged" end' "$f" 2>/dev/null)" || at=damaged; fi
    rows="$(jq -c --arg p "$p" --arg at "${at:-damaged}" --argjson now "$1" --argjson iv "$(pf_interval "$p")" --argjson max "$max" '. + [
      ($at | tonumber? // null) as $t
      | {part: $p, intervalMinutes: ($iv / 60), at: (if $t == null then null else ($t | todate) end),
         ageMinutes: (if $t == null then null else (($now - $t) / 60 | floor) end),
         state: (if $at == "never" then "never" elif $t == null then "damaged" elif ($now - $t) > $max then "too old"
                 elif ($now - $t) >= $iv then "due" else "fresh" end)}]' <<<"$rows")"
  done
  jq -c --argjson b "$(pf_build "$1" | wc -c | tr -d ' ')" '{bytes: $b, parts: .}' <<<"$rows"
}

pf_status_print() {
  jq -r 'def age: if . == null then "" elif . < 120 then "\(.) min ago" elif . < 2880 then "\(. / 60 | floor) h ago" else "\(. / 1440 | floor) d ago" end;
    def pad($n): . + (" " * ([$n - length, 1] | max));
    "Parts kept for the iPhone (deploys phone-feed --refresh reads the due ones):",
    (.parts[] | "  \(.part | pad(9))\(.state | pad(9))\(.ageMinutes | age | pad(12))every \(if .intervalMinutes < 60 then "\(.intervalMinutes) min" else "\(.intervalMinutes / 60) h" end)"),
    "The whole feed: \(.bytes) bytes."'
}

x_phone_feed_main() {
  local refresh="" now only="" usage="Usage: deploys phone-feed [--refresh|--refresh-all] [--part <name>] [--json] | status [--json]"
  if [ "${1:-}" = status ]; then
    shift; [ "$#" = 0 ] || [ "$*" = --json ] || die_usage "Usage: deploys phone-feed status [--json]"
    [ "$#" = 0 ] || json=1
    if [ "${json:-0}" = 1 ]; then pf_status "$(pf_now)"; else pf_status "$(pf_now)" | pf_status_print; fi
    return 0
  fi
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --refresh) refresh="${refresh:-0}" ;;
      --refresh-all) refresh=1 ;;
      --part) case " $PF_PARTS " in *" ${2:-} "*) [ -n "${2:-}" ] ;; *) false ;; esac || die_usage "--part takes one of: $PF_PARTS"; only="$2"; shift ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  [ -z "$only" ] || [ -n "$refresh" ] || die_usage "--part goes with --refresh or --refresh-all. $usage"
  now="$(pf_now)"
  [ -z "$refresh" ] || PF_PARTS="${only:-$PF_PARTS}" pf_refresh "$now" "$refresh"
  if [ "${json:-0}" = 1 ]; then pf_build "$now"; else pf_build "$now" | pf_print; fi
}
