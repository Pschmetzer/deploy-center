# shellcheck shell=bash
# lib/groups.sh — `deploys group`: your own ordered groups ("first api, then web"), kept in groups.json of the config folder
# (not in the repo). A run deploys the members one after the other, each one waited for until it is live, and stops at the
# first failure. It never starts without a clear yes: --yes, or an answer "y" on a terminal. Without either it only shows
# the order and what each member would do, and starts nothing. Team groups of the shared config stay `deploys deploy group:<name>`.
#
#   deploys group list [--graph] [--json]    (--graph: the order as a diagram, the team groups too)
#   deploys group add <name> <project> <project>...    (replaces a group of that name)
#   deploys group remove <name>
#   deploys group run <name> [--preview] [--yes]
# Sourced by deploys; uses CONFIG_DIR, atomic_write, safe_name, require_write, freeze_check, die.

GROUPS_FILE="$CONFIG_DIR/groups.json"

groups_read() { [ -f "$GROUPS_FILE" ] && jq -c 'if type == "object" then . else {} end' "$GROUPS_FILE" 2>/dev/null || echo '{}'; }

# groups_add_json <groups JSON> <name> <member>...: the groups with <name> set. Pure.
groups_add_json() {
  local g="$1" n="$2"; shift 2
  printf '%s\n' "$@" | jq -Rn --argjson g "$g" --arg n "$n" '[inputs | select(length > 0)] as $m | $g + {($n): $m}'
}

groups_remove_json() { jq -c --arg n "$2" 'del(.[$n])' <<< "$1"; }

groups_print() {  # stdin: groups JSON
  jq -r 'if length == 0 then "No groups yet: deploys group add <name> <first> <then>..." else to_entries[] | "\(.key): \(.value | join(" -> "))" end'
}

groups_main() {
  local cmd="${1:-list}" name g
  [ "$#" -eq 0 ] || shift
  case "$cmd" in
    list)
      case "${1:-}" in
        "") groups_read | { if [ "${json:-0}" = 1 ]; then jq .; else groups_print; fi; } ;;
        --graph) [ "$#" = 1 ] && [ "${json:-0}" != 1 ] || die_usage "--graph draws for a person, with no other option: deploys group list --graph"; groups_graph ;;
        *) die_usage "Unknown option $1. Usage: deploys group list [--graph] [--json]" ;;
      esac ;;
    add)
      json_keep "$GROUPS_FILE"
      name="${1:-}"; [ "$#" -ge 3 ] || die_usage "Usage: deploys group add <name> <project> <project>..."
      [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || die_usage "A group name is letters, digits, . _ - only."
      shift
      local m; for m in "$@"; do safe_name "$m"; done
      groups_add_json "$(groups_read)" "$name" "$@" | atomic_write "$GROUPS_FILE" || die "Could not write $GROUPS_FILE."
      m="$(printf '%s\n' "$@" | awk 'NR > 1 { printf " -> " } { printf "%s", $0 } END { print "" }')"; echo "Group $name: $m" ;;
    remove)
      json_keep "$GROUPS_FILE"
      name="${1:-}"; [ -n "$name" ] || die_usage "Usage: deploys group remove <name>"
      g="$(groups_read)"; jq -e --arg n "$name" 'has($n)' <<<"$g" >/dev/null || die "No group named \"$name\"."
      groups_remove_json "$g" "$name" | atomic_write "$GROUPS_FILE" || die "Could not write $GROUPS_FILE."
      echo "Group $name removed." ;;
    run) groups_run "$@" ;;
    *) die "Usage: deploys group list [--graph] [--json] | add <name> <project>... | remove <name> | run <name> [--preview] [--yes]" ;;
  esac
}

