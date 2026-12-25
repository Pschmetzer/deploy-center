# shellcheck shell=bash
# lib/renderblueprints.sh: Render Blueprints and environment groups. Sourced by providers/render.sh, whose
# render_call and require_write it uses.

# ---------- Blueprints and environment groups (GET/PATCH /blueprints, GET /env-groups) ----------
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

# deploys render blueprints [--json]: each Blueprint with its repo, branch and whether a push syncs it.
render_cli_blueprints() {
  local l; l="$(render_list_all /blueprints blueprint)" || die "Render: could not read the Blueprints"
  l="$(echo "$l" | jq -c 'map({id, name, repo, branch, autoSync, status, lastSync:(.lastSync // null)})')"
  if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ]; then printf '%s\n' "$l"; return 0; fi
  [ "$l" != "[]" ] || { echo "No Render Blueprints."; return 0; }
  echo "$l" | jq -r '.[] | [.name, .id, (.branch // "-"), (if .autoSync then "on" else "off" end), (.status // "-"), (.repo // "-")] | @tsv' \
    | (printf 'NAME\tID\tBRANCH\tAUTO-SYNC\tSTATUS\tREPO\n'; cat) | table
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

# deploys render blueprint-sync-off|blueprint-sync-on <name or exs- id> [--yes]: whether a push syncs one Blueprint
# (and so builds what it changes). Without --yes it says what it would do.
render_blueprint_sync() {  # <true|false> <verb> <name|id> [--yes]
  local on="$1" verb="$2" name="${3:-}" l id was word
  [ -n "$name" ] && [ "${name:0:1}" != - ] && { [ "$#" = 3 ] || { [ "$#" = 4 ] && [ "$4" = --yes ]; }; } \
    || die "Usage: deploys render $verb <blueprint> [--yes]"
  l="$(render_list_all /blueprints blueprint)" || die "Render: could not read the Blueprints"
  id="$(echo "$l" | jq -r --arg n "$name" '.[] | select(.id == $n or .name == $n) | .id')"
  [ -n "$id" ] || die "No Render Blueprint named \"$name\". See: deploys render blueprints"
  [ "$(echo "$id" | wc -l | tr -d ' ')" = 1 ] || die "Several Render Blueprints are named \"$name\" ($(echo "$id" | tr '\n' ' ')). Use the exs- id."
  case "$id" in *[!A-Za-z0-9_-]*) die "Render: odd Blueprint id" ;; esac
  was="$(echo "$l" | jq -r --arg i "$id" '.[] | select(.id == $i) | .autoSync')"
  word="$([ "$on" = true ] && echo on || echo off)"
  [ "$was" != "$on" ] || { echo "Render: auto-sync of $name is $word already"; return 0; }
  if [ "$#" != 4 ]; then echo "Would turn auto-sync of $name ($id) $word. Do it: deploys render $verb $name --yes"; return 0; fi
  ! declare -F require_write >/dev/null || require_write "render $verb"
  render_call PATCH "/blueprints/$id" "{\"autoSync\":$on}" >/dev/null || die "Render: could not turn auto-sync of $name $word"
  echo "Render: auto-sync of $name is $word"
}
render_cli_blueprint_sync_off() { render_blueprint_sync false blueprint-sync-off "$@"; }
render_cli_blueprint_sync_on() { render_blueprint_sync true blueprint-sync-on "$@"; }
