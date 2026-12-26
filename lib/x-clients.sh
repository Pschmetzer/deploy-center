# shellcheck shell=bash
# lib/x-clients.sh — `deploys clients`: what an agency owes and shows each client, from the journal and Vercel's charges.
# A client is a cost center (`deploys cost-centers set shop-* acme`); this adds the terms agreed with each one.
#
#   deploys clients [list]                                        the clients with their projects and terms
#   deploys clients set <client> [--markup <percent>] [--included <deploys a month>] [--contact <mail>] [--lang <xx>]
#   deploys clients remove <client>                               forgets the terms; the projects stay in their cost center
#   deploys clients invoice [--month YYYY-MM] [--csv [--decimal comma]]   build and runtime cost plus markup per client
#   deploys clients quota [--month YYYY-MM] [--exit-zero]         deploys used of those included; exit 1 when one is over
#   deploys clients report <client> [--month YYYY-MM]             the month as Markdown, as a record for a maintenance contract
#       --pictures <folder>: writes report.md there, with the before and after pictures `deploys shot-diff` took
#   deploys clients time [--month YYYY-MM] --format toggl|harvest [--fix-cap 120]   deploys and fixes as time entries (CSV)
#   deploys clients mail <client> [--month YYYY-MM] [--open]      the month's changes as a mail; --open: a draft in your mail program
#   deploys clients notes <client>                                `deploys ai notes` for each project, in the client's language
#
# Nothing here is sent, deployed or charged: a mail is a draft you send yourself. Only Vercel has charges to read. The terms
# live in clients.json ({"clients": {"acme": {"markup": 20, "included": 10, "contact": "…", "lang": "de"}}}). Months are UTC.
# Sourced by deploys; uses the cost center map and costc_month_costs (lib/x-cost-centers.sh), INSIGHTS_JQ (lib/insights.sh),
# journal_all_file, CONFIG_DIR, SELF, atomic_write, json_keep, table, die, die_usage, json.
# x-command: clients | per client (cost center): cost with your markup, deploys against the agreed number, a monthly report, time entries, a mail draft | deploys clients [list] | set <client> [--markup <percent>] [--included <n>] [--contact <mail>] [--lang <xx>] | remove <client> | invoice [--month YYYY-MM] [--csv [--decimal comma]] | quota [--month YYYY-MM] [--exit-zero] | report <client> [--month YYYY-MM] [--pictures <folder>] | time [--month YYYY-MM] --format toggl|harvest [--fix-cap 120] | mail <client> [--month YYYY-MM] [--lang en|de] [--open] | notes <client>

CLIENTS_USAGE="Usage: deploys clients [list] | set <client> [--markup <percent>] [--included <n>] [--contact <mail>] [--lang <xx>] | remove <client> | invoice|quota|time [--month YYYY-MM] | report|mail <client> [--month YYYY-MM] | report <client> --pictures <folder> | notes <client> (all options: deploys clients --help)"

clients_file() { echo "$CONFIG_DIR/clients.json"; }
# The terms as {client: {markup, included, contact, lang}}. A damaged file ends the command: terms that are not read would
# make an invoice without its markup.
clients_terms() {
  local f; f="$(clients_file)"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -ce '(.clients // {}) | if type == "object" and all(.[]; type == "object") then . else error end' "$f" 2>/dev/null \
    || die "$f could not be read (damaged JSON): fix it or move it away."
}

