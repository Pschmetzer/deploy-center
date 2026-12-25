#!/bin/bash
# providers/northflank.sh — the Northflank provider for `deploys` (opt-in: deploys providers enable northflank).
#
# Northflank builds combined services from Git. The API (api.northflank.com/v1) lists projects,
# their services and builds, and starts a build of a combined service: "deploy" here starts a build
# of the service's branch (or of a given commit with --sha). A service that only runs an image has
# no build and is shown, not deployable (docs/providers/northflank.md).
#
# The id the other functions take is "<project>/<service>" (both are slugs).
# Contract (docs/PROVIDERS.md): northflank_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
#
# Token: NORTHFLANK_TOKEN (an API token), else the keychain item deploy-center-northflank. It goes
# to curl on stdin (lib/http.sh), never as an argument.

NORTHFLANK_KEYCHAIN="deploy-center-northflank${KC_SUFFIX:-}"
NORTHFLANK_API="${NORTHFLANK_API:-https://api.northflank.com/v1}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$NORTHFLANK_API" in https://*) ;; *) echo "Northflank: NORTHFLANK_API must be an https:// address; it is not used" >&2; NORTHFLANK_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _nf_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_nf_h" ] || . "$_nf_h"; unset _nf_h; }

northflank_key() {
  local k=""
  # Read once per list (northflank_json): its parallel reads must not each ask the keychain.
  if [ -n "${_NORTHFLANK_KEY:-}" ]; then printf '%s' "$_NORTHFLANK_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of northflank)" || k=""
  elif [ -n "${NORTHFLANK_TOKEN:-}" ]; then k="$NORTHFLANK_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$NORTHFLANK_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Northflank token. Create an API token in the Northflank team settings (API), then: pbpaste | deploys northflank set-key (or set NORTHFLANK_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# northflank_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
northflank_call() {
  local k e rc=0 fix="pbpaste | deploys northflank set-key"
  declare -F http_call >/dev/null || { echo "Northflank: lib/http.sh is missing" >&2; return 1; }
  k="$(northflank_key)" || return 1
  [ -z "${NORTHFLANK_TOKEN:-}" ] || fix="check NORTHFLANK_TOKEN in the environment"
  e="$(mktemp)"
  # local, not a prefix assignment: a prefix would export the token into curl's and jq's environment.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX" # both read by http_call; this tells shellcheck they are used
  ( http_call "Northflank" "$1" "$NORTHFLANK_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# northflank_pages PATH KEY: every page of a list as one JSON array of its items (.data.<KEY>),
# following the cursor Northflank returns (.data.pagination or .pagination: hasNextPage, cursor).
northflank_pages() {
  local path="$1" key="$2" sep="?" cursor="" out pages="" next
  case "$path" in *\?*) sep="&" ;; esac
  while :; do
    out="$(northflank_call GET "${path}${sep}per_page=100${cursor:+&cursor=$cursor}")" || return 1
    printf '%s' "$out" | jq -e --arg k "$key" '(.data[$k] | type) == "array"' >/dev/null 2>&1 \
      || { echo "Northflank answered without a $key list" >&2; return 1; }
    pages="$pages$(printf '%s' "$out" | jq -c --arg k "$key" '.data[$k]')"$'\n'  # joined through stdin below: --argjson is capped near 128 KiB
    next="$(printf '%s' "$out" | jq -r '(.pagination // .data.pagination // {}) | if .hasNextPage == true then (.cursor // "") else "" end')"
    [ -n "$next" ] || break
    # A cursor may be base64 (+ / =): sent percent-encoded. Control characters and spaces are not a cursor.
    case "$next" in *[[:cntrl:][:space:]]*|*[!A-Za-z0-9._=+/~-]*) echo "Northflank sent a cursor that cannot be used" >&2; return 1 ;; esac
    next="$(printf '%s' "$next" | jq -Rr '@uri')"
    [ "$next" != "$cursor" ] || { echo "Northflank repeats a cursor; not all of the $key were read" >&2; return 1; }
    cursor="$next"
  done
  printf '%s' "$pages" | jq -cs 'add // []'
}

# An id is "<project>/<service>": slugs, one slash.
northflank_valid() { case "$1" in */*/*|/*|*/|''|-*|*[!A-Za-z0-9/_-]*) return 1 ;; */*) return 0 ;; esac; return 1; }
northflank_slug() { case "$1" in ''|-*|*[!A-Za-z0-9_-]*) return 1 ;; esac; }
northflank_proj() { printf '%s' "${1%%/*}"; }
northflank_svc() { printf '%s' "${1#*/}"; }

