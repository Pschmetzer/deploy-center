# shellcheck shell=bash
# lib/guard.sh — auto-deploy back on, allowances (`deploys allow`) and the guard (`deploys guard`).
# Part of deploys, sourced where this code stood: it uses die, CONFIG_DIR, atomic_write and the other helpers of the script.

# ---------- Auto-deploy back on, allowances, and the guard ----------
# Auto-deploy can be turned on again, for good or for a few hours (an allowance). The guard
# (`deploys guard`, a launchd job every 30 minutes) turns it off wherever it is on without an
# allowance that still runs. See docs/GUARD.md.

# vercel_on_one and render_on_one (auto-deploy back on) are in providers/vercel.sh and render.sh.

ALLOW_FILE="$CONFIG_DIR/autodeploy-allow.json"
ALLOW_FOREVER=9999999999   # the expiry of an allowance that never ends (shown as "until revoked")
# One-time allowances ("once"): {"vercel:web": <epoch it was given>}. The allowance itself sits in ALLOW_FILE with a
# 24-hour safety expiry; it ends as soon as a build of the project started after that moment (once_spent).
ONCE_FILE="$CONFIG_DIR/autodeploy-once.json"
ONCE_SAFETY_HOURS=24
GUARD_STATE="$CONFIG_DIR/guard.json"
GUARD_LABEL="app.deploycenter.guard"
GUARD_HISTORY="$CONFIG_DIR/guard-history.json"; : "$GUARD_HISTORY"   # lib/guardreport.sh: every time the guard switched auto-deploy off (a real run), 90 days

# {"vercel:web": <expiry epoch>, "render:*": …, "*": …}. A broken file counts as "no allowance".
allow_read() {
  if [ -s "$ALLOW_FILE" ] && jq -e 'type == "object"' "$ALLOW_FILE" >/dev/null 2>&1; then cat "$ALLOW_FILE"; else echo '{}'; fi
}
# A damaged allow file reads as "nothing is allowed" (the guard switches off), but it is never written over.
allow_write() {
  if [ -s "$ALLOW_FILE" ] && ! jq -e 'type == "object"' "$ALLOW_FILE" >/dev/null 2>&1; then
    cat >/dev/null; echo "Error: $ALLOW_FILE is damaged (no JSON object): fix it or move it away; it was not changed." >&2; return 1
  fi
  atomic_write "$ALLOW_FILE"
}
# allow_covers <platform> <name> [now]: an allowance for the project, its platform, or everything is still running.
allow_covers() {
  allow_read | jq -e --arg k "$1:$2" --arg pk "$1:*" --argjson t "${3:-$(date +%s)}" \
    '[.[$k], .[$pk], .["*"]] | map(select(. != null and . > $t)) | length > 0' >/dev/null
}
# The one-time allowances still on file ({key: since}); a missing or broken file is "none".
once_read() {
  if [ -s "$ONCE_FILE" ] && jq -e 'type == "object"' "$ONCE_FILE" >/dev/null 2>&1; then cat "$ONCE_FILE"; else echo '{}'; fi
}
# The running allowances for people and the app: [{platform, project, expiresAt, once}], "all"/"*" for wildcards.
allow_list() {
  allow_read | jq --argjson t "$(date +%s)" --argjson o "$(once_read)" '[to_entries[] | select(.value > $t)
    | (if .key == "*" then {platform:"all", project:"*"} else {platform:(.key | split(":")[0]), project:(.key | split(":")[1:] | join(":"))} end)
      + {expiresAt:.value, once:($o[.key] != null)}] | sort_by(.expiresAt)'
}

# One lock for every switch of auto-deploy (allow, revoke, guard): waited for, never stolen while
# fresh. A holder that died is taken over after 5 minutes.
ad_lock() {
  local d="$CONFIG_DIR/locks/autodeploy" i=0; mkdir -p "$CONFIG_DIR/locks"
  while [ "$i" -lt 30 ]; do
    lock_clear_stale "$d" 300
    # mkdir alone is not enough (Rust coreutils can answer two at once with success, see file_lock): the
    # owner file is made by the shell with O_EXCL, so only one of them holds it.
    mkdir "$d" 2>/dev/null && ( set -C; echo "$$" > "$d/owner" ) 2>/dev/null && return 0
    i=$((i + 1)); sleep 1
  done
  echo "Another auto-deploy change is running (lock $d)" >&2; return 1
}
ad_unlock() { local d="$CONFIG_DIR/locks/autodeploy"; case "$(cat "$d/owner" 2>/dev/null || true)" in "$$"|"") rm -f "$d/owner"; rmdir "$d" 2>/dev/null || true ;; esac; return 0; }   # only its own lock (or one without an owner, from an older version)

