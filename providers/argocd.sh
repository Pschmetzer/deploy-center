#!/bin/bash
# providers/argocd.sh: Argo CD applications for `deploys`. Opt-in: deploys providers enable argocd.
#
# Contract (docs/PROVIDERS.md): argocd_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
#
# The REST API of your Argo CD server (no argocd CLI needed). Server: ARGOCD_SERVER (host[:port]
# or https://…, the name the argocd CLI reads too), else "url" in <config>/argocd.json
# (`deploys argocd set-url`). Token: ARGOCD_AUTH_TOKEN, else the keychain item deploy-center-argocd;
# it goes to curl on stdin (lib/http.sh), https only.
#
# An application is named "name", or "namespace/name" when it lives outside the "argocd" namespace.
# A deploy is one sync operation, its id "op<start time>". Auto-deploy is spec.syncPolicy.automated:
# `off` removes it and keeps what it was in argocd-off.json; `on` puts it back.

ARGOCD_KEYCHAIN="deploy-center-argocd${KC_SUFFIX:-}"
CONFIG_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _argocd_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_argocd_h" ] || . "$_argocd_h"; unset _argocd_h; }

argocd_config() { echo "$CONFIG_DIR/argocd.json"; }
# argocd_clean_url <server>: https://host[:port][/path], or nothing when it is not that.
argocd_clean_url() {
  local u="$1"
  case "$u" in https://*) ;; *://*) return 1 ;; *) u="https://$u" ;; esac
  u="${u%/}"
  [[ "$u" =~ ^https://[A-Za-z0-9._-]+(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*$ ]] || return 1
  printf '%s' "$u"
}
argocd_base() {
  local u="${ARGOCD_SERVER:-}" f
  if [ -z "$u" ]; then f="$(argocd_config)"; [ ! -s "$f" ] || u="$(jq -r '.url // empty' "$f" 2>/dev/null)" || u=""; fi
  [ -n "$u" ] || { echo "No Argo CD server. Set ARGOCD_SERVER, or run: deploys argocd set-url https://argocd.example.com" >&2; return 1; }
  argocd_clean_url "$u" || { echo "Argo CD: the server address must be https://host (the token is never sent in the clear)" >&2; return 1; }
}
argocd_key() {
  local k=""
  if declare -F key_of >/dev/null; then k="$(key_of argocd)" || k=""
  elif [ -n "${ARGOCD_AUTH_TOKEN:-}" ]; then k="$ARGOCD_AUTH_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$ARGOCD_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No Argo CD token. Make one for an account with apiKey rights (argocd account generate-token), then: pbpaste | deploys argocd set-key (or set ARGOCD_AUTH_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}
# argocd_call METHOD PATH [BODY]: the answer on stdout; on failure the reason on stderr, rc 1.
argocd_call() {
  local k base e rc=0 fix="pbpaste | deploys argocd set-key"
  declare -F http_call >/dev/null || { echo "Argo CD: lib/http.sh is missing" >&2; return 1; }
  base="$(argocd_base)" || return 1
  k="$(argocd_key)" || return 1
  [ -z "${ARGOCD_AUTH_TOKEN:-}" ] || fix="check ARGOCD_AUTH_TOKEN in the environment"
  e="$(mktemp)"
  # HTTP_AUTH and HTTP_FIX are read by http_call. local, not a prefix assignment: a prefix would
  # export the token into the environment of curl and jq.
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  : "$HTTP_AUTH$HTTP_FIX"
  ( http_call "Argo CD" "$1" "$base/api/v1$2" "${3:-}" ) 2>"$e" || rc=$?
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# argocd_split <id>: ARGOCD_NAME and ARGOCD_Q ("?appNamespace=…" or empty), refused unless both are
# Kubernetes names: they go into the path.
argocd_split() {
  local id="${1:-}" ns="" name
  case "$id" in */*) ns="${id%%/*}"; name="${id#*/}" ;; *) name="$id" ;; esac
  case "$name$ns" in *[!a-z0-9.-]*) die "Argo CD: \"$id\" is not an application name" ;; esac
  case "$name" in ''|.*|-*) die "Argo CD: \"$id\" is not an application name" ;; esac
  case "$id" in */*) case "$ns" in ''|.*|-*) die "Argo CD: \"$id\" is not an application name" ;; esac ;; esac
  ARGOCD_NAME="$name"; ARGOCD_Q=""
  [ -z "$ns" ] || ARGOCD_Q="?appNamespace=$ns"
}
argocd_op_id() { case "${1:-}" in op*[!0-9]*|op) die "Argo CD: \"$1\" is not a sync id" ;; op*) ;; *) die "Argo CD: \"${1:-}\" is not a sync id" ;; esac; }
# argocd_app <id>: the application as the server has it.
argocd_app() {
  local out
  argocd_split "$1"
  out="$(argocd_call GET "/applications/$ARGOCD_NAME$ARGOCD_Q")" || return 1
  printf '%s' "$out" | jq -ce 'if (.metadata.name | type) == "string" then . else error("no app") end' 2>/dev/null \
    || { echo "Argo CD answered without the application $1" >&2; return 1; }
}
argocd_apps() {
  local out
  out="$(argocd_call GET "/applications")" || return 1
  # An empty server answers {"items": null}.
  printf '%s' "$out" | jq -ce 'if type == "object" and has("items") and (.items == null or (.items | type) == "array") then .items // [] else error("no list") end' 2>/dev/null \
    || { echo "Argo CD answered without an application list" >&2; return 1; }
}

ARGOCD_JQ='
  '"${JQ_T-}"'
  def ac_id: if (.metadata.namespace // "argocd") == "argocd" then .metadata.name else "\(.metadata.namespace)/\(.metadata.name)" end;
  def ac_source: .spec.source // ((.spec.sources // [])[0]) // {};
  def ac_auto: (.spec.syncPolicy.automated) as $a | $a != null and ($a.enabled != false);
  def ac_op: .status.operationState // null;
  def ac_op_id: ac_op | if . == null or .startedAt == null then null else "op\(.startedAt | t)" end;
  # A sync that succeeded is only live once the app is healthy again.
  def ac_phase: ac_op as $o | (.status.health.status // "") as $h
    | if $o == null then null
      elif $o.phase == "Running" or $o.phase == "Terminating" then "building"
      elif $o.phase == "Succeeded" then (if $h == "Progressing" then "building" elif $h == "Degraded" then "failed" else "ready" end)
      elif (($o.message // "") | test("terminated"; "i")) then "canceled"
      elif $o.phase == "Failed" or $o.phase == "Error" then "failed"
      else null end;
  def ac_rev: ac_op | (.syncResult.revision // ((.syncResult.revisions // [])[0]) // null);
  def ac_slug: (. // "") | sub("\\.git$"; "") | sub("/$"; "")
    | if test("^(https://github\\.com/|git@github\\.com:|ssh://git@github\\.com/)") then sub("^(https://github\\.com/|git@github\\.com:|ssh://git@github\\.com/)"; "")
      elif test("^https://[^/]*(gitlab|bitbucket)[^/]*/") then sub("^https://"; "")
      else null end;
  def ac_hist: (.status.history // []) | sort_by(.id);
'

argocd_meta() {
  printf '{"id":"argocd","label":"Argo CD","noun":"application","deployMeans":"build","defaultOn":false,"keyEnv":["ARGOCD_AUTH_TOKEN"],"urlEnv":"ARGOCD_SERVER","keychain":"%s","onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":false,"preview":false}}\n' "$ARGOCD_KEYCHAIN"
}
argocd_ready() { command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && argocd_base >/dev/null 2>&1 && argocd_key >/dev/null 2>&1; }
argocd_setup_hint() { echo "deploys argocd set-url https://argocd.example.com, then: pbpaste | deploys argocd set-key"; }

argocd_has() {
  local l id
  case "${1:-}" in ''|*[!a-z0-9./-]*) return 1 ;; esac
  l="$(argocd_apps)" || return 2
  id="$(printf '%s' "$l" | jq -r --arg n "$1" "$ARGOCD_JQ"'.[] | select(ac_id == $n or .metadata.name == $n) | ac_id')"
  [ -n "$id" ] || return 1
  [ "$(printf '%s\n' "$id" | wc -l | tr -d ' ')" = 1 ] \
    || { echo "Several Argo CD applications are named \"$1\"; use namespace/name: $(printf '%s' "$id" | tr '\n' ' ')" >&2; return 1; }
  printf '%s\n' "$id"
}

argocd_json() {
  local apps base
  base="$(argocd_base)" || die "Could not list Argo CD applications"
  apps="$(argocd_apps)" || die "Could not list Argo CD applications"
  printf '%s' "$apps" | jq --arg base "$base" "$ARGOCD_JQ"'
    [ .[] | ac_id as $id | ac_source as $s | (ac_hist | last) as $live | ac_op as $o
      | (.status.summary.externalURLs // [] | map(select(test("^https?://"))) | .[0] // null) as $u
      | (if ($s.chart // null) != null then null else ($s.repoURL | ac_slug) end) as $repo
      | {name:.metadata.name, id:$id, auto:ac_auto, deployable:true, paused:(.status.health.status == "Suspended"),
         repo:$repo,
         # HEAD or a fixed commit is no branch to watch.
         ref:(($s.targetRevision // "") | if . == "" or . == "HEAD" or test("^[0-9a-f]{40}$") then null else . end),
         rootDir:(($s.path // "") | sub("^\\./"; "") | if . == "" or . == "." then null else . end),
         domain:(if $u then ($u | sub("^https?://"; "") | sub("/.*$"; "")) else null end), url:$u,
         dashboardUrl:"\($base)/applications/\(.metadata.namespace // "argocd")/\(.metadata.name)",
         lastAt:(($o.finishedAt // $o.startedAt // $live.deployedAt) | t),
         lastState:(if $o then "\($o.phase // "?")\(if .status.sync.status then "/\(.status.sync.status)" else "" end)" else (.status.sync.status // null) end),
         liveAt:(($live.deployedAt // null) | t),
         lastSha:($live.revision // (($live.revisions // [])[0]) // null), lastMsg:null,
         fetchError:null, phase:ac_phase, latestId:ac_op_id, latestSha:ac_rev} ]
    | sort_by(.name | ascii_downcase)'
}

# ---------- auto-sync ----------

argocd_state_file() { echo "$CONFIG_DIR/argocd-off.json"; }  # {id: spec.syncPolicy.automated before off}
argocd_state_edit() {
  local f tmp rc=0; f="$(argocd_state_file)"
  mkdir -p "$CONFIG_DIR"; [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  file_lock "$f" 60 || { echo "Argo CD: $f is locked by another run" >&2; return 1; }
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  file_unlock "$f"
  return "$rc"
}
argocd_patch_auto() {  # <id> <automated JSON or null>
  argocd_split "$1"
  local body
  body="$(jq -nc --arg n "$ARGOCD_NAME" --argjson auto "$2" --arg q "${ARGOCD_Q#?appNamespace=}" \
    '{name:$n, patch:({spec:{syncPolicy:{automated:$auto}}} | tojson), patchType:"merge"} + (if $q != "" then {appNamespace:$q} else {} end)')"
  argocd_call PATCH "/applications/$ARGOCD_NAME$ARGOCD_Q" "$body" >/dev/null
}

argocd_off() {
  if [ "${1:-}" = --all ]; then
    local ids n bad=0
    ids="$(argocd_apps | jq -r "$ARGOCD_JQ"'.[] | select(ac_auto) | ac_id')" || die "Argo CD: could not list the applications"
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      ( argocd_off "$n" ) || bad=$((bad + 1))
    done <<<"$ids"
    [ "$bad" = 0 ] || die "$bad application(s) could not be switched off (see above); the others are done"
    return 0
  fi
  local app was
  app="$(argocd_app "${1:-}")" || exit 1
  was="$(printf '%s' "$app" | jq -c "$ARGOCD_JQ"'if ac_auto then .spec.syncPolicy.automated else null end')"
  [ "$was" != null ] || { echo "Argo CD: $1 does not sync by itself already"; return 0; }
  argocd_state_edit --arg i "$1" --argjson auto "$was" '.[$i] = $auto' || die "Argo CD: could not write $(argocd_state_file); nothing changed"
  argocd_patch_auto "$1" null || exit 1
  echo "Argo CD: $1 no longer syncs by itself"
}

# argocd_on <app> [--dry-run] [--json]: only what `off` removed is put back.
argocd_on() {
  local id="" dry="" j="" a was=null
  for a in "$@"; do case "$a" in --dry-run) dry=1 ;; --json) j=1 ;; -*) die "Usage: deploys argocd autodeploy-on <application> [--dry-run]" ;; *) id="$a" ;; esac; done
  [ "${json:-0}" != 1 ] || j=1
  [ -n "$id" ] && [ "$id" != --all ] || die "Usage: deploys argocd autodeploy-on <application> [--dry-run]"
  argocd_split "$id"
  if [ -s "$(argocd_state_file)" ]; then
    was="$(jq -c --arg i "$id" '.[$i] // null' "$(argocd_state_file)")" || die "Argo CD: $(argocd_state_file) is not readable; $id stays off"
  fi
  if [ -n "$dry" ]; then
    local act=on reason=""
    [ "$was" != null ] || { act=skip; reason="not turned off by this tool"; }
    if [ -n "$j" ]; then
      jq -nc --arg n "$id" --arg a "$act" --arg r "$reason" '{provider:"argocd", dryRun:true, items:[{name:$n, id:$n, action:$a, reason:(if $r == "" then null else $r end)}],
        on:(if $a == "on" then 1 else 0 end), skipped:(if $a == "on" then 0 else 1 end)}'
    else
      if [ "$act" = on ]; then echo "Argo CD: would turn on auto-sync of $id"; else echo "Argo CD: $id skip: $reason"; fi
      echo "Dry run: nothing changed."
    fi
    return 0
  fi
  [ "$was" != null ] || { echo "Argo CD: $id stays as it is (not turned off by this tool)"; return 0; }
  argocd_patch_auto "$id" "$was" || exit 1
  argocd_state_edit --arg i "$id" 'del(.[$i])' || true
  echo "Argo CD: $id syncs by itself again"
}
argocd_cli_autodeploy_on() { argocd_on "$@"; }

# ---------- deploys ----------

argocd_deploy_json() {
  local id="${1:-}" sha="" app lock="" body out now ref
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "--sha needs a commit hash (7 to 40 hex characters)"; shift ;;
      --preview) die "Argo CD cannot deploy a preview from here" ;;
      --no-cache) die "Argo CD cannot build without a cache: it does not build" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <application> [--sha <commit>]" ;;
    esac; shift
  done
  app="$(argocd_app "$id")" || exit 1
  argocd_split "$id"
  [ "$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_op | .phase // ""')" != Running ] || die "Argo CD: a sync of $id is running already"
  # With auto-sync on, the server refuses a commit other than the one of the target branch.
  if declare -F team_on >/dev/null && team_on; then
    ref="$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_source.targetRevision // "main"')"
    sha="$(team_gate argocd "$id" "$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_source.repoURL | ac_slug // ""')" "$ref" "$sha")" || exit 1
  fi
  if declare -F start_lock >/dev/null; then lock="$(start_lock "argocd-$id")" || exit 1; fi
  body="$(jq -nc --arg n "$ARGOCD_NAME" --arg s "$sha" --arg q "${ARGOCD_Q#?appNamespace=}" \
    '{name:$n} + (if $s != "" then {revision:$s} else {} end) + (if $q != "" then {appNamespace:$q} else {} end)')"
  now="$(date +%s)"
  out="$(start_post argocd_call POST "/applications/$ARGOCD_NAME/sync" "$body")" || { start_unlock "$lock"; exit 1; }
  printf '%s' "$out" | jq -e '.metadata.name' >/dev/null 2>&1 || die "Argo CD answered without the application: the sync of $id may not have started. Check: deploys argocd latest $id"
  # The server gives the sync no id: the time of the request stands for it until the controller reports one.
  jq -nc --arg i "op$now" '{id:$i, url:null, state:"requested", phase:"queued"}'
}

# One TSV line for the sync asked for: <id> <phase> <state>.
argocd_status() {
  local app
  argocd_split "${1:-}"; argocd_op_id "${2:-}"
  app="$(argocd_app "$1")" || die "Argo CD: could not read $1"
  printf '%s' "$app" | jq -r --arg d "$2" "$ARGOCD_JQ"'($d[2:] | tonumber) as $want
    | (ac_op.startedAt // null | t) as $at
    # Still the sync before it (a few seconds of clock difference are allowed): not picked up yet.
    | if $at == null or $at < $want - 30 then "\($d)\tqueued\trequested" else "\($d)\t\(ac_phase // "")\t\(ac_op.phase)" end'
}
argocd_cli_status() {
  argocd_split "${1:-}"; argocd_op_id "${2:-}"
  argocd_app "$1" | jq '.status.operationState // null'
}
argocd_latest() {
  local app
  app="$(argocd_app "$1")" || die "Argo CD: could not read $1"
  printf '%s' "$app" | jq -r "$ARGOCD_JQ"'if ac_op_id == null then "none\t\tnone" else "\(ac_op_id)\t\(ac_phase // "")\t\(ac_op.phase)" end'
}
argocd_cli_latest() { argocd_app "$1" | jq '.status.operationState // null'; }

argocd_cancel() {
  local app ph
  argocd_split "${1:-}"; argocd_op_id "${2:-}"
  app="$(argocd_app "$1")" || die "Argo CD: could not read $1"
  argocd_split "$1"
  ph="$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_op.phase // ""')"
  # Argo CD ends whatever runs now: only when that is the sync named.
  [ "$ph" = Running ] && [ "$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_op_id')" = "$2" ] \
    || die "Argo CD: sync $2 of $1 is not running (see deploys argocd latest $1)"
  argocd_call DELETE "/applications/$ARGOCD_NAME/operation$ARGOCD_Q" >/dev/null || die "Argo CD: could not stop the sync of $1"
  jq -nc --arg i "$2" '{id:$i, state:"Terminating", phase:"canceled"}'
}

# argocd_rollback_target <app>: the history entry before the live one.
argocd_rollback_target() {
  local app out
  app="$(argocd_app "${1:-}")" || exit 1
  out="$(printf '%s' "$app" | jq -c "$ARGOCD_JQ"'ac_hist | if length < 2 then empty else
      {id:(.[-2].id | tostring), sha:(.[-2].revision // (.[-2].revisions // [])[0]), createdAt:(.[-2].deployedAt | t), wasLive:true, liveId:(.[-1].id | tostring)} end')"
  [ -n "$out" ] || die "Argo CD: $1 has no earlier deployment to go back to"
  printf '%s\n' "$out"
}
# argocd_rollback_lookup <id> <deploy>: the named deploy as {sha, createdAt} for `rollback --dry-run`; nothing when a rollback cannot go there.
argocd_rollback_lookup() {
  local app
  app="$(argocd_app "${1:-}")" || exit 1
  printf '%s' "$app" | jq -c --arg w "$2" "$ARGOCD_JQ"'[ac_hist[] | select((.id | tostring) == $w)] | last // empty
    | {sha:(.revision // (.revisions // [])[0]), createdAt:(.deployedAt | t)}'
}

argocd_rollback() {  # argocd_rollback <application> [history id]
  local t app lock="" hid want="${2:-}"
  app="$(argocd_app "${1:-}")" || exit 1
  [ "$(printf '%s' "$app" | jq -r "$ARGOCD_JQ"'ac_auto')" != true ] \
    || die "Argo CD: $1 syncs by itself and would undo the rollback at once. First: deploys argocd autodeploy-off $1"
  if [ -n "$want" ]; then
    t="$(printf '%s' "$app" | jq -c --arg w "$want" "$ARGOCD_JQ"'[ac_hist[] | select((.id | tostring) == $w)] | last // empty
      | {id:(.id | tostring), sha:(.revision // (.revisions // [])[0])}')"
    [ -n "$t" ] || die "Argo CD: the history of $1 has no entry \"$want\": give an id from its History in Argo CD, or none for the one before. Nothing was changed."
  else
    t="$(argocd_rollback_target "$1")" || exit 1
  fi
  hid="$(printf '%s' "$t" | jq -r .id)"
  [[ "$hid" =~ ^[0-9]+$ ]] || die "Argo CD: the history of $1 is not usable"
  argocd_split "$1"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "argocd-$1")" || exit 1; fi
  start_post argocd_call POST "/applications/$ARGOCD_NAME/rollback" "$(jq -nc --arg n "$ARGOCD_NAME" --argjson i "$hid" --arg q "${ARGOCD_Q#?appNamespace=}" \
    '{name:$n, id:$i} + (if $q != "" then {appNamespace:$q} else {} end)')" >/dev/null || { start_unlock "$lock"; exit 1; }
  jq -nc --arg i "op$(date +%s)" --arg s "$(printf '%s' "$t" | jq -r '.sha // ""')" \
    '{id:$i, state:"requested", phase:"queued", message:"Argo CD is going back to \($s[0:7])"}'
}

argocd_logs() { die "Argo CD cannot show build logs: it does not build. See the pod logs in Argo CD"; }

argocd_history() {
  local n="${2:-20}" app
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  app="$(argocd_app "${1:-}")" || exit 1
  printf '%s' "$app" | jq -r --argjson n "$n" "$ARGOCD_JQ"'ac_hist | reverse | .[0:$n][] | [((.deployedAt | t) as $d | if $d then ($d | strftime("%Y-%m-%d %H:%M")) else "-" end), "deployed",
      ((.revision // (.revisions // [])[0] // "-") | .[0:7]), (if .initiatedBy.automated then "auto" elif .initiatedBy.username then "manual" else "-" end),
      (((.deployStartedAt // null) | t) as $a | (.deployedAt | t) as $b | if $a and $b then "\($b - $a)s" else "-" end)] | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

argocd_url() {
  local base app ns
  argocd_split "${1:-}"
  base="$(argocd_base)" || exit 1
  if [ "${2:-}" != --dashboard ]; then
    app="$(argocd_app "$1")" || exit 1
    ns="$(printf '%s' "$app" | jq -r '.status.summary.externalURLs // [] | map(select(test("^https://"))) | .[0] // empty')"
    [ -z "$ns" ] || { printf '%s\n' "$ns"; return 0; }
  fi
  argocd_split "$1"; ns="${ARGOCD_Q#?appNamespace=}"
  echo "$base/applications/${ns:-argocd}/$ARGOCD_NAME"
}

argocd_set_url() {
  local u
  u="$(argocd_clean_url "${1:-}")" && [ -n "${1:-}" ] || die "Usage: deploys argocd set-url https://argocd.example.com"
  mkdir -p "$CONFIG_DIR"
  (umask 077; jq -nc --arg u "$u" '{url:$u}' > "$(argocd_config)") || die "Could not write $(argocd_config)"
  echo "Argo CD server saved: $u"
}
argocd_cli_set_url() { argocd_set_url "$@"; }

argocd_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf '%s' "$key" | tr -d '[:space:]')"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys argocd set-key"
  key_shape_ok "$key" || die "That does not look like an Argo CD token"
  ( ARGOCD_AUTH_TOKEN="$key"; key_of() { printf '%s' "$ARGOCD_AUTH_TOKEN"; }; argocd_apps >/dev/null ) || die "Argo CD did not accept that token; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$ARGOCD_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "Argo CD token saved and working."
}

argocd_doctor() {
  local src=missing ok=false err="" n=null e server=""
  server="$(argocd_base 2>/dev/null)" || server=""
  if [ -n "${ARGOCD_AUTH_TOKEN:-}" ]; then src="env"
  elif [ -n "${ARGOCD_AUTH_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$ARGOCD_KEYCHAIN" >/dev/null 2>&1; then src=keychain; fi
  if [ "$src" != missing ] && [ -n "$server" ]; then
    e="$(mktemp)"
    if n="$(argocd_apps 2>"$e" | jq 'length' 2>/dev/null)" && [ -n "$n" ]; then ok=true; else n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  jq -n --arg src "$src" --arg s "$server" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-null}" \
    '{provider:"argocd", server:(if $s == "" then null else $s end), key:$src, keyOk:$ok,
      error:(if $err == "" then null else $err end), applications:$n, expiresAt:null, rateLimit:null}'
}
