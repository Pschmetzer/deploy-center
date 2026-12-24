# shellcheck shell=bash
# lib/x-mute-error.sh — `deploys mute-error`: stop reporting one known error until the next commit.
#
#   deploys mute-error add <project> "<error text>" --sha <current commit> [--json]
#   deploys mute-error check <project> "<error text>" --sha <current commit> [--json]    (exit 0 muted, 1 not muted)
#   deploys mute-error list [--json]
#   deploys mute-error clear <project> ["<error text>"] [--json]
#
# A mute belongs to the commit it was made at: once the project is at another commit, `check` says "not muted" and the error
# is reported again. Kept in $CONFIG_DIR/muted-errors.json on this Mac. A reminder for the reporting side: it hides nothing
# by itself, and it never touches a build, a log or a deploy.
# Sourced by deploys; uses safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage.
# x-command: mute-error | mute one known error for a project until its next commit (add, check, list, clear) | deploys mute-error add|check|list|clear <project> "<error>" [--sha <commit>] [--json]

# mute_error_sigs <project> <platform> <name>: JSON list of the texts muted for this project at the commit it is live at now.
# Log lines carry timestamps, so the reporting side matches a muted text as a part of a line, not as a whole line. When the
# live commit is not known (or the file is unreadable) nothing is muted: an unknown commit hides nothing.
mute_error_sigs() {
  local f="$CONFIG_DIR/muted-errors.json" sha=""
  [ -s "$f" ] || { echo '[]'; return 0; }
  sha="$(sentry_live_sha "$2" "$3" 2>/dev/null)" || sha=""
  [ -n "$sha" ] || { echo '[]'; return 0; }
  jq -c --arg p "$1" --arg c "$sha" '[(.[$p] // [])[] | select(.sha as $h | ($h | length) >= 7 and (($c | startswith($h)) or ($h | startswith($c)))) | .sig | select(length > 0)]' "$f" 2>/dev/null || echo '[]'
}

# mute_error_drop <sigs json>: stdin lines, stdout those that contain none of the muted texts.
mute_error_drop() {
  jq -Rr --argjson s "$1" 'select(. as $l | all($s[]; . as $m | ($l | index($m)) == null))'
}

x_mute_error_main() {
  local usage='Usage: deploys mute-error add|check <project> "<error>" --sha <commit> | list | clear <project> ["<error>"]  [--json]' sub="${1:-}" p="" sig="" sha="" f all new rc=0
  [ "$#" -eq 0 ] || shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --sha) case "${2:-}" in ''|*[!0-9a-fA-F]*) die_usage "--sha takes a commit hash" ;; esac; sha="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$sig" ]; then sig="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  case "$sub" in
    add|check) [ -n "$p" ] && [ -n "$sig" ] && [ -n "$sha" ] || die_usage "$usage" ;;
    clear) [ -n "$p" ] || die_usage "$usage" ;;
    list) [ -z "$p" ] || die_usage "$usage" ;;
    *) die_usage "$usage" ;;
  esac
  [ -z "$p" ] || safe_name "$p"
  f="$CONFIG_DIR/muted-errors.json"; json_keep "$f"
  all="{}"; [ ! -s "$f" ] || all="$(cat "$f")"
  case "$sub" in
    add)
      new="$(jq --arg p "$p" --arg s "${sig:0:300}" --arg c "$sha" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        '.[$p] = ([(.[$p] // [])[] | select(.sig != $s)] + [{sig: $s, sha: $c, at: $at}])' <<<"$all")"
      printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"
      if [ "${json:-0}" = 1 ]; then jq -cn --arg p "$p" --arg c "$sha" '{project:$p, muted:true, sha:$c}'; else echo "Muted for $p at commit ${sha:0:7}: reported again after the next commit."; fi ;;
    check)
      if jq -e --arg p "$p" --arg s "${sig:0:300}" --arg c "$sha" '[(.[$p] // [])[] | select(.sig == $s and .sha == $c)] | length > 0' <<<"$all" >/dev/null; then rc=0; else rc=1; fi
      if [ "${json:-0}" = 1 ]; then jq -cn --arg p "$p" --argjson m "$([ "$rc" = 0 ] && echo true || echo false)" '{project:$p, muted:$m}'
      else [ "$rc" = 0 ] && echo "muted" || echo "not muted"; fi
      return "$rc" ;;
    clear)
      new="$(jq --arg p "$p" --arg s "${sig:0:300}" 'if $s == "" then del(.[$p]) else .[$p] = [(.[$p] // [])[] | select(.sig != $s)] end | with_entries(select(.value != []))' <<<"$all")"
      printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"
      if [ "${json:-0}" = 1 ]; then jq -cn --arg p "$p" '{project:$p, cleared:true}'; else echo "Cleared."; fi ;;
    list)
      if [ "${json:-0}" = 1 ]; then jq -c '{muted: [to_entries[] | .key as $k | .value[] | {project: $k} + .]}' <<<"$all"
      else jq -r '[to_entries[] | .key as $k | .value[] | "\($k)  \(.sha[0:7])  \(.sig | gsub("[\\x00-\\x1f\\x7f]"; " "))"] | if . == [] then "Nothing muted." else .[] end' <<<"$all"; fi ;;
  esac
}
