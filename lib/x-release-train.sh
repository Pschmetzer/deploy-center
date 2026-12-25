# shellcheck shell=bash
# lib/x-release-train.sh — `deploys release-train`: when the next release trains of a team leave, from "releaseTrain" in
# deploy-center.json (docs/TEAM.md): fixed days and one time in one time zone, and the projects that ride along.
#
#   "releaseTrain": { "days": ["wed"], "at": "14:00", "tz": "Europe/Berlin", "projects": ["shop-web", "shop-api"] }
#
#   deploys release-train [--file deploy-center.json] [--next 4] [--json]
#
# A departure inside a top-level "freeze" of the same file (both ends included, in the freeze's own "tz", default UTC)
# is listed as skipped, with the reason. Without "projects" every project of the file that is not ignored rides along.
# It only shows: nothing starts on its own. A train leaves when someone runs `deploys deploy` for its projects.
# The same rules as ios/App/ReleaseTrain.swift; both are tested against ios/Tests/fixtures/release-train/cases.json.
# DEPLOYS_RELEASE_TRAIN_NOW (epoch seconds, with DEPLOYS_TESTING=1) fixes the clock for tests.
# Sourced by deploys; uses die, die_usage, json.
# x-command: release-train | when the next release trains of deploy-center.json leave (days, time, zone), skipping freezes; only shows | deploys release-train [--file deploy-center.json] [--next 4] [--json]

rt_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_RELEASE_TRAIN_NOW:-}" ]; then echo "$DEPLOYS_RELEASE_TRAIN_NOW"; else date +%s; fi; }
# rt_epoch <YYYY-MM-DD> <HH:MM> <tz>: epoch seconds of that wall clock time in that zone (BSD date -j, or GNU date -d).
rt_epoch() { TZ="$3" date -j -f '%Y-%m-%d %H:%M:%S' "$1 $2:00" '+%s' 2>/dev/null || TZ="$3" date -d "$1 $2:00" '+%s' 2>/dev/null; }
# rt_fmt <epoch> <format> <tz>
rt_fmt() { TZ="$3" LC_ALL=C date -r "$1" "+$2" 2>/dev/null || TZ="$3" LC_ALL=C date -d "@$1" "+$2"; }
rt_zone_ok() {
  [[ "$1" =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]] || return 1
  [ "$1" = UTC ] || [ -f "/usr/share/zoneinfo/$1" ]
}

