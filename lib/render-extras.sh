#!/bin/bash
# lib/render-extras.sh — Render commands beyond the provider contract, sourced by providers/render.sh:
# Blueprints and their auto sync, environment groups, pull request previews.

# GET /blueprints, every page: [{id, name, autoSync, repo, branch, status, lastSync}].
render_blueprints() {
  local cursor="" page all="[]" prev=""
  while :; do
    page="$(render_call GET "/blueprints?limit=100${cursor:+&cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || return 1
    echo "$page" | jq -e 'type == "array"' >/dev/null 2>&1 || { echo "Render: a page of the Blueprints is not a list" >&2; return 1; }
    all="$(jq -s '.[0] + [.[1][] | .blueprint // .]' <(echo "$all") <(echo "$page"))"
    [ "$(echo "$page" | jq 'length')" -ge 100 ] || break
    cursor="$(echo "$page" | jq -r '.[-1].cursor // empty')"
    [ -n "$cursor" ] && [ "$cursor" != "$prev" ] || break
    prev="$cursor"
  done
  echo "$all" | jq -c 'map({id, name, autoSync, repo, branch, status, lastSync})'
}

render_cli_blueprints() {
  local json=0 l
  case "${1:-}" in "") ;; --json) json=1 ;; *) die "Usage: deploys render blueprints [--json]" ;; esac
  l="$(render_blueprints)" || exit 1
  [ "$json" = 0 ] || { printf '%s\n' "$l"; return 0; }
  [ "$l" != "[]" ] || { echo "Render: no Blueprints"; return 0; }
  printf '%s' "$l" | jq -r '.[] | [.name, .id, (if .autoSync then "on" else "off" end), (.branch // "-"), (.status // "-")] | @tsv' \
    | (printf 'NAME\tID\tAUTO-SYNC\tBRANCH\tSTATE\n'; cat) | table
  [ "$(printf '%s' "$l" | jq 'map(select(.autoSync)) | length')" = 0 ] \
    || echo "Turn one off: deploys render blueprint-sync <name or id> off"
}

render_cli_blueprint_sync() {
  local want="${2:-}" usage="Usage: deploys render blueprint-sync <blueprint> off | on --yes" l hit id name
  local ref="${1:-}"
  [ -n "$ref" ] && [ "${ref:0:1}" != - ] || die "$usage"
  case "$want:${3:-}:$#" in off::2|on:--yes:3|on::2) ;; *) die "$usage" ;; esac
  l="$(render_blueprints)" || exit 1
  hit="$(printf '%s' "$l" | jq -c --arg r "$ref" '[.[] | select(.id == $r or .name == $r)]')"
  case "$(printf '%s' "$hit" | jq 'length')" in
    0) die "Render: no Blueprint \"$ref\" (deploys render blueprints)" ;;
    1) ;;
    *) die "Render: several Blueprints are named \"$ref\"; use the id (deploys render blueprints)" ;;
  esac
  id="$(printf '%s' "$hit" | jq -r '.[0].id')"; name="$(printf '%s' "$hit" | jq -r '.[0].name')"
  case "$id" in ''|*[!A-Za-z0-9_-]*) die "Render: odd Blueprint id" ;; esac
  local body='{"autoSync":false}'
  if [ "$want" = on ]; then
    body='{"autoSync":true}'
    [ "${3:-}" = --yes ] || { echo "Would turn auto sync of $name ($id) on: a push of its render.yaml then changes services by itself. Do it: deploys render blueprint-sync $id on --yes"; return 0; }
  fi
  ! declare -F require_write >/dev/null || require_write "render blueprint-sync"
  render_call PATCH "/blueprints/$id" "$body" >/dev/null
  if [ "$want" = on ]; then echo "Render: the Blueprint $name syncs by itself again"; else echo "Render: the Blueprint $name no longer syncs by itself"; fi
}

render_cli_env_groups() {
  local json=0 l
  case "${1:-}" in "") ;; --json) json=1 ;; *) die "Usage: deploys render env-groups [--json]" ;; esac
  l="$(render_call GET "/env-groups?limit=100")" || exit 1
  # Only names and links are taken: an answer that held values would lose them here.
  l="$(printf '%s' "$l" | jq -c 'if type == "array" then map((.envGroup // .) | {id, name, updatedAt, services:[.serviceLinks[]? | {id, name, type}]}) else error("no list") end')" \
    || die "Render: the answer for the environment groups is not a list"
  [ "$json" = 0 ] || { printf '%s\n' "$l"; return 0; }
  [ "$l" != "[]" ] || { echo "Render: no environment groups"; return 0; }
  printf '%s' "$l" | jq -r '.[] | [.name, .id, ([.services[].name] | join(", ") | if . == "" then "-" else . end)] | @tsv' \
    | (printf 'NAME\tID\tLINKED SERVICES\n'; cat) | table
  [ "$(printf '%s' "$l" | jq 'length')" -lt 100 ] || echo "Only the first 100 groups are shown." >&2
}

# render_cli_previews <service>: the preview instances Render made of it (pull request previews and preview
# environments), newest first, as docs/PROVIDERS.md says: [{id, pr, branch, url, phase, at, title}]. A preview is a
# service of its own that names its base in serviceDetails.parentServer (includePreviews, render-oss/cli). The pull
# request number is read from the name Render gives it ("web PR #12", "web-pr-12"); null when the name has none.
# Only reads: one call per preview for its newest deploy, at most 50.
render_cli_previews() {
  local id all list s sid dep rows=""
  [ -n "${1:-}" ] || die "Usage: deploys render previews <service>"
  id="$(render_id_of "$1")" || exit 1
  all="$(render_services includePreviews=true)" || die "Render: could not read the services"
  list="$(printf '%s' "$all" | jq -c --arg b "$id" '[.[] | select(.serviceDetails.parentServer.id == $b and (.id | type == "string" and test("^[A-Za-z0-9_-]+$")))
    | {id, pr:((.name // "") | (capture("(?i)(-pr-| pr #)(?<n>[0-9]+)$").n | tonumber) // null), branch:(.branch // null),
       url:(.serviceDetails.url // null), title:(.name // null), at:(.updatedAt // .createdAt // null)}]')"
  [ "$(printf '%s' "$list" | jq 'length')" -le 50 ] || echo "Render: only the first 50 previews of $1 are read" >&2
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    sid="$(printf '%s' "$s" | jq -r '.id')"
    dep="$(render_call GET "/services/$sid/deploys?limit=1" 2>/dev/null)" || dep='[]'
    printf '%s' "$dep" | jq -e 'type == "array"' >/dev/null 2>&1 || dep='[]'
    rows="$rows$(printf '%s' "$s" | jq -c --argjson d "$dep" "$RENDER_PHASE"'($d[0].deploy // {}) as $n
      | . + {phase:($n.status | rphase), at:(($n.finishedAt // $n.createdAt // .at)
          | if type == "string" then (try (sub("[.][0-9]+";"") | fromdateiso8601) catch null) else null end)}')"$'\n'
  done < <(printf '%s' "$list" | jq -c '.[:50][]')
  printf '%s' "$rows" | jq -cs 'sort_by(-(.at // 0))'
}
