#!/bin/bash
# providers/amplify.sh: AWS Amplify Hosting for `deploys`. Opt-in, not a default provider.
#
# Contract (see the A1 change, "deploys: providers as files"): amplify_meta, _ready, _json, _has,
# _off, _deploy_json, _status, _latest, _cancel, _rollback, _logs, _url, _set_key, _doctor.
# Extra commands that are Amplify's own (on) go through amplify_cmd.
#
# Sourced by `deploys`, or run on its own while the dispatcher does not route here yet:
#   bash providers/amplify.sh <command> [args]     (see amplify_cmd for the list)
#
# Access goes through the `aws` CLI, never hand-signed SigV4: the CLI already reads every way AWS
# credentials can be configured (profiles, SSO, assumed roles, env keys, credential_process),
# refreshes them, and retries throttled calls. Doing that in bash would be a second, weaker copy.
# See docs/providers/amplify.md.
#
# Which credentials: the profile in DEPLOYS_AMPLIFY_PROFILE, then AWS_PROFILE, then the profile
# name kept in the keychain item deploy-center-amplify (`deploys amplify set-key`, reads stdin),
# then the CLI's default chain. The keychain holds a profile NAME, never an access key.
# Region: AWS_REGION, then AWS_DEFAULT_REGION / the profile's region (the CLI reads those). Several
# regions: DEPLOYS_AMPLIFY_REGIONS, else `deploys amplify regions eu-central-1,us-east-1` (config file);
# then every region is listed, and each command goes to the region of its app.
#
# A project is one app and its production branch: name = app name, id = "<appId>/<branch>".
# Commands take the id, the app id or the app name.
#
# shellcheck disable=SC2155  # `local x="$(...)"` is only used where the status does not matter.

AMPLIFY_KEYCHAIN="deploy-center-amplify${KC_SUFFIX:-}"
CONFIG_DIR="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"
USER="${USER:-$(id -un)}"
export AWS_PAGER=""

# What `deploys` defines (PRV-131). These stand in only when this file is sourced on its own
# (the provider tests do that); under `deploys` its own die, mtime and start_lock are used.
_sl="${BASH_SOURCE[0]%/*}/../lib/standalone.sh"
# shellcheck source=../lib/standalone.sh
[ ! -f "$_sl" ] || . "$_sl"; unset _sl
# GNU first: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
# A second start of the same project within a minute is refused (as in `deploys`).
declare -F start_lock >/dev/null || start_lock() {
  local d="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/locks" f; mkdir -p "$d"; f="$d/$(echo "$1" | tr '/ ' '__')"
  if [ -f "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -ge 60 ]; then rm -f "$f"; fi
  ( set -C; : > "$f" ) 2>/dev/null || die "$1 is being started already (wait a minute)"
  echo "$f"
}

# ---------- access ----------

# The profile to pass with --profile, or nothing for the CLI's own choice. Never fails.
# Run on its own, without deploys: lib/http.sh's helper for how many reads run at once (deploys has the full one).
declare -F parallel_limit >/dev/null || parallel_limit() { printf '%s' "${DEPLOYS_PARALLEL:-$1}"; }
declare -F curl_url_cfg >/dev/null || curl_url_cfg() {  # (lib/http.sh has the same: a URL for `curl -K -`, so a signed link stays out of the process list)
  case "$1" in *[[:cntrl:]]*) return 1 ;; esac
  printf 'url = "%s"\n' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"
}
amp_profile() {
  if [ -n "${DEPLOYS_AMPLIFY_PROFILE:-}" ]; then
    [ "$DEPLOYS_AMPLIFY_PROFILE" = default ] || printf '%s' "$DEPLOYS_AMPLIFY_PROFILE"; return 0
  fi
  [ -z "${AWS_PROFILE:-}" ] || return 0   # the CLI reads AWS_PROFILE itself
  local p=""
  if declare -F key_of >/dev/null; then p="$(key_of amplify)" || p=""; fi
  [ -n "$p" ] || p="$(security find-generic-password -a "$USER" -s "$AMPLIFY_KEYCHAIN" -w 2>/dev/null)" || p=""
  [ "$p" = default ] || printf '%s' "$p"
}
amp_profile_source() {
  if [ -n "${DEPLOYS_AMPLIFY_PROFILE:-}" ]; then echo environment
  elif [ -n "${AWS_PROFILE:-}" ]; then echo AWS_PROFILE
  elif security find-generic-password -a "$USER" -s "$AMPLIFY_KEYCHAIN" -w >/dev/null 2>&1; then echo keychain
  else echo none; fi
}

# The regions to look in, one per line; nothing when the CLI's own single region is used.
amp_regions() {
  local v="${DEPLOYS_AMPLIFY_REGIONS:-}" r
  if [ -z "$v" ] && [ -s "$CONFIG_DIR/amplify-regions" ]; then v="$(cat "$CONFIG_DIR/amplify-regions")"; fi
  [ -n "$v" ] || return 0
  # `read` over a here-string, not a word split: a "*" must not become the file names here.
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    [[ "$r" =~ ^[a-z]{2}(-[a-z]+)+-[0-9]+$ ]] || die "Amplify: \"$r\" is not an AWS region (like eu-central-1)"
    printf '%s\n' "$r"
  done <<<"$(printf '%s' "$v" | tr ', ' '\n\n' | awk '!seen[$0]++')"
}
amplify_cli_regions() {
  local v="${1:-}" list
  if [ -z "$v" ]; then
    list="$(amp_regions)" || exit 1
    if [ -n "$list" ]; then printf '%s\n' "$list"; else echo "One region: the one of AWS_REGION or the profile"; fi
    return 0
  fi
  mkdir -p "$CONFIG_DIR"
  if [ "$v" = none ]; then rm -f "$CONFIG_DIR/amplify-regions"; echo "Amplify: one region again (AWS_REGION or the profile's)"; return 0; fi
  list="$(DEPLOYS_AMPLIFY_REGIONS="$(printf '%s ' "$@")" amp_regions)" || exit 1
  [ -n "$list" ] || die "Usage: deploys amplify regions [<region>,<region>… | none]"
  (umask 077; printf '%s\n' "$list" | paste -sd, - > "$CONFIG_DIR/amplify-regions")
  echo "Amplify: looking in $(paste -sd, - < "$CONFIG_DIR/amplify-regions" | sed 's/,/, /g')"
}