# clients_month <now> <YYYY-MM> <map> <terms>: stdin is the journal; {month, until, clients:[{client, projects, deploys, failures,
# rollbacks, fixes:[{project, from, to}], openFailures, okPercent, included, over, changes:[{project, titles}], entries}]}.
# A deploy counts once: a line that says it is live, or a start no line says the end of (a forced one too, but not one that
# "did not start"); its end may be up to two hours into the next month and counts there. okPercent is the part of the month in
# which no failed deploy was open, over the client's projects seen in the last year, quiet ones too: the state of the deploys,
# not a probe of the sites.
clients_month() {
  jq -cRs --argjson now "$1" --arg month "$2" --argjson m "$3" --argjson terms "$4" "$INSIGHTS_JQ$COSTC_CENTER_JQ"'
    ($month + "-01T00:00:00Z" | fromdateiso8601) as $a
    | ([($month[0:4] | tonumber), ($month[5:7] | tonumber)] | if .[1] == 12 then [.[0] + 1, 1] else [.[0], .[1] + 1] end
        | "\(.[0])-\(.[1] | tostring | if length < 2 then "0" + . else . end)-01T00:00:00Z" | fromdateiso8601) as $b
    | ([$b, $now] | min) as $end
    | def unstarted: .result == "forced" and ((.detail // "") | tostring | startswith("Tried to deploy"));
      # The starts without an end; one start may have two lines (the window and the budget, both forced).
      def starts: map(if .result == "forced" then .result = "other" | .detail = "Started, forced" else . end) | open_starts | sort_by(.t)
        | reduce .[] as $s ([]; if length > 0 and $s.t - .[-1].t <= 60 then . else . + [$s] end);
      [ split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null and .t < $b + 7200 and .t <= $now and (unstarted | not))
        | select((.platform | IN("cli", "claude", "disk") | not) and ((.name | type) == "string") and (prmerge_failed | not)) ]
    | group_by([(.platform | tostring | ascii_downcase), .name])
    | map(sort_by(.t) as $all | ($all | map(select(.t < $b))) as $l | ($l | map(select(.t >= $a))) as $in
        | ([ $in[] | select(.result == "live") ] + ($all | starts | map(select(.t >= $a and .t < $b)))) as $dep
        | ($l | outage_spans) as $o
        | ($o.done | map(select(.to >= $a))) as $fixed
        | ($fixed + (if $o.open == null then [] else [{from: $o.open, to: $end}] end)
            | map(.to - ([.from, $a] | max)) | map(select(. > 0)) | add // 0) as $down
        | {project: ($all[0].name | clean), client: center($all[0].name), seen: any($l[]; .t >= $a - 366 * 86400), deploys: ($dep | length),
           failures: ($in | map(select(.result == "failed")) | length), rollbacks: ($in | map(select(.result == "rollback")) | length),
           fixes: $fixed, open: ($o.open != null), down: $down,
           titles: ([ $in[] | (.prs // [])[]? | select((.title | type) == "string") | {n, title: (.title | clean)} ] | unique_by(.n) | map(.title)),
           builds: [ $in[] | select(.result == "live" or .result == "forced" or .result == "failed") | select((.seconds | type) == "number" and .seconds > 0)
             | {from: (.t - (.seconds | floor)), to: .t, result} ]})
    | map(select(.seen or .open)) | group_by(.client) | map(select(any(.[]; .deploys + .failures + .rollbacks + (.fixes | length) > 0 or .open)))
    | map(.[0].client as $c | ($terms[$c].included // null) as $inc | (map(.deploys) | add) as $d
        | {client: $c, projects: (map(.project) | unique), deploys: $d, failures: (map(.failures) | add), rollbacks: (map(.rollbacks) | add),
           fixes: [ .[] | .project as $p | .fixes[] | {project: $p, from, to} ], openFailures: (map(select(.open)) | length),
           okPercent: (if $end > $a then ((1 - (map(.down) | add) / (length * ($end - $a))) * 10000 | round / 100) else null end),
           included: $inc, over: (if $inc == null then null else ([$d - $inc, 0] | max) end),
           changes: [ .[] | select(.titles | length > 0) | {project, titles} ],
           builds: [ .[] | .project as $p | .builds[] | . + {project: $p} ]})
    | {month: $month, until: ($end | todate), complete: ($end == $b), clients: sort_by(.client)}'
}

# clients_invoice <month> <map> <terms>: stdin is costc_month_costs' JSON; cost and amount per client. What Vercel charges without
# naming a project (a seat, shared bandwidth, a build listed as "?") is its own line, "unassigned": never spread over the clients without a word.
clients_invoice() {
  jq -c --arg month "$1" --argjson m "$2" --argjson terms "$3" "$COSTC_CENTER_JQ"'
    def r2: . * 100 | round / 100;
    {month: $month, currency: (.currency // "USD"),
     rows: ([.projects[] | select(.name != "?") | . + {client: center(.name), runtime: ([(.total // .build) - .build, 0] | max)}] | group_by(.client)
       | map({client: .[0].client, projects: (map(.name) | sort), build: (map(.build) | add | r2), runtime: (map(.runtime) | add | r2),
              cost: (map(.build + .runtime) | add | r2), markup: ($terms[.[0].client].markup // 0)}
             | .amount = (.cost * (1 + .markup / 100) | r2)) | sort_by(.client)),
     unassigned: (.unassigned // 0 | r2)}'
}

clients_invoice_csv() {  # clients_invoice_csv <decimal: point|comma>: stdin is clients_invoice's JSON; one position per client
  jq -r --arg dec "$1" '(if $dec == "comma" then ";" else "," end) as $sep
    | def cell: tostring | (if test("^[=+@\t\r-]") then ([39] | implode) + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
      def num: (. * 100 | round | tostring) as $c | ("000" + $c)[-([($c | length), 3] | max):] | .[0:-2] + (if $dec == "comma" then "," else "." end) + .[-2:];
    (["client", "description", "month", "quantity", "unit_price", "currency"] | join($sep)),
    (. as $i | .rows[] | [(.client | cell), ("Hosting \($i.month): \(.projects | join(", "))" | cell), $i.month, "1", (.amount | num), $i.currency] | join($sep))'
}

clients_quota_print() {
  jq -r '"Deploys per client in \(.month)\(if .complete then "" else " so far" end):",
    (if (.clients | length) == 0 then "  No deploys in this month." else (.clients[] | "  \(.client): \(.deploys)" +
      (if .included == null then " (no number agreed)" elif .over > 0 then " of \(.included) included, \(.over) OVER" else " of \(.included) included, \(.included - .deploys) left" end)) end)'
}

# clients_report <client>: stdin is clients_month's JSON; Markdown.
clients_report() {
  jq -r --arg c "$1" 'def dur: if . >= 86400 then "\(. / 86400 * 10 | round / 10) d" elif . >= 3600 then "\(. / 3600 * 10 | round / 10) h" else "\(. / 60 | ceil) min" end;
    def md: gsub("(?<x>[\\\\`*_\\[\\]<>|#])"; "\\" + .x);
    . as $r | (.clients[] | select(.client == $c)) as $k | ($k.fixes | map(.to - .from) | sort) as $f
    | "# \($c | md): \(.month)\(if .complete then "" else " (until \(.until[0:10]))" end)", "",
      "| | |", "|---|---|",
      "| Projects | \($k.projects | map(md) | join(", ")) |",
      "| Deploys | \($k.deploys)\(if $k.included != null then " of \($k.included) included" else "" end) |",
      "| Failed deploys | \($k.failures) |",
      "| Rolled back | \($k.rollbacks) |",
      "| Time until a failure was fixed (median) | \(if ($f | length) == 0 then "no failure fixed" else ($f[(($f | length) - 1) / 2 | floor] | dur) end) |",
      "| Failures still open | \($k.openFailures) |",
      "| Time without a failed deploy | \($k.okPercent) % |",
      (if ($k.changes | length) > 0 then "", "## Changes", ($k.changes[] | "", "**\(.project | md)**", "", (.titles[] | "- " + md)) else empty end),
      "", "_From the deploy journal (UTC). The time without a failed deploy is about deploys; the sites themselves were not measured._"'
}

# clients_time <toggl|harvest> <cap in minutes>: stdin is clients_month's JSON; CSV in the importer's columns, local times. A build
# counts with its length, a failure with the time until the deploy that fixed it, at most <cap>: a proposal to correct, not a stopwatch.
clients_time() {
  jq -r --arg f "$1" --argjson cap "$2" 'def cell: tostring | (if test("^[=+@\t\r-]") then ([39] | implode) + . else . end) | "\"" + gsub("\""; "\"\"") + "\"";
    def two: tostring | if length < 2 then "0" + . else . end;
    [ .clients[] | .client as $c | (.builds[] | {s: .from, d: (.to - .from), p: .project, t: "Deploy (\(.result))"}), (.fixes[] | {s: .from, d: ([.to - .from, $cap * 60] | min), p: .project, t: "Fix of a failed deploy"}) | . + {c: $c} ]
    | sort_by(.s) as $e
    | if $f == "toggl" then "Client,Project,Description,Start date,Start time,Duration",
        ($e[] | [(.c | cell), (.p | cell), (.t | cell), (.s | strflocaltime("%Y-%m-%d")), (.s | strflocaltime("%H:%M:%S")), "\(.d / 3600 | floor | two):\(.d % 3600 / 60 | floor | two):\(.d % 60 | two)"] | join(","))
      else "Date,Client,Project,Task,Notes,Hours",
        ($e[] | [(.s | strflocaltime("%Y-%m-%d")), (.c | cell), (.p | cell), "\"Maintenance\"", (.t | cell), (.d / 36 | ceil / 100)] | join(",")) end'
}

# clients_mail <client> <en|de>: stdin is clients_month's JSON; {subject, body}. The titles without "feat(web):"; dependency and
# tooling changes only as a number, they mean nothing to a client.
clients_mail() {
  jq -c --arg c "$1" --arg l "$2" '
    def dull: test("^(chore|build|ci|test|tests|refactor|style|deps)(\\([^)]*\\))?!?:|^(Bump|Update dependency) "; "i");
    def plain: sub("^[a-z]+(\\([^)]*\\))?!?: *"; ""; "i") | (.[0:1] | ascii_upcase) + .[1:];
    (.clients[] | select(.client == $c)) as $k | ([$k.changes[].titles[] | select(dull)] | length) as $n
    | [ $k.changes[] | {project, titles: [.titles[] | select(dull | not) | plain]} | select(.titles | length > 0) ] as $ch
    | if $l == "de" then {subject: "Neu auf Ihrer Website im \(.month[5:7])/\(.month[0:4])",
        body: (["Guten Tag,", "", (if $ch == [] then "in diesem Monat gab es keine sichtbaren Änderungen." else "das ist in diesem Monat neu:" end)]
          + [ $ch[] | "", "\(.project):", (.titles[] | "- " + .) ]
          + (if $n > 0 then ["", "Dazu kommen \($n) technische Verbesserungen im Hintergrund."] else [] end) + ["", "Viele Grüße"] | join("\n"))}
      else {subject: "New on your website in \(.month)",
        body: (["Hello,", "", (if $ch == [] then "there were no visible changes this month." else "this is new this month:" end)]
          + [ $ch[] | "", "\(.project):", (.titles[] | "- " + .) ]
          + (if $n > 0 then ["", "Plus \($n) technical improvement\(if $n == 1 then "" else "s" end) in the background."] else [] end) + ["", "Best regards"] | join("\n"))} end'
}

# clients_pictures <month> <client> <folder>: stdin is clients_month's JSON; copies the last two pictures `deploys shot-diff`
# keeps of each of the client's live pages (previous.png, saved.png) into the folder and prints the Markdown that shows them.
# Only when the newer one was taken in the month: an old picture is not this month's change. A project whose picture folder
# another client's project shares ("a b" and "a-b", or only the case differs) is left out: one client must not see another's page.
clients_pictures() {
  local month="$1" c="$2" out="$3" j p pl key d f taken before md others
  j="$(cat)"
  others="$(jq -r --arg c "$c" '.clients[] | select(.client != $c) | .projects[]' <<<"$j" | while IFS= read -r p; do clients_shot_key "$p"; echo; done)"
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    ! grep -qixF -e "$(clients_shot_key "$p")" <<<"$others" || continue
    for pl in "${PROVIDERS[@]}"; do
      key="$pl-$(clients_shot_key "$p")"
      d="$CONFIG_DIR/shots/$key"
      [ -s "$d/previous.png" ] && [ -s "$d/saved.png" ] || continue
      taken="$(clients_day "$d/saved.png")"; before="$(clients_day "$d/previous.png")"
      [ "${taken%-*}" = "$month" ] || continue
      for f in before:previous after:saved; do
        cp "$d/${f#*:}.png" "$out/$key-${f%:*}.png" || die "Could not write into $out."
      done
      md="$(jq -rn --arg p "$p" '$p | gsub("(?<x>[\\\\`*_\\[\\]<>|#])"; "\\" + .x)')"
      printf '\n**%s** (%s)\n\n![Before, %s](%s-before.png)\n\n![After, %s](%s-after.png)\n' "$md" "$pl" "$before" "$key" "$taken" "$key"
    done
  done < <(jq -r --arg c "$c" '.clients[] | select(.client == $c) | .projects[]' <<<"$j")
}
# clients_shot_key <project>: the name part of its picture folder, as shot-diff builds it.
clients_shot_key() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-'; }
# clients_day <file>: the UTC day it was written.
clients_day() { jq -rn --argjson t "$(mtime "$1")" '$t | strftime("%Y-%m-%d")'; }

clients_set() {  # clients_set <client> [options]: adds to or changes that client's terms; an empty value removes one
  local c="${1:-}" add='{}' f
  cc_check_name "$c" "The client"; shift
  [ "$#" -gt 0 ] || die_usage "Nothing to set. $CLIENTS_USAGE"
  while [ "$#" -gt 0 ]; do
    [ "$#" -ge 2 ] || die_usage "$1 needs a value (\"\" removes it)"
    case "$1" in
      --markup) [ -z "$2" ] || [[ "$2" =~ ^[0-9]{1,3}(\.[0-9]{1,2})?$ ]] || die_usage "--markup takes a percentage, like 20"; add="$(jq -c --arg v "$2" '.markup = (if $v == "" then null else ($v | tonumber) end)' <<<"$add")" ;;
      --included) [ -z "$2" ] || [[ "$2" =~ ^[0-9]{1,4}$ ]] || die_usage "--included takes a number of deploys a month"; add="$(jq -c --arg v "$2" '.included = (if $v == "" then null else ($v | tonumber) end)' <<<"$add")" ;;
      --contact) [ -z "$2" ] || [[ "$2" =~ ^[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}$ ]] || die_usage "--contact takes one mail address"; add="$(jq -c --arg v "$2" '.contact = (if $v == "" then null else $v end)' <<<"$add")" ;;
      --lang) [ -z "$2" ] || [[ "$2" =~ ^[a-z][a-z]$ ]] || die_usage "--lang takes a two-letter language code like en, de or fr"; add="$(jq -c --arg v "$2" '.lang = (if $v == "" then null else $v end)' <<<"$add")" ;;
      *) die_usage "Unknown option $1. $CLIENTS_USAGE" ;;
    esac
    shift 2
  done
  f="$(clients_terms)" || exit 1
  jq -n --argjson t "$f" --arg c "$c" --argjson a "$add" '{clients: ($t + {($c): (($t[$c] // {}) + $a | with_entries(select(.value != null)))})}' \
    | atomic_write "$(clients_file)" || die "Could not write $(clients_file)."
  jq -r --arg c "$c" '.clients[$c] | "\($c): " + (if . == {} then "no terms" else (to_entries | map("\(.key) \(.value)") | join(", ")) end)' "$(clients_file)"
  costc_map | jq -e --arg c "$c" 'any(.[]; . == $c)' >/dev/null || echo "No project belongs to $c yet: deploys cost-centers set <project> $c"
}

x_clients_main() {
  local verb="${1:-list}" pics="" c="" month="" csv=0 dec=point fmt="" cap=120 lang="" open=0 zero=0 terms map now jf j costs p rc=0 url
  [ "$#" = 0 ] || shift
  case "$verb" in
    set) clients_set "$@"; return 0 ;;
    list|remove|invoice|quota|report|time|mail|notes) ;;
    *) die_usage "$CLIENTS_USAGE" ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --month) [[ "${2:-}" =~ ^20[0-9]{2}-(0[1-9]|1[0-2])$ ]] || die_usage "--month wants a month like 2026-11"; month="$2"; shift ;;
      --csv) csv=1 ;;
      --decimal) case "${2:-}" in point|comma) dec="$2" ;; *) die_usage "--decimal takes point or comma" ;; esac; shift ;;
      --format) case "${2:-}" in toggl|harvest) fmt="$2" ;; *) die_usage "--format takes toggl or harvest" ;; esac; shift ;;
      --fix-cap) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "--fix-cap takes minutes, 1 to 9999"; cap="$2"; shift ;;
      --lang) case "${2:-}" in en|de) lang="$2" ;; *) die_usage "--lang takes en or de here (other languages: deploys clients notes)" ;; esac; shift ;;
      --open) open=1 ;;
      --pictures) [ -n "${2:-}" ] && [ "${2#-}" = "$2" ] || die_usage "--pictures takes a folder"; pics="$2"; shift ;;
      --exit-zero) zero=1 ;;
      --json) json=1 ;;
      -*) die_usage "Unknown option $1. $CLIENTS_USAGE" ;;
      *) [ -z "$c" ] || die_usage "$CLIENTS_USAGE"; c="$1" ;;
    esac
    shift
  done
  case "$verb" in remove|report|mail|notes) [ -n "$c" ] || die_usage "Which client? $CLIENTS_USAGE" ;; *) [ -z "$c" ] || die_usage "$CLIENTS_USAGE" ;; esac
  [ "$verb" != time ] || [ -n "$fmt" ] || die_usage "clients time needs --format toggl or harvest"
  [ -z "$pics" ] || { [ "$verb" = report ] && [ "${json:-0}" != 1 ]; } || die_usage "--pictures goes with clients report, without --json"
  terms="$(clients_terms)" || exit 1
  json_keep "$(costc_file)"   # a damaged map would put every project under "(none)"
  map="$(costc_map)"; now="$(date +%s)"
  case "$verb" in
    list)
      j="$(jq -nc --argjson m "$map" --argjson t "$terms" '[(($m | [.[]]) + ($t | keys)) | unique[] as $c | {client: $c, projects: [$m | to_entries[] | select(.value == $c) | .key]} + ($t[$c] // {})]')"
      if [ "${json:-0}" = 1 ]; then echo "$j"
      elif [ "$j" = '[]' ]; then echo "No clients yet: deploys cost-centers set <project> <client>, then deploys clients set <client> --markup 20"
      else jq -r '.[] | "\(.client): \(if (.projects | length) == 0 then "no project" else (.projects | join(", ")) end)" + ([(.markup | values | "markup \(.) %"), (.included | values | "\(.) deploys a month"), (.contact | values), (.lang | values)] | if length == 0 then "" else " (" + join(", ") + ")" end)' <<<"$j"; fi
      return 0 ;;
    remove)
      jq -e --arg c "$c" 'has($c)' <<<"$terms" >/dev/null || die "$c has no terms (deploys clients list)."
      jq -n --argjson t "$terms" --arg c "$c" '{clients: ($t | del(.[$c]))}' | atomic_write "$(clients_file)" || die "Could not write $(clients_file)."
      echo "The terms of $c are gone; its projects stay in the cost center $c."; return 0 ;;
    invoice)
      # The month before by default: this month's charges are not complete.
      [ -n "$month" ] || month="$(jq -nr --argjson n "$now" '$n | gmtime | [.[0], .[1]] | if .[1] == 0 then [.[0] - 1, 12] else . end | "\(.[0])-\(.[1] | tostring | if length < 2 then "0" + . else . end)"')"
      is_enabled vercel || die "clients invoice reads Vercel's charges, and Vercel is off here (deploys providers enable vercel)."
      costs="$(costc_month_costs "$month")" || die "Could not read every day of $month from Vercel's charges."
      j="$(clients_invoice "$month" "$map" "$terms" <<<"$costs")" || die "Vercel's charges could not be split."
      if [ "$csv" = 1 ]; then clients_invoice_csv "$dec" <<<"$j"
        jq -r 'if .unassigned > 0 then "Not in the file: \(.unassigned) \(.currency) that Vercel charges without a project." else empty end' <<<"$j" >&2
      elif [ "${json:-0}" = 1 ]; then echo "$j"
      else jq -r '"Hosting cost per client in \(.month) (\(.currency), Vercel only):", (if (.rows | length) == 0 then "  No charges." else (.rows[] | "  \(.client): \(.amount) (build \(.build), runtime \(.runtime), markup \(.markup) %)") end),
          (if .unassigned > 0 then "  Without a project, in no line above: \(.unassigned)" else empty end)' <<<"$j"; fi
      return 0 ;;
    notes)
      [ -n "$lang" ] || lang="$(jq -r --arg c "$c" '.[$c].lang // "en"' <<<"$terms")"
      local names list='[]'
      # A prefix (shop-*) stands for the projects there are now: only then the list is read.
      if jq -e --arg c "$c" 'any(to_entries[]; .value == $c and (.key | endswith("*")))' <<<"$map" >/dev/null; then
        list="$("$SELF" list --json </dev/null 2>/dev/null)" || rc=1
        jq -e 'type == "array"' <<<"${list:-x}" >/dev/null 2>&1 || { list='[]'; rc=1; }
        [ "$rc" = 0 ] || echo "Not every project could be read (deploys list), so one of $c may be missing here." >&2
      fi
      names="$(jq -rn --argjson m "$map" --argjson l "$list" --arg c "$c" "$COSTC_CENTER_JQ"'[($m | to_entries[] | select(.value == $c and (.key | endswith("*") | not)) | .key),
        ($l[] | .name | strings | select(center(.) == $c))] | unique[]')"
      [ -n "$names" ] || [ "$rc" = 0 ] || return "$rc"
      [ -n "$names" ] || die "No project belongs to $c: deploys cost-centers set <project> $c"
      while IFS= read -r p; do
        printf '## %s\n\n' "$p"; "$SELF" ai notes "$p" --lang "$lang" </dev/null || rc=1; echo
      done <<<"$names"
      return "$rc" ;;
  esac
  [ -n "$month" ] || month="$(date -u +%Y-%m)"
  jf="$(journal_all_file)"
  j="$( { [ ! -s "$jf" ] || cat "$jf"; } | clients_month "$now" "$month" "$map" "$terms")" || die "The journal could not be read."
  case "$verb" in
    quota)
      if [ "${json:-0}" = 1 ]; then jq -c '{month, complete, clients: [.clients[] | {client, deploys, included, over}]}' <<<"$j"; else clients_quota_print <<<"$j"; fi
      [ "$zero" = 1 ] || ! jq -e 'any(.clients[]; (.over // 0) > 0)' <<<"$j" >/dev/null || return 1
      return 0 ;;
    time) clients_time "$fmt" "$cap" <<<"$j"; return 0 ;;
  esac
  jq -e --arg c "$c" 'any(.clients[]; .client == $c)' <<<"$j" >/dev/null || die "Nothing in the journal for $c in $month (deploys clients list)."
  if [ "$verb" = report ]; then
    if [ -n "$pics" ]; then
      ( umask 077; mkdir -p "$pics" ) || die "Could not make $pics."
      local text shots n
      text="$(clients_report "$c" <<<"$j")" || die "The report could not be written."
      shots="$(umask 077; clients_pictures "$month" "$c" "$pics" <<<"$j")" || exit 1
      n="$(grep -c '^!\[Before' <<<"$shots")" || true
      [ -z "$shots" ] || shots=$'\n## Before and after\n'"$shots"$'\n'
      # The footer of the report stays last.
      ( umask 077; printf '%s\n%s\n%s\n' "${text%$'\n\n'_From*}" "$shots" "_From${text##*$'\n\n'_From}" > "$pics/report.md" ) || die "Could not write $pics/report.md."
      echo "Written: $pics/report.md, with pictures of $n page$([ "$n" = 1 ] || echo s). Look at them before you send them."
      [ "$n" != 0 ] || echo "No pictures of $month: run deploys shot-diff <project> before and after a deploy."
      return 0
    fi
    if [ "${json:-0}" = 1 ]; then jq -c --arg c "$c" '{month, complete, until} + (.clients[] | select(.client == $c) | del(.builds))' <<<"$j"; else clients_report "$c" <<<"$j"; fi
    return 0
  fi
  [ -n "$lang" ] || lang="$(jq -r --arg c "$c" 'if .[$c].lang == "de" then "de" else "en" end' <<<"$terms")"
  j="$(clients_mail "$c" "$lang" <<<"$j" | jq -c --arg to "$(jq -r --arg c "$c" '.[$c].contact // ""' <<<"$terms")" '. + {to: $to}')"
  if [ "${json:-0}" = 1 ]; then echo "$j"; return 0; fi
  if [ "$open" = 0 ]; then jq -r '"To: \(if .to == "" then "(none: deploys clients set <client> --contact <mail>)" else .to end)", "Subject: \(.subject)", "", .body' <<<"$j"; return 0; fi
  # A draft in the mail program; whoever opened it reads it and sends it. A long body is cut: mail programs take only so much here.
  url="$(jq -r '"mailto:\(.to)?subject=\(.subject | @uri)&body=\(.body[0:6000] | gsub("\n"; "\r\n") | @uri)"' <<<"$j")"
  local no="The mail program did not open; without --open the text is printed."
  if command -v open >/dev/null 2>&1; then open "$url" || die "$no"; elif command -v xdg-open >/dev/null 2>&1; then xdg-open "$url" || die "$no"
  else die "No way to open a mail program here; without --open the text is printed."; fi
  echo "A draft for $c is open in your mail program. Nothing was sent."
}
