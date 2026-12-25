# shellcheck shell=bash
# lib/x-otel.sh — `deploys otel`: finished deploys as OpenTelemetry spans (start, end, result), for a collector of your own.
#
#   deploys otel [--days 1] [--project <p>]     the spans as OTLP/HTTP JSON on stdout; nothing is sent
#   deploys otel --send [--days 1] [--yes]      to $OTEL_EXPORTER_OTLP_ENDPOINT/v1/traces; without --yes only what would go
#   deploys otel --send --again --yes           also what was sent before
#
# One span per journal line that says how a deploy ended: its end is the line's time, its start that minus the build
# length (no length: a span of no duration). Ids are made from the line itself, so the same deploy has the same ids every
# time. The time of the newest deploy sent is kept per endpoint and project (otel-sent.json): a cron job may ask for a day
# and sends each deploy once; the ids of that newest second are kept too, so a second deploy of the same second still goes.
# OTEL_EXPORTER_OTLP_HEADERS may hold one header (Authorization=Bearer …); it reaches curl on
# stdin only. Details of the journal are not sent. Sourced by deploys; uses journal_all_file, insights_window, INSIGHTS_JQ
# (lib/insights.sh), http_call (lib/http.sh), sha256_stdin, CONFIG_DIR, atomic_write, require_write, die and die_usage.
# x-command: otel | finished deploys as OpenTelemetry spans (start, end, result), printed or sent to your own collector | deploys otel [--days 1] [--project <p>] [--send [--again] [--yes]]

OTEL_USAGE="Usage: deploys otel [--days 1] [--project <p>] [--send [--again] [--yes]]"

