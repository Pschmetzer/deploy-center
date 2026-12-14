# shellcheck shell=bash
# lib/x-follow.sh — `deploys follow`: what was started a moment ago, followed until each is live or failed (IDEEN-6 #372).
#
#   deploys follow [--since 15m] [--timeout 30m] [--json]
#
# The starts of the journal in the last --since (deploy-changed, deploy, the scheduled job: the newest start per
# project), each followed with `deploys watch <project> <id> --quiet --json`, all at once. At the end one line:
# "8 live, 1 failed, 1 still building". Exit 1 when one failed or was canceled. After `deploy-changed --yes`:
#   deploys deploy-changed --yes && deploys follow
# Starts nothing: it only watches. Sourced by deploys; uses journal_file, INSIGHTS_JQ, duration_s, die_usage, SELF, json.
# x-command: follow | follow what was started in the last minutes until each is live or failed, with one summary line | deploys follow [--since 15m] [--timeout 30m] [--json]

# follow_starts <now> <since seconds> [{label: id}]: stdin is the journal. One line per project, "platform:name<TAB>deploy id".
# The journal names the platform by its label ("Vercel", "Cloudflare Pages"); the map turns it back into the id.
follow_starts() {
  jq -rRs --argjson now "$1" --argjson s "$2" --argjson ids "${3:-"{}"}" "$INSIGHTS_JQ"'
    [ lines($now; (($s / 86400) | ceil) + 1)[] | select(started and .t >= ($now - $s)) | .platform = ($ids[.platform // ""] // .platform) ]
    | group_by([.platform, .name]) | map(max_by(.t))[]
    | ((.deployId // ((.detail // "") | capture("\\((?<id>[A-Za-z0-9._-]{3,128})\\)") | .id) // "") | select(. != "no id")) as $id
    | select((.platform // "") | test("^[a-z][a-z0-9-]*$")) | select((.name // "") | test("^[A-Za-z0-9._-]+$"))
    | "\(.platform):\(.name)\t\($id)"'
}

# follow_sum <results: one watch --json line each>: {projects:[…], live, failed, canceled, building, other}. Pure.
follow_sum() {
  jq -sc 'map(select(type == "object")) as $r
    | {projects:$r, live:([$r[] | select(.phase == "ready")] | length), failed:([$r[] | select(.phase == "failed")] | length),
       canceled:([$r[] | select(.phase == "canceled")] | length), building:([$r[] | select(.phase == "building" or .phase == "queued" or .phase == "timeout")] | length)}
    | .other = (($r | length) - .live - .failed - .canceled - .building)'
}

x_follow_main() {
  local since=900 tmo="30m" now list d n=0 p id out ids="{}" usage="Usage: deploys follow [--since 15m] [--timeout 30m] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --since) since="$(duration_s "${2:-}")" || die_usage "--since takes a time like 15m or 1h"; [ "$since" -gt 0 ] || die_usage "--since takes a time like 15m or 1h"; shift ;;
      --timeout) duration_s "${2:-}" >/dev/null || die_usage "--timeout takes a time like 30m"; tmo="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(date +%s)"
  for p in ${PROVIDERS[@]+"${PROVIDERS[@]}"}; do
    ids="$(jq -c --arg l "$(meta_str "$p" label 2>/dev/null || true)" --arg p "$p" 'if $l == "" then . else . + {($l): $p} end' <<<"$ids")"
  done
  list="$(follow_starts "$now" "$since" "$ids" < "$(journal_file)" 2>/dev/null)" || list=""
  if [ -z "$list" ]; then
    if [ "${json:-0}" = 1 ]; then echo '{"projects":[],"live":0,"failed":0,"canceled":0,"building":0,"other":0}'; else echo "Nothing was started in the last $((since / 60)) minutes."; fi
    return 0
  fi
  d="$(mktemp -d)"
  while IFS=$'\t' read -r p id; do
    [ -n "$p" ] || continue
    n=$((n + 1))
    [ "${json:-0}" = 1 ] || echo "Following $p${id:+ ($id)}" >&2
    # A watch that gives no answer is "unknown", not left out of the count.
    ( "$SELF" watch "$p" ${id:+"$id"} --timeout "$tmo" --quiet --json 2>/dev/null | tail -n 1 > "$d/$n.json" || true
      jq -e 'type == "object"' "$d/$n.json" >/dev/null 2>&1 || jq -nc --arg p "$p" '{project:$p, phase:"unknown"}' > "$d/$n.json" ) &
  done <<<"$list"
  wait
  out="$(cat "$d"/*.json 2>/dev/null | follow_sum)"; rm -rf "$d"
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else
    jq -r '.projects[] | "  \(.phase // "?")  \(.project)\(if .url then "  " + .url else "" end)"' <<<"$out"
    jq -r '[ "\(.live) live", (if .failed > 0 then "\(.failed) failed" else empty end), (if .canceled > 0 then "\(.canceled) canceled" else empty end),
             (if .building > 0 then "\(.building) still building" else empty end), (if .other > 0 then "\(.other) unknown" else empty end) ] | join(", ")' <<<"$out"
  fi
  [ "$(jq '.failed + .canceled' <<<"$out")" = 0 ]
}
