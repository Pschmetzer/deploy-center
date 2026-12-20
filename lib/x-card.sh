# shellcheck shell=bash
# lib/x-card.sh — `deploys card`: a profile per project: purpose, domain, revenue, contact, importance, goal and what is left.
#
#   deploys card [<project>] [set <field> <value> | todo "text" | drop <n> | remove] [--json]
#
# Fields: purpose, domain, revenue (yes|no), contact, level (critical|normal|playground), goal (YYYY-MM-DD).
# An empty value clears a field. Typed by hand, kept in $CONFIG_DIR/cards.json on this Mac.
# Sourced by deploys; uses safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: card | a profile per project: purpose, contact, importance, goal and what is left | deploys card [<project>] [set <field> <value>|todo "text"|drop <n>|remove] [--json]

x_card_main() {
  local usage='Usage: deploys card [<project>] [set purpose|domain|revenue|contact|level|goal <value> | todo "text" | drop <n> | remove] [--json]'
  local f all new="" p="" v out
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/cards.json"; json_keep "$f"
  all="{}"; [ ! -s "$f" ] || all="$(cat "$f")"
  if [ "${#args[@]}" -gt 0 ]; then p="${args[0]}"; safe_name "$p"; fi
  case "${args[1]:-show}:${#args[@]}" in
    show:0|show:1) ;;
    set:4)
      v="${args[3]}"
      case "${args[2]}" in
        purpose|contact) ;;
        domain) v="${v#*://}"; v="${v%%/*}"; v="$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')" ;;
        revenue) case "$v" in yes|no|"") ;; *) die_usage "$usage" ;; esac ;;
        level) case "$v" in critical|normal|playground|"") ;; *) die_usage "$usage" ;; esac ;;
        goal) [[ -z "$v" || "$v" =~ ^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$ ]] || die_usage "$usage" ;;
        *) die_usage "$usage" ;;
      esac
      new="$(jq --arg p "$p" --arg k "${args[2]}" --arg v "$v" 'if $v == "" then del(.[$p][$k]) else .[$p][$k] = $v[0:200] end' <<<"$all")" ;;
    todo:3) new="$(jq --arg p "$p" --arg t "${args[2]}" '.[$p].todo += [$t[0:200]]' <<<"$all")" ;;
    drop:3)
      [[ "${args[2]}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"
      jq -e --arg p "$p" --argjson n "${args[2]}" '(.[$p].todo // []) | length >= $n' <<<"$all" >/dev/null || die "No entry ${args[2]} on the list of $p"
      new="$(jq --arg p "$p" --argjson n "${args[2]}" 'del(.[$p].todo[$n - 1])' <<<"$all")" ;;
    remove:2) new="$(jq --arg p "$p" 'del(.[$p])' <<<"$all")" ;;
    *) die_usage "$usage" ;;
  esac
  if [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  out="$(jq -c --arg p "$p" --arg today "$(date +%Y-%m-%d)" '
    def day: . + "T00:00:00Z" | fromdateiso8601;
    {cards: ([to_entries[] | select($p == "" or .key == $p) | {project: .key, level: "normal"} + .value
      | .inDays = (if .goal then (((.goal | day) - ($today | day)) / 86400) else null end)]
      | sort_by({critical: 0, normal: 1, playground: 2}[.level] // 1, .goal // "9999", .project))}' <<<"$all")" || die "$f could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'def clean: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ");
    if .cards == [] then "No card yet: deploys card <project> set purpose \"one sentence\""
    else .cards[] | "\(.project)  [\(.level)]" + (if .goal then "  goal \(.goal) (\(if .inDays < 0 then "\(-.inDays) days over" else "in \(.inDays) days" end))" else "" end),
      (del(.project, .level, .goal, .inDays, .todo) | to_entries[] | "  \(.key): \(.value | clean)"),
      ((.todo // []) | to_entries[] | "  \(.key + 1). \(.value | clean)") end' <<<"$out"
}
