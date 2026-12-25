# shellcheck shell=bash
# lib/render-envgroups.sh: Render environment groups (GET /env-groups). Sourced by providers/render.sh, whose
# render_call and die it uses.

# render_list_all <path> <key>: every item of a cursor list ([{<key>:…, cursor}]), at most 20 pages of 100.
render_list_all() {
  local path="$1" key="$2" page all="" cursor="" prev="" n=0
  while :; do
    page="$(render_call GET "$path?limit=100${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || return 1
    echo "$page" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: a page of $path is not a list" >&2; return 1; }
    all="$all$(echo "$page" | jq -c --arg k "$key" '[.[][$k]]')"$'\n'
    [ "$(echo "$page" | jq 'length')" -ge 100 ] || break
    prev="$cursor"; cursor="$(echo "$page" | jq -r '.[-1].cursor // empty')"; n=$((n + 1))
    [ -n "$cursor" ] && [ "$cursor" != "$prev" ] && [ "$n" -lt 20 ] || { echo "Render: not all of $path was read" >&2; return 1; }
  done
  printf '%s' "$all" | jq -cs 'add // []'
}

# deploys render env-groups [--json]: each environment group with the services that use it. Names only: the list
# Render answers with holds no variable, and none is asked for.
render_cli_env_groups() {
  local l; l="$(render_list_all /env-groups envGroup)" || die "Render: could not read the environment groups"
  l="$(echo "$l" | jq -c 'map({id, name, services:[(.serviceLinks // [])[] | .name]})')"
  if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ]; then printf '%s\n' "$l"; return 0; fi
  [ "$l" != "[]" ] || { echo "No Render environment groups."; return 0; }
  echo "$l" | jq -r '.[] | [.name, .id, (.services | join(", ") | if . == "" then "-" else . end)] | @tsv' \
    | (printf 'NAME\tID\tSERVICES\n'; cat) | table
}
