# shellcheck shell=bash
# lib/x-claim.sh — `deploys claim <project> "note"`: "I am on it" for a failed deploy, so nobody else starts on the same
# failure. A claim runs out by itself (4 h by default, --for 30m to 24h); `claim --done` lets it go sooner. `deploys outages`
# shows the claim next to an open outage. Nothing is deployed or changed on a platform.
#
#   deploys claim <project> "note" [--for 4h]
#   deploys claim --done <project>
#   deploys claim [list] [--json]
#
# claims.json: {"<project>": {"note": "...", "at": <epoch>, "until": <epoch>}}; a claim past its time counts as nothing and is
# dropped at the next write. Sourced by deploys; uses CONFIG_DIR, duration_s, atomic_write, file_lock, file_unlock, die,
# die_usage, json.
# x-command: claim | "I am on it" for a failed deploy, with a note; runs out by itself (4 h); outages show it | deploys claim <project> "note" [--for 4h] | --done <project> | [list] [--json]

claim_file() { echo "$CONFIG_DIR/claims.json"; }
claim_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
claim_live() {
  jq -c --argjson now "$(claim_now)" 'if type == "object" then with_entries(select((.value | type) == "object" and (.value.until | type) == "number" and .value.until > $now)) else {} end' "$(claim_file)" 2>/dev/null || echo '{}'
}
# claim_until (jq): when a claim ends, as the local time; with the date when that is not today (a claim may last 24 h,
# so "14:00" alone could be today or tomorrow). Also used by failing, handover and morning.
# shellcheck disable=SC2016
CLAIM_UNTIL_JQ='def claim_until: (if env.DEPLOYS_TESTING == "1" and env.DEPLOYS_NOW != null then (env.DEPLOYS_NOW | tonumber) else now end) as $n
  | strflocaltime(if strflocaltime("%Y-%m-%d") == ($n | strflocaltime("%Y-%m-%d")) then "%H:%M" else "%Y-%m-%d %H:%M" end);'
claim_hm() { jq -rn --argjson t "$1" "$CLAIM_UNTIL_JQ"' $t | claim_until' 2>/dev/null || echo "$1"; }

# claim_ids: {"<label in lower case>": "<provider id>"} ("cloudflare pages": "cloudflare"), so a claim made as
# <id>:<name> is found for a journal line that names the host by its label.
claim_ids() {
  local p l
  for p in ${PROVIDERS[@]+"${PROVIDERS[@]}"}; do
    l=""; ! is_provider "$p" 2>/dev/null || l="$(meta_str "$p" label 2>/dev/null)" || l=""
    printf '%s\t%s\n' "$(printf '%s' "${l:-$p}" | tr 'A-Z' 'a-z')" "$p"
  done | jq -Rnc '[inputs | split("\t") | select(length == 2) | {key: .[0], value: .[1]}] | from_entries'
}

# claim_annotate: stdin is outages JSON; an open outage of a claimed project (by name or <platform>:<name>) gets {claim: {note, until}}.
claim_annotate() {
  jq -c --argjson c "$(claim_live)" --argjson ids "$(claim_ids 2>/dev/null || echo '{}')" '
    def claim: ((.platform // "") | tostring | ascii_downcase) as $l | $c[.name] // $c["\($ids[$l] // $l):\(.name)"];
    .outages |= map(if .open and (claim != null) then . + {claim: (claim | {note, until})} else . end)'
}

claim_write() {  # claim_write <jq filter> [args]: the live claims through the filter, under a lock
  local f l="" rc=0 flt="$1"; shift; f="$(claim_file)"
  config_lock "$f"; l=1
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then file_unlock "$f"; die "$f is not a JSON object; nothing was changed. Fix or delete it first."; fi
  { claim_live | jq -c "$@" "$flt" | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

x_claim_main() {
  local p="" note="" dur=14400 done_=0 now live all
  case "${1:-list}" in
    -h|--help) echo 'Usage: deploys claim <project> "note" [--for 4h] | --done <project> | [list] [--json]'; return 0 ;;
    list) [ "$#" -le 1 ] || die_usage "Usage: deploys claim [list] [--json]"
      live="$(claim_live)"
      if [ "${json:-0}" = 1 ]; then jq -c 'to_entries | map({project:.key} + .value) | sort_by(.until)' <<<"$live"; return 0; fi
      [ "$(jq length <<<"$live")" != 0 ] || { echo "Nobody has claimed a failure (deploys claim <project> \"note\")."; return 0; }
      jq -r 'to_entries | sort_by(.value.until)[] | [.key, .value.note, (.value.until | tostring)] | @tsv' <<<"$live" |
        while IFS=$'\t' read -r p note now; do printf '  %-28s %s (until %s)\n' "$p" "$note" "$(claim_hm "$now")"; done
      return 0 ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --done) done_=1 ;;
      --for) dur="$(duration_s "${2:-}")" || die_usage "--for takes a time like 30m or 4h"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys claim <project> \"note\" [--for 4h] | --done <project>" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$note" ]; then note="$1"; else die_usage "The note goes in quotes: deploys claim $p \"looking at the build\""; fi ;;
    esac
    shift
  done
  [[ "$p" =~ ^[A-Za-z0-9._:-]+$ ]] || die_usage "Usage: deploys claim <project> \"note\" [--for 4h] | --done <project>"
  if [ "$done_" = 1 ]; then
    [ -z "$note" ] || die_usage "Usage: deploys claim --done <project>"
    claim_live | jq -e --arg p "$p" 'has($p)' >/dev/null || die "Nobody has claimed $p (deploys claim)"
    claim_write 'del(.[$p])' --arg p "$p" || die "Could not write $(claim_file)"
    echo "$p is free again."; return 0
  fi
  # A typo would claim nothing anyone sees. A list that cannot be read does not block the claim.
  if all="$(all_json 2>/dev/null)" && jq -e 'type == "array" and length > 0' <<<"$all" >/dev/null 2>&1; then
    jq -e --arg p "$p" 'any(.[]; .name == $p or "\(.platform | ascii_downcase):\(.name)" == $p)' <<<"$all" >/dev/null || die "No such project: $p. The projects: deploys list"
  fi
  [ -n "$note" ] || die_usage "Say what you do: deploys claim $p \"looking at the build\""
  [ "${#note}" -le 200 ] && [[ "$note" =~ ^[^[:cntrl:]]+$ ]] || die_usage "The note is one line, 200 characters at most"
  [ "$dur" -ge 300 ] && [ "$dur" -le 86400 ] || die_usage "--for is 5m at least and 24h at most"
  now="$(claim_now)"
  if claim_live | jq -e --arg p "$p" 'has($p)' >/dev/null; then
    echo "Note: $p was claimed already ($(claim_live | jq -r --arg p "$p" '.[$p].note')); this claim replaces it." >&2
  fi
  claim_write '. + {($p): {note:$n, at:$now, until:($now + $d)}}' --arg p "$p" --arg n "$note" --argjson now "$now" --argjson d "$dur" || die "Could not write $(claim_file)"
  echo "$p is claimed until $(claim_hm $((now + dur))): $note. Done sooner: deploys claim --done $p"
}