# Seams the tests replace: what each platform has ([{name, id, auto}]) and the switches.
ad_list_vercel() { vercel_projects | jq '[.[] | {name, id:.name, auto:(.link != null)}]'; }
ad_list_render() { render_services | jq '[.[] | {name, id, auto:('"$(render_auto)"' != "off")}]'; }
# Every other provider with caps.off: its contract list (`auto` in <p>_json) and its own switches.
ad_list_any() { ( "${1}_json" ) | jq '[.[] | {name, id:(.id // .name), auto:(.auto == true)}]'; }
ad_list() { if declare -F "ad_list_$1" >/dev/null; then "ad_list_$1"; else ad_list_any "$1"; fi; }
# Whether auto-deploy of <p> can be switched on again from here (Netlify has no such switch).
# Netlify's _on only takes the build hook away: its ignore rule in netlify.toml still skips every push.
ad_can_on() { case "$1" in vercel|render) return 0 ;; netlify) return 1 ;; esac; declare -F "${1}_on" >/dev/null; }
# ad_build_since <platform> <name> <id> <epoch>: succeeds when a build of the project started after that moment.
# A seam the tests replace. Only Vercel and Render are read; for any other platform it fails (a one-time allowance is refused there).
ad_build_since() {
  case "$1" in
    vercel) vercel_call "/v6/deployments?app=$(vuri "$2")&since=$(( $4 * 1000 + 1 ))&limit=1" 2>/dev/null \
              | jq -e '(.deployments | type) == "array" and (.deployments | length) > 0' >/dev/null ;;
    render) render_call GET "/services/$3/deploys?limit=5" 2>/dev/null \
              | jq -e --argjson s "$4" '[.[]? | (.deploy // .) | .createdAt | sub("\\.[0-9]+";"") | sub("Z$";"") + "Z" | (try fromdateiso8601 catch 0) | select(. > $s)] | length > 0' >/dev/null ;;
    *) return 1 ;;
  esac
}
# once_spent [<dry>]: ends every one-time allowance whose project started a build since it was given. A project that
# cannot be read keeps its allowance (the 24-hour expiry ends it at the latest). Sets ONCE_ENDED (the keys). Under the lock.
ONCE_ENDED=""
once_spent() {
  local key since plat name id ended=""
  while IFS=$'\t' read -r key since; do
    [ -n "$key" ] || continue
    plat="${key%%:*}"; name="${key#*:}"; id="$name"
    [ "$plat" = render ] && { id="$( (render_id_of "$name") 2>/dev/null)" || continue; }
    ad_build_since "$plat" "$name" "$id" "$since" && ended="$ended $key"
  done < <(once_read | jq -r 'to_entries[] | "\(.key)\t\(.value)"')
  ONCE_ENDED="${ended# }"
  [ -n "$ONCE_ENDED" ] && [ -z "${1:-}" ] || return 0
  ad_lock || return 0
  for key in $ONCE_ENDED; do
    allow_read | jq --arg k "$key" 'del(.[$k])' | allow_write || true
    once_read | jq --arg k "$key" 'del(.[$k])' | atomic_write "$ONCE_FILE" || true
  done
  ad_unlock
}
# Read back after every switch: an answer that cannot be read is not "turned off" (it used to count as off).
ad_verify_off() {  # <platform> <name> <id>
  local lst; lst="$(ad_list "$1" 2>/dev/null)" || die "$(meta_str "$1" label): could not read back whether auto-deploy of $2 is off"
  # Read back: a provider that needs one more step by hand (Netlify: a line in netlify.toml)
  # answers 0 with auto-deploy still on. That is not "turned off".
  if [ "$(jq -r --arg i "$3" --arg n "$2" '[.[] | select(.id == $i or .name == $n)][0].auto // false' <<<"$lst" 2>/dev/null || echo unreadable)" != false ]; then
    die "$(meta_str "$1" label): auto-deploy of $2 is still on, or could not be read back (see the step above)"
  fi
}
ad_off() {
  case "$1" in
    vercel) vercel_off_one "$2"; ad_verify_off "$1" "$2" "$2" ;;
    render) render_off_one "$3" "$2"; ad_verify_off "$1" "$2" "$3" ;;
    *) "${1}_off" "$3"; ad_verify_off "$1" "$2" "$3" ;;
  esac
}
ad_on() {
  case "$1" in
    vercel) vercel_on_one "$2" ;;
    render) render_on_one "$3" "$2" ;;
    *) ad_can_on "$1" || die "$(meta_str "$1" label) cannot turn auto-deploy on again from here"; "${1}_on" "$3" ;;
  esac
}
# Which platforms this Mac can read: a Vercel login (or remembered projects), a Render key, and
# every other provider that can turn auto-deploy off (caps.off), switched on and set up.
ad_platforms() {
  # Only the providers that are switched on (deploys providers) and set up.
  local p
  for p in $(enabled_providers); do
    case "$p" in vercel|render) ;; *) meta_flag "$p" off || continue ;; esac
    provider_on "$p" && echo "$p"
  done
  return 0
}