NORTHFLANK_JQ='
  '"${JQ_T-}${JQ_REPO-}"'
  def phase: if . == null then null
    elif test("^(PENDING|QUEUED|WAITING|UNSCHEDULABLE)$"; "i") then "queued"
    elif test("^(IN_PROGRESS|RUNNING|BUILDING|STARTING|CLONING|UPLOADING)$"; "i") then "building"
    elif test("^(SUCCESS|SUCCEEDED|COMPLETED)$"; "i") then "ready"
    elif test("^(FAILURE|FAILED|ERROR|SUBMISSION_FAILURE|CRASHED)$"; "i") then "failed"
    elif test("^(CANCELLED|CANCELED|ABORTED)$"; "i") then "canceled"
    else null end;
  # The row with its address: the first public web port, a custom domain before the code.run one.
  def address($ports):
    def host: strings | select(test("^[A-Za-z0-9-]+([.][A-Za-z0-9-]+)+$"));
    [$ports[]? | select(.public == true and ((.protocol // "") | test("^HTTP")))] as $web
    | (([$web[] | .domains[]? | (if type == "object" then .name else . end) | host]
        + [$web[] | select(.disableNfDomain != true) | .dns | host])[0] // null) as $h
    | . + {domain:$h, url:(if $h == null then null else "https://\($h)" end),
           fetchWarn:(if $ports == null then "public domains could not be read" else null end)};
  # "concluded" is only true/false; the time is buildConcludedAt, a Unix number (createdAt is text).
  # The console page: …/t/<team>/project/<project>/services/<service>. The team is in no field of its own, only in
  # the appId of the service ("/<team>/<project>/<service>"); without one the start page, never a wrong team.
  def dash: ([(.appId // "") | strings | capture("^/(?<t>[A-Za-z0-9_-]+)/(?<p>[A-Za-z0-9_-]+)/(?<s>[A-Za-z0-9_-]+)$")][0]) as $a
    | if $a == null then "https://app.northflank.com/" else "https://app.northflank.com/t/\($a.t)/project/\($a.p)/services/\($a.s)" end;
  def at: if type == "number" then (if . > 100000000000 then . / 1000 else . end | floor) else t end;
'

northflank_meta() {
  printf '{"id":"northflank","label":"Northflank","noun":"service","deployMeans":"build","defaultOn":false,"keyEnv":["NORTHFLANK_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":true,"cancel":true,"rollback":false,"logs":true,"preview":false}}\n' "$NORTHFLANK_KEYCHAIN"
}

northflank_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && northflank_key >/dev/null 2>&1; }

# Every project's services as one array: [{project, ...service}].
northflank_services() {
  local projects ids p all="" err="" bad="" sdir n=0 i lim=4 names=() pids=()
  projects="$(northflank_pages "/projects" projects)" || return 1
  ids="$(printf '%s' "$projects" | jq -r '.[].id | strings')"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  par_tmp sdir || return 1
  for p in $ids; do
    northflank_slug "$p" || continue
    n=$((n + 1)); names[n]="$p"
    ( northflank_pages "/projects/$p/services" services > "$sdir/$n.out" 2> "$sdir/$n.err" && : > "$sdir/$n.ok" ) &
    pids+=("$!")
    par_room "$lim"
  done
  wait ${pids[@]+"${pids[@]}"} || true
  for ((i = 1; i <= n; i++)); do
    if [ -e "$sdir/$i.ok" ]; then
      all="$all$(jq -c --arg p "${names[i]}" 'map(. + {project:$p})' "$sdir/$i.out")"$'\n'
    else err="$(cat "$sdir/$i.err")"; bad="${bad:+$bad, }${names[i]}"; fi
  done
  par_tmp_rm "$sdir"
  # A project that could not be read is never a silent hole in the list: with nothing read it is
  # the error, otherwise the list comes with a warning that names the projects left out.
  all="$(printf '%s' "$all" | jq -cs 'add // []')"
  [ -z "$err" ] || [ "$all" != "[]" ] || { echo "$err" >&2; return 1; }
  [ -z "$bad" ] || echo "Northflank: could not read the services of $bad (left out of the list): $err" >&2
  printf '%s' "$all"
}

# northflank_git <project/service>: the Git source of the service (.data.vcsData: projectUrl, projectBranch), {} for a
# service without one. The list of services does not carry it, so it is one read per combined service.
northflank_git() {
  local out
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")")" || return 1
  printf '%s' "$out" | jq -ce '.data | objects | .vcsData // {}' 2>/dev/null
}

# One service's newest build (the full object), or null.
northflank_newest_build() {
  local out
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/build?per_page=1")" || return 1
  printf '%s' "$out" | jq -e '(.data.builds | type) == "array"' >/dev/null 2>&1 || { echo "Northflank answered without a build list for $1" >&2; return 1; }
  printf '%s' "$out" | jq -c '.data.builds[0] // null'
}

# northflank_live_build <project/service>: the newest build that succeeded among the last 10, null without one.
northflank_live_build() {
  local out
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/build?per_page=100")" || return 1
  printf '%s' "$out" | jq -c '.data.builds | if type == "array" then first(.[] | select(.status == "SUCCESS")) // null else error("no build list") end' 2>/dev/null
}

# northflank_ports <project/service>: the service's ports as a JSON list; status 1 when they cannot be read.
# GET …/services/{serviceId}/ports: data.ports[].{protocol, public, dns, domains[].name, disableNfDomain} (the official
# @northflank/js-client).
northflank_ports() {
  local out
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/ports")" || return 1
  printf '%s' "$out" | jq -ce '.data.ports | arrays' 2>/dev/null
}

northflank_has() {
  local l id e
  case "$1" in ''|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  case "$1" in */*) northflank_valid "$1" || return 1 ;; esac
  e="$(mktemp)"
  l="$(northflank_services 2>"$e")" || { cat "$e" >&2; rm -f "$e"; return 2; }
  id="$(printf '%s' "$l" | jq -r --arg n "$1" '.[] | select((.project + "/" + .id) == $n or (($n | contains("/") | not) and (.id == $n or .name == $n))) | (.project + "/" + .id)')"
  # Not found, but a project was left out: that is "could not look", not "there is none".
  if [ -z "$id" ] && grep -q 'could not read the services of' "$e"; then cat "$e" >&2; rm -f "$e"; return 2; fi
  cat "$e" >&2; rm -f "$e"
  [ -n "$id" ] || return 1
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Northflank services are named \"$1\"; use project/service: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

northflank_json() {
  local svcs rows s id b lv ports tmpd lim n=0 pids=()
  local _NORTHFLANK_KEY=""; _NORTHFLANK_KEY="$(northflank_key 2>/dev/null)" || _NORTHFLANK_KEY=""
  svcs="$(northflank_services)" || die "Could not list Northflank services"
  # One call per service, four at a time (DEPLOYS_PARALLEL), as the other providers do: a file each, read once at the end.
  par_tmp tmpd; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    (
      id="$(printf '%s' "$s" | jq -r '.project + "/" + .id')"
      # The public address, from the ports of a service that runs something (a build service has none).
      ports='[]'
      [ "$(printf '%s' "$s" | jq -r '.serviceType // "combined"')" = build ] \
        || ports="$(northflank_ports "$id" 2>/dev/null)" || ports=null
      if [ "$(printf '%s' "$s" | jq -r '.serviceType // "combined"')" != combined ]; then
        printf '%s' "$s" | jq -c --arg id "$id" --argjson p "$ports" "$NORTHFLANK_JQ"'{name:(.name // .id), id:$id, auto:false, deployable:false, paused:(.status.deployment.status == "PAUSED"),
          repo:null, ref:null, dashboardUrl:dash,
          lastAt:null, lastState:null, lastSha:null, lastMsg:null, fetchError:null, phase:null, latestId:null} | address($p)'
      elif b="$(northflank_newest_build "$id" 2>&1)"; then
        # The repository and branch a deploy builds from, for the waiting commits.
        ge=""; git="$(northflank_git "$id" 2>/dev/null)" || { git='{}'; ge="could not read the repository"; }
        # What is live: the newest build if it succeeded, else the newest that did (one more read).
        lv="$b"; le=""
        [ "$b" = null ] || [ "$(printf '%s' "$b" | jq -r '.status // ""' 2>/dev/null)" = SUCCESS ] || lv="$(northflank_live_build "$id" 2>/dev/null)" || { lv=null; le="could not read which build is live"; }
        printf '%s' "$s" | jq -c --arg id "$id" --argjson b "$b" --argjson lv "${lv:-null}" --arg le "$le" --argjson p "$ports" --argjson g "$git" --arg ge "$ge" "$NORTHFLANK_JQ"'
          {name:(.name // .id), id:$id, auto:(if has("disabledCI") then .disabledCI == false else null end), deployable:true, paused:(.status.deployment.status == "PAUSED"),
           repo:($g.projectUrl | repo_slug), ref:($g.projectBranch // $b.branch // null), dashboardUrl:dash,
           lastAt:(($b.buildConcludedAt // $b.createdAt // null) | at), lastState:($b.status // null), lastSha:($lv.sha // null), lastMsg:($lv.message // null),
           fetchError:(if $le == "" then null else $le end), phase:(($b.status // null) | phase), latestId:($b.id // null)} | address($p) | .fetchWarn //= (if $ge == "" then null else $ge end)'
      else
        printf '%s' "$s" | jq -c --arg id "$id" --arg e "$b" --argjson p "$ports" "$NORTHFLANK_JQ"'{name:(.name // .id), id:$id, auto:false, deployable:true, paused:false,
          repo:null, ref:null, dashboardUrl:dash,
          lastAt:null, lastState:null, lastSha:null, lastMsg:null, fetchError:$e, phase:null, latestId:null} | address($p)'
      fi > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$svcs" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; par_tmp_rm "$tmpd"
  printf '%s' "$rows" | jq -s -c 'sort_by(.name | ascii_downcase)'
}

northflank_off() { die "Northflank cannot turn auto-deploy off from here: change the build rules of the service in the console"; }
# northflank_cancel <project/service> <build id>: abort a build that is still queued or running.
# DELETE …/build/{id} (singular): https://northflank.com/docs/v1/api/project/services/abort-service-build
northflank_cancel() {
  local s="${1:-}" d="${2:-}" base m st
  northflank_valid "$s" && northflank_slug "$d" || die "Usage: cancel <project/service> <build id>"
  base="/projects/$(northflank_proj "$s")/services/$(northflank_svc "$s")"
  m="$(northflank_call GET "$base/build/$d")" || die "Northflank: could not read build $d"
  st="$(printf '%s' "$m" | jq -r '.data.status // empty')"
  [ -n "$st" ] || die "Northflank answered without a build for $d"
  case "$(jq -nr --arg s "$st" "$NORTHFLANK_JQ"'$s | phase')" in
    queued|building) ;;
    *) die "Northflank: build $d is $st; only one that is still running can be cancelled" ;;
  esac
  northflank_call DELETE "$base/build/$d" >/dev/null || die "Northflank: could not cancel build $d"
  jq -nc --arg i "$d" '{id:$i, state:"ABORTING", phase:"canceled", message:"Northflank is cancelling \($i)"}'
}
northflank_rollback() { die "Northflank cannot roll back from here: release an earlier build in the console"; }
# northflank_logs <project/service> [lines] [build id]: the end of a build log (the newest build by default).
# GET …/build-logs?buildId=: https://northflank.com/docs/v1/api/project/services/get-service-build-logs
# The range starts when the build was created: without a start the API's own window may miss an older build.
northflank_logs() {
  local s="${1:-}" n="${2:-200}" d="${3:-}" base b since out
  northflank_valid "$s" || die "Northflank: \"$s\" is not a service id (project/service)"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=200
  [ "$n" -le 1000 ] || n=1000
  base="/projects/$(northflank_proj "$s")/services/$(northflank_svc "$s")"
  if [ -z "$d" ]; then
    b="$(northflank_newest_build "$s")" || die "Northflank: could not read the builds of $s"
    d="$(printf '%s' "$b" | jq -r '.id // empty')"
    [ -n "$d" ] || die "Northflank: $s has no builds yet"
  else
    northflank_slug "$d" || die "Northflank: \"$d\" is not a build id"
    b="$(northflank_call GET "$base/build/$d")" || die "Northflank: could not read build $d"
    b="$(printf '%s' "$b" | jq -c '.data')"
  fi
  northflank_slug "$d" || die "Northflank: odd build id \"$d\""
  since="$(printf '%s' "$b" | jq -r '.createdAt // empty | @uri')"
  out="$(northflank_call GET "$base/build-logs?buildId=$d&queryType=range&direction=backward&lineLimit=$n${since:+&startTime=$since}")" \
    || die "Northflank: could not read the log of build $d"
  printf '%s' "$out" | jq -e '.data | type == "array"' >/dev/null 2>&1 || die "Northflank answered without a log"
  [ "$(printf '%s' "$out" | jq '.data | length')" != 0 ] || echo "Northflank returned no log lines for build $d" >&2
  # Shown oldest first. No control characters from the log reach the terminal.
  printf '%s' "$out" | jq -r '.data | sort_by(.ts // "") | .[] | (.log // "" | tostring) | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")'
}

# northflank_deploy_json <project/service> [--sha S]: start a build of the service's branch.
northflank_deploy_json() {
  local id="${1:-}" sha="" lock="" out b branch body
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "Northflank cannot deploy a preview from here" ;;
      --no-cache) die "Northflank cannot build without a cache from here" ;;
      --sha) shift; sha="${1:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{4,40}$ ]] || die "Northflank: --sha needs a commit hash (4 to 40 hex characters)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <project/service> [--sha S]" ;;
    esac; shift
  done
  northflank_valid "$id" || die "Northflank: \"$id\" is not a service id (project/service)"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "northflank-$id")" || exit 1; fi
  out="$(northflank_call GET "/projects/$(northflank_proj "$id")/services/$(northflank_svc "$id")" 2>&1)" || { rm -f "$lock"; die "Northflank: could not read service $id: $out"; }
  printf '%s' "$out" | jq -e '.data.id' >/dev/null 2>&1 || { rm -f "$lock"; die "Northflank answered without a service for $id"; }
  printf '%s' "$out" | jq -e '(.data.serviceType // "combined") == "combined"' >/dev/null 2>&1 \
    || { rm -f "$lock"; die "Northflank: $id runs an image and has no build to start"; }
  branch="$(printf '%s' "$out" | jq -r '.data.vcsData.projectBranch // .data.vcs.projectBranch // .data.branch // empty')"
  if [ -n "$sha" ]; then body="$(jq -nc --arg s "$sha" --arg b "$branch" '{sha:$s} + (if $b == "" then {} else {branch:$b} end)')"
  elif [ -n "$branch" ]; then body="$(jq -nc --arg b "$branch" '{branch:$b}')"
  else rm -f "$lock"; die "Northflank: $id has no branch to build"; fi
  if ! out="$(start_post northflank_call POST "/projects/$(northflank_proj "$id")/services/$(northflank_svc "$id")/build" "$body" 2>&1)"; then
    start_unlock "$lock"; die "Northflank: starting a build of $id failed: $out $(start_note "$out")"
  fi
  printf '%s' "$out" | jq -e '.data.id' >/dev/null 2>&1 || { die "Northflank answered without a build for $id"; }
  b="$(printf '%s' "$out" | jq -c "$NORTHFLANK_JQ"'.data | {id:.id, url:null, state:(.status // "PENDING"), phase:((.status // "PENDING") | phase)}')"
  printf '%s\n' "$b"
}

# One TSV line from a build: <id> <phase> <state>.
northflank_tsv() { jq -r "$NORTHFLANK_JQ"'if . == null then "none\t\tnone" else "\(.id)\t\(.status | phase)\t\(.status)" end'; }

northflank_status() {
  local s="${1:-}" d="${2:-}" m
  northflank_valid "$s" && northflank_slug "$d" || die "Usage: status <project/service> <build id>"
  m="$(northflank_call GET "/projects/$(northflank_proj "$s")/services/$(northflank_svc "$s")/build/$d")" || die "Northflank: could not read build $d"
  printf '%s' "$m" | jq -e '.data | type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "Northflank answered without a build for $d"
  printf '%s\n' "$m" | jq -c '.data' | northflank_tsv
}
northflank_cli_status() {
  northflank_valid "${1:-}" && northflank_slug "${2:-}" || die "Usage: status <project/service> <build id>"
  northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/build/$2" || die "Northflank: could not read build $2"
}

northflank_latest() {
  northflank_valid "${1:-}" || die "Northflank: \"${1:-}\" is not a service id (project/service)"
  local b
  b="$(northflank_newest_build "$1")" || die "Northflank: could not read the builds of $1"
  printf '%s\n' "$b" | northflank_tsv
}
northflank_cli_latest() {
  northflank_valid "${1:-}" || die "Northflank: \"${1:-}\" is not a service id (project/service)"
  northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/build?per_page=1" || die "Northflank: could not read the builds of $1"
}

# northflank_history <project/service> [n]: the last n builds as a table for `deploys history`.
# TOOK runs from createdAt to buildConcludedAt; the commit message is not printed.
northflank_history() {
  local n="${2:-20}" out
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  northflank_valid "${1:-}" || die "Northflank: \"${1:-}\" is not a service id (project/service)"
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")/build?per_page=$n")" || die "Northflank: could not read the builds of $1"
  printf '%s' "$out" | jq -e '(.data.builds | type) == "array"' >/dev/null 2>&1 || die "Northflank answered without a build list for $1"
  printf '%s' "$out" | jq -r "$NORTHFLANK_JQ"'.data.builds[] | [(.createdAt | t | if . then strftime("%Y-%m-%d %H:%M") else null end), (.status // "?"),
      ((.sha // "") | tostring | .[0:7]), ((.createdAt | t) as $x | (.buildConcludedAt | at) as $y | if $x and $y then "\($y - $x)s" else "" end),
      ((.branch // "") | tostring | gsub("[^A-Za-z0-9._/+-]"; ""))]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTOOK\tBRANCH\n'; cat) | table
}

northflank_url() {
  northflank_valid "${1:-}" || die "Northflank: \"${1:-}\" is not a service id (project/service)"
  local out
  out="$(northflank_call GET "/projects/$(northflank_proj "$1")/services/$(northflank_svc "$1")")" || die "Northflank: could not read service $1"
  printf '%s' "$out" | jq -r "$NORTHFLANK_JQ"'.data // {} | dash'
}

northflank_setup_hint() { echo "create an API token in the Northflank team settings, then: pbpaste | deploys northflank set-key   (or set NORTHFLANK_TOKEN)"; }

northflank_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys northflank set-key"
  key_shape_ok "$key" || die "That does not look like a Northflank token"
  ( NORTHFLANK_TOKEN="$key"; key_of() { printf '%s' "$NORTHFLANK_TOKEN"; }; northflank_pages "/projects" projects >/dev/null ) || die "Northflank did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$NORTHFLANK_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Northflank token saved and working."
}

northflank_doctor() {
  local src="missing" ok=false err="" n=null e exp=null a
  if [ -n "${NORTHFLANK_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${NORTHFLANK_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$NORTHFLANK_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  if [ "$src" != missing ]; then
    e="$(mktemp)"
    if n="$(northflank_pages "/projects" projects 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
    # GET /v1/auth says when the token expires (data.expiresAt, null for none; @northflank/js-client).
    # A token whose expiry cannot be read is still a working token: null then.
    if [ "$ok" = true ] && a="$(northflank_call GET /auth 2>/dev/null)"; then
      exp="$(printf '%s' "$a" | jq -c "$NORTHFLANK_JQ"'.data.expiresAt | if type == "string" then t else null end' 2>/dev/null)" || exp=null
    fi
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" --argjson exp "${exp:-null}" \
    '{provider:"northflank", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end),
      projects:$n, expiresAt:$exp, rateLimit:null}'
}
