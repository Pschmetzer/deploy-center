# shellcheck shell=bash
# lib/x-session-budget.sh — `deploys session-budget`: a token mark per session; a hint, never a block.
#
#   deploys session-budget set <tokens|500k|2m|off>
#   deploys session-budget [--hours 24] [--json]        the sessions over the mark
#   deploys session-budget --nudge --yes                ask those that run: is it still worth it? (`deploys control send`)
#
# Tokens: input, output and cache writes of a transcript (cache reads not counted). Sourced by deploys; uses tx_files,
# TX_DEFS, tx_mask (lib/x-recall.sh), dsess_snapshot, control_send, wsess_beats, CONFIG_DIR, die, die_usage, json.
# x-command: session-budget | a token mark per session: who is over it, ask "still worth it?" | deploys session-budget [set <tokens>] [--hours 24] [--json] [--nudge --yes]

session_budget_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    [inputs | fromjson? | objects] as $l
    | ([$l[] | select(.type == "assistant" and .message.usage != null)] | unique_by(.message.id // .uuid)
        | map(.message.usage | (.input_tokens // 0) + (.output_tokens // 0) + (.cache_creation_input_tokens // 0)) | add // 0) as $t
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), tokens: $t,
       title: ([$l[] | said] | first // "" | gsub("\\s+"; " ") | .[0:80])}' "$1"
}

x_session_budget_main() {
  local usage="Usage: deploys session-budget [set <tokens|500k|2m|off>] [--hours 24] [--json] [--nudge --yes]" file="$CONFIG_DIR/session-budget"
  local hours=24 nudge=0 yes=0 limit="" f list="" out snap beats row sid n=0 v
  if [ "${1:-}" = set ]; then
    v="${2:-}"
    [ "$#" -eq 2 ] || die_usage "$usage"
    case "$v" in off) rm -f "$file"; echo "No token mark."; return 0 ;; esac
    [[ "$v" =~ ^([1-9][0-9]{0,9})([km]?)$ ]] || die_usage "$usage"
    case "${BASH_REMATCH[2]}" in k) v=$(( BASH_REMATCH[1] * 1000 )) ;; m) v=$(( BASH_REMATCH[1] * 1000000 )) ;; *) v="${BASH_REMATCH[1]}" ;; esac
    mkdir -p "$CONFIG_DIR"; echo "$v" > "$file"; echo "Token mark per session: $v"
    return 0
  fi
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;; --nudge) nudge=1 ;; --yes) yes=1 ;;
      --hours) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; hours="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ ! -f "$file" ] || limit="$(cat "$file")"
  [[ "$limit" =~ ^[1-9][0-9]*$ ]] || die "No mark set yet: deploys session-budget set 2m"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    [ -n "$(find "$f" -mmin -$((hours * 60)) 2>/dev/null)" ] || continue
    list+="$(session_budget_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$((hours / 24 + 2))")"
  out="$(printf '%s' "$list" | jq -sc --argjson l "$limit" '{limit: $l, sessions: ([.[] | select(.tokens > $l)] | sort_by(-.tokens))}' | tx_mask)" || die "Could not build the list"
  if [ "$nudge" = 1 ]; then
    [ "$yes" = 1 ] || { echo "Nothing is sent without --yes; list: deploys session-budget"; return 0; }
    snap="$(dsess_snapshot)" || return 1
    beats="$(wsess_beats)"
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      sid="$(jq -r --arg c "$(jq -r .session <<<"$row")" --argjson b "$beats" '[.accounts[].sessions[] | select((.cli // []) | index([$c])) | .pids[]] as $p
        | [$b[] | select(.pid as $x | ($p | index($x)) != null and .state != "ended")] | max_by(.lastAt // 0) | .session // empty' <<<"$snap")"
      [[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] || continue
      control_send "$sid" note "Deploy Center: this session used $(jq -r .tokens <<<"$row") tokens, over the mark of $limit. A hint, not a stop: is it still worth it? If so, go on; if not, say what is open and finish." auto
      n=$((n + 1)); echo "  asked: $(jq -r .title <<<"$row")"
    done < <(jq -c '.sessions[]' <<<"$out")
    echo "Asked $n running session(s)."
    return 0
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No session over \(.limit) tokens."
      else (.sessions[] | "\(.tokens)  \(.project)  \(.title)  (\(.session[0:8]))"), "Ask the running ones: deploys session-budget --nudge --yes" end' <<<"$out"
  fi
}
