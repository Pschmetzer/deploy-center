#!/bin/bash
# providers/ghpages.sh — GitHub Pages for `deploys`, deployed by a workflow dispatch
# (opt-in: deploys providers enable ghpages).
#
# A Pages site built with GitHub Actions deploys when its workflow runs. This provider lists the
# repositories you name, shows the newest run of each one's workflow, and starts a deploy by
# dispatching that workflow on its branch (`workflow_dispatch`: the workflow must have that trigger).
# GitHub offers no way to turn a workflow's push trigger off from the API, so that is refused. A rollback runs an
# older successful run of the workflow again (POST …/rerun).
#
# Contract (docs/PROVIDERS.md): ghpages_meta, _ready, _json, _has, _off, _deploy_json, _status,
# _latest, _cancel, _rollback, _rollback_target, _logs, _url, _set_key, _doctor. Phases: queued | building | ready | failed | canceled.
# A deploy id is a workflow run id.
#
# Sites: DEPLOYS_GHPAGES_SITES="owner/repo[:workflow.yml[@branch]] …" (space separated), and/or
# <config>/ghpages.json written by `deploys ghpages add owner/repo [workflow.yml] [branch]`
# ([{repo, workflow, ref}]; workflow defaults to pages.yml, branch to main).
# Token: GITHUB_PAGES_TOKEN, GH_TOKEN or GITHUB_TOKEN, else the keychain item deploy-center-ghpages.
# A fine-grained token needs Actions: read and write, Pages: read, Metadata: read. It goes to curl on stdin.

GHPAGES_KEYCHAIN="deploy-center-ghpages"
GHPAGES_API="${GHPAGES_API:-https://api.github.com}"
# The address the token goes to must be https (an override is for test servers behind https): any other
# is refused, and the calls then fail at once on a name that does not exist, instead of sending the token in the clear.
case "$GHPAGES_API" in https://*) ;; *) echo "GitHub Pages: GHPAGES_API must be an https:// address; it is not used" >&2; GHPAGES_API="https://refused.invalid" ;; esac

_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# shellcheck source=../lib/http.sh
declare -F http_call >/dev/null || { _gp_h="${BASH_SOURCE[0]%/*}/../lib/http.sh"; [ ! -f "$_gp_h" ] || . "$_gp_h"; unset _gp_h; }

ghpages_config_dir() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
ghpages_file() { echo "$(ghpages_config_dir)/ghpages.json"; }

ghpages_key() {
  local k=""
  # Read once per list (ghpages_json): its parallel reads must not each ask the keychain.
  if [ -n "${_GHPAGES_KEY:-}" ]; then printf '%s' "$_GHPAGES_KEY"; return 0; fi
  if declare -F key_of >/dev/null; then k="$(key_of ghpages)" || k=""
  elif [ -n "${GITHUB_PAGES_TOKEN:-}" ]; then k="$GITHUB_PAGES_TOKEN"
  elif [ -n "${GH_TOKEN:-}" ]; then k="$GH_TOKEN"
  elif [ -n "${GITHUB_TOKEN:-}" ]; then k="$GITHUB_TOKEN"
  else k="$(security find-generic-password -a "${USER:-$(id -un)}" -s "$GHPAGES_KEYCHAIN" -w 2>/dev/null)" || k=""
  fi
  [ -n "$k" ] || { echo "No GitHub token. Create a fine-grained token (Actions: read and write, Pages: read), then: pbpaste | deploys ghpages set-key (or set GITHUB_PAGES_TOKEN)" >&2; return 1; }
  printf '%s' "$k"
}

# ghpages_call METHOD PATH [BODY]: the answer on stdout (empty for a 204); on failure the reason on stderr, rc 1.
ghpages_call() {
  local k e rc=0 fix="pbpaste | deploys ghpages set-key"
  declare -F http_call >/dev/null || { echo "GitHub Pages: lib/http.sh is missing" >&2; return 1; }
  k="$(ghpages_key)" || return 1
  [ -z "${GITHUB_PAGES_TOKEN:-}${GH_TOKEN:-}${GITHUB_TOKEN:-}" ] || fix="check the token in the environment (GITHUB_PAGES_TOKEN, GH_TOKEN or GITHUB_TOKEN)"
  # shellcheck disable=SC2034  # read by http_call
  local HTTP_AUTH="Authorization: Bearer $k" HTTP_FIX="$fix"
  e="$(mktemp)"
  ( http_call "GitHub" "$1" "$GHPAGES_API$2" "${3:-}" ) 2>"$e" || rc=$?
  # On success its stderr is dropped, except the DEPLOYS_HTTP_TRACE lines (--debug) asked for.
  if [ "$rc" = 0 ]; then [ -z "${DEPLOYS_HTTP_TRACE:-}" ] || cat "$e" >&2; else sed '1s/^[^ ]*Error:[^ ]* //' "$e" >&2; fi
  rm -f "$e"; return "$rc"
}

