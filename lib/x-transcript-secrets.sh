# shellcheck shell=bash
# lib/x-transcript-secrets.sh — `deploys transcript-secrets`: keys that were printed into a session.
#
#   deploys transcript-secrets [--days 14] [--json]
#
# Looks for keys with a known shape in the transcripts (commands, their output, messages). Says which kind, how many
# different ones and in which session, never a value. Exit 1 when one is found. Reads only. Sourced by deploys; uses
# tx_files, TX_DEFS (lib/x-recall.sh), secret_kinds, die, die_usage, json.
# x-command: transcript-secrets | keys printed into a Claude Code session, to rotate (never shows one) | deploys transcript-secrets [--days 14] [--json]
# shellcheck source=lib/secretkinds.sh
declare -F secret_kinds >/dev/null || . "${BASH_SOURCE[0]%/*}/secretkinds.sh"

transcript_secrets_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" --argjson kinds "$(secret_kinds)" "$TX_DEFS"'
    [inputs | fromjson? | objects] as $l
    | [$l[] | .message.content? | if type == "string" then . else (.[]? | (.text?, (.input? | .. | strings), (.content? | if type == "string" then . else (.[]? | .text?) end))) end | strings] as $t
    | [$kinds[] as $k | [$t[] | match($k[1]; "g").string] | unique | length | select(. > 0) | {kind: $k[0], count: .}] as $f
    | select($f != [])
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), at: ([$l[] | epoch // empty] | max // 0), found: $f}' "$1"
}

x_transcript_secrets_main() {
  local usage="Usage: deploys transcript-secrets [--days 14] [--json]" days=14 f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(transcript_secrets_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc '{sessions: (sort_by(-.at) | map(.at |= (if . > 0 then strftime("%Y-%m-%d") else null end)))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No key with a known shape in the sessions of this time."
      else (.sessions[] | "\(.at // "?")  \(.project)  \(.session): \([.found[] | "\(.count) \(.kind)"] | join(", "))"),
        "Rotate these at their service: what a session saw is stored in its transcript. Test values from fixtures can be ignored." end' <<<"$out"
  fi
  [ "$(jq '.sessions | length' <<<"$out")" = 0 ]
}
