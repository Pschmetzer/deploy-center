# shellcheck shell=bash
# lib/x-provider-status.sh — `deploys provider-status [<provider>...] [--all] [--json]`: is the host in trouble right now?
# (IDEEN-NEU #184) A build that fails during an outage costs minutes all the same. This asks the public status page of
# each provider that is on (GitHub, which every deploy of a repository depends on, and Claude, which autofix and your
# sessions depend on), before you start something.
#
# The pages are Atlassian Statuspage ones: GET <page>/api/v2/status.json answers {"status":{"indicator","description"}}
# with the indicator none, minor, major or critical. No key is sent, nothing of yours leaves the machine. A page that
# does not answer is "unknown", not a problem. Exit 1 when one reports minor or worse. Starts and changes nothing.
# --all asks every page this knows. A host that is on but has no Statuspage feed (Heroku, Railway ...) is listed as
# "not checked" with its page, never left out. Your own pages (a database, auth, mail or AI API your projects use):
# `provider-status add <name> <url>`, `remove <name>`, `pages`, `suggest` (names from `balances scan`). Sourced by
# deploys; uses enabled_providers, die_usage, json, CONFIG_DIR, atomic_write.
# With `provider-status warn on` (status-warn.json), `deploys plan` also names the incidents of the hosts it would
# build on (and of GitHub), before anything is started.
# x-command: provider-status | is a host in trouble now? asks the public status pages of your providers, GitHub and Claude (no key; exit 1 on an incident) | deploys provider-status [<provider>...] [--all] [--components [--uses Builds,Git]] [--json] | deploys provider-status add|remove|pages|suggest|warn ...

PSTATUS_PAGES="github=https://www.githubstatus.com vercel=https://www.vercel-status.com render=https://status.render.com netlify=https://www.netlifystatus.com cloudflare=https://www.cloudflarestatus.com fly=https://status.flyio.net digitalocean=https://status.digitalocean.com claude=https://status.claude.com"
# Hosts with a status page but no Statuspage feed this can read: only the link, shown as "not checked".
PSTATUS_LINKS="heroku=https://status.heroku.com railway=https://status.railway.com amplify=https://health.aws.amazon.com/health/status"
# Services `balances scan` finds (by variable name) and the page to suggest for each; a suggestion, not a promise of the format.
PSTATUS_SUGGEST="openai=https://status.openai.com openrouter=https://status.openrouter.ai"

pstatus_custom_file() { echo "$CONFIG_DIR/status-pages.txt"; }
pstatus_custom() {  # your own pages as "name=url" words, one per line of the file
  [ -s "$(pstatus_custom_file)" ] || return 0
  grep -E '^[a-z0-9][a-z0-9-]{0,30}=https://[^ ]+$' "$(pstatus_custom_file)" 2>/dev/null || true
}
pstatus_ids() {  # the built-in feed ids, then your own
  local e; for e in $PSTATUS_PAGES $(pstatus_custom); do echo "${e%%=*}"; done
}
pstatus_url() {  # <id>: the page of a provider, or nothing
  local e; for e in $(pstatus_custom) $PSTATUS_PAGES; do [ "${e%%=*}" = "$1" ] && { echo "${e#*=}"; return 0; }; done; return 1
}
pstatus_link() {  # <id>: a page without a feed, or nothing
  local e; for e in $PSTATUS_LINKS; do [ "${e%%=*}" = "$1" ] && { echo "${e#*=}"; return 0; }; done; return 1
}
pstatus_known() {  # all ids this can say something about, for the error message
  local e; for e in $PSTATUS_PAGES $PSTATUS_LINKS $(pstatus_custom); do printf '%s ' "${e%%=*}"; done
}
pstatus_notchecked() { jq -nc --arg p "$1" --arg l "$2" '{provider: $p, indicator: "notchecked", description: ("not checked: no status feed this can read" + (if $l != "" then ", see " + $l else "" end))}'; }

