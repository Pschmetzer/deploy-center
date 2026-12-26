#!/bin/bash
# providers/azureswa.sh — the Azure Static Web Apps provider for `deploys` (opt-in: deploys providers enable azureswa).
#
# A static web app is deployed by its GitHub (or Azure DevOps) workflow, or by uploading a zip. The Azure
# Resource Manager API has no "build this commit again" or "redeploy", so this provider only reads: the sites,
# the state of their environments and their addresses. Every start, cancel and rollback is refused before
# anything is sent (`caps.deploy` is false; docs/providers/azureswa.md).
#
# Contract (docs/PROVIDERS.md): azureswa_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
# A site id is <name>.<resource group>. A deploy id is an environment name ("default" is production).
#
# Access token: AZURE_ACCESS_TOKEN (about an hour), or a command that prints one:
# AZURE_ACCESS_TOKEN_CMD='az account get-access-token --query accessToken -o tsv' (deploys asks it each time),
# else the keychain item deploy-center-azureswa. It goes to curl on stdin (lib/http.sh), never as an argument.
# Subscription: AZURE_SUBSCRIPTION_ID, else "subscription" in <config>/azureswa.json.

AZURESWA_KEYCHAIN="deploy-center-azureswa${KC_SUFFIX:-}"
AZURESWA_API="${AZURESWA_API:-https://management.azure.com}"
AZURESWA_API_VERSION="2025-03-01"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$AZURESWA_API" in https://*) ;; *) echo "Azure Static Web Apps: AZURESWA_API must be an https:// address; it is not used" >&2; AZURESWA_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _swa_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_swa_h" ] || . "$_swa_h"; unset _swa_h; }

azureswa_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }

azureswa_key() {
  local k=""
  # Read once per list (azureswa_json): its parallel reads must not each ask the keychain.
  if [ -n "${_AZURESWA_KEY:-}" ]; then printf '%s' "$_AZURESWA_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of azureswa)" || k=""
  elif [ -n "${AZURE_ACCESS_TOKEN:-}" ]; then k="$AZURE_ACCESS_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$AZURESWA_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Azure access token. Set AZURE_ACCESS_TOKEN_CMD='az account get-access-token --query accessToken -o tsv' (or AZURE_ACCESS_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

azureswa_subscription() {
  local s="${AZURE_SUBSCRIPTION_ID:-}" f
  if [ -z "$s" ]; then f="$(azureswa_config_dir)/azureswa.json"; [ ! -f "$f" ] || s="$(jq -r '.subscription // empty' "$f" 2>/dev/null)"; fi
  [ -n "$s" ] || { echo "No Azure subscription. Set AZURE_SUBSCRIPTION_ID=<id> (or put {\"subscription\":\"<id>\"} in $(azureswa_config_dir)/azureswa.json)" >&2; return 1; }
  case "$s" in -*|*[!A-Za-z0-9-]*) echo "Azure Static Web Apps: \"$s\" is not a subscription id" >&2; return 1 ;; esac
  printf '%s' "$s"
}

azureswa_name() { case "$1" in ''|-*|*[!A-Za-z0-9-]*) return 1 ;; esac; }
# A resource group: ASCII letters, digits and ._()- (other letters would need URL encoding), not ending in a dot.
azureswa_group() { case "$1" in ''|-*|*.|*[!A-Za-z0-9._\(\)-]*) return 1 ;; esac; }
# A site id is <name>.<resource group>; a name has no dot.
azureswa_id() { case "$1" in *.*) azureswa_name "${1%%.*}" && azureswa_group "${1#*.}" ;; *) return 1 ;; esac; }
azureswa_env() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }
# azureswa_path <site id>: the resource path of the site.
azureswa_path() {
  local s
  azureswa_id "$1" || { echo "Azure Static Web Apps: \"$1\" is not a site id (<name>.<resource group>)" >&2; return 1; }
  s="$(azureswa_subscription)" || return 1
  printf '/subscriptions/%s/resourceGroups/%s/providers/Microsoft.Web/staticSites/%s' "$s" "${1#*.}" "${1%%.*}"
}