# rt_departures <file JSON> <now epoch> <count>: one JSON line {train, projects, departures:[{date, day, at, tz, epoch, skipped}]}.
rt_departures() {
  local f="$1" now="$2" want="$3" tz at days today i=0 found=0 d w e fz='[]' line s u skip deps='[]'
  tz="$(jq -r '.releaseTrain.tz // "UTC"' <<<"$f")"
  at="$(jq -r '.releaseTrain.at // empty' <<<"$f")"
  days="$(jq -c '[.releaseTrain.days[]? | ascii_downcase | .[0:3]]' <<<"$f")"
  # Each freeze as [start, end) in epoch seconds: a date alone is its whole day, HH:MM that whole minute.
  while IFS=$'\t' read -r s u ftz reason; do
    [ -n "$s" ] || continue
    rt_zone_ok "$ftz" || die "a freeze names an unknown time zone \"$ftz\""
    s="$(rt_epoch "${s% *}" "${s#* }" "$ftz")" || die "a freeze could not be read"
    u="$(rt_epoch "${u% *}" "${u#* }" "$ftz")" || die "a freeze could not be read"
    fz="$(jq -c --argjson s "$s" --argjson u "$u" --arg r "$reason" '. + [{start:$s, stop:$u, reason:$r}]' <<<"$fz")"
  done < <(jq -r --argjson now "$now" "${HOLIDAYS_JQ-}${HOLIDAY_FREEZE_JQ-}"'
      .freeze // [] | if type == "array" then .[] else . end | select(type == "object") | holiday_freeze(days_from($now; -2); days_from($now; 100))
      | def ends($x; $add): ($x | tostring | sub("T"; " ") | .[0:16]) as $v
          | if ($v | length) == 10 then ($v + "T12:00:00Z" | fromdateiso8601 + 86400 * $add | strftime("%Y-%m-%d")) + " 00:00"
            elif $add == 1 then ($v | .[0:10]) as $dd | ($v[11:16] | split(":") | (.[0] | tonumber) * 60 + (.[1] | tonumber) + 1) as $m
              | if $m == 1440 then ($dd + "T12:00:00Z" | fromdateiso8601 + 86400 | strftime("%Y-%m-%d")) + " 00:00"
                else "\($dd) \("0\($m / 60 | floor)" | .[-2:]):\("0\($m % 60)" | .[-2:])" end
            else $v end;
        [ends(.from // "1970-01-02"; 0), ends(.to // "9999-12-30"; 1), (.tz // "UTC"), ((.reason // "") | tostring | gsub("[\\x00-\\x1f]"; " ") | .[0:80])] | @tsv' <<<"$f")
  today="$(rt_fmt "$now" '%Y-%m-%d' "$tz")"
  while [ "$found" -lt "$want" ] && [ "$i" -le 92 ]; do
    line="$(jq -nr --arg d "$today" --argjson i "$i" '($d + "T12:00:00Z") | fromdateiso8601 + $i * 86400 | strftime("%Y-%m-%d %a") | ascii_downcase')"
    i=$((i + 1)); d="${line% *}"; w="${line#* }"
    jq -e --arg w "$w" 'index($w) != null' <<<"$days" >/dev/null || continue
    e="$(rt_epoch "$d" "$at" "$tz")" || continue
    [ "$e" -gt "$now" ] || continue
    skip="$(jq -r --argjson e "$e" '[.[] | select(.start <= $e and $e < .stop)][0] | if . == null then "" else "freeze" + (if .reason != "" then ": " + .reason else "" end) end' <<<"$fz")"
    deps="$(jq -c --arg d "$d" --arg w "$w" --arg at "$at" --arg tz "$tz" --argjson e "$e" --arg s "$skip" \
      '. + [{date:$d, day:$w, at:$at, tz:$tz, epoch:$e, skipped:(if $s == "" then null else $s end)}]' <<<"$deps")"
    found=$((found + 1))
  done
  jq -c --argjson deps "$deps" '{train: .releaseTrain,
    projects: (.releaseTrain.projects // ([.projects // {} | to_entries[] | select(.value.ignored != true) | .key] - (.ignored // [])) | sort),
    departures: $deps}' <<<"$f"
}

x_release_train_main() {
  local file="" next=4 f now r probs
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --file) file="${2:-}"; shift ;;
      --next) next="${2:-}"; shift ;;
      *) die_usage "Usage: deploys release-train [--file deploy-center.json] [--next 4] [--json]" ;;
    esac
    shift
  done
  [[ "$next" =~ ^[0-9]+$ ]] && [ "$next" -ge 1 ] && [ "$next" -le 20 ] || die_usage "--next is a number from 1 to 20"
  if [ -z "$file" ]; then
    if [ -f deploy-center.json ]; then file=deploy-center.json; elif [ -f .deploy-center.json ]; then file=.deploy-center.json
    else die_usage "no deploy-center.json here: run it in the repo, or name one with --file"; fi
  fi
  [ -f "$file" ] || die_usage "no such file: $file"
  f="$(jq -c . "$file" 2>/dev/null)" || die "$file is not JSON"
  probs="$(jq -r "$TEAM_VALIDATE" <<<"$f" 2>/dev/null)" || probs="the file could not be checked"
  [ -z "$probs" ] || die "$file has problems (deploys team validate):
$probs"
  [ "$(jq -r '.releaseTrain | type' <<<"$f")" = object ] || die "$file has no \"releaseTrain\" (docs/TEAM.md)"
  rt_zone_ok "$(jq -r '.releaseTrain.tz // "UTC"' <<<"$f")" || die "releaseTrain names an unknown time zone"
  now="$(rt_now)"
  r="$(rt_departures "$f" "$now" "$next")" || exit 1
  if [ "${json:-0}" = 1 ]; then jq --argjson now "$now" '. + {now:$now}' <<<"$r"; return 0; fi
  jq -r --argjson now "$now" '
    def ago: (. - $now) as $s | if $s < 3600 then "in \(($s / 60) | ceil) min" elif $s < 172800 then "in \(($s / 3600) | floor) h"
      else "in \(($s / 86400) | floor) days" end;
    "Release train: \(.train.days | join(", ")) at \(.train.at) \(.train.tz // "UTC")",
    "  Projects (\(.projects | length)): \(if .projects == [] then "none" else .projects | join(", ") end)",
    (.departures[] | "  \(.day) \(.date) \(.at)  \(if .skipped then "skipped (\(.skipped))" else (.epoch | ago) end)"),
    (if .departures == [] then "  no departure in the next 92 days" else empty end),
    "It only shows: a train leaves when someone deploys its projects (deploys deploy <project>)."' <<<"$r"
}