# guard_run <dry> [<platform>|all] [<name>|*]: auto-deploy off wherever it is on and not allowed.
# Sets GUARD_ACTIONS (JSON). Returns 1 when a platform could not be read or a switch failed.
GUARD_ACTIONS='[]'
# guard_why <platform> <name>: why it is switched off: an allowance that ended since the last run (GUARD_EXPIRED: its keys), or auto-deploy turned on again.
GUARD_EXPIRED=""
guard_why() { case " $GUARD_EXPIRED " in *" $1:$2 "*|*" $1:* "*|*" * "*) echo "its allowance ended" ;; *) echo "auto-deploy was on and no allowance covers it" ;; esac; }
guard_run() {
  local dry="$1" sp="${2:-all}" sn="${3:-*}" now rc=0 plat list name id err out
  now="$(date +%s)"; GUARD_ACTIONS='[]'; GUARD_NOW="$now"; : "$GUARD_ACTIONS" "$GUARD_NOW"   # read by guard_act (lib/guardreport.sh)
  guard_not_offable
  GUARD_EXPIRED="$(allow_read | jq -r --argjson t "$now" '[to_entries[] | select(.value <= $t and .value > ($t - 86400)) | .key] | join(" ")')"
  # A one-time allowance whose build has started is over (not in a dry run, which changes nothing).
  once_spent "$dry"
  # Expired allowances go first, under the lock.
  if [ -z "$dry" ] && ad_lock; then
    allow_read | jq --argjson t "$now" 'with_entries(select(.value > $t))' | allow_write || true; ad_unlock
  fi
  for plat in $(ad_platforms); do
    [ "$sp" = all ] || [ "$sp" = "$plat" ] || continue
    err="$(mktemp)"
    trap_fn exit_rm "$err"
    # One platform that cannot be read is an error, never "nothing is on"; the other still runs.
    if ! list="$(ad_list "$plat" 2>"$err")" || ! echo "$list" | jq -e 'type == "array"' >/dev/null 2>&1; then
      out="$(grep -v '^[[:space:]]*$' "$err" | tail -n 1 | sed 's/^Error: //' | cut -c1-300)"; rm -f "$err"
      echo "guard: could not read $plat${out:+: $out}" >&2; guard_act "$plat" "" error "${out:-could not read}"; rc=1; continue
    fi
    rm -f "$err"
    while IFS=$'\t' read -r name id; do
      [ -n "$name" ] || continue
      [ "$sn" = "*" ] || [ "$sn" = "$name" ] || continue
      allow_covers "$plat" "$name" "$now" && continue
      if [ -n "$dry" ]; then echo "guard (dry run): would turn off auto-deploy of $plat $name"; guard_act "$plat" "$name" wouldOff "" "$(guard_why "$plat" "$name")"; continue; fi
      ad_lock || { guard_act "$plat" "$name" failed "lock busy"; rc=1; continue; }
      # Read again under the lock: an allowance given a moment ago wins.
      if allow_covers "$plat" "$name"; then ad_unlock; continue; fi
      # In a subshell: the switches end in `die` (exit), which must not end the whole run.
      if out="$( (ad_off "$plat" "$name" "$id" </dev/null) 2>&1 )"; then
        echo "guard: $out"; guard_act "$plat" "$name" off "" "$(guard_why "$plat" "$name")"
      else
        out="$(echo "$out" | grep -v '^[[:space:]]*$' | tail -n 1 | sed 's/^Error: //' | cut -c1-300)"
        echo "guard: could not turn off $plat $name: $out" >&2; guard_act "$plat" "$name" failed "$out"; rc=1
      fi
      ad_unlock
    done < <(echo "$list" | jq -r '.[] | select(.auto) | "\(.name)\t\(.id // .name)"')
  done
  return "$rc"
}