pstatus_manage() {  # add <name> <url> | remove <name> | pages | suggest
  local cmd="$1" n u e cur f; shift; f="$(pstatus_custom_file)"
  case "$cmd" in
    add)
      [ "$#" -eq 2 ] || die_usage "Usage: deploys provider-status add <name> <https://status page>"
      n="$1"; u="${2%/}"
      [[ "$n" =~ ^[a-z0-9][a-z0-9-]{0,30}$ ]] || die_usage "The name is lowercase letters, digits and dashes, like my-database"
      [[ "$u" =~ ^https://[A-Za-z0-9.-]+(/[A-Za-z0-9._~/-]*)?$ ]] || die_usage "The address must be https://host[/path], no login in it, no query"
      # A page of yours from before the name was built in can still be changed.
      for e in $PSTATUS_PAGES $PSTATUS_LINKS; do [ "${e%%=*}" != "$n" ] || grep -q "^$n=" "$f" 2>/dev/null || die_usage "\"$n\" is a built-in name; choose another"; done
      cur="$(grep -v -E "^$n=" "$f" 2>/dev/null || true)"
      { [ -z "$cur" ] || printf '%s\n' "$cur"; printf '%s=%s\n' "$n" "$u"; } | atomic_write "$f"
      echo "Added $n: $u (asked at <page>/api/v2/status.json, Statuspage format). Check: deploys provider-status $n" ;;
    remove)
      [ "$#" -eq 1 ] || die_usage "Usage: deploys provider-status remove <name>"
      grep -q -E "^$1=" "$f" 2>/dev/null || die "No page of your own called \"$1\". See: deploys provider-status pages"
      { grep -v -E "^$1=" "$f" 2>/dev/null || true; } | atomic_write "$f"; echo "Removed $1." ;;
    pages)
      for e in $PSTATUS_PAGES; do grep -q "^${e%%=*}=" "$f" 2>/dev/null || echo "built-in  ${e%%=*}  ${e#*=}"; done
      for e in $PSTATUS_LINKS; do echo "link only ${e%%=*}  ${e#*=}  (not checked)"; done
      for e in $(pstatus_custom); do echo "yours     ${e%%=*}  ${e#*=}"; done ;;
    suggest)
      local bf="$CONFIG_DIR/balances.json" svc any=0
      [ -s "$bf" ] || { echo "No services known yet. Find them first: deploys balances scan"; return 0; }
      for svc in $(jq -r 'if type == "array" then .[].service else empty end' "$bf" 2>/dev/null | awk '!s[$0]++'); do
        for e in $PSTATUS_SUGGEST; do
          [ "${e%%=*}" = "$svc" ] && ! pstatus_url "$svc" >/dev/null && { echo "deploys provider-status add $svc ${e#*=}"; any=1; }
        done
      done
      [ "$any" = 1 ] || echo "Nothing to suggest: no found service has a page this knows, or it is added already." ;;
  esac
}

