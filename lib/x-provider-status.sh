# shellcheck shell=bash
# lib/x-provider-status.sh — `deploys provider-status [<provider>...] [--all] [--json]`: is the host in trouble right now?
# (IDEEN-NEU #184) A build that fails during an outage costs minutes all the same. This asks the public status page of
# each provider that is on (GitHub, which every deploy of a repository depends on, and Claude, which autofix and your
# sessions depend on), before you start something.
#
# The pages are Atlassian Statuspage ones: GET <page>/api/v2/status.json answers {"status":{"indicator","description"}}
# with the indicator none, minor, major or critical. No key is sent, nothing of yours leaves the machine. A page that
# does not answer is "unknown", not a problem. Exit 1 when one reports minor or worse. Starts and changes nothing.
# --all asks every page this knows. Sourced by deploys; uses enabled_providers, die_usage, json.
# x-command: provider-status | is a host in trouble now? asks the public status pages of your providers, GitHub and Claude (no key; exit 1 on an incident) | deploys provider-status [<provider>...] [--all] [--components [--uses Builds,Git]] [--json]

PSTATUS_PAGES="github=https://www.githubstatus.com vercel=https://www.vercel-status.com render=https://status.render.com netlify=https://www.netlifystatus.com cloudflare=https://www.cloudflarestatus.com heroku=https://status.heroku.com digitalocean=https://status.digitalocean.com claude=https://status.claude.com"

pstatus_url() {  # <id>: the page of a provider, or nothing
  local e; for e in $PSTATUS_PAGES; do [ "${e%%=*}" = "$1" ] && { echo "${e#*=}"; return 0; }; done; return 1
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

x_provider_status_main() {
  local names=() all=0 comps=0 uses="" cbody cl p e u body rows="[]" row usage="Usage: deploys provider-status [<provider>...] [--all] [--components [--uses Builds,Git]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --components) comps=1 ;;
      --uses) [ -n "${2:-}" ] || die_usage "--uses takes the component names you rely on, like Builds,Git. $usage"; uses="$2"; comps=1; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) pstatus_url "$1" >/dev/null || die_usage "No status page known for \"$1\" (known: ${PSTATUS_PAGES//=https:\/\/[^ ]*/})"; names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys provider-status needs curl"
  if [ "$all" = 1 ]; then for e in $PSTATUS_PAGES; do names+=("${e%%=*}"); done
  elif [ "${#names[@]}" -eq 0 ]; then
    names+=(github claude)
    while IFS= read -r p; do [ -z "$p" ] || { pstatus_url "$p" >/dev/null && names+=("$p"); }; done < <(enabled_providers 2>/dev/null)
  fi
  for p in $(printf '%s\n' "${names[@]}" | awk '!s[$0]++'); do
    u="$(pstatus_url "$p")"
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
    jq -r '.[] | (if .indicator == "none" then "ok       " elif .indicator == "unknown" then "unknown  " else "INCIDENT " end) + "\(.provider)  \(.description)"
      + ((.components // []) | map("\n          - \(.name): \(.status)") | join(""))' <<<"$rows"
    jq -e 'any(.[]; .indicator | IN("minor", "major", "critical"))' <<<"$rows" >/dev/null && echo "A build started now may fail for a reason that is not yours. Nothing was started or changed."
  fi
  ! jq -e 'any(.[]; .indicator | IN("minor", "major", "critical"))' <<<"$rows" >/dev/null
}