# A state file that is there but unreadable may have held firstRunPending: the next run changes nothing then, too.
guard_state() {
  if [ ! -s "$GUARD_STATE" ]; then echo '{}'
  elif jq -e 'type == "object"' "$GUARD_STATE" >/dev/null 2>&1; then cat "$GUARD_STATE"
  else echo '{"firstRunPending":true}'; fi
}
guard_save() { atomic_write "$GUARD_STATE"; }
# On means loaded, as for autofix: a job file launchd dropped is not "on".
guard_scheduled() { [ -f "$(job_plist "$GUARD_LABEL")" ] && launchctl print "gui/$(id -u)/$GUARD_LABEL" >/dev/null 2>&1; }
# The job file is there but launchd lost it: load it again (the person turned the guard on).
guard_reload() {
  [ -f "$(job_plist "$GUARD_LABEL")" ] && ! guard_scheduled || return 0
  launchctl bootstrap "gui/$(id -u)" "$(job_plist "$GUARD_LABEL")" >/dev/null 2>&1 && echo "guard: the schedule was not loaded; loaded it again." >&2 || true
}
guard_schedule_on() {  # [minutes]: 10, 15, 30 or 60; without it the job keeps the interval it has (else 30)
  job_on "$GUARD_LABEL" "$(( ${1:-$(guard_every)} * 60 ))" DeployCenter-guard guard
  # The first run after turning it on only says what it would do.
  guard_state | jq '.firstRunPending = true' | guard_save
}
guard_schedule_off() { job_off "$GUARD_LABEL"; }

# allow/revoke take <platform|all> <project>|--all. Prints "<key>\t<platform or all>\t<name or *>".
ad_scope() {
  local plat="$1" target="$2"
  # Every platform that can turn auto-deploy off (caps.off) can have an allowance.
  ad_platform_ok() { case "$1" in vercel|render) return 0 ;; esac; is_provider "$1" && meta_flag "$1" off; }
  [ "$plat" = all ] || ad_platform_ok "$plat" || die "Platform must be all or one that can turn auto-deploy off: $(for p in "${PROVIDERS[@]}"; do ad_platform_ok "$p" && printf '%s ' "$p"; done | sed 's/ $//; s/ /, /g')"
  [ -n "$target" ] || die "Give a project name or --all"
  if [ "$target" = --all ]; then
    if [ "$plat" = all ]; then printf '*\tall\t*\n'; else printf '%s:*\t%s\t*\n' "$plat" "$plat"; fi
  else
    if [ "$plat" = all ]; then
      plat="$(lookup "$target")" || exit 1; plat="${plat%%$'\t'*}"
      ad_platform_ok "$plat" || die "$(meta_str "$plat" label) cannot turn auto-deploy off, so $target needs no allowance"
    fi
    printf '%s:%s\t%s\t%s\n' "$plat" "$target" "$plat" "$target"
  fi
}

