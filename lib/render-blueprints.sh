# shellcheck shell=bash
# lib/render-blueprints.sh — sourced by providers/render.sh; uses render_call, die, table.
# Blueprints (infrastructure as code from render.yaml). With auto-sync on, a push applies the file again, which can turn a
# service's auto-deploy back on. The API: GET /blueprints (paged like the services), PATCH /blueprints/{id} {"autoSync":false}.
render_blueprints() {  # [{id, name, autoSync, repo, branch}]
  local cursor="" prev="" page all="[]"
  while :; do
    page="$(render_call GET "/blueprints?limit=50${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || return 1
    echo "$page" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: a page of the Blueprints is not a list" >&2; return 1; }
    all="$(jq -s '.[0] + .[1]' <(echo "$all") <(echo "$page"))"
    [ "$(echo "$page" | jq 'length')" -lt 50 ] && break
    cursor="$(echo "$page" | jq -r '.[-1].cursor // empty')"
    [ -n "$cursor" ] || break
    [ "$cursor" != "$prev" ] || { echo "Render: the Blueprint list repeats a page; not all Blueprints were read" >&2; return 1; }
    prev="$cursor"
  done
  echo "$all" | jq -c '[.[].blueprint | {id, name, autoSync, repo, branch}]'
}

render_cli_blueprints() {  # [--json]
  local a j="${json:-0}" list
  for a in "$@"; do case "$a" in --json) j=1 ;; *) die "Usage: deploys render blueprints [--json]" ;; esac; done
  list="$(render_blueprints)" || exit 1
  if [ "$j" = 1 ]; then echo "$list"; return 0; fi
  [ "$(echo "$list" | jq length)" -gt 0 ] || { echo "No Render Blueprints."; return 0; }
  echo "$list" | jq -r '["NAME","AUTO-SYNC","BRANCH","ID"], (.[] | [.name, (if .autoSync == true then "on" elif .autoSync == false then "off" else "-" end), (.branch // "-"), .id]) | @tsv' | table
}

# Auto-sync off for one Blueprint. There is no `on` here: a sync applies render.yaml and can start deploys (dashboard).
render_cli_blueprint_off() {  # <name>|<exs-id> [--dry-run]
  local a dry="" target="" usage="Usage: deploys render blueprint-off <name or exs- id> [--dry-run]" list hit id name after
  for a in "$@"; do case "$a" in
    --dry-run) dry=1 ;; --yes) ;; -*) die "$usage" ;;
    *) [ -z "$target" ] || die "$usage"; target="$a" ;;
  esac; done
  [ -n "$target" ] || die "$usage"
  list="$(render_blueprints)" || exit 1
  hit="$(echo "$list" | jq -c --arg t "$target" '[.[] | select(.id == $t or .name == $t)]')"
  case "$(echo "$hit" | jq length)" in
    0) die "No Render Blueprint named \"$target\". See: deploys render blueprints" ;;
    1) ;;
    *) die "Several Render Blueprints are named \"$target\" ($(echo "$hit" | jq -r '[.[].id] | join(" ")')). Use the exs- id." ;;
  esac
  id="$(echo "$hit" | jq -r '.[0].id')"; name="$(echo "$hit" | jq -r '.[0].name')"
  # The id goes into the URL path as it is.
  case "$id" in *[!A-Za-z0-9_-]*|'') die "Render: \"$id\" is not a Blueprint id" ;; esac
  [ "$(echo "$hit" | jq '.[0].autoSync')" != false ] || { echo "Render: auto-sync of Blueprint $name is off already"; return 0; }
  [ -z "$dry" ] || { echo "Render: would turn auto-sync off for Blueprint $name ($id). Dry run: nothing changed."; return 0; }
  after="$(render_call PATCH "/blueprints/$id" '{"autoSync":false}')" || exit 1
  [ "$(echo "$after" | jq '.autoSync' 2>/dev/null)" = false ] \
    || die "Render: the answer does not show auto-sync off for Blueprint $name; check the dashboard"
  echo "Render: auto-sync of Blueprint $name is off. A push no longer applies render.yaml; sync it yourself in the dashboard."
}