# otel_rows <now> <days> <project> <after: Unix seconds or 0>: stdin is the journal; one row per finished deploy, oldest first.
otel_rows() {
  insights_window "$1" "$2" | jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" --argjson after "$4" "$INSIGHTS_JQ"'
    lines($now; $days) | map(select((.platform | IN("cli", "claude", "disk") | not) and (.result | IN("live", "forced", "failed", "cancelled", "rollback")))
      | select($project == "" or ((.name // "") | tostring) == $project) | select(.t >= $after)
      | {t, seconds: ((.seconds | numbers | select(. > 0 and . < 86400) | floor) // 0), platform: (.platform // "" | clean),
         name: (.name // "" | clean), result, sha: ((.sha | strings | select(test("^[0-9a-f]{7,64}$"))) // null)}) | sort_by(.t)'
}

# otel_ids: stdin is the rows; prints one sha256 per row, of the row itself.
otel_ids() { local r; jq -c '.[]' | while IFS= read -r r; do printf '%s' "$r" | sha256_stdin; done; }

# otel_payload <file with the ids>: stdin is the rows; the OTLP JSON (trace ids 32, span ids 16 hex digits).
otel_payload() {
  jq -c --rawfile ids "$1" '($ids | split("\n")) as $h
    | def s($k; $v): if $v == null or $v == "" then empty else {key: $k, value: {stringValue: $v}} end;
    {resourceSpans: [{resource: {attributes: [s("service.name"; "deploy-center")]}, scopeSpans: [{scope: {name: "deploys"},
      spans: [ range(0; length) as $i | .[$i] | {traceId: $h[$i][0:32], spanId: $h[$i][32:48], name: "deploy \(.name)", kind: 1,
        startTimeUnixNano: "\(.t - .seconds)000000000", endTimeUnixNano: "\(.t)000000000",
        attributes: [s("deploy.project"; .name), s("deploy.platform"; .platform), s("deploy.result"; .result), s("vcs.ref.head.revision"; .sha)],
        status: (if .result == "failed" then {code: 2} elif (.result | IN("live", "forced")) then {code: 1} else {code: 0} end)} ]}]}]}'
}

# otel_header: the one header of OTEL_EXPORTER_OTLP_HEADERS as "Name: value" (values may be percent-encoded: %20, %3D), or nothing.
otel_header() {
  local h="${OTEL_EXPORTER_OTLP_HEADERS:-}" n v
  [ -n "$h" ] || return 0
  case "$h" in *,*) die "OTEL_EXPORTER_OTLP_HEADERS may hold one header here, like Authorization=Bearer …" ;; *=*) ;; *) die "OTEL_EXPORTER_OTLP_HEADERS wants name=value" ;; esac
  n="${h%%=*}"; v="${h#*=}"; v="${v//%20/ }"; v="${v//%3D/=}"; v="${v//%3d/=}"
  [[ "$n" =~ ^[A-Za-z0-9-]+$ ]] || die "OTEL_EXPORTER_OTLP_HEADERS: the header's name has a character it cannot have"
  printf '%s: %s' "$n" "$v"
}

x_otel_main() {
  local days=1 project="" send=0 again=0 yes=0 jf now after=0 rows n ids payload url key seen done='[]' ans rej
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|????*) die_usage "--days takes 1 to 366" ;; esac; days="$((10#$2))"; shift
              [ "$days" -ge 1 ] && [ "$days" -le 366 ] || die_usage "--days takes 1 to 366" ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project name"; project="$2"; shift ;;
      --send) send=1 ;;
      --again) again=1 ;;
      --yes) yes=1 ;;
      *) die_usage "Unknown option $1. $OTEL_USAGE" ;;
    esac
    shift
  done
  [ "$send" = 1 ] || [ "$yes$again" = 00 ] || die_usage "--yes and --again belong to --send. $OTEL_USAGE"
  if [ "$send" = 1 ]; then
    url="${OTEL_EXPORTER_OTLP_ENDPOINT:-}"; url="${url%/}"
    [ -n "$url" ] || die "No collector: set OTEL_EXPORTER_OTLP_ENDPOINT, for example http://localhost:4318"
    [[ "$url" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] || die "OTEL_EXPORTER_OTLP_ENDPOINT must be a plain http(s) address without a query"
    [ "$yes" != 1 ] || require_write "otel"
    key="$url|$project"
    if [ "$again" = 0 ] && [ -s "$CONFIG_DIR/otel-sent.json" ]; then
      after="$(jq -r --arg k "$key" 'if type == "object" then (.[$k] // {t: 0} | .t | numbers | floor) else error end' "$CONFIG_DIR/otel-sent.json" 2>/dev/null)" && [ -n "$after" ] \
        && done="$(jq -c --arg k "$key" '[.[$k].ids[]? | strings]' "$CONFIG_DIR/otel-sent.json" 2>/dev/null)" \
        || die "$CONFIG_DIR/otel-sent.json could not be read (fix or remove it; then every deploy of --days is sent again)."
    fi
  fi
  jf="$(journal_all_file)"; now="$(date +%s)"
  rows="$( { [ ! -s "$jf" ] || cat "$jf"; } | otel_rows "$now" "$days" "$project" "$after")" || die "The journal could not be read."
  ids="$(mktemp)" || die "No temp file could be written."
  trap_fn exit_rm "$ids"
  otel_ids <<<"$rows" > "$ids"
  n="$(jq length <<<"$rows")"
  [ "$(grep -cE '^[0-9a-f]{64}$' "$ids")" = "$n" ] || die "No sha256 tool (shasum or sha256sum), so the spans have no ids."
  if [ "$done" != '[]' ]; then
    rows="$(jq -c --rawfile ids "$ids" --argjson d "$done" '($ids | split("\n")) as $h | [range(0; length) as $i | select($h[$i] | IN($d[]) | not) | .[$i]]' <<<"$rows")"
    otel_ids <<<"$rows" > "$ids"; n="$(jq length <<<"$rows")"
  fi
  if [ "$send" = 1 ] && [ "$n" = 0 ]; then echo "No finished deploy to send."; return 0; fi
  if [ "$send" = 1 ] && [ "$yes" != 1 ]; then echo "Would send $n deploy(s) to $url/v1/traces. Do it: add --yes"; return 0; fi
  payload="$(otel_payload "$ids" <<<"$rows")" || die "The spans could not be made."
  if [ "$send" = 0 ]; then jq . <<<"$payload"; return 0; fi
  # Under `bash -x` the trace would print the header: off from here until the call is over (http_call does the same for itself).
  local hdr xt=""; case $- in *x*) xt=1; set +x ;; esac
  hdr="$(otel_header)" || exit 1
  # Plain http for Coolify is a yes to Coolify only, not to the collector.
  ans="$(DEPLOYS_COOLIFY_ALLOW_HTTP="" HTTP_AUTH="${hdr:-X-Sender: deploy-center}" HTTP_FIX="OTEL_EXPORTER_OTLP_HEADERS" HTTP_MAX_TIME=20 \
    http_call "The collector" POST "$url/v1/traces" "$payload")" || exit 1
  hdr=""
  [ -z "$xt" ] || set -x  # secrets-ok: restores a trace the caller had on
  seen="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/otel-sent.json" 2>/dev/null)" && [ -n "$seen" ] || seen='{}'
  # The newest second and the ids in it; those of the same second sent before stay.
  jq --argjson s "$seen" --arg k "$key" --rawfile ids "$ids" '($ids | split("\n")) as $h | .[-1].t as $t | ($s[$k].t // 0) as $o
      | [range(0; length) as $i | select(.[$i].t == $t) | $h[$i]] as $new
      | $s + {($k): (if $o > $t then $s[$k] else {t: $t, ids: ($new + (if $o == $t then $s[$k].ids else [] end) | unique)} end)}' <<<"$rows" | atomic_write "$CONFIG_DIR/otel-sent.json" \
    || echo "Warning: could not write $CONFIG_DIR/otel-sent.json; the next run sends these again" >&2
  # A 2xx may still have dropped some (partialSuccess); OTLP says not to send those again, so they count as sent.
  rej="$(jq -r '.partialSuccess.rejectedSpans // 0 | tostring | select(test("^[1-9][0-9]*$"))' <<<"$ans" 2>/dev/null)" || rej=""
  [ -z "$rej" ] || die "The collector took the request but rejected $rej of $n deploy(s): $(jq -r '.partialSuccess.errorMessage // "no reason given" | tostring | gsub("[[:cntrl:]]"; " ") | .[0:200]' <<<"$ans"). They are not sent again without --again."
  echo "Sent $n deploy(s) to $url/v1/traces."
}