# amp_aws <service> <command> [args...]: the CLI, JSON on stdout. A failure dies with a hint.
amp_aws() {
  command -v aws >/dev/null 2>&1 || die "The aws CLI is not installed. brew install awscli (see https://deploycenter.app/docs/aws-amplify/)"
  local prof args=() err out rc=0
  prof="$(amp_profile)"
  [ -z "$prof" ] || args+=(--profile "$prof")
  # AMP_REGION: the region of the app at hand, when several are looked in.
  [ -z "${AMP_REGION:-${AWS_REGION:-}}" ] || args+=(--region "${AMP_REGION:-$AWS_REGION}")
  err="$(mktemp)"
  # ${args[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  # Two attempts and a time limit: a hung connection (proxy, SSO) must not hang the app.
  out="$(AWS_MAX_ATTEMPTS="${AWS_MAX_ATTEMPTS:-$([ "${2:-}" = start-job ] && echo 1 || echo 2)}" aws "$@" ${args[@]+"${args[@]}"} --cli-connect-timeout 10 --cli-read-timeout 60 --output json 2>"$err")" || rc=$?
  if [ "$rc" != 0 ]; then
    local msg hint="" fix="deploys amplify set-key"
    [ -n "${DEPLOYS_AMPLIFY_PROFILE:-}${AWS_PROFILE:-}" ] && fix="check DEPLOYS_AMPLIFY_PROFILE / AWS_PROFILE"
    msg="$(grep -v '^[[:space:]]*$' "$err" | tail -n 3 | tr '\n' ' ' | head -c 400)"
    rm -f "$err"
    case "$msg" in
      *"specify a region"*) hint=" (no region: set AWS_REGION, or a region in the profile)";;
      *"Unable to locate credentials"*|*"could not be found"*|*"ProfileNotFound"*) hint=" (no AWS credentials: aws configure, aws sso login, or $fix)";;
      *ExpiredToken*|*"Token has expired"*|*"SSO session"*|*"sso login"*) hint=" (credentials expired: aws sso login${prof:+ --profile $prof})";;
      *AccessDenied*|*UnauthorizedException*|*UnrecognizedClient*|*InvalidClientTokenId*|*SignatureDoesNotMatch*) hint=" (the AWS identity may not use Amplify: it needs amplify:List*, Get*, UpdateBranch, StartJob, StopJob)";;
      *NotFoundException*) hint=" (not found: wrong region, renamed or deleted?)";;
      *LimitExceeded*|*TooManyRequests*|*Throttl*) hint=" (rate limit: try again in a minute)";;
      *"Could not connect"*|*"timed out"*|*EndpointConnectionError*|*"Read timeout"*|*"Connection was closed"*|*InternalFailure*|*InternalServerException*|*ServiceUnavailable*|*"(500)"*|*"(502)"*|*"(503)"*|*"(504)"*) hint=" (no answer: network or timeout)";;
    esac
    die "AWS ${1:-} ${2:-} failed$hint: ${msg:-exit $rc}"
  fi
  rm -f "$err"
  printf '%s' "$out"
}

# ---------- mapping ----------