# groups_graph: every group as a diagram, top to bottom in its order, each arrow meaning "starts once the one above is
# live". Your own groups (groups.json) and those of deploy-center.json; a project in several groups is named at each.
groups_graph() {
  local team='{}'
  ! declare -F team_on >/dev/null || ! team_on || team="$(team_effective 2>/dev/null | jq -c '(.groups // {}) | with_entries(.value = .value.value)' 2>/dev/null)" || team='{}'
  [ -n "$team" ] || team='{}'
  jq -rn --argjson own "$(groups_read)" --argjson team "$team" '
    def members: if type == "array" then . else (.order // .projects // []) end;
    ([$own | to_entries[] | {name:.key, m:(.value | members), how:"yours, deploys group run \(.key)"}]
     + [$team | to_entries[] | {name:.key, m:(.value | members), how:"deploy-center.json, deploys deploy group:\(.key)"}]) as $g
    | if $g == [] then "No groups yet: deploys group add <name> <first> <then>..." else
      $g | to_entries | map(.key as $i | .value as $x
        | "\($x.name)  (\($x.how))\n" + ($x.m | to_entries | map(.value as $p
            | "  \(if .key == 0 then "" else "│\n  ▼\n  " end)[\($p)]"
              + ([$g | to_entries[] | select(.key != $i and (.value.m | index([$p]) != null)) | .value.name] | unique
                 | if . == [] then "" else "   also in: \(join(", "))" end)) | join("\n")))
      | join("\n\n") end'
}

groups_run() {
  local name="" pv="" yes="" members m n i=0 ans mem=() s
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --preview) pv=1 ;; --yes) yes=1 ;;
      -*) die "Unknown option $1. Usage: deploys group run <name> [--preview] [--yes]" ;;
      *) [ -z "$name" ] || die "Usage: deploys group run <name> [--preview] [--yes]"; name="$1" ;;
    esac
    shift
  done
  [ -n "$name" ] || die_usage "Usage: deploys group run <name> [--preview] [--yes]"
  members="$(groups_read | jq -r --arg n "$name" '.[$n] // empty | .[]')"
  [ -n "$members" ] || die "No group named \"$name\": deploys group list"
  # One member a line: a name with a space (Render allows them) stays one project.
  while IFS= read -r m; do [ -z "$m" ] || mem+=("$m"); done <<<"$members"
  n="${#mem[@]}"
  echo "Group $name, in this order:"
  for m in "${mem[@]}"; do i=$((i + 1)); echo "  $i. $m${pv:+ (preview)}"; done
  # What is parked (lib/x-park.sh) is said before the question.
  if [ -z "$pv" ] && [ -s "$CONFIG_DIR/parked.json" ]; then
    for m in "${mem[@]}"; do s="$(lookup "$m" 2>/dev/null)" && park_note "${s%%$'\t'*}" "${m#*:}" "" ""; done
  fi
  # Window, project rules, team window and locks are asked for the whole group before the first member starts: none of
  # them must stop a group halfway.
  [ -n "$pv" ] || freeze_check "${mem[@]}"
  if [ -z "$yes" ]; then
    if [ -t 0 ] && [ -t 1 ]; then
      if [ "$n" = 1 ]; then printf 'Start this deploy? [y/N] '; else printf 'Start these %s deploys one after the other, stopping at the first failure? [y/N] ' "$n"; fi
      read -r ans || ans=""
      case "$ans" in y|Y|yes|YES) ;; *) echo "Nothing was started."; return 0 ;; esac
    else
      echo "Nothing was started. To start: deploys group run $name --yes"
      return 0
    fi
  fi
  require_write "group run"
  i=0
  local fa=(); [ "${forced:-0}" != 1 ] || fa=(--force "${force_reason:-}")
  for m in "${mem[@]}"; do
    i=$((i + 1))
    echo "[$i/$n] $m"
    if ! "$SELF" deploy "$m" --wait ${pv:+--preview} ${fa[@]+"${fa[@]}"}; then
      echo "$m did not go live; the rest of the group was not started." >&2
      return 1
    fi
  done
  echo "Group $name is live."
}
