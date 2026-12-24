# shellcheck shell=bash
# lib/x-render-expiry.sh — `deploys render-expiry`: the free Render Postgres databases and when they expire. Reads only.
#
#   deploys render-expiry [--days <n>] [--json]
#
# GET /v1/postgres, paged (https://api-docs.render.com/reference/retrieve-postgres: expiresAt, "free tier databases
# only"). A free database expires 30 days after it was made and is deleted 14 days later unless it gets a paid plan
# (https://render.com/docs/free). A free database (or one with no plan given) without expiresAt is "unknown", never
# "does not expire"; a paid one is not listed. Exit 0 nothing is due, 1 one expires within --days (default 7), has
# expired or is unknown, 2 the databases could not be read.
# Sourced by deploys; uses die_usage, render_call.
# x-command: render-expiry | when your free Render Postgres databases expire, with the time left (reads only; exit 1 within 7 days) | deploys render-expiry [--days <n>] [--json]

# render_list <path with a query> <key>: every row's <key> of a list paged by cursor. Status 1 when a page is no such list.
render_list() {
  local cursor="" prev="" page all="[]"
  while :; do
    page="$( (render_call GET "$1${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}") )" || return 1
    [ -n "$page" ] && jq -e --arg k "$2" 'type == "array" and all(.[]; (.[$k]? | type) == "object")' <<<"$page" >/dev/null 2>&1 \
      || { echo "Render: an answer could not be read (${1%%\?*})" >&2; return 1; }
    all="$(printf '%s\n%s\n' "$all" "$page" | jq -cs --arg k "$2" '.[0] + [.[1][] | .[$k]]')"
    [ "$(jq length <<<"$page")" -ge 100 ] || break
    cursor="$(jq -r '.[-1].cursor // empty' <<<"$page")"
    # Without a new cursor the rest cannot be asked for: a reason, never a shorter list.
    [ -n "$cursor" ] && [ "$cursor" != "$prev" ] || { echo "Render: the pages stop making progress (${1%%\?*}); not all was read" >&2; return 1; }
    prev="$cursor"
  done
  printf '%s\n' "$all"
}

x_render_expiry_main() {
  local usage="Usage: deploys render-expiry [--days <n>] [--json]" days=7 all out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --json) json=1 ;;
      --days) [ "$#" -gt 1 ] || die_usage "$usage"; shift; days="$1" ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*) die_usage "$usage" ;; esac
  all="$(render_list '/postgres?limit=100' postgres)" || return 2
  out="$(jq -c --argjson now "${RENDER_NOW:-$(date +%s)}" '
    def ts: sub("\\.[0-9]+"; "") | sub("\\+00:?00$"; "Z") | try fromdateiso8601 catch null;
    def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | .[0:80];
    [.[] | ((.expiresAt // "") | if type == "string" and . != "" then ts else null end) as $at
      | select($at != null or .plan == "free" or .plan == null)
      | {id: (.id // "?" | clean), name: (.name // .id // "?" | clean), plan: (.plan // null),
         expiresAt: (if $at == null then null else ($at | todate) end),
         state: (if $at == null then "unknown" elif $at <= $now then "expired" else "expires" end),
         hoursLeft: (if $at == null or $at <= $now then null else (($at - $now) / 3600 | floor) end),
         deletedAfter: (if $at == null then null else ($at + 14 * 86400 | todate) end)}]
    | sort_by(.expiresAt // "9999")' <<<"$all")" || return 2
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r --argjson now "${RENDER_NOW:-$(date +%s)}" 'def d: .[0:16] | sub("T"; " ") + " UTC";
      if length == 0 then "No free Render Postgres database found."
      else .[] | "\(.name) (\(.id)): " +
        if .state == "unknown" then "expiry unknown (Render gave no readable expiry date\(if .plan == null then " and no plan" else "" end))"
        elif .state == "expired" then "EXPIRED \(.expiresAt | d). "
          + (if (.deletedAfter | fromdateiso8601) > $now then "Render deletes it after \(.deletedAfter | d) unless it gets a paid plan."
             else "The 14 day grace period ended \(.deletedAfter | d): Render deletes it then." end)
        else "free, expires in \(if .hoursLeft < 48 then "\(.hoursLeft) hour(s)" else "\(.hoursLeft / 24 | floor) day(s)" end) (\(.expiresAt | d))" end
      end' <<<"$out"
  fi
  jq -e --argjson max "$((days * 24))" 'all(.[]; .state == "expires" and .hoursLeft >= $max)' <<<"$out" >/dev/null
}