# pstatus_row <id> <body of status.json, or empty>: {provider, indicator, description}. Pure.
pstatus_row() {
  jq -nc --arg p "$1" --arg b "$2" '
    ($b | try fromjson catch null) as $j
    | if ($j | type) == "object" and (($j.status.indicator // "") | IN("none", "minor", "major", "critical"))
      then {provider: $p, indicator: $j.status.indicator, description: (($j.status.description // "") | tostring | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:120])}
      else {provider: $p, indicator: "unknown", description: "the status page did not answer in the expected form"} end'
}

# pstatus_components <body of components.json, or empty> <uses: comma list of name parts, or empty>: the components that are
# not operational, as a JSON array of {name, status}; with <uses> only those whose name holds one of the parts (case
# ignored), so "Builds" does not alarm for a status of the dashboard. Groups themselves are skipped. Pure.
pstatus_components() {
  jq -nc --arg b "$1" --arg u "$2" '
    ($u | split(",") | map(ascii_downcase | gsub("^ +| +$"; "")) | map(select(. != ""))) as $uses
    | ($b | try fromjson catch null) as $j
    | if ($j | type) == "object" and (($j.components // null) | type) == "array" then
        [$j.components[] | select((.group // false) | not) | select((.status // "operational") != "operational")
         | {name: ((.name // "") | tostring | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:80]), status: ((.status // "") | tostring | .[0:40])}
         | select(($uses | length) == 0 or (.name | ascii_downcase | . as $n | any($uses[]; . as $x | $n | contains($x))))]
      else null end'
}

pstatus_warn_on() { [ "$(jq -r '.warn // false' "$CONFIG_DIR/status-warn.json" 2>/dev/null)" = true ]; }
pstatus_warn() {  # on | off | status
  local say="Before a deploy, name hosts whose status page reports an incident" v=true
  case "${1:-status}" in
    on|off)
      [ "$1" = on ] || v=false
      jq -nc --argjson v "$v" '{warn: $v}' | atomic_write "$CONFIG_DIR/status-warn.json" || die "Cannot write $CONFIG_DIR/status-warn.json"
      echo "$say: $1" ;;
    status)
      v=false; ! pstatus_warn_on || v=true
      if [ "${json:-0}" = 1 ]; then echo "{\"warn\":$v}"; else echo "$say: $(pstatus_warn_on && echo on || echo off)"; fi ;;
    *) die_usage "Usage: deploys provider-status warn on|off|status" ;;
  esac
}
# pstatus_incidents <provider id>...: a JSON array of {provider, indicator, description} of those with an open incident;
# GitHub is always asked. A host without a feed and a page that does not answer say nothing: it never stops a plan.
pstatus_incidents() {
  local p u body rows=""
  command -v curl >/dev/null 2>&1 || { echo '[]'; return 0; }
  for p in $(printf '%s\n' github "$@" | awk 'NF && !s[$0]++'); do
    u="$(pstatus_url "$p")" || continue
    body="$(curl -fsS --connect-timeout 4 --max-time 6 -A deploys-provider-status "$u/api/v2/status.json" 2>/dev/null)" || continue
    rows="$rows$(pstatus_row "$p" "$body")"$'\n'
  done
  printf '%s' "$rows" | jq -sc 'map(select(.indicator | IN("minor", "major", "critical")))'
}

x_provider_status_main() {
  case "${1:-}" in
    add|remove|pages|suggest) pstatus_manage "$@"; return $? ;;
    warn) shift; [ "$#" -le 1 ] || die_usage "Usage: deploys provider-status warn on|off|status"; pstatus_warn "${1:-status}"; return $? ;;
  esac
  local names=() all=0 comps=0 uses="" cbody cl p e u body rows="[]" row usage="Usage: deploys provider-status [<provider>...] [--all] [--components [--uses Builds,Git]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --components) comps=1 ;;
      --uses) [ -n "${2:-}" ] || die_usage "--uses takes the component names you rely on, like Builds,Git. $usage"; uses="$2"; comps=1; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) pstatus_url "$1" >/dev/null || pstatus_link "$1" >/dev/null || die_usage "No status page known for \"$1\" (known: $(pstatus_known)). Add your own: deploys provider-status add <name> <url>"; names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys provider-status needs curl"
  if [ "$all" = 1 ]; then while IFS= read -r p; do names+=("$p"); done < <(pstatus_ids)
  elif [ "${#names[@]}" -eq 0 ]; then
    names+=(github)
    # Claude too, unless a page of your own points there already (it is asked under your name then).
    pstatus_custom | grep -q '=https://status\.claude\.com$' || names+=(claude)
    while IFS= read -r p; do [ -z "$p" ] || names+=("$p"); done < <(enabled_providers 2>/dev/null)
    while IFS= read -r p; do [ -z "$p" ] || names+=("$p"); done < <(for e in $(pstatus_custom); do echo "${e%%=*}"; done)
  fi
  for p in $(printf '%s\n' "${names[@]}" | awk '!s[$0]++'); do
    if ! u="$(pstatus_url "$p")"; then
      # On, but no feed to read: say so instead of leaving it out (it would look like all is well).
      rows="$(jq -c --argjson r "$(pstatus_notchecked "$p" "$(pstatus_link "$p" || true)")" '. + [$r]' <<<"$rows")"; continue
    fi
    body="$(curl -fsS --max-time 8 -A deploys-provider-status "$u/api/v2/status.json" 2>/dev/null)" || body=""
    row="$(pstatus_row "$p" "$body")"
    if [ "$comps" = 1 ] && [ "$(jq -r .indicator <<<"$row")" != unknown ]; then
      # Only a component you use counts: "Builds" down is yours, a dashboard glitch is not. A page whose components
      # cannot be read keeps the overall answer (never quieter than before).
      cbody="$(curl -fsS --max-time 8 -A deploys-provider-status "$u/api/v2/components.json" 2>/dev/null)" || cbody=""
      cl="$(pstatus_components "$cbody" "$uses")"
      if [ "$cl" != null ]; then
        row="$(jq -c --argjson c "$cl" --arg u "$uses" '. + {components: $c}
          | if ($u != "") and (.indicator != "none") and ($c | length) == 0
            then .indicator = "none" | .description = "an incident is open, but none of the components you use is affected" else . end' <<<"$row")"
      fi
    fi
    rows="$(jq -c --argjson r "$row" '. + [$r]' <<<"$rows")"
  done
  if [ "${json:-0}" = 1 ]; then jq -c '{providers: ., incidents: ([.[] | select(.indicator | IN("minor", "major", "critical"))] | length)}' <<<"$rows"
  else
    jq -r '.[] | (if .indicator == "none" then "ok       " elif .indicator == "unknown" then "unknown  " elif .indicator == "notchecked" then "not chckd " else "INCIDENT " end) + "\(.provider)  \(.description)"
      + ((.components // []) | map("\n          - \(.name): \(.status)") | join(""))' <<<"$rows"
    jq -e 'any(.[]; .indicator | IN("minor", "major", "critical"))' <<<"$rows" >/dev/null && echo "A build started now may fail for a reason that is not yours. Nothing was started or changed."
  fi
  ! jq -e 'any(.[]; .indicator | IN("minor", "major", "critical"))' <<<"$rows" >/dev/null
}
