# shellcheck shell=bash
# lib/x-own-hook.sh — `deploys own-hook`: this Render service's deploy hook is yours (a shortcut, a cron job), so `deploys triggers`
# no longer counts its builds as started by somebody else.
#
#   deploys own-hook [--json]                  the services whose hook is yours
#   deploys own-hook <service> [--off]         mark it, or take the mark back
#
# Only builds with the trigger deploy_hook are left out; a push or a Blueprint that builds is still shown. Kept in own-hooks.json.
# Changes nothing at Render. Sourced by deploys; uses CONFIG_DIR, x_all_json, require_write, atomic_write, die, die_usage, json.
# x-command: own-hook | marks a Render service's deploy hook as yours, so that deploys triggers leaves its builds out | deploys own-hook [<service> [--off]] [--json]

own_hooks_read() { if [ -s "$CONFIG_DIR/own-hooks.json" ]; then jq -ce 'if type == "object" then . else error end' "$CONFIG_DIR/own-hooks.json" 2>/dev/null; else echo '{}'; fi; }

# own_hooks_out: stdin is the list of `deploys triggers`, without the builds of the hooks that are yours. A damaged file hides nothing.
own_hooks_out() {
  jq --argjson own "$(own_hooks_read || echo '{}')" 'map(select((.kind == "render-build" and (.where as $w | $own | has($w)) and (.detail | startswith("trigger deploy_hook,"))) | not))'
}

x_own_hook_main() {
  local name="" off=0 all own hit id usage="Usage: deploys own-hook [<service> [--off]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --off) off=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$name" ] || die_usage "$usage"; name="${1#render:}" ;;
    esac
    shift
  done
  own="$(own_hooks_read)" || die "$CONFIG_DIR/own-hooks.json is damaged; fix or remove it."
  if [ -z "$name" ]; then
    [ "$off" = 0 ] || die_usage "$usage"
    if [ "${json:-0}" = 1 ]; then jq '[to_entries[] | {id:.key, name:.value}]' <<<"$own"
    else jq -r 'if length == 0 then "No deploy hook is marked as yours." else to_entries[] | "\(.value)  \(.key)" end' <<<"$own"; fi
    return 0
  fi
  require_write own-hook
  if [ "$off" = 1 ]; then hit="$(jq -c --arg n "$name" '[to_entries[] | select(.key == $n or .value == $n) | {id:.key, name:.value}]' <<<"$own")"
  else
    all="$(x_all_json)" || true
    hit="$(jq -c --arg n "$name" '[.[] | select(.platform == "render" and (.id == $n or .name == $n)) | {id, name}] | unique' <<<"$all" 2>/dev/null)" || die "Could not read the projects (deploys list)"
  fi
  [ "$(jq length <<<"$hit")" = 1 ] || die "$name: $([ "$hit" = '[]' ] && echo "no such Render service$([ "$off" = 0 ] || echo " is marked")" || echo "several services have that name; give the id")."
  id="$(jq -r '.[0].id' <<<"$hit")"
  if [ "$off" = 1 ]; then own="$(jq -c --arg i "$id" 'del(.[$i])' <<<"$own")"; else own="$(jq -c --argjson h "$hit" '. + {($h[0].id): $h[0].name}' <<<"$own")"; fi
  atomic_write "$CONFIG_DIR/own-hooks.json" <<<"$own" || die "Could not write own-hooks.json"
  if [ "$off" = 1 ]; then echo "$name: builds by its deploy hook count as somebody else's again."; else echo "$name: builds by its deploy hook are yours; deploys triggers leaves them out."; fi
}
