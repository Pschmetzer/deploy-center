# shellcheck shell=bash
# lib/envdiff.sh — `deploys env-diff <project> [--json] [--cached] | warn on|off|status`: which environment variable NAMES exist in production but not in
# preview, and the other way round. Names only: a value never leaves the provider function (it keeps just key and targets,
# inside the same jq pipe as the request) and is not printed, journaled or written anywhere.
# A provider opts in with `<p>_env_names <id>`, which prints [{"key":"NAME","targets":["production","preview",...]}].
# Hosts without it (no preview/production split, or no API for it) say so. Sourced by deploys; uses resolve, die.

# envdiff_from: stdin is the provider's [{key, targets}]. Only keys and targets are read.
envdiff_from() {
  jq -c '
    [ .[] | {key:(.key | tostring), targets:((.targets // []) | if type == "array" then . else [.] end | map(tostring))} ] as $e
    | ([ $e[] | select(.targets | index("production")) | .key ] | unique) as $prod
    | ([ $e[] | select(.targets | index("preview")) | .key ] | unique) as $prev
    | {exposed:true, production:($prod | length), preview:($prev | length),
       onlyProduction:($prod - $prev), onlyPreview:($prev - $prod), both:([ $prod[] | select(. as $k | $prev | index($k)) ] | length),
       same:(($prod - $prev | length) == 0 and ($prev - $prod | length) == 0)}'
}

envdiff_print() {  # stdin: envdiff JSON; argument: the project
  jq -r --arg p "$1" '
    "Environment variable names of \($p) (values are never read here)",
    "  production: \(.production), preview: \(.preview), in both: \(.both)",
    (if .same then "  The same names in production and preview." else empty end),
    (if (.onlyProduction | length) > 0 then "  Only in production (a preview build may miss them):", (.onlyProduction[] | "    - \(.)") else empty end),
    (if (.onlyPreview | length) > 0 then "  Only in preview:", (.onlyPreview[] | "    - \(.)") else empty end)'
}

# --- The check before a deploy -----------------------------------------------------------------------------------------
# With the switch on (env-diff.json {"warn": true}; `deploys env-diff warn on|off|status`, `deploys jobs env-diff`,
# Settings; off until turned on), `deploys preview` and `deploys plan` name the projects whose production and preview
# variable NAMES differ, and the app shows it on the project. The names are kept 15 minutes in env-diff-cache.json
# (names only, never a value), so a plan over many projects asks each host once.
ENVDIFF_CONF="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/env-diff.json"
ENVDIFF_CACHE="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/env-diff-cache.json"

envdiff_warn_on() { [ "$(jq -r '.warn // false' "$ENVDIFF_CONF" 2>/dev/null)" = true ]; }
envdiff_warn() {
  case "${1:-status}" in
    on|off)
      local v=true f='{}'; [ "$1" = off ] && v=false
      [ ! -f "$ENVDIFF_CONF" ] || f="$(jq -c 'if type == "object" then . else {} end' "$ENVDIFF_CONF" 2>/dev/null || echo '{}')"
      mkdir -p "$(dirname "$ENVDIFF_CONF")" && jq --argjson v "$v" '.warn = $v' <<<"$f" > "$ENVDIFF_CONF.tmp.$$" && mv "$ENVDIFF_CONF.tmp.$$" "$ENVDIFF_CONF" || die "Cannot write $ENVDIFF_CONF"
      echo "Before a deploy, name projects whose production and preview variable names differ: $1" ;;
    status) on_json envdiff_warn_on || echo "Before a deploy, name projects whose production and preview variable names differ: $(envdiff_warn_on && echo on || echo off)" ;;
    *) die_usage "Usage: deploys env-diff warn on|off|status" ;;
  esac
}
# envdiff_supported <platform>: the host lists names per target. hook_env_names is another thing (the variables in
# a hook's headers) and never counts.
# A host with a single environment (<p>_env_single, like Render) has names to check but no preview to compare with.
envdiff_supported() { [ "$1" != hook ] && declare -F "${1}_env_names" >/dev/null && ! declare -F "${1}_env_single" >/dev/null; }
# envdiff_quick <platform> <id>: the envdiff JSON, from the cache when it is fresh; nothing when the host has no split
# or the names could not be read (a check before a deploy never stops it).
envdiff_quick() {
  local plat="$1" id="$2" key now c out
  envdiff_supported "$plat" || return 0
  key="$plat/$id"; now="$(date +%s)"
  c="$(jq -c --arg k "$key" --argjson now "$now" --argjson ttl "${DEPLOYS_ENVDIFF_TTL:-900}" '.[$k] | select(. != null and (.at // 0) > $now - $ttl) | .diff' "$ENVDIFF_CACHE" 2>/dev/null)"
  if [ -n "$c" ]; then echo "$c"; return 0; fi
  out="$("${plat}_env_names" "$id" 2>/dev/null | envdiff_from 2>/dev/null)" || return 0
  jq -e '.exposed == true' <<<"$out" >/dev/null 2>&1 || return 0
  out="$(jq -c '{same, onlyProduction, onlyPreview}' <<<"$out")"
  mkdir -p "$(dirname "$ENVDIFF_CACHE")"
  local held=""; file_lock "$ENVDIFF_CACHE" && held=1
  { jq -c 'if type == "object" then . else {} end' "$ENVDIFF_CACHE" 2>/dev/null || echo '{}'; } \
    | jq -c --arg k "$key" --argjson now "$now" --argjson d "$out" --argjson ttl "${DEPLOYS_ENVDIFF_TTL:-900}" \
      'with_entries(select((.value.at // 0) > $now - $ttl)) | .[$k] = {at: $now, diff: $d}' > "$ENVDIFF_CACHE.tmp.$$" \
    && mv "$ENVDIFF_CACHE.tmp.$$" "$ENVDIFF_CACHE"
  chmod 600 "$ENVDIFF_CACHE" 2>/dev/null || true
  [ -z "$held" ] || file_unlock "$ENVDIFF_CACHE"
  echo "$out"
}
# envdiff_line <envdiff JSON>: one line for a person, or nothing when the names are the same.
envdiff_line() {
  jq -r 'select(.same == false) | "production and preview have different variable names: "
    + ([(if (.onlyProduction | length) > 0 then "only in production: \(.onlyProduction | join(", "))" else empty end),
        (if (.onlyPreview | length) > 0 then "only in preview: \(.onlyPreview | join(", "))" else empty end)] | join("; "))' <<<"$1" 2>/dev/null
}
# envdiff_rows: stdin is a JSON array of {platform, name, id, ...}; each gets envDiff (null when the same or unknown).
# Used by plan; does nothing while the switch is off.
envdiff_rows() {
  local rows plat id d out=""
  rows="$(cat)"
  envdiff_warn_on || { printf '%s\n' "$rows"; return 0; }
  while IFS=$'\t' read -r plat id; do
    [ -n "$id" ] && [ "$id" != null ] || continue
    d="$(envdiff_quick "$plat" "$id")"
    [ -n "$d" ] && [ "$(jq -r .same <<<"$d")" = false ] || continue
    out="$out$(jq -c --arg p "$plat" --arg i "$id" '{key: "\($p)/\($i)", value: {onlyProduction, onlyPreview}}' <<<"$d")"$'\n'
  done < <(jq -r '.[] | [.platform, (.id // "" | tostring)] | @tsv' <<<"$rows")
  jq -c --argjson m "$(printf '%s' "$out" | jq -sc 'from_entries')" 'map(. + {envDiff: ($m["\(.platform)/\(.id // "")"] // null)})' <<<"$rows"
}

envdiff_main() {
  local p="" names out cached=0
  case "${1:-}" in warn) envdiff_warn "${2:-status}"; return ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --cached) cached=1 ;;
      -*) die "Unknown option $1. Usage: deploys env-diff <project> [--json] [--cached] | warn on|off|status" ;;
      *) [ -z "$p" ] || die "Usage: deploys env-diff <project> [--json] [--cached]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys env-diff <project> [--json] [--cached] | warn on|off|status"
  safe_name "$p"; resolve "$p"
  # --cached (the app): the names of the last 15 minutes, read again when older; always exit 0.
  if [ "$cached" = 1 ]; then
    out="$(envdiff_quick "$PLAT" "$PID")"
    out="$(jq -c --arg p "$PNAME" --arg pl "$PLAT" --argjson w "$(envdiff_warn_on && echo true || echo false)" \
      '{project:$p, platform:$pl, warn:$w} + (if . == null then {exposed:false} else {exposed:true} + . end)' <<<"${out:-null}")"
    if [ "${json:-0}" = 1 ]; then echo "$out" | jq .; else envdiff_line "$out"; fi
    return 0
  fi
  if ! envdiff_supported "$PLAT"; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$PNAME" --arg pl "$PLAT" '{project:$p, platform:$pl, exposed:false}'
    else echo "$(meta_str "$PLAT" label) does not list environment variables for preview and production here: nothing to compare."; fi
    return 0
  fi
  names="$("${PLAT}_env_names" "$PID")" || die "The environment variable names of $PNAME could not be read."
  out="$(echo "$names" | envdiff_from)" || die "The environment variable names of $PNAME could not be read (unexpected answer)."
  out="$(echo "$out" | jq -c --arg p "$PNAME" --arg pl "$PLAT" '{project:$p, platform:$pl} + .')"
  if [ "${json:-0}" = 1 ]; then echo "$out" | jq .; else echo "$out" | envdiff_print "$PNAME"; fi
  [ "$(echo "$out" | jq -r .same)" = true ] || return 1
}
