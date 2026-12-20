# shellcheck shell=bash
# lib/x-retire.sh — `deploys retire`: the checklist for shutting a project down cleanly.
#
#   deploys retire [<project>] [check <step> | uncheck <step>] [--json]
#
# Steps: domain, database, crons, keys, hosting, repo. `deploys retire <project>` starts the list. Ticked by hand,
# kept in $CONFIG_DIR/retire.json on this Mac. It deletes, pauses and changes nothing.
# Sourced by deploys; uses safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: retire | a checklist for shutting a project down (domain, database, crons, keys, repo); changes nothing | deploys retire [<project>] [check <step>|uncheck <step>] [--json]

x_retire_main() {
  local usage='Usage: deploys retire [<project>] [check <step> | uncheck <step>] [--json]' p="" f all new="" out
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/retire.json"; json_keep "$f"
  all="{}"; [ ! -s "$f" ] || all="$(cat "$f")"
  if [ "${#args[@]}" -gt 0 ]; then p="${args[0]}"; safe_name "$p"; fi
  case "${args[1]:-show}:${#args[@]}" in
    show:0) ;;
    show:1) new="$(jq --arg p "$p" '.[$p] //= {}' <<<"$all")" ;;
    check:3|uncheck:3)
      case "${args[2]}" in domain|database|crons|keys|hosting|repo) ;; *) die_usage "$usage" ;; esac
      if [ "${args[1]}" = check ]; then new="$(jq --arg p "$p" --arg s "${args[2]}" --arg at "$(date +%Y-%m-%d)" '.[$p][$s] = $at' <<<"$all")"
      else new="$(jq --arg p "$p" --arg s "${args[2]}" '.[$p] //= {} | del(.[$p][$s])' <<<"$all")"; fi ;;
    *) die_usage "$usage" ;;
  esac
  if [ -n "$new" ] && [ "$new" != "$all" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  out="$(jq -c --arg p "$p" '
    [["domain", "move or let go of the domain; remove its DNS records"], ["database", "export a last backup, then remove the database"],
     ["crons", "turn off scheduled jobs and webhooks that call it"], ["keys", "revoke its API keys and tokens, remove env vars"],
     ["hosting", "pause or remove the project at the host; end paid plans"], ["repo", "write down why, then archive the repository"]] as $steps
    | {projects: [to_entries[] | select($p == "" or .key == $p) | .value as $v | {project: .key,
        steps: [$steps[] | {step: .[0], todo: .[1], done: ($v[.[0]] // null)}]} | .open = ([.steps[] | select(.done == null)] | length)]}' <<<"$all")" \
    || die "$f could not be read"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .projects == [] then "Nothing is being retired: deploys retire <project>" else .projects[]
    | "\(.project): \(.open) step(s) open", (.steps[] | "  [\(if .done then "x" else " " end)] \(.step)  \(.todo)\(if .done then "  (\(.done))" else "" end)") end' <<<"$out"
}
