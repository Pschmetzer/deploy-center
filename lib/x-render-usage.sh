# shellcheck shell=bash
# lib/x-render-usage.sh — `deploys render-usage`: plan, deploy minutes and bandwidth of each Render service. Reads only.
#
#   deploys render-usage [<service>...] [--days <n>] [--json]
#
# GET /v1/services (the plan stands in serviceDetails), GET /v1/services/{id}/deploys and GET /v1/metrics/bandwidth
# (https://api-docs.render.com/reference/get-bandwidth: resource, startTime, endTime; a list of series, each with a unit
# and values). Render has no billing API and none for build minutes: the minutes are each deploy's start to finish in the
# period (an estimate; it holds queue and rollout time too), priced only with your own price (deploys price set render).
# Bandwidth is what the metrics answer holds; an answer that is refused or has a unit not known here is "not known",
# never 0, and the period Render keeps depends on your plan there. Exit 0, or 2 when not all could be read.
# Sourced by deploys; uses die_usage, json, render_services, render_call, render_list (lib/x-render-expiry.sh),
# sv_rates_by_host and load_savings (lib/savings.sh), DEPLOYS_NOW (tests).
# x-command: render-usage | plan, deploy minutes (estimate) and bandwidth of each Render service (reads only) | deploys render-usage [<service>...] [--days <n>] [--json]

# ru_iso <epoch>: UTC as Render takes it (GNU and BSD date).
ru_iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

# ru_row <service JSON> <deploys JSON or null> <bandwidth answer or null> <since epoch> <until epoch>: one service. Pure
# (stdin: the three JSON values, one a line).
ru_row() {
  jq -cs --argjson from "$1" --argjson to "$2" '
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:160];
    def ts: (. // "" | tostring | sub("\\.[0-9]+"; "") | sub("\\+00:00$"; "Z") | try fromdateiso8601 catch null);
    def mb: (. // "" | ascii_downcase) as $u
      | {b: 0.000001, byte: 0.000001, bytes: 0.000001, kb: 0.001, mb: 1, gb: 1000}[$u] // null;
    .[0] as $s | .[1] as $d | .[2] as $b
    | (if $d == null then null else
        [$d[] | select(.createdAt | ts | . != null and . >= $from and . <= $to)
          | ((.startedAt // .createdAt) | ts) as $a | (.finishedAt | ts) as $z
          | select($a != null and $z != null and $z >= $a) | $z - $a] end) as $secs
    | (if ($b | type) != "array" or any($b[]; (.unit | mb) == null or (.values | type) != "array") then null
       else [$b[] | (.unit | mb) as $f | .values[] | .value | numbers | . * $f] | add // 0 end) as $mbytes
    | {service: ($s.name // $s.id | clean), id: ($s.id | clean), type: ($s.type // null),
       plan: ($s.serviceDetails.plan? // null), deploys: (if $secs == null then null else ($secs | length) end),
       minutes: (if $secs == null then null else (($secs | add // 0) / 60 * 100 | round / 100) end),
       bandwidthGB: (if $mbytes == null then null else ($mbytes / 1000 * 1000 | round / 1000) end),
       bandwidthUnknown: (if $mbytes != null then null
         elif ($b | type) == "array" then "unit not known: \([$b[] | .unit // "none" | clean] | unique | join(", "))"
         else "not read" end)}'
}

x_render_usage_main() {
  local usage="Usage: deploys render-usage [<service>...] [--days <n>] [--json]" days=30 names=() want svcs now since row id dep bw out='[]' entry rate="null" bad=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --json) json=1 ;;
      --days) [ "$#" -gt 1 ] || die_usage "$usage"; shift; days="$1" ;;
      -*) die_usage "$usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*|0*|????*) die_usage "--days takes a number of days (1 to 999). $usage" ;; esac
  want="$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')"
  svcs="$( (render_services) )" || return 2
  jq -e 'all(.[]; (.id? | type) == "string" and (.id | test("^[A-Za-z0-9-]+$")))' <<<"$svcs" >/dev/null 2>&1 || { echo "Render: the list of services could not be read" >&2; return 2; }
  local missing; missing="$(jq -r --argjson n "$want" '($n - [.[].name]) | join(", ")' <<<"$svcs")"
  [ -z "$missing" ] || die_usage "no Render service named $missing"
  declare -F sv_rates_by_host >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
  ! declare -F sv_rates_by_host >/dev/null || rate="$(sv_rates_by_host | jq '.render // null')"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  since=$((now - days * 86400))
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    id="$(jq -r .id <<<"$row")"
    dep="$(render_list "/services/$id/deploys?limit=100&createdAfter=$(ru_iso "$since")" deploy)" || { dep=null; bad=1; }
    bw="$( (render_call GET "/metrics/bandwidth?resource=$id&startTime=$(ru_iso "$since")&endTime=$(ru_iso "$now")") )" \
      && bw="$(jq -c . <<<"$bw" 2>/dev/null)" && [ -n "$bw" ] || { bw=null; bad=1; }
    entry="$(printf '%s\n%s\n%s\n' "$row" "$dep" "$bw" | ru_row "$since" "$now")" || { bad=1; continue; }
    out="$(printf '%s\n%s\n' "$out" "$entry" | jq -cs '.[0] + [.[1]]')"
  done < <(jq -c --argjson n "$want" '[.[] | select(($n | length) == 0 or (.name as $x | $n | index($x)))] | sort_by(.name) | .[]' <<<"$svcs")
  out="$(jq -c --argjson r "$rate" --argjson d "$days" '
    def r2: . * 100 | round / 100;
    map(. + {usd: (if $r == null or .minutes == null then null else (.minutes * $r | r2) end)}) as $s
    | {days: $d, estimate: true, usdPerMinute: $r, services: $s,
       minutes: (if any($s[]; .minutes == null) then null else ($s | map(.minutes) | add // 0 | r2) end),
       bandwidthGB: (if any($s[]; .bandwidthGB == null) then null else ($s | map(.bandwidthGB) | add // 0 | . * 1000 | round / 1000) end),
       usd: (if $r == null or any($s[]; .usd == null) then null else ($s | map(.usd) | add // 0 | r2) end)}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '
      def n(u): if . == null then "not known" else "\(.) \(u)" end;
      if (.services | length) == 0 then "No Render services."
      else "Render, last \(.days) day(s); minutes are an estimate from the deploys:",
        (.services[] | "  \(.service)  plan \(.plan // "not given")  \(.minutes | n("min"))\(if .usd != null then " · $\(.usd)" else "" end)  \(if .bandwidthGB != null then "\(.bandwidthGB) GB sent" else "bandwidth \(.bandwidthUnknown)" end)"),
        "  total  \(.minutes | n("min"))\(if .usd != null then " · $\(.usd)" else "" end)  \(.bandwidthGB | n("GB sent"))",
        (if .usdPerMinute == null then "No price of a build minute is set: deploys price set render <usd>." else empty end)
      end' <<<"$out"
  fi
  [ "$bad" = 0 ] || return 2
}
