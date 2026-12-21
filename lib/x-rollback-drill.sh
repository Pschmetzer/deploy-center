# shellcheck shell=bash
# lib/x-rollback-drill.sh — `deploys rollback-drill`: a dry run of the rollback of every project.
#
#   deploys rollback-drill [<project>...] [--json]
#
# Runs `deploys rollback <p> --dry-run` per project and says whether there is a deploy to go back to. Rolls nothing
# back. Once a month: deploys schedule or a cron line. Exit 1 when a project has nothing to go back to. Sourced by
# deploys; uses all_json, die, die_usage, meta_flag, json, SELF.
# x-command: rollback-drill | a dry run: has every project a deploy to roll back to (exit 1: not all) | deploys rollback-drill [<project>...] [--json]

x_rollback_drill_main() {
  local usage="Usage: deploys rollback-drill [<project>...] [--json]" names=() all list pl nm r err state detail rows="[]" out t
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
    .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
    | "\(.platform)\t\(.name)"' <<<"$all")"
  [ -n "$list" ] || die "No project to check. The projects: deploys list"
  t="$(mktemp)"
  while IFS=$'\t' read -r pl nm; do
    detail=""
    if ! meta_flag "$pl" rollback; then state=unsupported
    elif r="$("$SELF" rollback "$pl:$nm" --dry-run --json 2>"$t" </dev/null)" && jq -e 'type == "object"' <<<"$r" >/dev/null 2>&1; then
      if [ "$(jq -r .known <<<"$r")" != true ]; then state=unknown
      elif [ "$(jq -r .target.wasLive <<<"$r")" = false ]; then state=neverLive
      else state=ready; detail="$(jq -r '.target | (.sha // .id // "")[0:12]' <<<"$r")"; fi
    else
      state=none; err="$(grep -v '^[[:space:]]*$' "$t" | tail -n 1)" || err=""; detail="${err#Error: }"
    fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg s "$state" --arg d "$detail" '. + [{platform: $p, name: $n, state: $s, detail: (if $d == "" then null else $d[0:200] end)}]' <<<"$rows")"
  done <<<"$list"
  rm -f "$t"
  out="$(jq -c '{projects: ., problems: [.[] | select(.state == "none" or .state == "neverLive")] | length}' <<<"$rows")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '{ready: "ready", none: "NOTHING to go back to", neverLive: "only a deploy that was never live", unknown: "the host does not say ahead", unsupported: "the host has no rollback"} as $t
      | (.projects[] | "\(.name) (\(.platform)): \($t[.state])\(if .detail then " - \(.detail)" else "" end)"), "Nothing was rolled back."' <<<"$out"
  fi
  [ "$(jq .problems <<<"$out")" = 0 ] || return 1
}
