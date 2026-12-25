# shellcheck shell=bash
# lib/x-freeze-breaches.sh — `deploys freeze-breaches`: production deploys that went live inside a freeze of
# deploy-center.json (docs/TEAM.md) without a break glass, from the journal. A deploy from the host's dashboard or a git
# push during the freeze shows up here, as does one from another Mac that did not read the file:
#
#   deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]
#
# Counted: journal lines "live" and "rollback" (previews are free in a freeze) whose time falls inside a freeze (both ends
# included, in the freeze's own "tz", default UTC). A top-level freeze holds for every project of the file (for every
# project when the file lists none), one under projects.<name> for that project. A "forced" line of the same project in
# the 6 hours before (or 5 minutes after) is the break glass: the forced line is listed apart, the deploy it covers is not a
# breach. Exit 1 when there is a breach.
# The same rules as ios/App/FreezeBreach.swift; both are tested against ios/Tests/fixtures/freeze-breaches/cases.json.
# DEPLOYS_FREEZE_BREACHES_NOW (epoch seconds, with DEPLOYS_TESTING=1) fixes the clock for tests. Read only.
# Sourced by deploys; uses journal_file, TEAM_VALIDATE, die, die_usage, json.
# x-command: freeze-breaches | production deploys that went live inside a freeze of deploy-center.json without --force (journal; exit 1 when found) | deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]

fb_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_FREEZE_BREACHES_NOW:-}" ]; then echo "$DEPLOYS_FREEZE_BREACHES_NOW"; else date +%s; fi; }
# fb_epoch <YYYY-MM-DD> <HH:MM> <tz>: epoch seconds of that wall clock time in that zone (BSD date -j, or GNU date -d).
fb_epoch() { TZ="$3" date -j -f '%Y-%m-%d %H:%M:%S' "$1 $2:00" '+%s' 2>/dev/null || TZ="$3" date -d "$1 $2:00" '+%s' 2>/dev/null; }