# ---------- the sites ----------

ghpages_repo_ok() { [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; }
ghpages_wf_ok() { [[ "$1" =~ ^[A-Za-z0-9_.-]+\.ya?ml$ ]] || [[ "$1" =~ ^[0-9]+$ ]]; }
ghpages_ref_ok() { [[ "$1" =~ ^[A-Za-z0-9_./-]+$ ]] && [[ "$1" != -* ]]; }

# The sites as a JSON array [{repo, workflow, ref}], from the environment and the file.
ghpages_sites() {
  local tok repo rest wf ref lines="" f
  for tok in ${DEPLOYS_GHPAGES_SITES:-}; do
    repo="${tok%%:*}"; rest=""; [ "$repo" = "$tok" ] || rest="${tok#*:}"
    wf="${rest%%@*}"; ref=""; [ "$wf" = "$rest" ] || ref="${rest#*@}"
    ghpages_repo_ok "$repo" || { echo "GitHub Pages: \"$repo\" in DEPLOYS_GHPAGES_SITES is not owner/name; skipped" >&2; continue; }
    lines="$lines$(jq -nc --arg r "$repo" --arg w "${wf:-pages.yml}" --arg f "${ref:-main}" '{repo:$r, workflow:$w, ref:$f}')"$'\n'
  done
  f="$(ghpages_file)"
  # A damaged file is no "no sites": every site in it would vanish from the list without a word.
  [ ! -s "$f" ] || jq -e 'type == "array"' "$f" >/dev/null 2>&1 || die "GitHub Pages: $f is damaged (not a JSON list): fix it or remove it"
  [ ! -s "$f" ] || lines="$lines$(jq -c '.[]? | select(type == "object" and (.repo | type == "string")) | {repo, workflow:(.workflow // "pages.yml"), ref:(.ref // "main")}' "$f" 2>/dev/null)"$'\n'
  printf '%s' "$lines" | jq -sc '
    map(select(.repo | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$")) | select(.workflow | test("^([A-Za-z0-9_.-]+\\.ya?ml|[0-9]+)$")) | select(.ref | test("^[A-Za-z0-9_./-]+$") and (startswith("-") | not)))
    | reduce .[] as $s ([]; if any(.[]; .repo == $s.repo) then . else . + [$s] end)'
}

# One site by its id (owner/repo) or its repository name; prints the JSON object.
ghpages_site() {
  local out
  local all; all="$(ghpages_sites)" || return 1
  # owner/repo is exact; a short name only when one repo has it (alice/site and bob/site: say so, pick none).
  out="$(printf '%s' "$all" | jq -c --arg n "$1" '([.[] | select(.repo == $n)] | .[0]) // ([.[] | select((.repo | split("/")[1]) == $n)] | if length == 1 then .[0] else empty end) // empty')"
  if [ -z "$out" ]; then
    local many; many="$(printf '%s' "$all" | jq -r --arg n "$1" '[.[] | select((.repo | split("/")[1]) == $n) | .repo] | if length > 1 then join(", ") else empty end' 2>/dev/null)"
    [ -z "$many" ] || echo "GitHub Pages: several sites are named \"$1\" ($many); use owner/repo" >&2
    return 1
  fi
  printf '%s' "$out"
}

GHPAGES_JQ='
  '"${JQ_T-}"'
  def phase: if . == null then null
    elif .status != "completed" then (if .status == "in_progress" then "building" else "queued" end)
    elif .conclusion == "success" or .conclusion == "neutral" then "ready"
    elif .conclusion == "cancelled" or .conclusion == "skipped" then "canceled"
    else "failed" end;
  def state: if . == null then "?" else (if .status == "completed" then (.conclusion // "completed") else .status end) end;
  def line: if . == null then "none\t\tnone" else "\(.id)\t\(phase // "")\t\(state)" end;
'

# The newest runs of a site's workflow on its branch, newest first, as a JSON array.
ghpages_runs() {  # ghpages_runs <site json> [n] [event]
  local repo wf ref out
  repo="$(printf '%s' "$1" | jq -r .repo)"; wf="$(printf '%s' "$1" | jq -r .workflow)"; ref="$(printf '%s' "$1" | jq -r .ref)"
  local n="${2:-5}" ask
  # GitHub lists by created_at, but a rerun (a rollback) keeps that and moves run_started_at: read at
  # least five, newest start first, then take the n asked for.
  ask="$n"; [ "$ask" -ge 5 ] || ask=5
  out="$(ghpages_call GET "/repos/$repo/actions/workflows/$wf/runs?per_page=$ask&branch=$ref${3:+&event=$3}")" || return 1
  printf '%s' "$out" | jq -ce --argjson n "$n" '.workflow_runs | select(type == "array") | sort_by(.run_started_at // .created_at) | reverse | .[0:$n]' \
    || { echo "GitHub answered without a run list for $repo" >&2; return 1; }
}

# ghpages_live <owner/repo>: {sha, state, createdAt} of the newest deployment of the github-pages environment with its
# newest status (the API's own word: success, failure, in_progress ...); an error when either is not readable.
ghpages_live() {
  local d id
  d="$(ghpages_call GET "/repos/$1/deployments?environment=github-pages&per_page=1")" || return 1
  id="$(printf '%s' "$d" | jq -r '.[0].id // empty' 2>/dev/null)" || return 1
  [ -n "$id" ] || return 1
  case "$id" in *[!0-9]*) return 1 ;; esac
  ghpages_call GET "/repos/$1/deployments/$id/statuses?per_page=1" \
    | jq -c --argjson d "$(printf '%s' "$d" | jq -c '.[0]')" '.[0] | select(. != null) | {sha:$d.sha, state:.state, createdAt:$d.created_at}'
}

ghpages_meta() {
  printf '{"id":"ghpages","label":"GitHub Pages","noun":"site","defaultOn":false,"keyEnv":["GITHUB_PAGES_TOKEN","GH_TOKEN","GITHUB_TOKEN"],"keychain":"%s","caps":{"off":false,"sha":false,"cancel":true,"rollback":true,"logs":true,"preview":false}}\n' "$GHPAGES_KEYCHAIN"
}

ghpages_ready() {
  command -v curl >/dev/null 2>&1 && command -v jq >/dev/null 2>&1 && ghpages_key >/dev/null 2>&1 \
    && [ "$(ghpages_sites 2>/dev/null | jq 'length' 2>/dev/null)" -gt 0 ] 2>/dev/null
}

# No call: the sites are the ones you named.
ghpages_has() {
  local s
  s="$(ghpages_site "$1")" || return 1
  printf '%s\n' "$s" | jq -r .repo
}

ghpages_json() {
  local _GHPAGES_KEY=""; _GHPAGES_KEY="$(ghpages_key 2>/dev/null)" || _GHPAGES_KEY=""
  local sites s repo run more pg dep rows="" row tmpd lim n=0 pids=()
  sites="$(ghpages_sites)" || die "Could not read the GitHub Pages sites"
  # One call (or two) per item, four items at a time (DEPLOYS_PARALLEL): a file each, read once at the end.
  tmpd="$(mktemp -d)"; lim=4
  if declare -F parallel_limit >/dev/null; then lim="$(parallel_limit 4)"; fi
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    n=$((n + 1))
    (
      repo="$(printf '%s' "$s" | jq -r .repo)"
      if run="$(ghpages_runs "$s" 5 2>&1)"; then
        # Five runs without a success: look further back once, so the live commit stays known.
        if printf '%s' "$run" | jq -e 'length >= 5 and (map(select(.conclusion == "success")) | length) == 0' >/dev/null 2>&1; then
          more="$(ghpages_runs "$s" 30 2>/dev/null)" && run="$more"
        fi
        if pg="$(ghpages_call GET "/repos/$repo/pages" 2>&1)" && printf '%s' "$pg" | jq -e 'type == "object"' >/dev/null 2>&1; then :
        else pg='null'; fi
        # What is live is what the Pages deployment says (environment github-pages, its newest status), not "the newest
        # green run": a green run without a deploy job is not live. Not readable: null, and the runs decide as before.
        dep="$(ghpages_live "$repo" 2>/dev/null)" || dep='null'
        # Runs go in through stdin (a 30-run answer is ~150 KB, over the --argjson argument limit).
        row="$(printf '%s\n%s\n%s\n' "$run" "$pg" "$dep" | jq -sc --argjson s "$s" '{site:$s, runs:.[0], pages:.[1], live:.[2]}')"
      else
        row="$(jq -nc --argjson s "$s" --arg e "$run" '{site:$s, runs:[], pages:null, err:$e}')"
      fi
      printf '%s\n' "$row" > "$tmpd/$n"
    ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(printf '%s' "$sites" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  rows="$(cat "$tmpd"/* 2>/dev/null)" || rows=""; rm -rf "$tmpd"
  printf '%s' "$rows" | jq -s "$GHPAGES_JQ"'
    map(. as $x | $x.site as $s | ($x.runs[0] // null) as $new
      | ([$x.runs[] | select(.conclusion == "success")][0] // {}) as $okrun
      | (if ($x.live // null) != null and $x.live.state == "success"
           then (([$x.runs[] | select(.head_sha == $x.live.sha)][0]) // {head_sha:$x.live.sha, created_at:$x.live.createdAt})
           else $okrun end) as $live
      | ($s.repo | split("/")) as $rp
      | {name:$rp[1], id:$s.repo, auto:null, deployable:true, paused:false, repo:$s.repo, ref:$s.ref,
         domain:(($x.pages.cname // (($x.pages.html_url // "") | sub("^https?://";"") | sub("/.*$";""))) | if . == "" then null else . end),
         url:($x.pages.html_url // null),
         dashboardUrl:("https://github.com/" + $s.repo + "/actions/workflows/" + $s.workflow),
         lastAt:($new.created_at | t), lastState:($new | if . then state else null end),
         lastSha:($live.head_sha // null), lastMsg:(($live.head_commit.message // null) | if . then split("\n")[0] else null end),
         fetchError:($x.err // null),
         fetchWarn:(if $x.err == null and $x.pages == null then "GitHub Pages is not readable for this repository (not enabled, or the token lacks Pages: read)" else null end),
         phase:(if $x.err then null else ($new | phase) end), latestId:($new.id // null)})
    | sort_by(.name | ascii_downcase)'
}

ghpages_off() { die "GitHub Pages cannot turn auto-deploy off from here: remove the push trigger from the workflow file"; }
# ghpages_rollback_target <site>: the run a rollback runs again (reads only), {id, sha, createdAt (epoch s), wasLive, liveId}:
# the successful run before the live one (see below). Out of the last 100 runs on the branch.
ghpages_rollback_target() {
  local site runs t
  site="$(ghpages_site "$1")" || die "GitHub Pages: \"$1\" is not one of your sites"
  runs="$(ghpages_runs "$site" 100)" || die "GitHub: could not read the runs of $1"
  # What is live: the Pages deployment's commit (a rerun keeps its old date), else the newest successful run's.
  local live
  live="$(ghpages_live "$(printf '%s' "$site" | jq -r .repo)" 2>/dev/null | jq -r 'select(.state == "success") | .sha // empty' 2>/dev/null)" || live=""
  # A run whose deploy job was skipped was never live: only runs whose commit has a Pages deployment count, and the one
  # chosen must have a successful status. Pages deployments not readable: no rollback that cannot be verified.
  local repo deps df did tsha ok=""
  repo="$(printf '%s' "$site" | jq -r .repo)"
  deps="$(ghpages_call GET "/repos/$repo/deployments?environment=github-pages&per_page=100")" \
    && printf '%s' "$deps" | jq -e 'type == "array"' >/dev/null 2>&1 \
    || die "GitHub Pages: could not read the Pages deployments of $1, so a rollback target cannot be verified"
  df="$(mktemp)" || die "GitHub Pages: no temp file"; printf '%s' "$deps" > "$df"
  # The target is behind the oldest run of the live commit: after a rollback the newer, faulty one is not a way back.
  t="$(printf '%s' "$runs" | jq -c --arg l "$live" --slurpfile d "$df" "$GHPAGES_JQ"'($d[0] | map(.sha)) as $ds
    | [.[] | select(.conclusion == "success" and (.head_sha as $s | $ds | index($s)))] as $ok
    | (if $l != "" and any($ok[]; .head_sha == $l) then $l else ($ok[0].head_sha // null) end) as $h
    | [range($ok | length) | select($h != null and $ok[.].head_sha == $h)] as $at
    | (($at | last) // 0) as $i
    | if ($ok | length) < $i + 2 then empty else $ok[$i + 1] | {id:(.id | tostring), sha:(.head_sha // null), createdAt:(.created_at | t), wasLive:true, liveId:($ok[($at | first) // 0].id | tostring)} end')" || t=""
  [ -n "$t" ] || { rm -f "$df"; die "GitHub Pages: $1 has no earlier successful run to go back to (the last 100 runs on its branch were read)"; }
  tsha="$(printf '%s' "$t" | jq -r '.sha // empty')"
  for did in $(jq -r --arg s "$tsha" '.[] | select(.sha == $s) | .id | tostring' "$df" | head -n 5); do
    case "$did" in ''|*[!0-9]*) continue ;; esac
    if ghpages_call GET "/repos/$repo/deployments/$did/statuses?per_page=100" 2>/dev/null | jq -e 'type == "array" and any(.[]; .state == "success")' >/dev/null 2>&1; then ok=1; break; fi
  done
  rm -f "$df"
  [ -n "$ok" ] || die "GitHub Pages: the run before the live one ($tsha) has no successful Pages deployment, so it was never live; nothing was started"
  printf '%s\n' "$t"
}

# ghpages_rollback <site> [<run id>]: GitHub runs that run again (POST …/rerun), with its own commit and, for
# Pages, its own artifact. The artifact is kept for 90 days by default: an older run may fail at once, and says so.
# GitHub keeps the run's own date, so the list may still call the newest run "live" until the next deploy.
ghpages_rollback() {
  local name="$1" id="${2:-}" site repo
  site="$(ghpages_site "$name")" || die "GitHub Pages: \"$name\" is not one of your sites"
  repo="$(printf '%s' "$site" | jq -r .repo)"
  local lock=""
  if declare -F start_lock >/dev/null; then lock="$(start_lock "ghpages-$repo")" || exit 1; fi
  if [ -z "$id" ]; then id="$(ghpages_rollback_target "$name" | jq -r .id)" || { rm -f "$lock"; exit 1; }; fi
  case "$id" in ''|*[!0-9]*) rm -f "$lock"; die "GitHub Pages: \"$id\" is not a run id" ;; esac
  start_post ghpages_call POST "/repos/$repo/actions/runs/$id/rerun" >/dev/null \
    || { start_unlock "$lock"; die "GitHub did not run $id again (its logs or artifacts may have expired, or the token lacks Actions: write)"; }
  jq -nc --arg d "$id" --arg r "$repo" '{id:$d, state:"queued", phase:"queued", message:"GitHub: run \($d) of \($r) runs again (the Pages artifact of that run is used)"}'
}
# ghpages_logs <site> [lines] [<run id>]: the log of each job of the run (the newest run without an id). GitHub answers the
# log request with a redirect to a signed address: that one is fetched without the token, https only. A number under 7
# digits is the line count, a longer one the run.
ghpages_logs() {
  local name="${1:-}" site repo d="" n="" a jobs j jid jname k hdr loc
  shift || true
  for a in "$@"; do case "$a" in ''|*[!0-9]*) [ -z "$a" ] || die "GitHub Pages: \"$a\" is neither a line count nor a run id" ;; *) if [ "${#a}" -ge 7 ]; then d="$a"; else n="$a"; fi ;; esac; done
  site="$(ghpages_site "$name")" || die "GitHub Pages: \"$name\" is not one of your sites"
  repo="$(printf '%s' "$site" | jq -r .repo)"
  if [ -z "$d" ]; then d="$(ghpages_runs "$site" 1 | jq -r '.[0].id // empty')" || die "GitHub: could not read the runs of $name"; fi
  [ -n "$d" ] || die "GitHub Pages: $name has no run yet"
  jobs="$(ghpages_call GET "/repos/$repo/actions/runs/$d/jobs?per_page=100")" || die "GitHub: could not read the jobs of run $d"
  k="$(ghpages_key)" || exit 1
  while IFS= read -r j; do
    [ -n "$j" ] || continue
    jid="$(printf '%s' "$j" | jq -r .id)"; jname="$(printf '%s' "$j" | jq -r '.name | gsub("[^A-Za-z0-9 ._()/-]"; "?")')"
    case "$jid" in ''|*[!0-9]*) continue ;; esac
    echo "== $jname (run $d, job $jid) =="
    hdr="$(mktemp)"
    { printf 'header = "Authorization: Bearer %s"\nheader = "Accept: application/vnd.github+json"\n' "$k"; curl_url_cfg "$GHPAGES_API/repos/$repo/actions/jobs/$jid/logs"; } \
      | curl -K - -sS -o /dev/null -D "$hdr" --proto =https --connect-timeout 10 --max-time 30 2>/dev/null || true
    loc="$(tr -d '\r' < "$hdr" | awk 'tolower($1) == "location:" { print $2 }' | tail -n 1)"; rm -f "$hdr"
    case "$loc" in
      https://*) if [ -n "$n" ]; then curl_url_cfg "$loc" | curl -K - -sSfL --proto "=https" --proto-redir "=https" --max-redirs 2 --connect-timeout 10 --max-time 120 2>/dev/null | tail -n "$n" || echo "(could not read the log of job $jid)"
                 else curl_url_cfg "$loc" | curl -K - -sSfL --proto "=https" --proto-redir "=https" --max-redirs 2 --connect-timeout 10 --max-time 120 2>/dev/null || echo "(could not read the log of job $jid)"; fi ;;
      *) echo "(no log for this job: GitHub gave no address, the job may still be running or its logs have expired)" ;;
    esac
  done < <(printf '%s' "$jobs" | jq -c '.jobs[]? | {id, name}')
}

# ghpages_deploy_json <site>: dispatch the workflow on the site's branch, then look for the new run.
ghpages_deploy_json() {
  local name="${1:-}" site repo wf ref lock="" prev new="" n=0 runs pg u inputs="{}"
  shift || true
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview) die "GitHub Pages cannot deploy a preview from here" ;;
      --sha) die "GitHub Pages cannot deploy a given commit from here: a workflow dispatch runs on a branch" ;;
      --no-cache) die "GitHub Pages cannot build without a cache from here" ;;
      # --input key=value: an input of the workflow_dispatch (e.g. environment=production), as many as needed.
      --input) shift; case "${1:-}" in
          [A-Za-z_]*=*) case "${1%%=*}" in *[!A-Za-z0-9_-]*) die "GitHub Pages: \"${1%%=*}\" is not an input name" ;; esac
                        inputs="$(jq -nc --argjson i "$inputs" --arg k "${1%%=*}" --arg v "${1#*=}" '$i + {($k): $v}')" ;;
          *) die "GitHub Pages: --input needs name=value" ;; esac ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <owner/repo> [--input name=value]" ;;
    esac; shift
  done
  site="$(ghpages_site "$name")" || die "GitHub Pages: \"$name\" is not one of your sites (deploys ghpages add owner/repo)"
  repo="$(printf '%s' "$site" | jq -r .repo)"; wf="$(printf '%s' "$site" | jq -r .workflow)"; ref="$(printf '%s' "$site" | jq -r .ref)"
  if declare -F start_lock >/dev/null; then lock="$(start_lock "ghpages-$repo")" || exit 1; fi
  runs="$(ghpages_runs "$site" 5)" || { rm -f "$lock"; die "GitHub: could not read the runs of $repo"; }
  # Not readable: no earlier run can be told apart from the new one, so no id is reported.
  prev="$(ghpages_runs "$site" 5 workflow_dispatch | jq -r '[.[].id] | max // 0')" || prev=""
  start_post ghpages_call POST "/repos/$repo/actions/workflows/$wf/dispatches" "$(jq -nc --arg r "$ref" --argjson i "$inputs" 'if ($i | length) > 0 then {ref:$r, inputs:$i} else {ref:$r} end')" >/dev/null \
    || { start_unlock "$lock"; die "GitHub did not start $wf on $ref for $repo (does the workflow have \`on: workflow_dispatch\`, and may the token run workflows?)"; }
  while [ -n "$prev" ] && [ "$n" -lt "${DEPLOYS_GHPAGES_POLLS:-6}" ]; do
    new="$(ghpages_runs "$site" 5 workflow_dispatch 2>/dev/null | jq -c --argjson p "$prev" '[.[] | select(.id > $p)] | sort_by(.id) | last // empty')" || new=""
    [ -z "$new" ] || break
    # Waits grow, 3 3 5 8 10 10 s: a busy runner queue lists the run later than an idle one.
    n=$((n + 1))
    case "$n" in 1|2) sleep 3 ;; 3) sleep 5 ;; 4) sleep 8 ;; *) sleep 10 ;; esac
  done
  pg="$(ghpages_call GET "/repos/$repo/pages" 2>/dev/null | jq -r '.html_url // empty' 2>/dev/null)" || pg=""
  u="${pg:-https://${repo%%/*}.github.io/${repo#*/}/}"
  if [ -z "$new" ]; then
    echo "GitHub: the dispatch is accepted but its run is not listed yet; see: deploys ghpages latest $repo" >&2
    jq -nc --arg u "$u" '{id:null, url:$u, state:"queued", phase:"queued"}'
  else
    printf '%s' "$new" | jq -c --arg u "$u" "$GHPAGES_JQ"'{id:(.id | tostring), url:$u, state:state, phase:(phase // "queued"), dashboardUrl:(.html_url // null)}'
  fi
}

ghpages_status() {
  local name="$1" d="${2:-}" site repo r
  case "$d" in ''|*[!0-9]*) die "Usage: status <owner/repo> <run id>" ;; esac
  site="$(ghpages_site "$name")" || die "GitHub Pages: \"$name\" is not one of your sites"
  repo="$(printf '%s' "$site" | jq -r .repo)"
  r="$(ghpages_call GET "/repos/$repo/actions/runs/$d")" || die "GitHub: could not read run $d"
  printf '%s' "$r" | jq -e 'type == "object" and has("id") and has("status")' >/dev/null 2>&1 || die "GitHub answered without a run for $d"
  printf '%s\n' "$r" | jq -r "$GHPAGES_JQ"'line'
}
ghpages_cli_status() {
  local s
  case "${2:-}" in ''|*[!0-9]*) die "Usage: status <owner/repo> <run id>" ;; esac
  s="$(ghpages_site "${1:-}")" || die "GitHub Pages: \"${1:-}\" is not one of your sites"
  ghpages_call GET "/repos/$(printf '%s' "$s" | jq -r .repo)/actions/runs/$2" || die "GitHub: could not read run $2"
}

ghpages_latest() {
  local site runs
  site="$(ghpages_site "$1")" || die "GitHub Pages: \"$1\" is not one of your sites"
  runs="$(ghpages_runs "$site" 5)" || die "GitHub: could not read the runs of $1"
  printf '%s' "$runs" | jq -r "$GHPAGES_JQ"'.[0] // null | line'
}
ghpages_cli_latest() {
  local s runs
  s="$(ghpages_site "${1:-}")" || die "GitHub Pages: \"${1:-}\" is not one of your sites"
  runs="$(ghpages_runs "$s" 1)" || die "GitHub: could not read the runs of $1"
  printf '%s' "$runs" | jq '.[0] // null'
}

# ghpages_history <site> [n]: the last n runs of the site's workflow on its branch, as a table for
# `deploys history`. STATE is the run's conclusion (or status while it runs), TRIGGER its event,
# TOOK from start to the last update once the run is completed.
ghpages_history() {
  local n="${2:-20}" site runs
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  site="$(ghpages_site "$1")" || die "GitHub Pages: \"$1\" is not one of your sites"
  runs="$(ghpages_runs "$site" "$n")" || die "GitHub: could not read the runs of $1"
  printf '%s' "$runs" | jq -r "$GHPAGES_JQ"'.[] | [(.created_at | t | if . then strftime("%Y-%m-%d %H:%M") else null end), state,
      ((.head_sha // "") | .[0:7]), ((.event // "") | gsub("[^a-z_]"; "")),
      (if .status == "completed" then ((.run_started_at // .created_at) | t) as $x | (.updated_at | t) as $y | if $x and $y then "\($y - $x)s" else "" end else "" end)]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\n'; cat) | table
}

ghpages_cancel() {
  local name="$1" d="${2:-}" site repo
  case "$d" in ''|*[!0-9]*) die "GitHub Pages: \"$d\" is not a run id" ;; esac
  site="$(ghpages_site "$name")" || die "GitHub Pages: \"$name\" is not one of your sites"
  repo="$(printf '%s' "$site" | jq -r .repo)"
  ghpages_call POST "/repos/$repo/actions/runs/$d/cancel" >/dev/null || die "GitHub: could not cancel run $d"
  jq -nc --arg d "$d" '{id:$d, state:"cancelling", phase:"building", message:"GitHub: run \($d) is being canceled"}'
}

ghpages_url() {
  local site repo u
  site="$(ghpages_site "$1")" || die "GitHub Pages: \"$1\" is not one of your sites"
  repo="$(printf '%s' "$site" | jq -r .repo)"
  if [ "${2:-}" = --dashboard ]; then echo "https://github.com/$repo/actions/workflows/$(printf '%s' "$site" | jq -r .workflow)"; return 0; fi
  u="$(ghpages_call GET "/repos/$repo/pages" 2>/dev/null | jq -r '.html_url // empty' 2>/dev/null)" || u=""
  echo "${u:-https://${repo%%/*}.github.io/${repo#*/}/}"
}

# deploys ghpages add owner/repo [workflow.yml] [branch]  /  remove owner/repo
ghpages_write() { local f="$1" t c; c="$(cat)"; [ -n "$c" ] || die "Nothing to write to $f (the edit failed); the file was not changed."; t="$(mktemp "$f.XXXXXX")" && printf '%s\n' "$c" > "$t" && chmod 600 "$t" && mv -f "$t" "$f"; }
ghpages_cli_add() {
  local repo="${1:-}" wf="${2:-pages.yml}" ref="${3:-main}" f cur
  [ -n "$repo" ] || die "Usage: deploys ghpages add owner/repo [workflow.yml] [branch]"
  ghpages_repo_ok "$repo" || die "\"$repo\" is not owner/name"
  ghpages_wf_ok "$wf" || die "\"$wf\" is not a workflow file name (for example pages.yml)"
  ghpages_ref_ok "$ref" || die "\"$ref\" is not a branch name"
  f="$(ghpages_file)"; mkdir -p "$(dirname "$f")"
  # A file that is not a list is not overwritten: the other sites in it would be lost.
  cur='[]'; [ ! -s "$f" ] || cur="$(jq -ce 'if type == "array" then . else error("not a list") end' "$f" 2>/dev/null)" \
    || die "$f is not a JSON list of sites; nothing was changed. Fix or move it, then add $repo again."
  printf '%s' "$cur" | jq --arg r "$repo" --arg w "$wf" --arg f "$ref" '(map(select(.repo != $r))) + [{repo:$r, workflow:$w, ref:$f}]' | ghpages_write "$f"
  echo "GitHub Pages: $repo added (workflow $wf on $ref). The workflow needs \`on: workflow_dispatch\`."
  # With a token at hand, a wrong file or branch name is said now rather than at the first deploy.
  if ghpages_ready >/dev/null 2>&1; then
    ghpages_call GET "/repos/$repo/actions/workflows/$wf" >/dev/null 2>&1 || echo "Warning: GitHub shows no workflow $wf in $repo (or the token may not read it)." >&2
    ghpages_call GET "/repos/$repo/branches/$ref" >/dev/null 2>&1 || echo "Warning: GitHub shows no branch $ref in $repo (or the token may not read it)." >&2
  fi
}
ghpages_cli_remove() {
  local repo="${1:-}" f
  [ -n "$repo" ] || die "Usage: deploys ghpages remove owner/repo"
  f="$(ghpages_file)"
  [ -s "$f" ] && jq -e --arg r "$repo" 'any(.[]?; .repo == $r)' "$f" >/dev/null 2>&1 || die "GitHub Pages: $repo is not in $f (a site from DEPLOYS_GHPAGES_SITES is removed there)"
  jq --arg r "$repo" 'map(select(.repo != $r))' "$f" | ghpages_write "$f"
  echo "GitHub Pages: $repo removed."
}

ghpages_setup_hint() { echo "deploys ghpages add owner/repo, then: pbpaste | deploys ghpages set-key   (or set GITHUB_PAGES_TOKEN)"; }

ghpages_set_key() {
  local key=""
  if [ -t 0 ]; then IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
  key="$(printf "%s" "$key" | tr -d "\r" | sed "s/^[[:space:]]*//; s/[[:space:]]*\$//")"
  [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys ghpages set-key"
  key_shape_ok "$key" || die "That does not look like a GitHub token"
  # /rate_limit answers any token; the runs of a configured site need what a deploy needs.
  local probe="/rate_limit" first
  first="$(ghpages_sites 2>/dev/null | jq -r '.[0].repo // empty' 2>/dev/null)" || first=""
  [ -z "$first" ] || probe="/repos/$first/actions/runs?per_page=1"
  ( GITHUB_PAGES_TOKEN="$key"; key_of() { printf '%s' "$GITHUB_PAGES_TOKEN"; }; ghpages_call GET "$probe" >/dev/null ) \
    || die "GitHub did not accept that token${first:+ for the runs of $first (it needs Actions: read and write)}; nothing was saved"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "${USER:-$(id -un)}" "$GHPAGES_KEYCHAIN" "$key" | security -i >/dev/null \
    || die "The token works, but could not be saved in the keychain"
  echo "GitHub token saved and working."
}

ghpages_doctor() {
  local src="missing" ok=false err="" n=0 e rl=null out h exp=""
  if [ -n "${GITHUB_PAGES_TOKEN:-}" ] || [ -n "${GH_TOKEN:-}" ] || [ -n "${GITHUB_TOKEN:-}" ]; then src="env"
  # A command that prints the key (<VAR>_CMD) is a source too: key_of asks it after the variable.
  elif [ -n "${GITHUB_PAGES_TOKEN_CMD:-}${GH_TOKEN_CMD:-}${GITHUB_TOKEN_CMD:-}" ]; then src="command"
  elif security find-generic-password -a "${USER:-$(id -un)}" -s "$GHPAGES_KEYCHAIN" >/dev/null 2>&1; then src="keychain"; fi
  n="$(ghpages_sites 2>/dev/null | jq 'length' 2>/dev/null)" || n=0
  if [ "$src" != missing ]; then
    e="$(mktemp)"; h="$(mktemp)"
    if out="$(HTTP_HEADERS="$h" ghpages_call GET /rate_limit 2>"$e")"; then
      ok=true
      # GitHub names the day a token ends ("2026-03-01 12:00:00 UTC" or "... +0100"); none for a token without one.
      exp="$(sed -n 's/^[Gg]ithub-[Aa]uthentication-[Tt]oken-[Ee]xpiration:[[:space:]]*//p' "$h" | tr -d '\r' | tail -n 1)"
      rl="$(printf '%s' "$out" | jq -c '.resources.core | if (.remaining | type) == "number" then {remaining, resetAt:(.reset // null)} else null end' 2>/dev/null)" || rl=null
    else err="$(tail -n 1 "$e")"; fi
    rm -f "$e" "$h"
  fi
  jq -n --arg src "$src" --argjson ok "$ok" --arg err "$err" --argjson n "${n:-0}" --argjson rl "${rl:-null}" --arg exp "$exp" \
    '{provider:"ghpages", key:$src, keyOk:$ok, error:(if $err == "" then null else $err end), sites:$n,
      expiresAt:($exp | try (capture("^(?<d>[0-9-]{10} [0-9:]{8}) (UTC|(?<s>[+-])(?<h>[0-9]{2})(?<m>[0-9]{2}))")
        | (.d | strptime("%Y-%m-%d %H:%M:%S") | mktime) - (if .s then (if .s == "-" then -1 else 1 end) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60) else 0 end)) catch null // null), rateLimit:$rl}'
}
