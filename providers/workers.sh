#!/bin/bash
# providers/workers.sh: Cloudflare Workers with Workers Builds (the Git integration). Opt-in.
#
# Contract (docs/PROVIDERS.md): workers_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
#
# The token, the account and the HTTP call are Cloudflare Pages' (providers/cloudflare.sh):
# CLOUDFLARE_API_TOKEN or `deploys cloudflare set-key`, CLOUDFLARE_ACCOUNT_ID or
# `deploys cloudflare account`. The token needs Workers Builds Configuration: Edit and
# Workers Scripts: Read.
#
# A Worker builds through "triggers" (branch filters and commands). The production trigger is the
# one that names its branches without "*". Auto-deploy off adds "*" to every trigger's excluded
# branches; what was there before is kept in workers-off.json and put back by `on`.

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=cloudflare.sh
declare -F cf_call >/dev/null || . "${BASH_SOURCE[0]%/*}/cloudflare.sh"

# wk_call METHOD PATH-under-the-account [body]: the API's `result`.
wk_call() {
  local a m="$1" p="$2"; shift 2
  a="$(cloudflare_account)" || exit 1
  # shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
  local CF_NEEDS="Workers Builds Configuration: Edit and Workers Scripts: Read"
  cf_call "$m" "/accounts/$a$p" "$@"
}

# A Worker's name and a build's id go into API paths: letters, digits, _ and - only.
wk_name() { case "${1:-}" in ''|*[!A-Za-z0-9_-]*) die "Cloudflare Workers: \"${1:-}\" is not a worker name" ;; esac; }
wk_build() { case "${1:-}" in ''|*[!A-Za-z0-9_-]*) die "Cloudflare Workers: \"${1:-}\" is not a build id" ;; esac; }

