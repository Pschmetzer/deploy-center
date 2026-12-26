# shellcheck shell=bash
# lib/x-webhook-check.sh — `deploys webhook-check <domain|project>`: do the webhook paths refuse an unsigned request?
#
#   deploys webhook-check <domain|project> [--path /api/webhooks/x]... [--save] [--json]
#
# One POST with the body {} and no signature per path; redirects are not followed. 400, 401 or 403 is what a signature
# check answers; 2xx means the request was taken. Paths come from --path, else from webhook-check.json (--save writes
# it). Exit 1 when a path did not refuse, 2 when the site did not answer. Sourced by deploys; uses die_usage,
# atomic_write, json, CONFIG_DIR.
# x-command: webhook-check | does each webhook path refuse an unsigned POST (exit 1: one did not) | deploys webhook-check <domain|project> [--path /p]... [--save] [--json]

x_webhook_check_main() {
  local usage="Usage: deploys webhook-check <domain|project> [--path /p]... [--save] [--json]" d="" save=0 paths=() p code state rows="" f all out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --save) save=1 ;;
      --path) [[ "${2:-}" =~ ^/[A-Za-z0-9._~/-]*$ ]] || die_usage "--path takes a path like /api/webhooks/pay. $usage"; paths+=("$2"); shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$d" ] || die_usage "$usage"; d="$1" ;;
    esac
    shift
  done
  [ -z "$d" ] || d="$(probe_domain "$d")" || return 1
  d="${d#https://}"; d="${d%/}"
  [[ "$d" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die_usage "$usage"
  f="$CONFIG_DIR/webhook-check.json"
  all="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || all=""
  [ -n "$all" ] || all="{}"
  if [ "${#paths[@]}" = 0 ]; then
    while IFS= read -r p; do [[ "$p" =~ ^/[A-Za-z0-9._~/-]*$ ]] && paths+=("$p"); done < <(jq -r --arg d "$d" '.[$d] // [] | .[]' <<<"$all")
    [ "${#paths[@]}" -gt 0 ] || die_usage "No webhook paths saved for $d: name them with --path (and --save). $usage"
  elif [ "$save" = 1 ]; then
    mkdir -p "$CONFIG_DIR"
    printf '%s\n' "${paths[@]}" | jq -Rn --arg d "$d" --argjson a "$all" '$a + {($d): [inputs]}' | atomic_write "$f"
  fi
  for p in "${paths[@]}"; do
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 15 --proto '=https' -X POST -H 'Content-Type: application/json' --data '{}' "https://$d$p" 2>/dev/null)" || true
    case "$code" in
      400|401|403) state=refused ;;
      2??) state=accepted ;;
      3??) state=redirect ;;
      404|405) state=missing ;;
      ''|000) state=noAnswer; code=0 ;;
      *) state=error ;;
    esac
    rows+="$p"$'\t'"$((10#$code))"$'\t'"$state"$'\n'
  done
  out="$(printf '%s' "$rows" | jq -Rnc --arg d "$d" '{domain: $d, paths: [inputs | split("\t") | {path: .[0], status: (.[1] | tonumber), state: .[2]}]}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '{refused: "ok, refused", accepted: "ALARM: took an unsigned request", redirect: "redirects: name the final path", missing: "no such route", error: "unclear answer", noAnswer: "no answer"} as $t
      | .paths[] | "\(.path): \(.status) \($t[.state])"' <<<"$out"
  fi
  ! grep -q 'noAnswer$' <<<"$rows" || return 2
  [ -z "$(grep -v -e 'refused$' -e '^$' <<<"$rows" || true)" ] || return 1
}