# A job to one phase: queued|building|ready|failed|canceled. Times to epoch seconds.
AMP_JQ='def amp_phase: (.status // null) as $s
  | if $s == null then null
    elif $s == "RUNNING" or $s == "PROVISIONING" then "building"
    elif $s == "SUCCEED" then "ready"
    elif $s == "FAILED" then "failed"
    elif ($s == "CANCELLING" or $s == "CANCELLED") then "canceled"
    else "queued" end;
  def amp_t: if . == null then null elif type == "number" then floor
    else (try (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})?$")
      | (.d + "Z" | fromdateiso8601)
        - (if (.z // "Z") == "Z" then 0
           else (.z | (if startswith("-") then -1 else 1 end) * ((.[1:3] | tonumber) * 3600 + (.[-2:] | tonumber) * 60)) end))
      catch null) // null end;
  def amp_msg: if . then split("\n")[0] else null end;
  def amp_job($b): {id:.jobId, phase:amp_phase, status, branch:$b, sha:(.commitId // null), msg:(.commitMessage | amp_msg),
    jobType:(.jobType // null), createdAt:((.startTime // .commitTime) | amp_t), endedAt:(.endTime | amp_t)};
  def amp_prod($app): ($app.productionBranch.branchName // null) as $pb
    | if $pb then $pb else ([.[] | select(.stage == "PRODUCTION") | .branchName][0] // (if length == 1 then .[0].branchName else null end)) end;
  def amp_region: (.appArn // "") | split(":") | .[3] // "";
  def amp_domain($b; $assoc): ([$assoc[]? as $d | $d.subDomains[]? | select(.subDomainSetting.branchName == $b)
      | (.subDomainSetting.prefix // "") as $p | (if $p == "" then $d.domainName else "\($p).\($d.domainName)" end)][0])
    // (if .defaultDomain then "\($b | gsub("/"; "-")).\(.defaultDomain)" else null end);
  def amp_dash($b): "https://\(amp_region).console.aws.amazon.com/amplify/apps/\(.appId)/branches/\($b | @uri)/deployments";'

# ---------- resolving a project ----------

# The apps of every region asked for, each with its region. One region that cannot be read fails the
# whole list: its apps must not look deleted.
amp_apps() {
  local regions r out all="[]"
  regions="$(amp_regions)" || return 1
  if [ -z "$regions" ]; then amp_aws amplify list-apps | jq -c '.apps // []'; return; fi
  while IFS= read -r r; do
    out="$(AMP_REGION="$r"; amp_aws amplify list-apps)" || return 1
    all="$(jq -cn --argjson a "$all" --argjson b "$out" --arg r "$r" '$a + [($b.apps // [])[] | . + {amp_region:$r}]')" || return 1
  done <<<"$regions"
  printf '%s\n' "$all"
}
amp_branches() { amp_aws amplify list-branches --app-id "$1" | jq -c '.branches // []'; }

# amp_resolve <project>: sets AMP_APP, AMP_BRANCH and AMP_APPJSON. Call it directly, not in $(...).
amp_resolve() {
  local p="${1:?project}" apps app n
  AMP_APP=""; AMP_BRANCH=""; AMP_APPJSON="{}"; AMP_REGION=""
  if [[ "$p" == */* ]]; then
    AMP_APP="${p%%/*}"; AMP_BRANCH="${p#*/}"
    local regions r e out
    regions="$(amp_regions)" || exit 1
    if [ -z "$regions" ]; then
      AMP_APPJSON="$(amp_aws amplify get-app --app-id "$AMP_APP" | jq -c '.app')" || exit 1
      return 0
    fi
    # An app id says nothing about its region: each is asked until one has it.
    e="$(mktemp)"
    while IFS= read -r r; do
      AMP_REGION="$r"
      if out="$(amp_aws amplify get-app --app-id "$AMP_APP" 2>"$e")"; then
        rm -f "$e"; AMP_APPJSON="$(printf '%s' "$out" | jq -c '.app')"; return 0
      fi
      grep -q NotFoundException "$e" || { cat "$e" >&2; rm -f "$e"; exit 1; }
    done <<<"$regions"
    rm -f "$e"
    die "Amplify: no app $AMP_APP in $(printf '%s' "$regions" | tr '\n' ' ')(NotFoundException)"
  fi
  apps="$(amp_apps)" || exit 1
  app="$(echo "$apps" | jq -c --arg p "$p" '[.[] | select(.appId == $p)] | if length == 0 then empty else .[0] end')"
  if [ -z "$app" ]; then
    n="$(echo "$apps" | jq --arg p "$p" '[.[] | select(.name == $p)] | length')"
    [ "$n" != 0 ] || die "Amplify: no app $p in this account and region (deploys amplify list)"
    if [ "$n" != 1 ]; then
      echo "$apps" | jq -r --arg p "$p" '.[] | select(.name == $p) | "  \(.appId)  \(.name)\(if .amp_region then "  (\(.amp_region))" else "" end)"' >&2
      die "Amplify: several apps are called $p. Use the id: <appId>/<branch>"
    fi
    app="$(echo "$apps" | jq -c --arg p "$p" '.[] | select(.name == $p)')"
  fi
  AMP_APPJSON="$app"; AMP_APP="$(echo "$app" | jq -r '.appId')"; AMP_REGION="$(echo "$app" | jq -r '.amp_region // ""')"
  AMP_BRANCH="$(amp_branches "$AMP_APP" | jq -r --argjson app "$app" "$AMP_JQ"' amp_prod($app) // empty')" || exit 1
  [ -n "$AMP_BRANCH" ] || die "Amplify: $p has no production branch (and more than one branch). Use <appId>/<branch>"
}

# amplify_pin <project>: <appId>/<branch>, so that `deploys watch` asks two list calls once and not at every look.
amplify_pin() { amp_resolve "$1"; printf '%s/%s\n' "$AMP_APP" "$AMP_BRANCH"; }
# For calls that need the app and branch only: an <appId>/<branch> costs no call.
amp_resolve_ids() {
  case "$1" in */*) AMP_APP="${1%%/*}"; AMP_BRANCH="${1#*/}"; AMP_APPJSON="{}" ;; *) amp_resolve "$1" ;; esac
}

amp_jobs() { amp_aws amplify list-jobs --app-id "$1" --branch-name "$2" --max-items "${3:-20}" | jq -c '.jobSummaries // []'; }

# ---------- the contract ----------

# Compact (jq -c): deploys greps it (meta_flag, meta_str, key_of). Contract fields: id, label,
# noun, defaultOn, keyEnv (an array), keychain, caps (docs/PROVIDERS.md). Off by default.
# keyEnv is empty: DEPLOYS_AMPLIFY_PROFILE names an aws CLI profile, not a key (profileEnv).
# printf, not jq: deploys reads it without jq (doctor, meta_str, key_of).
amplify_meta() {
  printf '%s\n' '{"id":"amplify","name":"amplify","label":"AWS Amplify Hosting","noun":"app","deployMeans":"build","defaultOn":false,"default":false,"onDryRun":true,"caps":{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":true},"keyEnv":[],"profileEnv":"DEPLOYS_AMPLIFY_PROFILE","keychain":"deploy-center-amplify","needs":"aws CLI","billing":"build minutes ($0.01 per minute on the standard build instance)"}'
}

# Ready when the aws CLI is there and Amplify was chosen: a profile in DEPLOYS_AMPLIFY_PROFILE or
# the keychain. AWS_PROFILE alone does not opt in: it is set for many other tools. Says nothing.
amplify_ready() {
  command -v aws >/dev/null 2>&1 || return 1
  [ -n "${DEPLOYS_AMPLIFY_PROFILE:-}" ] && return 0
  security find-generic-password -a "$USER" -s "$AMPLIFY_KEYCHAIN" -w >/dev/null 2>&1
}
# What `deploys providers enable amplify` says comes next while it is not set up.
amplify_setup_hint() {
  if ! command -v aws >/dev/null 2>&1; then echo "brew install awscli, then: echo <aws profile> | deploys amplify set-key"
  else echo "echo <aws profile> | deploys amplify set-key   (or set DEPLOYS_AMPLIFY_PROFILE)"; fi
}

amplify_has() {
  local e rc=0; e="$(mktemp)" || return 2
  ( amp_resolve "$1" && { amp_branches "$AMP_APP" | jq -e --arg b "$AMP_BRANCH" 'any(.[]; .branchName == $b)' >/dev/null || exit 3; } \
      && printf '%s/%s\n' "$AMP_APP" "$AMP_BRANCH" ) 2>"$e" || rc=$?
  # 3: the branch is not there; "no app", "several apps" and "no production branch" are answers too.
  if [ "$rc" != 0 ]; then
    if [ "$rc" = 3 ] || grep -qE 'no app|several apps|no production branch|NotFoundException' "$e"; then rc=1
    else cat "$e" >&2; rc=2; fi
  fi
  rm -f "$e"; return "$rc"
}

# One app to one project. A failed read of its branches or jobs becomes fetchError, not a stop.
amp_project() {
  local app="$1" id branches jobs="[]" assoc="[]" err="" warn="" br
  id="$(echo "$app" | jq -r '.appId')"; AMP_REGION="$(echo "$app" | jq -r '.amp_region // ""')"
  # RED/PLAIN empty in the subshell: die's colour codes must not end up in fetchError.
  if ! branches="$( (RED=""; PLAIN=""; amp_branches "$id") 2>&1)"; then err="${branches#Error: }"; branches="[]"; fi
  br="$(echo "$branches" | jq -r --argjson app "$app" "$AMP_JQ"' amp_prod($app) // empty' 2>/dev/null)"
  if [ -n "$br" ] && [ -z "$err" ]; then
    # shellcheck disable=SC2034  # read by die, in the subshell
    if ! jobs="$( (RED=""; PLAIN=""; amp_jobs "$id" "$br") 2>&1)"; then err="${jobs#Error: }"; jobs="[]"; fi
    # The 20 newest all failed or were cancelled: what is live is further back. Without it the
    # app would look never deployed (and so changed). Asked once more, for 100.
    if [ -z "$err" ] && echo "$jobs" | jq -e 'length >= 20 and ([.[] | select(.status == "SUCCEED")] | length == 0)' >/dev/null 2>&1; then
      local more
      more="$( (RED=""; PLAIN=""; amp_jobs "$id" "$br" 100) 2>/dev/null)" \
        && echo "$more" | jq -e 'type == "array"' >/dev/null 2>&1 && jobs="$more"
    fi
    # A failed read is not "no custom domain": the default address would be shown as if it
    # were the one, so it says so (fetchWarn, PRV-109). Empty or not a list counts as failed
    # (without pipefail the pipe's status is jq's).
    assoc="$( (amp_aws amplify list-domain-associations --app-id "$id" | jq -c '.domainAssociations // []') 2>/dev/null)" || assoc=""
    if ! printf '%s' "$assoc" | jq -e 'type == "array"' >/dev/null 2>&1; then
      assoc="[]"; warn="custom domains could not be read; the address shown may be the default one"
    fi
  fi
  [ -n "$br" ] || [ -n "$err" ] || err="no production branch (and more than one branch)"
  echo "$app" | jq -c --arg b "$br" --argjson brs "$branches" --argjson jobs "$jobs" --argjson assoc "$assoc" --arg err "$err" --arg warn "$warn" "$AMP_JQ"'
    ($brs | map(select(.branchName == $b)) | .[0] // {}) as $branch
    | ($jobs[0] // null) as $new | ([$jobs[] | select(.status == "SUCCEED")][0] // {}) as $live
    | (if $b == "" then null else amp_domain($b; $assoc) end) as $dom
    # `auto` is the production branch alone: with it off, what still builds on a push is said.
    | (if $b == "" or $err != "" or $branch.enableAutoBuild == true then ""
       else ([$brs[] | select(.branchName != $b and .enableAutoBuild == true)] | length) as $n
         | ([(if $n > 0 then "\($n) other branch\(if $n == 1 then "" else "es" end)" else empty end),
             (if .enableBranchAutoBuild == true then "new branches" else empty end)]) as $who
         | if ($who | length) == 0 then "" else
             "\($who | join(" and ")) still build\(if $n == 1 and ($who | length) == 1 then "s" else "" end) on push (deploys amplify off \(.name | if test("^[A-Za-z0-9._-]+$") then . else @sh end) --all)" end
       end) as $still
    | ([$warn, $still] | map(select(. != "")) | join(" · ")) as $warns
    | {name, id:(if $b == "" then .appId else "\(.appId)/\($b)" end),
       auto:($branch.enableAutoBuild == true),
       # Git-connected and the branch is known: StartJob RELEASE builds whether auto-build is on or not.
       deployable:(((.repository // "") != "") and $b != "" and $err == ""),
       paused:false,
       # GitHub: owner/name; GitLab, Bitbucket: host/path; CodeCommit and others: none (not a
       # repo the git-host code can ask).
       repo:((.repository // null) | (. // "") | sub("\\.git$";"") | sub("/$";"")
    | if test("^https?://(www\\.)?github\\.com/") then sub("^https?://(www\\.)?github\\.com/";"")
      elif test("^https?://[^/]*(gitlab|bitbucket)[^/]*/") then sub("^https?://";"")
      else null end | if . == "" then null else . end),
       ref:(if $b == "" then null else $b end),
       domain:$dom, url:(if $dom then "https://\($dom)" else null end),
       dashboardUrl:(if $b == "" then "https://\(amp_region).console.aws.amazon.com/amplify/apps/\(.appId)/overview" else amp_dash($b) end),
       lastAt:(($new // {}) | (.startTime // .commitTime) | amp_t), liveAt:($live | (.endTime // .startTime // .commitTime) | amp_t), lastState:(($new // {}).status // null),
       lastSha:($live.commitId // null), lastMsg:($live.commitMessage | amp_msg),
       fetchError:(if $err == "" then null else $err end),
       fetchWarn:(if $warns == "" then null else $warns end),
       phase:(if $new then ($new | amp_phase) else null end),
       latestId:(($new // {}).jobId // null), latestSha:(($new // {}).commitId // null)}'
}

amplify_json() {
  local apps app tmpd n=0 out pids=()
  apps="$(amp_apps)" || exit 1
  # Three aws calls per app, each starting Python (about a second): four apps at a time, a file
  # each, read once at the end (one after another, ten apps took half a minute).
  par_tmp tmpd
  local lim; lim="$(DEPLOYS_PARALLEL="${DEPLOYS_AMPLIFY_PARALLEL:-${DEPLOYS_PARALLEL:-}}" parallel_limit 4)"   # once, not per app
  while IFS= read -r app; do
    [ -n "$app" ] || continue
    n=$((n + 1))
    ( amp_project "$app" > "$tmpd/$n.json" ) &
    pids+=("$!")
    # Only these jobs are waited for (not others of the calling shell).
    par_room "$lim"
  done < <(echo "$apps" | jq -c '.[]')
  # ${pids[@]+...}: an empty array is "unbound" under set -u in macOS bash 3.2.
  wait ${pids[@]+"${pids[@]}"}
  out="$(cat "$tmpd"/*.json 2>/dev/null | jq -s 'sort_by((.name // "") | ascii_downcase)')" || out=""
  par_tmp_rm "$tmpd"
  [ -n "$out" ] || die "Amplify: the apps could not be read"
  printf '%s\n' "$out"
}

amp_set_auto() {
  amp_aws amplify update-branch --app-id "$1" --branch-name "$2" "$3" | jq -r '.branch.enableAutoBuild'
}

# amplify_off <project> [--all]: auto-build off for the production branch; --all also for every
# other branch and for branches Amplify creates later.
amplify_off() {
  local p="${1:-}" all="${2:-}" branches cur got others b
  # --all in front (off --all <app>) is the same; --all alone names no app.
  if [ "$p" = --all ]; then p="$all"; all=--all; fi
  case "$p" in ""|-*) die "Usage: deploys amplify off <app> [--all]" ;; esac
  amp_resolve "$p"
  branches="$(amp_branches "$AMP_APP")" || exit 1
  cur="$(echo "$branches" | jq -r --arg b "$AMP_BRANCH" '.[] | select(.branchName == $b) | .enableAutoBuild')"
  [ -n "$cur" ] || die "Amplify: $AMP_APP has no branch $AMP_BRANCH"
  if [ "$cur" = false ]; then echo "Amplify: $AMP_BRANCH of $p was already manual"
  else
    got="$(amp_set_auto "$AMP_APP" "$AMP_BRANCH" --no-enable-auto-build)" || exit 1
    [ "$got" = false ] || die "Amplify: asked to turn off auto-build for $AMP_BRANCH of $p, but it still shows it on"
    echo "Amplify: $AMP_BRANCH of $p no longer builds on push"
    # Written down for `on --all`, also after a plain off or the guard. Only for the production branch: `on` turns that
    # one back on. What an earlier --all wrote stays.
    if [ "$(echo "$branches" | jq -r --argjson app "$AMP_APPJSON" "$AMP_JQ"' amp_prod($app) // empty')" = "$AMP_BRANCH" ]; then
      amp_off_edit --arg a "$AMP_APP" '.[$a] = (.[$a] // {branches: [], newBranches: false})' || exit 1
    fi
  fi
  others="$(echo "$branches" | jq -r --arg b "$AMP_BRANCH" '.[] | select(.branchName != $b and .enableAutoBuild == true) | .branchName')"
  if [ "$all" = --all ]; then
    # What --all changes is written down first (added to what an earlier --all wrote), so
    # amplify_on can turn exactly that back on.
    amp_off_edit --arg a "$AMP_APP" --arg o "$others" --argjson nb "$(echo "$AMP_APPJSON" | jq '.enableBranchAutoBuild == true')" \
      '.[$a] = {branches: (((.[$a].branches // []) + ($o | split("\n") | map(select(. != "")))) | unique),
                newBranches: ((.[$a].newBranches // false) or $nb)}' || exit 1
    while IFS= read -r b; do
      [ -n "$b" ] || continue
      got="$(amp_set_auto "$AMP_APP" "$b" --no-enable-auto-build)" || exit 1
      echo "Amplify: $b of $p no longer builds on push"
    done <<< "$others"
    if [ "$(echo "$AMP_APPJSON" | jq '.enableBranchAutoBuild == true')" = true ]; then
      amp_aws amplify update-app --app-id "$AMP_APP" --no-enable-branch-auto-build >/dev/null || exit 1
      echo "Amplify: new branches of $p will not build on push"
    fi
  elif [ -n "$others" ]; then
    echo "Amplify: other branches of $p still build on push ($(echo "$others" | paste -sd, - | sed 's/,/, /g')). Add --all to turn those off too." >&2
  fi
}

# The apps `off` switched off, and the other branches and the new-branch setting `off --all` turned off with them, per
# app id: amplify-off.json.
AMP_OFF_FILE="$CONFIG_DIR/amplify-off.json"
amp_off_edit() {
  local tmp lk=""; mkdir -p "$CONFIG_DIR"; [ -s "$AMP_OFF_FILE" ] || (umask 077; echo '{}' > "$AMP_OFF_FILE")
  tmp="$(mktemp "$AMP_OFF_FILE.XXXXXX")"
  if declare -F file_lock >/dev/null; then
    file_lock "$AMP_OFF_FILE" 60 || { rm -f "$tmp"; die "$AMP_OFF_FILE is locked by another run; try again"; }
    lk=1
  fi
  if jq "$@" "$AMP_OFF_FILE" > "$tmp" && mv "$tmp" "$AMP_OFF_FILE"; then [ -z "$lk" ] || file_unlock "$AMP_OFF_FILE"
  else rm -f "$tmp"; [ -z "$lk" ] || file_unlock "$AMP_OFF_FILE"; die "Could not write $AMP_OFF_FILE"; fi
}

# shellcheck source=../lib/onmany.sh
declare -F on_many >/dev/null || [ ! -f "${BASH_SOURCE[0]%/*}/../lib/onmany.sh" ] || . "${BASH_SOURCE[0]%/*}/../lib/onmany.sh"
amplify_on() { on_many amplify "Amplify" amplify_on_one "$(jq -r 'keys[]' "$AMP_OFF_FILE" 2>/dev/null)" "$@"; }
amplify_on_one() {
  local got prev b
  amp_resolve "$1"
  got="$(amp_set_auto "$AMP_APP" "$AMP_BRANCH" --enable-auto-build)" || exit 1
  [ "$got" = true ] || die "Amplify: asked to turn auto-build on for $AMP_BRANCH, but it still shows it off"
  echo "Amplify: $AMP_BRANCH of $1 builds on push again"
  # Undo what `off --all` did, as it was written down; forgotten once it is all back on.
  prev="$(jq -c --arg a "$AMP_APP" '.[$a] // empty' "$AMP_OFF_FILE" 2>/dev/null)" || prev=""
  [ -n "$prev" ] || return 0
  while IFS= read -r b; do
    [ -n "$b" ] && [ "$b" != "$AMP_BRANCH" ] || continue
    got="$(amp_set_auto "$AMP_APP" "$b" --enable-auto-build)" || exit 1
    echo "Amplify: $b of $1 builds on push again"
  done < <(echo "$prev" | jq -r '.branches[]?')
  if [ "$(echo "$prev" | jq '.newBranches == true')" = true ]; then
    amp_aws amplify update-app --app-id "$AMP_APP" --enable-branch-auto-build >/dev/null || exit 1
    echo "Amplify: new branches of $1 build on push again"
  fi
  amp_off_edit --arg a "$AMP_APP" 'del(.[$a])'
}


# amplify_deploy_json <project> [--sha <commit>] [--preview --branch <b>] [--message <m>]
# Prints {id, url, state, phase, branch, sha}. --preview builds another Amplify branch of the app.
amplify_deploy_json() {
  local p="$1" preview=0 branch="" sha="" msg="" lock out url
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --preview|preview) preview=1 ;;
      --branch) branch="${2:-}"; shift ;;
      --sha) sha="${2:-}"; shift ;;
      --message) msg="${2:-}"; shift ;;
      --no-cache) die "Amplify cannot deploy without the build cache from here (set the cache off in the app build settings)" ;;
      "") ;;
      *) die "Unknown option $1. Usage: deploy-json <project> [--sha <commit>] [--preview --branch <b>]" ;;
    esac; shift
  done
  amp_resolve "$p"
  [ "$(echo "$AMP_APPJSON" | jq '(.repository // "") != ""')" = true ] \
    || die "Amplify: $p is not connected to Git (manual deploys): upload a build with create-deployment instead"
  if [ "$preview" = 1 ]; then
    [ -n "$branch" ] || die "A preview needs a branch other than $AMP_BRANCH: --branch <b>"
    [ "$branch" != "$AMP_BRANCH" ] || die "$AMP_BRANCH is the production branch; a preview needs another branch"
  fi
  [ -n "$branch" ] || branch="$AMP_BRANCH"
  if [ -n "$sha" ]; then [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "--sha wants a commit hash, got $sha"; fi
  local args=(--app-id "$AMP_APP" --branch-name "$branch" --job-type RELEASE --job-reason "Deploy Center")
  [ -z "$sha" ] || args+=(--commit-id "$sha" --commit-message "${msg:-Deploy $sha}")
  lock="$(start_lock "amplify-$AMP_APP-$branch")" || exit 1
  out="$(start_post amp_aws amplify start-job "${args[@]}")" || { start_unlock "$lock"; exit 1; }
  url="$(amp_domain_of "$branch")"
  echo "$out" | jq --arg b "$branch" --arg u "$url" "$AMP_JQ"' .jobSummary | amp_job($b)
    | {id, url:(if $u == "" then null else "https://\($u)" end), state:(.status // .phase), phase, branch, sha}'
}

amplify_latest_json() {
  local jobs
  amp_resolve "$1"
  jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 1)" || exit 1
  # No build yet is null (the contract's "none"), not an error.
  echo "$jobs" | jq --arg b "$AMP_BRANCH" "$AMP_JQ"' .[0] // null | if . then amp_job($b) else null end'
}

# amplify_history <project> [n]: the last n jobs of the production branch (or <appId>/<branch>)
# as a table for `deploys history`. TRIGGER is the job type (web_hook = a push, release, retry,
# manual); TOOK from start to end once the job is over.
amplify_history() {
  local n="${2:-20}" jobs
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || die "History: the number of deploys is 1 to 100, not \"$n\""
  [ "$n" -le 100 ] || n=100
  amp_resolve "$1"
  jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" "$n")" || exit 1
  printf '%s' "$jobs" | jq -r --arg b "$AMP_BRANCH" --argjson n "$n" "$AMP_JQ"'
    def when: if . then strftime("%Y-%m-%d %H:%M") else null end;
    .[0:$n][] | ((.startTime // .commitTime) | amp_t) as $s | (.endTime | amp_t) as $e
    | [($s | when), (.status // "?"), ((.commitId // "") | tostring | if . == "HEAD" then "" else .[0:7] end),
       ((.jobType // "") | tostring | ascii_downcase),
       (if $s and $e and (amp_phase | . == "ready" or . == "failed" or . == "canceled") then "\($e - $s)s" else "" end),
       ($b | gsub("[^A-Za-z0-9._/+-]"; ""))]
    | map(if . == "" or . == null then "-" else . end) | @tsv' \
    | (printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\tBRANCH\n'; cat) | table
}

# amplify_status_json <project> [<job id>]: one job (the newest without an id).
amplify_status_json() {
  [ -n "${2:-}" ] || { amplify_latest_json "$1"; return; }
  amp_resolve_ids "$1"
  amp_aws amplify get-job --app-id "$AMP_APP" --branch-name "$AMP_BRANCH" --job-id "$2" \
    | jq --arg b "$AMP_BRANCH" "$AMP_JQ"' .job.summary | amp_job($b)'
}

# The contract (watch, deploy --wait): deployId<TAB>phase<TAB>state, "none" when there is none.
# The JSON stays in amplify_status_json/_latest_json, and `deploys amplify status|latest` prints it.
AMPLIFY_TSV='if . == null then "none\t\tnone" else "\(.id // "none")\t\(.phase // "")\t\(.state // .status // .phase // "?")" end'
amplify_status() { local j; j="$(amplify_status_json "$@")" || return 1; printf '%s\n' "${j:-null}" | jq -r "$AMPLIFY_TSV"; }
amplify_latest() { local j; j="$(amp_resolve_ids "$1"; jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 1)" || exit 1; echo "$jobs" | jq -c --arg b "$AMP_BRANCH" "$AMP_JQ"' .[0] // null | if . then amp_job($b) else null end')" || return 1; printf '%s\n' "${j:-null}" | jq -r "$AMPLIFY_TSV"; }
amplify_cli_status() { amplify_status_json "$@"; }
amplify_cli_latest() { amplify_latest_json "$@"; }

# amplify_cancel <project> [<job id>]: stop the given job, or the newest one still running.
amplify_cancel() {
  local id="${2:-}" job
  amp_resolve "$1"
  if [ -z "$id" ]; then
    job="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 5 | jq -c --arg b "$AMP_BRANCH" "$AMP_JQ"'
      [.[] | amp_job($b) | select(.phase == "queued" or .phase == "building")] | if length > 1 then {several:(map(.id) | join(" "))} else .[0] // empty end')" || exit 1
    case "$job" in *'"several"'*) die "Amplify: several builds of $1 are running ($(echo "$job" | jq -r .several)); name the one to cancel" ;; esac
    if [ -z "$job" ]; then
      local last; last="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 1 2>/dev/null | jq -r '.[0] | if . then "the newest, job \(.jobId), is \(.status)" else "there are no builds" end' 2>/dev/null)" || last=""
      die "Amplify: no build of $1 is running${last:+ ($last)}"
    fi
    id="$(echo "$job" | jq -r '.id')"
  fi
  amp_aws amplify stop-job --app-id "$AMP_APP" --branch-name "$AMP_BRANCH" --job-id "$id" \
    | jq --arg b "$AMP_BRANCH" "$AMP_JQ"' .jobSummary | amp_job($b) | {id, state:(.status // .phase), phase, branch, sha}'
}

# amplify_rollback <project> [<job id>|<sha>]: build an earlier commit again. Without a target,
# the newest succeeded commit before the live one (a different commit, so it really changes).
# Amplify has no instant rollback for Git builds: this is a new build and costs build minutes.
# The build a rollback without a target goes back to: the newest good build of another commit than the
# live one, with the live one under .live. amplify_rollback_target and amplify_rollback share it.
AMP_RB_PICK='[.[] | select(.status == "SUCCEED" and (.commitId // "") != "" and .commitId != "HEAD")] as $ok
  | ($ok[0] // {}) as $live
  # behind the first build of the live commit: a rollback rebuild must not lead back to the commit it left
  | ([$ok | to_entries[] | select(.value.commitId == $live.commitId) | .key] | last // 0) as $o
  | [$ok[$o:][] | select(.commitId != $live.commitId)][0] // empty | . + {live:$live}'

# amplify_rollback_target <project>: the build a rollback rebuilds (reads only), as
# {id (job id), sha, createdAt (epoch s), wasLive, liveId}. `deploys rollback --dry-run` shows it;
# amplify_rollback without a target rebuilds the same commit.
amplify_rollback_target() {
  local p="$1" jobs t
  amp_resolve "$p"
  jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 50)" || exit 1
  t="$(echo "$jobs" | jq -c "$AMP_JQ $AMP_RB_PICK"' | {id:(.jobId // null), sha:.commitId,
    createdAt:((.startTime // .commitTime) | amp_t), wasLive:true, liveId:(.live.jobId // null)}')"
  [ -n "$t" ] || die "Amplify: no earlier good commit of $p to go back to"
  printf '%s\n' "$t"
}

# amplify_rollback_lookup <id> <deploy>: the named deploy as {sha, createdAt} for `rollback --dry-run`; nothing when a rollback cannot go there.
amplify_rollback_lookup() {
  local p="$1" want="$2" jobs pick
  amp_resolve "$p"
  jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 50)" || exit 1
  pick="$(printf '%s' "$jobs" | jq -c --arg t "$want" '([.[] | select(.jobId == $t)][0]
    // (if ($t | test("^[0-9a-fA-F]{7,40}$")) then [.[] | select((.commitId // "") | startswith($t))][0] else null end)) // empty')"
  # A job number older than the 50: the host is asked for it (an unknown one fails here, with AWS's reason).
  if [ -z "$pick" ] && [[ "$want" =~ ^[0-9]+$ ]]; then
    pick="$(amp_aws amplify get-job --app-id "$AMP_APP" --branch-name "$AMP_BRANCH" --job-id "$want" | jq -c '.job.summary // empty')" || return 1
  fi
  printf '%s' "$pick" | jq -c "$AMP_JQ"' select((.commitId // "HEAD") != "HEAD") | {id:.jobId, sha:.commitId, createdAt:((.startTime // .commitTime) | amp_t)}'
}

amplify_rollback() {
  local p="$1" target="${2:-}" jobs pick
  amp_resolve "$p"
  jobs="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 50)" || exit 1
  if [ -z "$target" ]; then pick="$(echo "$jobs" | jq -c "$AMP_RB_PICK")"
  else # A job id first: job ids are decimal, and digits are hex too, so "5" would match a commit starting with 5.
    pick="$(echo "$jobs" | jq -c --arg t "$target" '([.[] | select(.jobId == $t)][0]
      // (if ($t | test("^[0-9a-fA-F]{7,40}$")) then [.[] | select((.commitId // "") | startswith($t))][0] else null end)) // empty')"; fi
  # Digits only and not among the 50: ask for a job of that number before taking it for a commit.
  if [ -z "$pick" ] && [[ "$target" =~ ^[0-9]{7,40}$ ]]; then
    local jout; jout="$(mktemp)"
    if pick="$( (amp_aws amplify get-job --app-id "$AMP_APP" --branch-name "$AMP_BRANCH" --job-id "$target") 2>"$jout" | jq -c '.job.summary // empty')"; then :
    elif grep -q NotFoundException "$jout"; then pick=""
    else cat "$jout" >&2; rm -f "$jout"; die "Amplify: could not check whether $target is a build of $p; nothing was started"; fi
    rm -f "$jout"
  fi
  if [ -z "$pick" ]; then
    [ -n "$target" ] && [[ "$target" =~ ^[0-9a-fA-F]{7,40}$ ]] && pick="{\"commitId\":\"$target\"}"
    [ -n "$pick" ] || die "Amplify: ${target:+no build $target of $p, and }no earlier good commit of $p to go back to"
  fi
  local sha msg
  sha="$(echo "$pick" | jq -r '.commitId // empty')"
  [ -n "$sha" ] && [ "$sha" != HEAD ] || die "Amplify: build ${target:-?} of $p has no commit to rebuild"
  msg="$(echo "$pick" | jq -r '.commitMessage // "" | split("\n")[0]')"
  echo "Amplify: rebuilding $p at ${sha:0:7}${msg:+ ($msg)}" >&2
  amplify_deploy_json "$AMP_APP/$AMP_BRANCH" --sha "$sha" --message "Rollback to ${sha:0:7}${msg:+: $msg}"
}

# amplify_logs <project> [lines] [<job id>]: every step's log (logUrl, a short-lived S3 link that
# is never printed), each line prefixed with its step, the last <lines> of them.
amplify_logs() {
  local p="$1" n="${2:-200}" id="${3:-}" job step url out
  case "$n" in ''|*[!0-9]*) die "Amplify: the line count must be a number, not \"$n\"" ;; esac
  amp_resolve "$p"
  [ -n "$id" ] || id="$(amp_jobs "$AMP_APP" "$AMP_BRANCH" 1 | jq -r '.[0].jobId // empty')" || exit 1
  [ -n "$id" ] || die "Amplify: $p has no builds yet"
  job="$(amp_aws amplify get-job --app-id "$AMP_APP" --branch-name "$AMP_BRANCH" --job-id "$id")" || exit 1
  # Only the end of each step's log is read (DEPLOYS_AMPLIFY_LOG_BYTES, default 256 KB): a big
  # build log is not loaded whole to show its last lines. A cut-off first line is left out.
  local cap="${DEPLOYS_AMPLIFY_LOG_BYTES:-262144}" hdr; hdr="$(mktemp)"
  {
    while IFS=$'\t' read -r step url; do
      [ -n "$url" ] || continue
      : > "$hdr"
      # An empty log answers a range with 416: asked once more without one.
      # The signed URL goes to curl on stdin, not into the process list; https only.
      if out="$(curl_url_cfg "$url" | curl -K - -sSf --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 -H "Range: bytes=-$cap" -D "$hdr" 2>/dev/null)" \
        || { : > "$hdr"; out="$(curl_url_cfg "$url" | curl -K - -sSf --proto "=https" --proto-redir "=https" --connect-timeout 10 --max-time 60 2>/dev/null)"; }; then
        if tr -d '\r' < "$hdr" | grep -qiE '^content-range: bytes [1-9][0-9]*-'; then out="$(printf '%s\n' "$out" | sed '1d')"; fi
        printf '%s\n' "$out" | awk -v s="$step" '{print s "  " $0}'
      else
        echo "$step  (log could not be read; the link may have expired: run logs again)"
      fi
    done < <(echo "$job" | jq -r '.job.steps[]? | [(.stepName // "STEP"), (.logUrl // "")] | @tsv')
  } | tail -n "$n"
  rm -f "$hdr"
}

# amp_domain_of <branch>: its custom domain, else <branch>.<default domain>. After amp_resolve.
amp_domain_of() {
  local assoc
  assoc="$( (amp_aws amplify list-domain-associations --app-id "$AMP_APP" | jq -c '.domainAssociations // []') 2>/dev/null)" || assoc=""
  if ! printf '%s' "$assoc" | jq -e 'type == "array"' >/dev/null 2>&1; then
    assoc="[]"; echo "Warning: the custom domains of $AMP_APP could not be read; the address may be the default one" >&2
  fi
  echo "$AMP_APPJSON" | jq -r --arg b "$1" --argjson a "${assoc:-[]}" "$AMP_JQ"' amp_domain($b; $a) // empty'
}

# amplify_url <project> [--dashboard]
amplify_url() {
  local d
  amp_resolve "$1"
  if [ "${2:-}" = --dashboard ]; then echo "$AMP_APPJSON" | jq -r --arg b "$AMP_BRANCH" "$AMP_JQ"' amp_dash($b)'; return; fi
  d="$(amp_domain_of "$AMP_BRANCH")"
  [ -n "$d" ] || die "Amplify: $1 has no domain yet"
  echo "https://$d"
}

# The name of an AWS CLI profile from stdin ("default" for the default chain), tried first, kept in
# the keychain only when it works. AWS keys themselves stay with the CLI.
amplify_set_key() {
  local prof who
  IFS= read -r prof || true
  prof="$(printf '%s' "$prof" | tr -d '[:space:]')"
  [ -n "$prof" ] || die "Pipe in an AWS CLI profile name: echo my-profile | deploys amplify set-key (or \"default\")"
  [[ "$prof" =~ ^[A-Za-z0-9._@+=,-]+$ ]] || die "That does not look like a profile name. AWS keys go into aws configure, not here"
  [[ "$prof" =~ ^(AKIA|ASIA)[A-Z0-9]{12,}$ ]] && die "That is an access key, not a profile name. Run aws configure --profile <name>, then set-key <name>"
  local ans
  # shellcheck disable=SC2034  # read by die, in the subshell (no colour codes in the message)
  ans="$( (RED=""; PLAIN=""; DEPLOYS_AMPLIFY_PROFILE="$prof" amp_aws sts get-caller-identity) 2>&1)" || true
  who="$(printf '%s' "$ans" | jq -r '.Arn // empty' 2>/dev/null)" || who=""
  [ -n "$who" ] || die "The aws CLI could not sign in with profile $prof; nothing was saved ($(printf '%s' "$ans" | sed 's/^Error: //' | tr '\n' ' ' | cut -c1-300))"
  printf 'add-generic-password -U -a %s -s %s -w "%s"\n' "$USER" "$AMPLIFY_KEYCHAIN" "$prof" | security -i >/dev/null \
    || die "The profile works, but could not be saved in the keychain"
  echo "Amplify: profile $prof saved and working ($who)."
}

amplify_doctor() {
  local cli=false ver="" src prof region="" arn="" valid=false e err=""
  if command -v aws >/dev/null 2>&1; then
    cli=true; ver="$(aws --version 2>&1 | head -n 1 | awk '{print $1}')"
    src="$(amp_profile_source)"; prof="$(amp_profile)"
    region="$(amp_regions 2>/dev/null | paste -sd, -)"
    [ -n "$region" ] || region="${AWS_REGION:-$(aws configure get region ${prof:+--profile "$prof"} 2>/dev/null)}" || region=""
    e="$(mktemp)"
    arn="$( (amp_aws sts get-caller-identity | jq -r '.Arn // empty') 2>"$e")" && [ -n "$arn" ] && valid=true
    # No answer is not a refused sign-in (creds reads .error).
    ! grep -q '(no answer' "$e" || err="AWS: no answer (network or timeout)"
    rm -f "$e"
  else src="$(amp_profile_source)"; prof="$(amp_profile)"; fi
  jq -nc --argjson cli "$cli" --arg ver "$ver" --arg src "$src" --arg prof "$prof" --arg region "$region" \
    --arg arn "$arn" --arg err "$err" --argjson valid "$valid" --argjson ready "$(amplify_ready && echo true || echo false)" '
    {provider:"amplify", cli:$cli, cliVersion:(if $ver == "" then null else $ver end),
     profile:(if $prof == "" then null else $prof end), profileSource:$src,
     region:(if $region == "" then null else $region end), identity:(if $arn == "" then null else $arn end),
     credentialsValid:$valid, enabled:$ready, error:(if $err == "" then null else $err end),
     # FEA-078: the aws CLI shows neither; an SSO session end would need the credentials read out.
     expiresAt:null, rateLimit:null,
     note:(if $cli | not then "install the aws CLI: brew install awscli"
           elif $valid | not then "the aws CLI cannot sign in: aws configure / aws sso login, then deploys amplify set-key <profile>"
           elif $region == "" then "no region: set AWS_REGION or a region in the profile"
           elif $ready | not then "works, but not turned on: echo <profile> | deploys amplify set-key, or DEPLOYS_AMPLIFY_PROFILE"
           else "ready" end)}'
}

# ---------- commands ----------

amplify_cmd() {
  local c="${1:-}"; shift || true
  case "$c" in
    meta) amplify_meta ;;
    json|list) amplify_json ;;
    has) amplify_has "${1:?project}" ;;
    off|autodeploy-off) amplify_off "${1:?project}" "${2:-}" ;;
    on|autodeploy-on) amplify_on "${1:?project}" ;;
    deploy-json|deploy) amplify_deploy_json "${1:?project}" "${@:2}" ;;
    status) amplify_status_json "${1:?project}" "${2:-}" ;;
    latest) amplify_latest_json "${1:?project}" ;;
    cancel) amplify_cancel "${1:?project}" "${2:-}" ;;
    rollback) amplify_rollback "${1:?project}" "${2:-}" ;;
    logs) amplify_logs "${1:?project}" "${2:-60}" "${3:-}" ;;
    url|open) amplify_url "${1:?project}" "${2:-}" ;;
    set-key) amplify_set_key ;;
    doctor) amplify_doctor ;;
    ready) amplify_ready ;;
    *) die "Usage: deploys amplify meta|list|has|off [--all]|on|deploy|deploy-json|status|latest|cancel|rollback|logs|url|set-key|doctor" ;;
  esac
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  set -euo pipefail
  amplify_cmd "$@"
fi