WK_JQ='
  '"${JQ_T-}"'
  def wk_phase: if .status == "queued" then "queued"
    elif .status == "initializing" or .status == "running" then "building"
    elif .build_outcome == "success" then "ready"
    elif .build_outcome == "fail" or .build_outcome == "terminated" then "failed"
    elif .build_outcome == "cancelled" or .build_outcome == "skipped" then "canceled"
    else null end;
  def wk_raw: if .status == "stopped" then (.build_outcome // "stopped") else .status end;
  def wk_sha: .build_trigger_metadata.commit_hash // null;
  def wk_msg: .build_trigger_metadata.commit_message // null | if . then split("\n")[0] else null end;
  # The branch filters: "*" among the excluded ones means no push builds.
  def wk_on: ((.branch_includes // []) | length) > 0 and (((.branch_excludes // []) | index("*")) == null);
  def wk_names: [(.branch_includes // [])[] | select(contains("*") | not)];
  def wk_prod: (map(select((wk_names | length) > 0 and ((.branch_includes // []) | index("*")) == null)) | .[0]) // .[0] // null;
'

workers_meta() {
  printf '%s\n' '{"id":"workers","label":"Cloudflare Workers","noun":"worker","deployMeans":"build","defaultOn":false,"onDryRun":true,"keyEnv":["CLOUDFLARE_API_TOKEN"],"keychain":"deploy-center-cloudflare","caps":{"off":true,"sha":true,"cancel":true,"rollback":false,"logs":true,"preview":false}}'
}
workers_ready() { cloudflare_ready; }
workers_setup_hint() { echo "a Cloudflare API token with Workers Builds Configuration: Edit and Workers Scripts: Read, then: pbpaste | deploys workers set-key"; }

wk_scripts() {
  local out
  out="$(wk_call GET "/workers/scripts")" || return 1
  printf '%s' "$out" | jq -ce 'if type == "array" then . else error("no list") end' 2>/dev/null \
    || { echo "Cloudflare answered without a worker list" >&2; return 1; }
}
# wk_tag <name>: the worker's tag, which the builds API takes instead of the name.
wk_tag() {
  local l tag
  wk_name "${1:-}"
  l="$(wk_scripts)" || exit 1
  tag="$(printf '%s' "$l" | jq -r --arg n "$1" 'first(.[] | select(.id == $n) | .tag) // empty')"
  [ -n "$tag" ] || die "No Cloudflare Worker named \"$1\". See: deploys workers list"
  case "$tag" in *[!A-Za-z0-9_-]*) die "Cloudflare Workers: the tag of $1 is not usable" ;; esac
  printf '%s\n' "$tag"
}
wk_triggers() {  # wk_triggers <tag>
  local out
  out="$(wk_call GET "/builds/workers/$1/triggers")" || return 1
  printf '%s' "$out" | jq -ce 'if type == "array" then [.[] | select((.deleted_on // null) == null)] else error("no list") end' 2>/dev/null \
    || { echo "Cloudflare answered without a trigger list" >&2; return 1; }
}
wk_builds() {  # wk_builds <tag> <n>
  local out
  out="$(wk_call GET "/builds/workers/$1/builds?per_page=$2")" || return 1
  printf '%s' "$out" | jq -ce 'if type == "array" then . else error("no list") end' 2>/dev/null \
    || { echo "Cloudflare answered without a build list" >&2; return 1; }
}

workers_has() {
  local l
  case "${1:-}" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  l="$(wk_scripts)" || return 2
  printf '%s' "$l" | jq -er --arg n "$1" 'first(.[] | select(.id == $n) | .id) // empty' || return 1
}

# wk_row <name> <tag> <file>: one worker's triggers and last builds.
wk_row() {
  local t b e
  e="$(mktemp)"
  if t="$(wk_triggers "$2" 2>"$e")" && b="$( { [ "$t" = '[]' ] && echo '[]'; } || wk_builds "$2" 10 2>"$e")"; then
    printf '%s\n%s\n' "$t" "$b" | jq -sc --arg n "$1" '{name:$n, triggers:.[0], builds:.[1]}' > "$3"
  else
    jq -nc --arg n "$1" --arg e "$(sed 's/^[^ ]*Error:[^ ]* //' "$e" | tail -n 1)" '{name:$n, triggers:[], builds:[], err:$e}' > "$3"
  fi
  rm -f "$e"
}

workers_json() {
  local scripts acct sub domains tmpd name tag n=0 lim=4 pids=()
  acct="$(cloudflare_account)" || exit 1
  scripts="$(wk_scripts)" || die "Could not list Cloudflare Workers"
  # Only for the addresses; a token without the rights leaves them empty.
  sub="$( (wk_call GET "/workers/subdomain") 2>/dev/null | jq -r '.subdomain // empty' 2>/dev/null)" || sub=""
  domains="$( (wk_call GET "/workers/domains") 2>/dev/null | jq -c 'if type == "array" then . else [] end' 2>/dev/null)" || domains=""
  [ -n "$domains" ] || domains='[]'
  tmpd="$(mktemp -d)"
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS=$'\t' read -r name tag; do
    [ -n "$name" ] || continue
    case "$name$tag" in *[!A-Za-z0-9_-]*) continue ;; esac
    n=$((n + 1))
    wk_row "$name" "$tag" "$tmpd/$n" &
    pids+=("$!")
    par_room "$lim"
  done < <(printf '%s' "$scripts" | jq -r '.[] | [.id, (.tag // "")] | @tsv')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  { cat "$tmpd"/* 2>/dev/null || true; } | jq -s --arg a "$acct" --arg sub "$sub" --slurpfile dom <(printf '%s' "$domains") "$WK_JQ"'
    [ .[] | . as $w | ($w.triggers | wk_prod) as $p
      | [$w.builds[] | select($p == null or (.trigger.trigger_uuid // $p.trigger_uuid) == $p.trigger_uuid)] as $bs
      | ($bs[0] // null) as $new
      | ([$bs[] | select(wk_phase == "ready")][0] // null) as $live
      | (($p.repo_connection // null)) as $rc
      | (first($dom[0][] | select(.service == $w.name) | .hostname) // (if $sub != "" then "\($w.name).\($sub).workers.dev" else null end)) as $host
      | {name:$w.name, id:$w.name,
         auto:(if ($w.err // null) != null then null else any($w.triggers[]; wk_on) end),
         deployable:($p != null and ($p | wk_names | length) > 0), paused:false,
         repo:(if $rc and $rc.repo_name and $rc.provider_account_name
               then (if $rc.provider_type == "gitlab" then "gitlab.com/" else "" end) + "\($rc.provider_account_name)/\($rc.repo_name)" else null end),
         ref:(if $p then ($p | wk_names[0] // null) else null end),
         rootDir:(($p.root_directory // "") | ltrimstr("/") | if . == "" then null else . end),
         domain:$host, url:(if $host then "https://\($host)" else null end),
         dashboardUrl:"https://dash.cloudflare.com/\($a)/workers/services/view/\($w.name)/production",
         lastAt:(($new.created_on // null) | t), lastState:(if $new then ($new | wk_raw) else null end),
         liveAt:(($live.stopped_on // $live.created_on // null) | t),
         lastSha:(if $live then ($live | wk_sha) else null end), lastMsg:(if $live then ($live | wk_msg) else null end),
         fetchError:($w.err // null), phase:(if $new then ($new | wk_phase) else null end),
         latestId:($new.build_uuid // null), latestSha:(if $new then ($new | wk_sha) else null end)} ]
    | sort_by(.name | ascii_downcase)' || { rm -rf "$tmpd"; die "Cloudflare Workers: could not read the answers"; }
  rm -rf "$tmpd"
}

# ---------- auto-deploy ----------

wk_state_file() { echo "$CONFIG_DIR/workers-off.json"; }  # {trigger_uuid: excluded branches before off}
wk_state_edit() {  # wk_state_edit <jq args…>
  local f tmp rc=0; f="$(wk_state_file)"
  mkdir -p "$CONFIG_DIR"; [ -s "$f" ] || (umask 077; echo '{}' > "$f")
  file_lock "$f" 60 || { echo "Cloudflare Workers: $f is locked by another run" >&2; return 1; }
  tmp="$(umask 077; mktemp "$f.XXXXXX")"
  jq "$@" "$f" > "$tmp" && mv "$tmp" "$f" || { rm -f "$tmp"; rc=1; }
  file_unlock "$f"
  return "$rc"
}
wk_patch_excludes() {  # <trigger uuid> <JSON list>
  case "$1" in ''|*[!A-Za-z0-9_-]*) die "Cloudflare Workers: \"$1\" is not a trigger id" ;; esac
  wk_call PATCH "/builds/triggers/$1" "$(jq -nc --argjson x "$2" '{branch_excludes:$x}')" >/dev/null
}

workers_off() {
  if [ "${1:-}" = --all ]; then
    local names n bad=0
    names="$(wk_scripts | jq -r '.[].id')" || die "Cloudflare Workers: could not list the workers"
    while IFS= read -r n; do
      [ -n "$n" ] || continue
      ( workers_off "$n" ) || bad=$((bad + 1))
    done <<<"$names"
    [ "$bad" = 0 ] || die "$bad worker(s) could not be switched off (see above); the others are done"
    return 0
  fi
  local tag t uuid x done_n=0
  tag="$(wk_tag "${1:-}")" || exit 1
  t="$(wk_triggers "$tag")" || die "Cloudflare Workers: could not read the triggers of $1"
  while IFS=$'\t' read -r uuid x; do
    [ -n "$uuid" ] || continue
    # Kept only the first time: a second `off` must not remember "*" as what was there.
    wk_state_edit --arg u "$uuid" --argjson x "$x" '.[$u] = (.[$u] // $x)' || die "Cloudflare Workers: could not write $(wk_state_file); nothing changed"
    wk_patch_excludes "$uuid" "$(jq -nc --argjson x "$x" '$x + ["*"]')" || exit 1
    done_n=$((done_n + 1))
  done < <(printf '%s' "$t" | jq -r "$WK_JQ"'.[] | select(wk_on) | [.trigger_uuid, (.branch_excludes // [] | tojson)] | @tsv')
  if [ "$done_n" = 0 ]; then echo "Cloudflare Workers: $1 does not build on push already"
  else echo "Cloudflare Workers: $1 no longer builds on push"; fi
}

# workers_on <worker> [--dry-run] [--json]: only what `off` changed is put back.
workers_on() {
  local name="" dry="" j="" a
  for a in "$@"; do case "$a" in --dry-run) dry=1 ;; --json) j=1 ;; -*) die "Usage: deploys workers autodeploy-on <worker> [--dry-run]" ;; *) name="$a" ;; esac; done
  [ "${json:-0}" != 1 ] || j=1
  [ -n "$name" ] && [ "$name" != --all ] || die "Usage: deploys workers autodeploy-on <worker> [--dry-run]"
  local tag t f uuid x n=0
  tag="$(wk_tag "$name")" || exit 1
  t="$(wk_triggers "$tag")" || die "Cloudflare Workers: could not read the triggers of $name"
  f="$(wk_state_file)"
  local todo
  todo="$(printf '%s' "$t" | jq -r --slurpfile s <(cat "$f" 2>/dev/null || echo '{}') '.[] | .trigger_uuid as $u | select($s[0][$u] != null) | [$u, ($s[0][$u] | tojson)] | @tsv')" \
    || die "Cloudflare Workers: $f is not readable; $name stays off"
  if [ -n "$dry" ]; then
    local act=skip reason="not turned off by this tool"
    [ -z "$todo" ] || { act=on; reason=""; }
    if [ -n "$j" ]; then
      jq -nc --arg n "$name" --arg a "$act" --arg r "$reason" '{provider:"workers", dryRun:true, items:[{name:$n, id:$n, action:$a, reason:(if $r == "" then null else $r end)}],
        on:(if $a == "on" then 1 else 0 end), skipped:(if $a == "on" then 0 else 1 end)}'
    else
      if [ "$act" = on ]; then echo "Cloudflare Workers: would turn on $name (pushes build again)"; else echo "Cloudflare Workers: $name skip: $reason"; fi
      echo "Dry run: nothing changed."
    fi
    return 0
  fi
  [ -n "$todo" ] || { echo "Cloudflare Workers: $name stays as it is (not turned off by this tool)"; return 0; }
  while IFS=$'\t' read -r uuid x; do
    wk_patch_excludes "$uuid" "$x" || exit 1
    wk_state_edit --arg u "$uuid" 'del(.[$u])' || true
  done <<<"$todo"
  echo "Cloudflare Workers: $name builds on push again"
}
workers_cli_autodeploy_on() { workers_on "$@"; }

# ---------- deploys ----------

workers_deploy_json() {
  local name="${1:-}" sha="" tag t uuid branch lock="" body out
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --sha) sha="${2:-}"; [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "--sha needs a commit hash (7 to 40 hex characters)"; shift ;;
      --preview) die "Cloudflare Workers cannot deploy a preview from here: push to a branch instead" ;;
      --no-cache) die "Cloudflare Workers cannot build without the cache from here: purge it in the dashboard" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <worker> [--sha <commit>]" ;;
    esac; shift
  done
  tag="$(wk_tag "$name")" || exit 1
  t="$(wk_triggers "$tag")" || die "Cloudflare Workers: could not read the triggers of $name"
  IFS=$'\t' read -r uuid branch <<<"$(printf '%s' "$t" | jq -r "$WK_JQ"'wk_prod | if . == null then "" else [.trigger_uuid, (wk_names[0] // "")] | @tsv end')"
  [ -n "$uuid" ] && [ -n "$branch" ] || die "Cloudflare Workers: $name has no build trigger with a named branch: connect its repository under Settings > Builds"
  case "$uuid" in *[!A-Za-z0-9_-]*) die "Cloudflare Workers: \"$uuid\" is not a trigger id" ;; esac
  if declare -F team_on >/dev/null && team_on; then
    sha="$(team_gate workers "$name" "$(printf '%s' "$t" | jq -r "$WK_JQ"'wk_prod.repo_connection | "\(.provider_account_name)/\(.repo_name)"')" "$branch" "$sha")" || exit 1
  fi
  if declare -F start_lock >/dev/null; then lock="$(start_lock "workers-$name")" || exit 1; fi
  body="$(jq -nc --arg b "$branch" --arg s "$sha" 'if $s != "" then {commit_hash:$s, branch:$b} else {branch:$b} end')"
  out="$(start_post wk_call POST "/builds/triggers/$uuid/builds" "$body")" || { start_unlock "$lock"; exit 1; }
  printf '%s' "$out" | jq -e '.build_uuid' >/dev/null 2>&1 || die "Cloudflare answered without a build id: the build of $name may not have started. Check: deploys workers latest $name"
  printf '%s' "$out" | jq -c "$WK_JQ"'{id:.build_uuid, url:null, state:(wk_raw // "queued"), phase:(wk_phase // "queued")}'
}

# One TSV line from a build: <id> <phase> <state>.
wk_tsv() { jq -r "$WK_JQ"'if . == null then "none\t\tnone" else "\(.build_uuid)\t\(wk_phase // "")\t\(wk_raw)" end'; }
wk_get_build() {  # wk_get_build <build id>
  local out
  out="$(wk_call GET "/builds/builds/$1")" || return 1
  printf '%s' "$out" | jq -ce 'if (.build_uuid | type) == "string" and (.status | type) == "string" then . else error("no build") end' 2>/dev/null \
    || { echo "Cloudflare answered without a build for $1" >&2; return 1; }
}
workers_status() {
  local b
  wk_name "${1:-}"; wk_build "${2:-}"
  b="$(wk_get_build "$2")" || exit 1
  printf '%s' "$b" | wk_tsv
}
workers_cli_status() { wk_name "${1:-}"; wk_build "${2:-}"; wk_get_build "$2"; }
# wk_newest <worker> [--preview]: the newest build of the production trigger (any with --preview), or null.
wk_newest() {
  local tag t b any=false
  [ "${2:-}" != --preview ] || any=true
  tag="$(wk_tag "$1")" || exit 1
  t="$(wk_triggers "$tag")" || return 1
  b="$(wk_builds "$tag" 25)" || return 1
  printf '%s\n%s\n' "$t" "$b" | jq -sc --argjson any "$any" "$WK_JQ"'(.[0] | wk_prod) as $p
    | first(.[1][] | select($any or $p == null or (.trigger.trigger_uuid // $p.trigger_uuid) == $p.trigger_uuid)) // null'
}
workers_latest() {
  local b
  b="$(wk_newest "$@")" || die "Cloudflare Workers: could not read the builds of $1"
  printf '%s' "${b:-null}" | wk_tsv
}
workers_cli_latest() { wk_newest "$@"; }

workers_cancel() {
  local cur ph
  wk_name "${1:-}"; wk_build "${2:-}"
  cur="$(wk_get_build "$2")" || exit 1
  ph="$(printf '%s' "$cur" | jq -r "$WK_JQ"'wk_phase // ""')"
  case "$ph" in queued|building) ;; *) die "Cloudflare Workers: build $2 is over ($(printf '%s' "$cur" | jq -r "$WK_JQ"'wk_raw')); only one that is queued or running can be cancelled" ;; esac
  wk_call PUT "/builds/builds/$2/cancel" >/dev/null || exit 1
  jq -nc --arg i "$2" '{id:$i, state:"cancelled", phase:"canceled"}'
}

workers_rollback() { die "Cloudflare Workers cannot roll back from here: pick an earlier version under Deployments in the dashboard (or wrangler rollback)"; }

# workers_logs <worker> [lines] [build id]: the end of a build log.
workers_logs() {
  # shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
  local name="${1:-}" n="${2:-60}" id="${3:-}" cursor="" page pages="" i
  wk_name "$name"
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || n=60
  if [ -z "$id" ]; then id="$(workers_latest "$name" | cut -f1)" || exit 1; fi
  [ "$id" != none ] || die "Cloudflare Workers: $name has no builds"
  wk_build "$id"
  # The log comes in pages; `truncated` says there is more after `cursor`.
  for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    page="$(wk_call GET "/builds/builds/$id/logs${cursor:+?cursor=$(jq -rn --arg c "$cursor" '$c|@uri')}")" || exit 1
    pages="$pages$(printf '%s' "$page" | jq -r '.lines[]? | if type == "array" then .[1] // "" else . end | tostring | gsub("[\u0000-\u0008\u000b-\u001f\u007f]"; "")')"$'\n'
    [ "$(printf '%s' "$page" | jq -r '.truncated // false')" = true ] || break
    cursor="$(printf '%s' "$page" | jq -r '.cursor // empty')"; [ -n "$cursor" ] || break
  done
  printf '%s' "$pages" | tail -n "$n"
}

workers_history() {
  local n="${2:-20}" tag b
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  tag="$(wk_tag "${1:-}")" || exit 1
  b="$(wk_builds "$tag" "$n")" || die "Cloudflare Workers: could not read the builds of $1"
  printf '%s' "$b" | jq -r "$WK_JQ"'.[] | [((.created_on | t) as $c | if $c then ($c | strftime("%Y-%m-%d %H:%M")) else null end), wk_raw,
      ((wk_sha // "") | .[0:7]), (.build_trigger_metadata.build_trigger_source // ""),
      (((.running_on // .created_on) | t) as $x | (.stopped_on | t) as $y | if $x and $y then "\($y - $x)s" else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

workers_url() {
  local name="${1:-}" a host sub
  wk_name "$name"
  a="$(cloudflare_account)" || exit 1
  if [ "${2:-}" = --dashboard ]; then echo "https://dash.cloudflare.com/$a/workers/services/view/$name/production"; return; fi
  host="$( (wk_call GET "/workers/domains?service=$name") 2>/dev/null | jq -r 'if type == "array" then .[0].hostname // empty else empty end' 2>/dev/null)" || host=""
  if [ -z "$host" ]; then
    sub="$(wk_call GET "/workers/subdomain" | jq -r '.subdomain // empty')" || exit 1
    [ -n "$sub" ] || die "Cloudflare Workers: $name has no address (no custom domain, no workers.dev subdomain)"
    host="$name.$sub.workers.dev"
  fi
  echo "https://$host"
}

workers_set_key() { cloudflare_set_key; }
workers_doctor() {
  # The token is Cloudflare Pages': its checks, and whether the workers can be listed.
  local d n=null err="" e
  d="$(cloudflare_doctor)" || d='{}'
  if [ "$(printf '%s' "$d" | jq -r '.tokenSource // "none"')" != none ]; then
    e="$(mktemp)"
    if ! n="$(wk_scripts 2>"$e" | jq 'length' 2>/dev/null)" || [ -z "$n" ]; then n=null; err="$(tail -n 1 "$e")"; fi
    rm -f "$e"
  fi
  printf '%s' "$d" | jq -c --argjson n "$n" --arg err "$err" '{provider:"workers", tokenSource:(.tokenSource // "none"), tokenValid:(.tokenValid // false),
    error:(if $err != "" then $err else (.error // null) end), account:(.account // null), workers:$n,
    expiresAt:(.expiresAt // null), rateLimit:(.rateLimit // null)}'
}
