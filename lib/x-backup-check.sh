# shellcheck shell=bash
# lib/x-backup-check.sh — `deploys backup-check`: how old is the newest database backup? A traffic light to read before a migration.
#
#   deploys backup-check supabase <project ref> [--max-age <hours>] [--json]     key: SUPABASE_ACCESS_TOKEN
#   deploys backup-check render <postgres id> [--max-age <hours>] [--json]       key: RENDER_API_KEY
#
# Reads only (GET). Green: the newest backup is at most --max-age hours old (default 24). Yellow: up to three times
# that. Red: older, or there is none. Render: a paid database is backed up by point-in-time recovery, which leaves no
# export; when Render reports it available that is green, else the exports are what counts. The key comes from the environment and goes to curl on stdin, never on a command
# line. Exit 0 green, 1 yellow or red, 2 when it could not be read. Sourced by deploys; uses die_usage.
# x-command: backup-check | how old is the newest database backup at Supabase or Render (green, yellow, red; exit 1 if not green) | deploys backup-check supabase|render <id> [--max-age <hours>] [--json]

backup_get() {  # backup_get <url> <key>: the body on 200, else status 1
  local q raw code
  q="$(curl_cfg_quote "$2")" || { echo "Error: the key has a control character in it" >&2; return 1; }
  raw="$(printf 'header = "Authorization: Bearer %s"\n' "$q" | curl -sS -K - --max-time 20 --proto '=https' -w '\n%{http_code}' "$1" 2>/dev/null)" || return 1
  code="${raw##*$'\n'}"; [ "$code" = 200 ] || return 1
  printf '%s' "${raw%$'\n'*}"
}

x_backup_check_main() {
  local usage="Usage: deploys backup-check supabase|render <id> [--max-age <hours>] [--json]" host="" id="" max=24 body key url t now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --max-age) shift; max="${1:-}" ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$host" ]; then host="$1"; elif [ -z "$id" ]; then id="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  case "$max" in ''|*[!0-9]*|0) die_usage "$usage" ;; esac
  [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || die_usage "$usage"
  case "$host" in
    supabase) key="${SUPABASE_ACCESS_TOKEN:-}"; url="https://api.supabase.com/v1/projects/$id/database/backups" ;;
    render) key="${RENDER_API_KEY:-}"; url="https://api.render.com/v1/postgres/$id/export" ;;
    *) die_usage "$usage" ;;
  esac
  [ -n "$key" ] || { echo "Error: no key for $host (set $([ "$host" = supabase ] && echo SUPABASE_ACCESS_TOKEN || echo RENDER_API_KEY))" >&2; return 2; }
  local since
  if [ "$host" = render ] && since="$(backup_get "https://api.render.com/v1/postgres/$id/recovery" "$key" \
    | jq -er 'select(.recoveryStatus == "AVAILABLE") | .startsAt // ""' 2>/dev/null)"; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --arg id "$id" --arg s "$since" --argjson max "$max" '{host:"render", id:$id, ageHours:null, maxAgeHours:$max,
        light:"green", pitr:true, recoverySince:(if $s == "" then null else $s end)}'
    else echo "green: point-in-time recovery of $id is available at render${since:+ (back to $since)}."; fi
    return 0
  fi
  body="$(backup_get "$url" "$key")" || { echo "Error: $host did not answer with the backups of $id" >&2; return 2; }
  # The newest finished backup, as epoch seconds (empty: none).
  t="$(jq -r '
    def ts: if type == "number" then (if . > 100000000000 then ./1000 else . end | floor)
            elif type == "string" then (sub("\\.[0-9]+"; "") | sub("\\+00:?00$"; "Z") | try fromdateiso8601 catch empty) else empty end;
    if type == "array" then [.[] | (.createdAt // .export.createdAt // empty) | ts]
    else [(.backups // [])[] | select((.status // "COMPLETED") == "COMPLETED") | .inserted_at | ts]
         + [(.physical_backup_data.latest_physical_backup_date_unix // empty) | ts] end
    | max // empty' <<<"$body" 2>/dev/null)" || { echo "Error: the answer of $host is not a list of backups" >&2; return 2; }
  now="${BACKUP_CHECK_NOW:-$(date +%s)}"
  out="$(jq -nc --arg h "$host" --arg id "$id" --arg t "$t" --argjson now "$now" --argjson max "$max" '
    ($t | if . == "" then null else tonumber end) as $at
    | (if $at == null then null else (($now - $at) / 3600 | floor) end) as $age
    | {host:$h, id:$id, ageHours:$age, maxAgeHours:$max,
       light:(if $age == null then "red" elif $age <= $max then "green" elif $age <= $max * 3 then "yellow" else "red" end)}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if .ageHours == null and .host == "render" then "red: render has no export of \(.id) and reports no point-in-time recovery: back up before a migration."
      elif .ageHours == null then "red: \(.host) has no backup of \(.id): back up before a migration."
      else "\(.light): the newest backup of \(.id) at \(.host) is \(.ageHours) hour(s) old (limit \(.maxAgeHours))." end' <<<"$out"
  fi
  [ "$(jq -r .light <<<"$out")" = green ]
}