# azureswa_call PATH [QUERY]: a GET (this provider only reads). The answer on stdout; on failure the reason on stderr, rc 1.
azureswa_call() {
  local k e rc=0 fix="get a fresh token: az account get-access-token --query accessToken -o tsv | deploys azureswa set-key"
  declare -F http_call >/dev/null || { echo "Azure Static Web Apps: lib/http.sh is missing" >&2; return 1; }
  k="$(azureswa_key)" || return 1
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  e="$(mktemp)"
  ( http_call "Azure Static Web Apps" GET "$AZURESWA_API$1?${2:-api-version=$AZURESWA_API_VERSION}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

AZURESWA_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif . == "WaitingForDeployment" then "queued"
    elif . == "Uploading" or . == "Deploying" then "building"
    elif . == "Ready" then "ready"
    elif . == "Failed" then "failed"
    elif . == "Deleting" or . == "Detached" then "canceled"
    else null end;
  # The resource group of an ARM id (/subscriptions/<s>/resourceGroups/<g>/providers/...).
  def group: (.id // "") | split("/") as $p | ([range(0; $p | length) | select(($p[.] | ascii_downcase) == "resourcegroups")][0]) as $i
    | if $i == null then "" else ($p[$i + 1] // "") end;
'

azureswa_meta() {
  printf '{"id":"azureswa","label":"Azure Static Web Apps","noun":"site","defaultOn":false,"keyEnv":["AZURE_ACCESS_TOKEN"],"keychain":"%s","caps":{"deploy":false,"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n' "$AZURESWA_KEYCHAIN"
}

azureswa_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && azureswa_subscription >/dev/null 2>&1 && azureswa_key >/dev/null 2>&1; }

# Every static web app of the subscription, as {"sites":[...]}. The list is paged by nextLink (at most 20 pages);
# a nextLink that points anywhere but the API address is not followed: the token would go there.
azureswa_sites() {
  local s out pf path query next prev="" n=0 rc
  s="$(azureswa_subscription)" || return 1
  path="/subscriptions/$s/providers/Microsoft.Web/staticSites"; query=""
  pf="$(mktemp)"
  while :; do
    out="$(azureswa_call "$path" "$query")" || { rm -f "$pf"; return 1; }
    printf '%s' "$out" | jq -e '.value | type == "array"' >/dev/null 2>&1 || { rm -f "$pf"; echo "Azure answered without a site list" >&2; return 1; }
    printf '%s\n' "$out" >> "$pf"
    next="$(printf '%s' "$out" | jq -r '.nextLink // ""')"
    [ -n "$next" ] || break
    case "$next" in
      *[[:space:][:cntrl:]\"\\]*) rm -f "$pf"; echo "Azure sent a next page link that cannot be used" >&2; return 1 ;;
      "$AZURESWA_API"/*\?*) ;;
      *) rm -f "$pf"; echo "Azure sent a next page link to another address; it is not followed" >&2; return 1 ;;
    esac
    [ "$next" != "$prev" ] || { rm -f "$pf"; echo "Azure repeats a next page link; not all sites were read" >&2; return 1; }
    prev="$next"
    n=$((n + 1)); [ "$n" -lt 20 ] || { echo "Azure Static Web Apps: more than 20 pages of sites; the list stops here" >&2; break; }
    next="${next#"$AZURESWA_API"}"; path="${next%%\?*}"; query="${next#*\?}"
  done
  jq -sc '{sites: (map(.value) | add // [])}' "$pf"; rc=$?
  rm -f "$pf"
  return "$rc"
}

# azureswa_build <site id> [environment]: the environment's build, or "null" when there is none yet (404).
azureswa_build() {
  local p out e="${2:-default}" rc=0
  p="$(azureswa_path "$1")" || return 1
  azureswa_env "$e" || { echo "Azure Static Web Apps: \"$e\" is not an environment name" >&2; return 1; }
  out="$(has_call azureswa_call "$p/builds/$e")" || rc=$?
  [ "$rc" != 1 ] || { echo null; return 0; }
  [ "$rc" = 0 ] || return 1
  printf '%s' "$out" | jq -ce 'select(type == "object" and (.properties | type) == "object")' 2>/dev/null \
    || { echo "Azure answered without an environment for $1" >&2; return 1; }
}

azureswa_has() {
  local l id p o
  if azureswa_id "$1"; then
    p="$(azureswa_path "$1")" || return 2
    o="$(has_call azureswa_call "$p")" || return $?
    printf '%s' "$o" | jq -e '(.name // "") != ""' >/dev/null 2>&1 || return 1
    printf '%s\n' "$1"; return 0
  fi
  azureswa_name "$1" || return 1
  l="$(azureswa_sites)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" "$AZURESWA_JQ"'.sites[] | select(.name == $n) | "\(.name).\(group)"')"
  [ -n "$id" ] || return 1
  # One name in two resource groups: never pick one at random.
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several static web apps are named \"$1\"; use <name>.<resource group>: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

azureswa_json() {
  local _AZURESWA_KEY=""; _AZURESWA_KEY="$(azureswa_key 2>/dev/null)" || _AZURESWA_KEY=""
  local sites sub id tmpd lim=4 n=0 pids=() rows
  sub="$(azureswa_subscription)" || die "Azure Static Web Apps: no subscription"
  sites="$(azureswa_sites)" || die "Could not list static web apps"
  # One call per site (its production environment), four at a time (DEPLOYS_PARALLEL): a file each.
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    n=$((n + 1))
    azureswa_id "$id" || { jq -nc --arg i "$id" '{id:$i, build:null, err:"this resource group name cannot be read from here"}' > "$tmpd/$n"; continue; }
    (
      if b="$(azureswa_build "$id" 2>&1)"; then printf '%s' "$b" | jq -c --arg i "$id" '{id:$i, build:.}'
      else jq -nc --arg i "$id" --arg e "$b" '{id:$i, build:null, err:$e}'; fi > "$tmpd/$n"
    ) &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$sites" | jq -r "$AZURESWA_JQ"'.sites[] | "\(.name).\(group)"')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$sites" | jq --arg s "$sub" --slurpfile rows <(printf '%s' "$rows") "$AZURESWA_JQ"'
    ($rows | map({(.id): .}) | add // {}) as $by
    | (.sites | map(.name) | group_by(.) | map(select(length > 1) | .[0])) as $twice
    | [.sites[] | group as $g | .name as $n | "\($n).\($g)" as $id | ($by[$id] // {}) as $x | (.properties // {}) as $p
      | (($x.build // {}).properties // null) as $b
      | ([($p.customDomains // [])[], $p.defaultHostname | strings | select(test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"))][0] // null) as $host
      | (($p.repositoryUrl // "") | [capture("^https://github[.]com/(?<r>[A-Za-z0-9._-]+/[A-Za-z0-9._-]+?)([.]git)?/?$")][0].r // null) as $repo
      | {name:(if ($twice | index($n)) then $id else $n end), id:$id, auto:null, deployable:false, paused:false,
         repo:$repo, ref:(if $repo == null then null else ($p.branch // null) end), domain:$host,
         url:(if $host == null then null else "https://\($host)" end),
         dashboardUrl:("https://portal.azure.com/#resource/subscriptions/\($s)/resourceGroups/\($g)/providers/Microsoft.Web/staticSites/\(.name)"),
         lastAt:(($b.lastUpdatedOn // $b.createdTimeUtc) | t), lastState:($b.status // null), lastSha:null, lastMsg:null,
         fetchError:($x.err // null), phase:($b.status | phase),
         latestId:(if $b == null then null else "default" end)}]
    | sort_by(.name | ascii_downcase)'
}

azureswa_off() { die "Azure Static Web Apps cannot turn auto-deploy off from here: disable the workflow in the repository"; }
azureswa_deploy_json() { die "Azure Static Web Apps cannot deploy from here: push to the site's branch, or run its workflow"; }
azureswa_cancel() { die "Azure Static Web Apps cannot cancel a deployment from here: cancel the workflow run"; }
azureswa_rollback() { die "Azure Static Web Apps cannot roll back from here: revert the commit and let the workflow deploy it"; }
azureswa_logs() { die "Azure Static Web Apps cannot show logs from here: the build log is in the workflow run$(log_page azureswa "${1:-}")"; }

# One TSV line from a build (or null): <environment> <phase> <state>.
azureswa_tsv() {  # azureswa_tsv <environment>
  jq -r --arg e "$1" "$AZURESWA_JQ"'if . == null then "none\t\tnone" else "\($e)\t\(.properties.status | phase // "")\t\(.properties.status // "?")" end'
}

azureswa_status() {
  local b
  azureswa_id "${1:-}" && azureswa_env "${2:-}" || die "Usage: status <name>.<resource group> <environment>"
  b="$(azureswa_build "$1" "$2")" || die "Azure Static Web Apps: could not read the environment $2"
  [ "$b" != null ] || die "Azure Static Web Apps: $1 has no environment $2"
  printf '%s' "$b" | azureswa_tsv "$2"
}
azureswa_cli_status() {
  local p
  azureswa_id "${1:-}" && azureswa_env "${2:-}" || die "Usage: status <name>.<resource group> <environment>"
  p="$(azureswa_path "$1")" || exit 1
  azureswa_call "$p/builds/$2" || die "Azure Static Web Apps: could not read the environment $2"
}

azureswa_latest() {
  local b
  b="$(azureswa_build "${1:-}")" || die "Azure Static Web Apps: could not read ${1:-}"
  printf '%s' "$b" | azureswa_tsv default
}
azureswa_cli_latest() { azureswa_build "${1:-}" || die "Azure Static Web Apps: could not read ${1:-}"; }

azureswa_url() {
  local p o h
  p="$(azureswa_path "${1:-}")" || exit 1
  if [ "${2:-}" != --dashboard ]; then
    o="$(azureswa_call "$p")" || die "Azure Static Web Apps: could not read $1"
    h="$(printf '%s' "$o" | jq -r '[(.properties.customDomains // [])[], .properties.defaultHostname | strings | select(test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"))][0] // empty')"
    [ -z "$h" ] || { echo "https://$h"; return 0; }
  fi
  echo "https://portal.azure.com/#resource$p"
}

azureswa_setup_hint() { echo "export AZURE_SUBSCRIPTION_ID=<id> and AZURE_ACCESS_TOKEN_CMD='az account get-access-token --query accessToken -o tsv'"; }

azureswa_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: az account get-access-token --query accessToken -o tsv | deploys azureswa set-key"
  key_shape_ok "$key" || die "That does not look like an access token"
  azureswa_subscription >/dev/null || die "Set the subscription first: export AZURE_SUBSCRIPTION_ID=<id>"
  ( AZURE_ACCESS_TOKEN="$key"; key_of() { printf '%s' "$AZURE_ACCESS_TOKEN"; }; azureswa_sites >/dev/null ) || die "Azure did not accept that token; nothing was saved"
  # security -i reads a line of at most a few thousand bytes; an Azure token longer than that is not saved.
  [ "${#key}" -le 3800 ] || die "The token works, but is too long for the keychain line; use AZURE_ACCESS_TOKEN_CMD instead"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$AZURESWA_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Azure access token saved and working (it lasts about an hour; AZURE_ACCESS_TOKEN_CMD asks for a fresh one each time)."
}

azureswa_doctor() {
  local src="missing" ok=false err="" n=null e s=""
  s="$(azureswa_subscription 2>/dev/null)" || s=""
  if [ -n "${AZURE_ACCESS_TOKEN:-}" ]; then src="env"
  elif [ -n "${AZURE_ACCESS_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$AZURESWA_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ] && [ -n "$s" ]; then
    e="$(mktemp)"
    if n="$(azureswa_sites 2>"$e" | jq '.sites | length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"azureswa", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      sites:$n, expiresAt:null, rateLimit:null}'
}
