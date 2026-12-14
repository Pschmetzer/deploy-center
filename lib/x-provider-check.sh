# shellcheck shell=bash
# lib/x-provider-check.sh — `deploys provider-check`: the providers that are on, checked against their contract with
# your real account (IDEEN-6 #371). Reads only.
#
#   deploys provider-check [<provider>...] [--json]
#
# For each provider that is on (or the ones named): its `_json` list is read once and checked as docs/PROVIDERS.md
# says: a JSON array; every entry has all the keys (name, id, auto, deployable, paused, repo, ref, domain, url,
# dashboardUrl, lastAt, lastState, lastSha, lastMsg, fetchError, phase); phase is null or queued, building, ready,
# failed, canceled; a row with a phase has a latestId (the hook aside); lastAt is a number of seconds; repo is
# owner/name. One line per provider with the problems; exit 1 when one has a problem. Starts and changes nothing.
# Sourced by deploys; uses enabled_providers, is_provider, die_usage, SELF, json.
# x-command: provider-check | the providers that are on, checked against their contract with your account (reads only) | deploys provider-check [<provider>...] [--json]

# pc_check <provider id> : stdin is its _json output. {provider, projects, problems:[…]}. Pure.
pc_check() {
  jq -sc --arg p "$1" '
    def keys_needed: ["name","id","auto","deployable","paused","repo","ref","domain","url","dashboardUrl","lastAt","lastState","lastSha","lastMsg","fetchError","phase"];
    (.[0] // null) as $l
    | if ($l | type) != "array" then {provider:$p, projects:0, problems:["the list is not a JSON array"]}
      else {provider:$p, projects:($l | length), problems:([
        $l | to_entries[] | .key as $i | .value
        | if type != "object" then "entry \($i + 1) is not an object" else
          (.name // "?" | tostring) as $n
        | (keys_needed - (keys) | select(length > 0) | "\($n): missing \(join(", "))"),
          (if .phase != null and ((.phase | IN("queued","building","ready","failed","canceled")) | not) then "\($n): phase \(.phase | tostring) is not one of queued, building, ready, failed, canceled" else empty end),
          (if .phase != null and $p != "hook" and (.latestId == null) then "\($n): a phase but no latestId" else empty end),
          (if .lastAt != null and ((.lastAt | type) != "number") then "\($n): lastAt is not a number of seconds" else empty end),
          (if .repo != null and ((.repo | tostring | test("^[^/ ]+/[^ ]+$")) | not) then "\($n): repo \(.repo | tostring) is not owner/name" else empty end) end
      ] | unique | .[0:50])} end'
}

x_provider_check_main() {
  local names=() p out rows="[]" usage="Usage: deploys provider-check [<provider>...] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) is_provider "$1" || die_usage "\"$1\" is not a provider here (deploys providers)"; names+=("$1") ;;
    esac
    shift
  done
  [ "${#names[@]}" -gt 0 ] || while IFS= read -r p; do [ -z "$p" ] || names+=("$p"); done < <(enabled_providers)
  [ "${#names[@]}" -gt 0 ] || { echo "No provider is on (deploys providers)."; return 0; }
  for p in "${names[@]}"; do
    out="$("$SELF" "$p" json 2>/dev/null | pc_check "$p")" || out="$(jq -nc --arg p "$p" '{provider:$p, projects:0, problems:["its list could not be read"]}')"
    [ -n "$out" ] || out="$(jq -nc --arg p "$p" '{provider:$p, projects:0, problems:["its list was empty output"]}')"
    rows="$(jq -c --argjson o "$out" '. + [$o]' <<<"$rows")"
  done
  if [ "${json:-0}" = 1 ]; then jq -c '{providers:., problems:([.[].problems | length] | add // 0)}' <<<"$rows"
  else
    jq -r '.[] | if (.problems | length) == 0 then "ok    \(.provider) (\(.projects) project\(if .projects == 1 then "" else "s" end))"
      else "FAIL  \(.provider) (\(.projects) project\(if .projects == 1 then "" else "s" end))", (.problems[] | "      " + .) end' <<<"$rows"
  fi
  [ "$(jq '[.[].problems | length] | add // 0' <<<"$rows")" = 0 ]
}
