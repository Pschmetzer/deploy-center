# shellcheck shell=bash
# lib/x-park.sh — `deploys park`: mark a waiting commit "not yet" and see when a deploy would take it along.
#
#   deploys park [<project> <commit> ["reason"] | remove <project> <commit> | check [<project>]] [--json]
#
# Kept in $CONFIG_DIR/parked.json on this Mac. It blocks nothing. `check` compares on GitHub what is live with the
# branch (reads only) and exits 1 when a parked commit is in the waiting code.
# Sourced by deploys; uses twin_side (lib/x-twin-check.sh), safe_name, json_keep, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: park | mark a waiting commit "not yet" and check whether the next deploy takes it | deploys park [<project> <commit> ["reason"]|remove <project> <commit>|check [<project>]] [--json]

# park_state <repo> <live sha> <branch> <parked sha>: waiting | live | absent | unknown
park_state() {
  local c st
  c="$(gh api --cache 5m "repos/$1/compare/$2...$3" 2>/dev/null)" || { echo unknown; return 0; }
  if jq -e --arg s "$4" 'any(.commits[]?; .sha | startswith($s))' <<<"$c" >/dev/null; then echo waiting; return 0; fi
  st="$(gh api --cache 5m "repos/$1/compare/$4...$2" --jq .status 2>/dev/null)" || st=""
  case "$st" in
    ahead|identical) echo live ;;
    *) if jq -e '(.total_commits // 0) > (.commits | length)' <<<"$c" >/dev/null; then echo unknown; else echo absent; fi ;;
  esac
}

x_park_main() {
  local usage='Usage: deploys park [<project> <commit> ["reason"] | remove <project> <commit> | check [<project>]] [--json]'
  local f all new="" check=0 only="" rows p sha s side states="{}" repo live ref
  local args=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  f="$CONFIG_DIR/parked.json"; json_keep "$f" 'type == "array"'
  all="[]"; [ ! -s "$f" ] || all="$(cat "$f")"
  case "${args[0]:-list}" in
    list) [ "${#args[@]}" = 0 ] || die_usage "$usage" ;;
    check) [ "${#args[@]}" -le 2 ] || die_usage "$usage"; check=1; only="${args[1]:-}" ;;
    remove)
      [ "${#args[@]}" = 3 ] || die_usage "$usage"
      jq -e --arg p "${args[1]}" --arg s "${args[2]}" 'any(.[]; .project == $p and (.sha | startswith($s)))' <<<"$all" >/dev/null || die "Nothing parked like that."
      new="$(jq --arg p "${args[1]}" --arg s "${args[2]}" 'map(select(.project != $p or (.sha | startswith($s) | not)))' <<<"$all")" ;;
    *)
      [ "${#args[@]}" -ge 2 ] && [ "${#args[@]}" -le 3 ] && [[ "${args[1]}" =~ ^[0-9a-f]{7,40}$ ]] || die_usage "$usage"
      safe_name "${args[0]}"
      new="$(jq --arg p "${args[0]}" --arg s "${args[1]}" --arg r "${args[2]:-}" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
        'map(select(.project != $p or .sha != $s)) + [{project: $p, sha: $s, reason: $r[0:200], at: $at}]' <<<"$all")" ;;
  esac
  if [ -n "$new" ]; then printf '%s\n' "$new" | atomic_write "$f" || die "$f could not be written"; all="$new"; fi
  if [ "$check" = 1 ]; then
    all="$(jq -c --arg p "$only" 'map(select($p == "" or .project == $p))' <<<"$all")"
    rows="$(jq -r '.[].project' <<<"$all" | sort -u)"
    while IFS= read -r p; do
      [ -n "$p" ] || continue
      s="$(twin_side "$p" </dev/null)" || s=""
      IFS=$'\t' read -r _ repo live ref <<<"$s"
      while IFS= read -r sha; do
        [ -n "$sha" ] || continue
        side=unknown; [ -z "$s" ] || side="$(park_state "$repo" "$live" "$ref" "$sha" </dev/null)"
        states="$(jq -c --arg k "$p $sha" --arg v "$side" '.[$k] = $v' <<<"$states")"
      done <<<"$(jq -r --arg p "$p" '.[] | select(.project == $p) | .sha' <<<"$all")"
    done <<<"$rows"
    all="$(jq -c --argjson s "$states" 'map(.state = $s["\(.project) \(.sha)"])' <<<"$all")"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c '{parked: .}' <<<"$all"
  else
    jq -r 'if . == [] then "Nothing parked." else .[] | "\(.project)  \(.sha[0:12])  \(.reason | gsub("[\\x00-\\x1f\\x7f]"; " "))"
      + (if .state == "waiting" then "  WAITING: the next deploy takes it" elif .state == "live" then "  already live" elif .state == "absent" then "  not on the branch" elif .state == "unknown" then "  could not be checked" else "" end) end' <<<"$all"
  fi
  [ "$check" = 0 ] || jq -e 'all(.[]; .state != "waiting")' <<<"$all" >/dev/null || return 1
}
