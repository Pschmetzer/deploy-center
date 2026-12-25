#!/bin/bash
# ics.sh — what went live, failed or was rolled back, as an iCalendar file (.ics) for any calendar app.
#
#   integrations/digest/ics.sh                          the last 7 days, on stdout
#   integrations/digest/ics.sh --days 30 --out deploys.ics
#   integrations/digest/ics.sh --project web --result failed
#
# Options: --days N (1 to 365, default 7)  --project NAME  --result live|failed|rolledback  --limit N (default 200)  --out FILE
#
# The entries are `deploys timeline --json`. Each one is a 15-minute event at its time (UTC), with a stable UID, so
# importing the file again does not double the events. The detail of a deploy (a commit message, an error text) can
# hold names or paths: it is left out unless you say --details. Reads only; starts nothing.
#
# Env: DEPLOYS  the CLI to call (default: deploys on PATH)
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
days=7 project="" result="" limit=200 out="" details=0
while [ $# -gt 0 ]; do
  case "$1" in
    --days) days="${2:?--days N}"; shift ;;
    --project) project="${2:?--project NAME}"; shift ;;
    --result) result="${2:?--result live|failed|rolledback}"; shift ;;
    --limit) limit="${2:?--limit N}"; shift ;;
    --out) out="${2:?--out FILE}"; shift ;;
    --details) details=1 ;;
    -h|--help) sed -n '2,/^set /p' "$0" | sed -e '$d' -e 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option $1. See --help." >&2; exit 1 ;;
  esac
  shift
done
case "$days" in ''|*[!0-9]*) echo "--days takes a number of days, 1 or more." >&2; exit 1 ;; esac
[ "$((10#$days))" -ge 1 ] && [ "$((10#$days))" -le 365 ] || { echo "--days takes 1 to 365." >&2; exit 1; }
case "$limit" in ''|*[!0-9]*) echo "--limit takes a number." >&2; exit 1 ;; esac
case "$result" in ''|live|failed|rolledback) ;; *) echo "--result is live, failed or rolledback." >&2; exit 1 ;; esac
case "$project" in *[!A-Za-z0-9._:/@-]*) echo "--project: a project name has no spaces or odd characters." >&2; exit 1 ;; esac

args=(timeline --days "$((10#$days))" --limit "$limit" --json)
[ -z "$project" ] || args+=(--project "$project")
[ -z "$result" ] || args+=(--result "$result")
json="$("$DEPLOYS" "${args[@]}" </dev/null)" || { echo "deploys timeline failed." >&2; exit 1; }
jq -e '.entries | type == "array"' >/dev/null 2>&1 <<<"$json" || { echo "deploys timeline gave no entries list (an older CLI?)." >&2; exit 1; }

ics="$(jq -r --argjson d "$details" '
  def esc: gsub("\\\\"; "\\\\") | gsub(";"; "\\;") | gsub(","; "\\,") | gsub("[\r\n]+"; "\\n") | gsub("[\u0000-\u0008\u000b-\u001f]"; "");
  def stamp: sub("\\.[0-9]+"; "") | fromdateiso8601;
  def z: strftime("%Y%m%dT%H%M%SZ");
  "BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Deploy Center//deploys timeline//EN", "CALSCALE:GREGORIAN", "X-WR-CALNAME:Deploys",
  (.entries[] | select((.at // "") != "") | (.at | stamp) as $t
    | "BEGIN:VEVENT",
      "UID:\((.at + "|" + (.platform // "") + "|" + (.name // "") + "|" + (.kind // "")) | @base64 | gsub("[^A-Za-z0-9]"; ""))@deploy-center",
      "DTSTAMP:\($t | z)", "DTSTART:\($t | z)", "DTEND:\($t + 900 | z)",
      "SUMMARY:\(((.name // "?") + ": " + (.kind // "other")) | esc)",
      (if $d == 1 and ((.detail // "") != "") then "DESCRIPTION:\(.detail | esc)" else empty end),
      "END:VEVENT"),
  "END:VCALENDAR"' <<<"$json" | awk '{ printf "%s\r\n", $0 }')"
# $(...) took the last line's LF: every line ends in CRLF, the last one too (RFC 5545).
if [ -n "$out" ]; then printf '%s\n' "$ics" > "$out"; echo "Wrote $out ($(printf '%s' "$ics" | grep -c '^BEGIN:VEVENT') events)." >&2; else printf '%s\n' "$ics"; fi