# fb_freezes <file JSON> [<days back>]: [{project (null: top level), start, stop, reason}] with [start, stop) in epoch seconds.
fb_freezes() {
  local out='[]' p s u z r
  while IFS=$'\t' read -r p s u z r; do
    [ -n "$s" ] || continue
    [[ "$z" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] && { [ "$z" = UTC ] || [ -f "/usr/share/zoneinfo/$z" ]; } \
      || die "a freeze names an unknown time zone \"$z\""
    s="$(fb_epoch "${s% *}" "${s#* }" "$z")" && u="$(fb_epoch "${u% *}" "${u#* }" "$z")" || die "a freeze could not be read"
    out="$(jq -c --arg p "$p" --argjson s "$s" --argjson u "$u" --arg r "$r" '. + [{project:(if $p == "-" then null else $p end), start:$s, stop:$u, reason:$r}]' <<<"$out")"
  done < <(jq -r --argjson now "$(fb_now)" --argjson back "${2:-90}" "${HOLIDAYS_JQ-}${HOLIDAY_FREEZE_JQ-}"'
      def ends($x; $add): ($x | tostring | sub("T"; " ") | .[0:16]) as $v
        | if ($v | length) == 10 then ($v + "T12:00:00Z" | fromdateiso8601 + 86400 * $add | strftime("%Y-%m-%d")) + " 00:00"
          elif $add == 1 then ($v | .[0:10]) as $dd | ($v[11:16] | split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber) + 1) as $m
            | if $m == 1440 then ($dd + "T12:00:00Z" | fromdateiso8601 + 86400 | strftime("%Y-%m-%d")) + " 00:00"
              else "\($dd) \("0\($m / 60 | floor)" | .[-2:]):\("0\($m % 60)" | .[-2:])" end
          else $v end;
      def rows($p): if type == "array" then .[] else . end | select(type == "object") | holiday_freeze(days_from($now; -$back - 2); days_from($now; 2))
        | [$p, ends(.from; 0), ends(.to; 1), (.tz // "UTC"), ((.reason // "") | tostring | gsub("[\\x00-\\x1f]"; " ") | .[0:80])] | @tsv;
      (.freeze // [] | rows("-")), (.projects // {} | to_entries[] | .key as $k | .value.freeze // [] | rows($k))' <<<"$1")
  echo "$out"
}

# FREEZE_BREACH_JQ on the slurped journal with $fz (fb_freezes), $names (the file's projects, [] = all), $since, $until.
FREEZE_BREACH_JQ='
  def t: (.at // "") | tostring | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null);
  [.[] | select(type == "object") | . + {t: t} | select(.t != null and .t >= $since and .t <= $until and (.platform | IN("cli", "claude", "disk") | not))] as $j
  | def holds($f; $n): ($f.project == $n) or ($f.project == null and ($names == [] or ($names | index([$n]))));
    def hit: (.name // "") as $n | .t as $tt | [$fz[] | select(holds(.; $n) and .start <= $tt and $tt < .stop)][0];
    def glass($d): any($j[]; .result == "forced" and (.name // "") == ($d.name // "") and .t >= ($d.t - 21600) and .t <= ($d.t + 300));
    [$j[] | select(.result == "live" or .result == "rollback" or .result == "forced") | . as $d | hit as $f | select($f != null)
     | {at, platform:(.platform // null), name:(.name // ""), result, freeze:(if $f.reason == "" then "freeze" else "freeze: " + $f.reason end),
        kind:(if .result == "forced" then "glass" elif glass($d) then "covered" else "breach" end)}]
  | {breaches: map(select(.kind == "breach") | del(.kind)), breakGlass: map(select(.kind == "glass") | del(.kind))}'

x_freeze_breaches_main() {
  local file="" days=90 exitzero="" f fz now jf r probs
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --file) file="${2:-}"; shift ;;
      --days) days="${2:-}"; shift ;;
      --exit-zero) exitzero=1 ;;
      *) die_usage "Usage: deploys freeze-breaches [--file deploy-center.json] [--days 90] [--json] [--exit-zero]" ;;
    esac
    shift
  done
  [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 3650 ] || die_usage "--days is a number from 1 to 3650"
  if [ -z "$file" ]; then
    if [ -f deploy-center.json ]; then file=deploy-center.json; elif [ -f .deploy-center.json ]; then file=.deploy-center.json
    else die_usage "no deploy-center.json here: run it in the repo, or name one with --file"; fi
  fi
  [ -f "$file" ] || die_usage "no such file: $file"
  f="$(jq -c . "$file" 2>/dev/null)" || die "$file is not JSON"
  probs="$(jq -r "$TEAM_VALIDATE" <<<"$f" 2>/dev/null)" || probs="the file could not be checked"
  [ -z "$probs" ] || die "$file has problems (deploys team validate):
$probs"
  fz="$(fb_freezes "$f" "$days")" || exit 1
  now="$(fb_now)"; jf="$(journal_all_file)"
  r="$( { [ -s "$jf" ] && cat "$jf" || true; } | jq -R 'try fromjson catch null' | jq -s -c --argjson fz "$fz" \
        --argjson names "$(jq -c '.projects // {} | keys' <<<"$f")" --argjson since "$((now - days * 86400))" --argjson until "$now" \
        "$FREEZE_BREACH_JQ")" || die "the journal could not be read"
  r="$(jq -c --argjson d "$days" --argjson n "$(jq length <<<"$fz")" '. + {days:$d, freezes:$n}' <<<"$r")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
  else
    jq -r '"Freeze breaches, last \(.days) days (\(.freezes) freeze(s) in the file):",
      (if .breaches == [] then "  none" else (.breaches[] | "  \(.at) \(.platform // "?") \(.name) \(.result) in the \(.freeze)") end),
      (if .breakGlass != [] then "Break glass (--force), not counted: \(.breakGlass | length)", (.breakGlass[] | "  \(.at) \(.name) \(.result) in the \(.freeze)") else empty end)' <<<"$r"
  fi
  [ -n "$exitzero" ] || [ "$(jq '.breaches | length' <<<"$r")" = 0 ] || return 1
  return 0
}