# allow_main <vercel|render|all> <project>|--all <hours>
allow_main() {
  local scope key plat name hours until bad=0 skipped=0 list p id
  hours="${3:-}"
  # "forever": a standing exception for a project that is cheap enough to build on every push; revoke ends it.
  local once=0
  if [ "$hours" = forever ]; then hours=0
  elif [ "$hours" = once ]; then
    # "once": auto-deploy for exactly one build of one project. It ends when that build started (see once_spent).
    once=1; hours="$ONCE_SAFETY_HOURS"
    case "${1:-}:${2:-}" in all:*|*:--all|*:) die "A one-time allowance is for one project: allow <vercel|render> <project> once";; esac
    case "${1:-}" in vercel|render) ;; *) die "A one-time allowance needs a platform whose builds can be read (vercel or render)";; esac
  else
    case "$hours" in ''|*[!0-9]*) die "Hours must be a whole number (1 to 168) or forever";; esac
    hours="$((10#$hours))"
    [ "$hours" -ge 1 ] && [ "$hours" -le 168 ] || die "Hours must be between 1 and 168 (or forever)"
  fi
  scope="$(ad_scope "$1" "${2:-}")" || exit 1
  IFS=$'\t' read -r key plat name <<< "$scope"
  # Netlify cannot switch auto-deploy on again from here: no allowance that would do nothing.
  [ "$plat" = all ] || ad_can_on "$plat" || die "$(meta_str "$plat" label) cannot turn auto-deploy on again from here (do it in its dashboard); nothing changed"
  if [ "$hours" = 0 ]; then until="$ALLOW_FOREVER"; else until=$(( $(date +%s) + hours * 3600 )); fi
  # Written before switching on: a guard run in between must already see it.
  ad_lock || die "Could not take the auto-deploy lock; nothing changed"
  local before; before="$(allow_read | jq -c --arg k "$key" '.[$k] // null')"
  local oncebefore; oncebefore="$(once_read | jq -c --arg k "$key" '.[$k] // null')"
  allow_read | jq --arg k "$key" --argjson u "$until" '.[$k] = $u' | allow_write || { ad_unlock; exit 1; }
  # A new allowance for the same project replaces an older one-time mark (a plain allowance is not "once").
  if [ "$once" = 1 ]; then once_read | jq --arg k "$key" --argjson s "$(date +%s)" '.[$k] = $s' | atomic_write "$ONCE_FILE"
  elif [ "$oncebefore" != null ]; then once_read | jq --arg k "$key" 'del(.[$k])' | atomic_write "$ONCE_FILE"; fi
  ad_unlock
  if [ "$name" != "*" ]; then
    id="$name"
    case "$plat" in
      vercel) ;;
      render) id="$( (render_id_of "$name") )" || bad=1 ;;
      *) id="$( ("${plat}_has" "$name") 2>/dev/null)" && [ -n "$id" ] || bad=1 ;;
    esac
    if [ "$bad" = 0 ] && ( ad_on "$plat" "$name" "$id" ); then :; else
      ad_lock && { allow_read | jq --arg k "$key" --argjson b "${before:-null}" 'if $b == null then del(.[$k]) else .[$k] = $b end' | allow_write || true; ad_unlock; }
      ad_lock && { once_read | jq --arg k "$key" --argjson b "${oncebefore:-null}" 'if $b == null then del(.[$k]) else .[$k] = $b end' | atomic_write "$ONCE_FILE" || true; ad_unlock; }
      die "Auto-deploy of $plat $name was not turned on; the allowance is withdrawn"
    fi
  else
    for p in $(ad_platforms); do
      [ "$plat" = all ] || [ "$plat" = "$p" ] || continue
      ad_can_on "$p" || { echo "$(meta_str "$p" label) left as it is: it cannot turn auto-deploy on again from here."; continue; }
      list="$(ad_list "$p")" || { echo "Could not read $p" >&2; bad=$((bad + 1)); continue; }
      while IFS=$'\t' read -r name id; do
        [ -n "$name" ] || continue
        if [ "$p" = vercel ] && ! jq -e --arg n "$name" '.[$n].repo != null' "$REPOS" >/dev/null 2>&1; then
          skipped=$((skipped + 1)); continue
        fi
        ( ad_on "$p" "$name" "$id" </dev/null ) || bad=$((bad + 1))
      done < <(echo "$list" | jq -r '.[] | select(.auto | not) | "\(.name)\t\(.id // .name)"')
    done
    [ "$skipped" = 0 ] || echo "$skipped Vercel project$([ "$skipped" = 1 ] || echo s) left manual: their repo is not known (deploys vercel map)."
  fi
  if [ "$once" = 1 ]; then
    echo "Auto-deploy allowed for $key for exactly one build: it ends when a build starts (at the latest after $ONCE_SAFETY_HOURS hours)."
  elif [ "$until" = "$ALLOW_FOREVER" ]; then
    echo "Auto-deploy allowed for $( [ "$key" = "*" ] && echo everything || echo "$key") until revoked."
  else
    echo "Auto-deploy allowed for $( [ "$key" = "*" ] && echo everything || echo "$key") until $(date -u -r "$until" '+%Y-%m-%d %H:%M UTC' 2>/dev/null || date -u -d "@$until" '+%Y-%m-%d %H:%M UTC')."
  fi
  ! declare -F event_add >/dev/null || event_add "$plat" "$name" allow "Auto-deploy allowed $(if [ "$once" = 1 ]; then echo "for one build"; elif [ "$until" = "$ALLOW_FOREVER" ]; then echo "until revoked"; else echo "for $hours h"; fi)$([ "$bad" = 0 ] || echo " ($bad could not be switched on)")"
  echo "Every push (and every merged fix PR) now builds and costs money. Undo: deploys autodeploy revoke $1 ${2}"
  [ "$bad" = 0 ] || die "$bad could not be turned on (see above)"
}
