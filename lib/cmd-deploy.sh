# shellcheck shell=bash
# lib/cmd-deploy.sh — `deploys deploy <project>|<group>`: one project, or a group in its order.
# Sourced by deploys only for this command; it gets the arguments of the command line.

# What `deploy` does on a host (<p>_meta deployMeans), said in --dry-run when it is not a new build.
deploy_means_note() {
  case "$1" in
    rebuild) echo " (rebuilds what is already defined there; your newest commit may not be in it)" ;;
    restart) echo " (restarts only: nothing is built, your newest commit does not go live)" ;;
    release) echo " (releases an existing version: nothing is built)" ;;
  esac
}

cmd_deploy() {
    # deploy <project>|<group> [--preview] [--sha <commit>] [--wait] [--force "reason"]
    # One project on whichever platform it is on, or a group from deploy-center.json in its order:
    # each member waits until the one before it is live, and a failure stops the rest.
    name="$2"; shift 2; pv=""; sha=""; wait_=""; vfy=""; force=""; dry=""; wto=""; ref=""; yes=""; unset DEPLOYS_VERCEL_ENV
    # --force "reason" was already taken out of the arguments at the top (it also opens a closed
    # window) and checked there: it is never among the arguments here.
    # shellcheck disable=SC2154  # set by the caller (deploys)
    [ "$forced" = 1 ] && force="$(printf '%s' "$force_reason" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
    while [ $# -gt 0 ]; do
      case "$1" in
        --preview) pv=1;; --wait) wait_=1;; --verify) vfy=1; wait_=1;; --dry-run|-n) dry=1;; --yes) yes=1 ;;  # --yes: the go-ahead (docs/SAFE-DEPLOY.md)
        --env) env_word_ok "${2:-}"; pv=1; export DEPLOYS_VERCEL_ENV="$2"; shift ;;   # a custom environment (staging), never production
        --ref) [ -n "${2:-}" ] || die_usage "--ref takes a branch name"; safe_ref "$2"; ref="$2"; shift ;;
        --timeout) [ $# -ge 2 ] || die_usage "--timeout takes a time like 30m: deploys deploy <project> --wait --timeout 30m"
          case "$2" in -*) die_usage "--timeout takes a time like 30m, not \"$2\": deploys deploy <project> --wait --timeout 30m";; esac
          wto="$2"; shift ;;
        --sha) [ -n "${2:-}" ] || die "Usage: deploys deploy <project> --sha <commit>"; sha="$2"; shift
          case "$sha" in *[!0-9a-fA-F]*|"") die_usage "--sha takes a commit id (7 to 40 hex digits), not \"$sha\"";; esac
          [ "${#sha}" -ge 7 ] && [ "${#sha}" -le 40 ] || die_usage "--sha takes a commit id (7 to 40 hex digits), not \"$sha\"";;
        *) die "Unknown option $1. Usage: deploys deploy <project>|<group> [--preview | --env <name>] [--sha <commit> | --ref <branch>] [--wait [--timeout 30m]] [--verify] [--dry-run] [--force \"reason\"]";;
      esac; shift
    done
    # Checked before anything starts: a wrong time used to fail in watch, after the build was paid for.
    [ -z "$wto" ] || duration_s "$wto" >/dev/null || die_usage "--timeout takes a time: 90s, 30m or 2h, not \"$wto\". Nothing was started."
    [ -z "$wto" ] || [ -n "$wait_" ] || echo "Note: --timeout only counts with --wait; ignored." >&2
    [ -z "$sha" ] || [ -z "$ref" ] || die_usage "--sha or --ref, not both. Nothing was started."
    [ -z "$vfy" ] || [ -z "$pv" ] || die_usage "--verify asks the production site; it does not go with --preview or --env. Nothing was started."
    [ -n "$dry" ] || confirm_live "$(go_question deploy "$name")" "$yes" "deploys deploy $name" || exit 1
    # "group:<name>" is always the group. A bare name that is a group and a project as well is
    # refused: the group used to win, and the project could not be deployed alone any more.
    gname="$name"; isgroup=""; case "$name" in group:*) gname="${name#group:}"; isgroup=1 ;; esac
    members=""; team_on && members="$(team_group "$gname" 2>/dev/null || true)"
    [ -z "$isgroup" ] || [ -n "$members" ] || die "No group named \"$gname\" in the shared config"
    if [ -n "$members" ] && [ -z "$isgroup" ] && ( lookup "$name" ) >/dev/null 2>&1; then
      die "\"$name\" is a group and a project. Say which: deploys deploy group:$name, or deploys deploy $(lookup "$name" | cut -f1):$name"
    fi
    name="$gname"
    gopts='{}'; [ -z "$members" ] || gopts="$(team_effective 2>/dev/null | jq -c --arg g "$name" '.groups[$g].value | if type == "object" then {checks:(.checks == true), stopOnFail:(.stopOnFail == true)} else {} end' 2>/dev/null)" || gopts='{}'
    [ -n "$gopts" ] || gopts='{}'
    if [ -n "$members" ]; then
      [ -z "$sha" ] || die "--sha is for one project, and $name is a group: $(echo "$members" | paste -sd ' ' -)"
      # With --json, stdout is only the JSON lines: the words go to stderr.
      # shellcheck disable=SC2154  # set by the caller (deploys)
      if [ "$json" = 1 ]; then echo "Group $name: $(echo "$members" | paste -sd ' ' -)" >&2
      else echo "Group $name: $(echo "$members" | paste -sd ' ' -)"; fi
    else members="$name"; fi
    count="$(echo "$members" | grep -c .)"; i=0
    # Production starts wait for the deploy window, as `<p> deploy` and deploy-changed do. Asked once
    # for the whole group, before anything starts: a window must not stop a group halfway.
    # No globbing: a member named "*" must not expand to the files of the current folder.
    ! declare -F memo_hint >/dev/null || { set -f; memo_hint $members; set +f; }   # the sticky note of deploys memo, as a hint only (lib/x-memo.sh)
    if [ -z "$pv" ] && [ -z "$dry" ]; then set -f; freeze_check $members; set +f; fi
    # --json: one project is one object (as always); a group is one array of the starts, also when
    # it stops halfway (what started is in it). A watch in between talks on stderr then.
    GROUP_STARTS='[]'
    for p in $members; do
      i=$((i + 1))
      # Whichever provider has it (lookup: p:name, the names read, then each provider asked).
      r="$(lookup "$p")" || group_stop "$p" "$count"
      plat="${r%%$'\t'*}"; pid="${r#*$'\t'}"; label="$(meta_str "$plat" label)"
      frozen_for "$p"
      [ -z "${DEPLOYS_VERCEL_ENV:-}" ] || [ "$plat" = vercel ] || die "--env is for Vercel's custom environments; $p is on $label. Nothing was started."
      [ "$count" = 1 ] || sha=""   # the commit pinned for one member is not the next one's
      [ -z "$pv" ] || need_cap "$plat" preview "deploy a preview ($p)"
      if [ -n "$ref" ]; then
        [ "$count" = 1 ] || die "--ref is for one project, not a group"
        need_cap "$plat" sha "deploy a branch ($p)"
        sha="$(ref_sha "$plat" "${p#*:}" "$pid" "$ref")" || exit 1
        export DEPLOYS_REF="$ref"
      fi
      # shellcheck disable=SC2034  # read by hook_run (lib/risk.sh)
      DEPLOY_TARGET="$([ -n "$pv" ] && echo preview || echo production)"; park_note "$plat" "${p#*:}" "$sha" "$pv" >&2   # a parked commit (lib/x-park.sh)
      [ -n "$pv" ] || ! declare -F migrate_hint >/dev/null || migrate_hint "$plat" "${p#*:}" "$pid" "$sha" || true
      # --dry-run: what would start, nothing is started (an observer is not stopped by it either).
      if [ -n "$dry" ]; then
        dm="$(meta_str "$plat" deployMeans)" || dm=""  # optional: a provider of your own need not say
        dj="$(jq -nc --arg m "$dm" --arg p "$plat" --arg n "${p#*:}" --arg s "$sha" --argjson pv "$([ -n "$pv" ] && echo true || echo false)" --argjson cl "$({ [ -z "$pv" ] && declare -F checklist_points >/dev/null && checklist_points "${p#*:}"; } || echo '[]')" \
          '{platform:$p, name:$n, wouldDeploy:true, preview:$pv, sha:(if $s == "" then null else $s end), checklist:$cl} + (if $m == "" then {} else {deployMeans:$m} end)')"
        if [ "$json" = 1 ]; then
          if [ "$count" -gt 1 ]; then GROUP_STARTS="$(echo "$dj" | jq -c --argjson a "$GROUP_STARTS" '$a + [.]')"; else echo "$dj"; fi
        else echo "Would deploy $label: ${p#*:}${pv:+ (${DEPLOYS_VERCEL_ENV:-preview})}${sha:+ at ${sha:0:7}}$(deploy_means_note "$dm"). Nothing was started."; [ -n "$pv" ] || ! declare -F checklist_lines >/dev/null || checklist_lines "${p#*:}"; fi
        continue
      fi
      ! declare -F shafail_gate >/dev/null || shafail_gate "$plat" "${p#*:}" "$sha" "$pv" || group_stop "$p" "$count"; hook_run pre-deploy "$plat" "${p#*:}" "$sha" || { echo "A pre-deploy hook refused ${p#*:}: nothing was started." >&2; group_stop "$p" "$count"; }
      began=$SECONDS
      # The two-person rule, as deploy_one and `<p> deploy` ask it; a preview needs no approval.
      if [ -z "$pv" ] && team_on; then
        gsha="$(DEPLOYS_FORCE_REASON="$force" team_gate_start "$plat" "${p#*:}" "$pid" "$sha")" || { journal_forced "$plat" "${p#*:}" failed; team_refused_take 2>/dev/null || journal_start_failed "$plat" "${p#*:}" "deploy: the start failed${sha:+ (${sha:0:7})}" || true; group_stop "$p" "$count"; }
        [ -z "$gsha" ] || sha="$gsha"
      fi
      out="$(DEPLOYS_FORCE_REASON="$force" "${plat}_deploy_json" "$pid" ${pv:+--preview} ${sha:+--sha "$sha"})" || { journal_forced "$plat" "${p#*:}" failed; team_refused_take 2>/dev/null || journal_start_failed "$plat" "${p#*:}" "deploy: the start failed${sha:+ (${sha:0:7})}" || true; group_stop "$p" "$count"; }
      ex=""; [ -n "$pv" ] || ! declare -F ship_for >/dev/null || [ "${DEPLOYS_CALLER:-}" = app ] || ex="$(list="" ship_for "$plat" "${p#*:}" "$sha" 2>/dev/null)"
      journal_cli "$plat" "${p#*:}" "$([ -n "$pv" ] && echo preview || echo other)" "Started from the terminal${sha:+ at ${sha:0:7}} ($(echo "$out" | jq -r '.id // "no id"' 2>/dev/null))$(ship_note "$ex" 2>/dev/null)" "$(printf '%s' "$ex" | jq -c --arg d "$(echo "$out" | jq -r '.id // empty' 2>/dev/null)" '. + (if $d == "" then {} else {deployId:$d} end)' 2>/dev/null)"
      hook_run post-deploy "$plat" "${p#*:}" "$sha" "$(echo "$out" | jq -r '.state // empty' 2>/dev/null)" "$(echo "$out" | jq -r '.id // empty' 2>/dev/null)" || true
      journal_forced "$plat" "${p#*:}"
      did="$(echo "$out" | jq -r '.id // empty')"
      if [ "$json" = 1 ]; then
        if [ "$count" -gt 1 ]; then GROUP_STARTS="$(echo "$out" | jq -c --arg p "$plat" --arg m "$(meta_str "$plat" deployMeans)" --argjson a "$GROUP_STARTS" '$a + [. + {platform:$p} + (if $m == "" then {} else {deployMeans:$m} end)]')"
        else echo "$out" | jq -c --arg p "$plat" --arg m "$(meta_str "$plat" deployMeans)" '. + {platform:$p} + (if $m == "" then {} else {deployMeans:$m} end)'; fi
      else
        echo "$out" | jq -r --arg l "$label" --arg p "${p#*:}" '"\($l): \($p) started " + (if .url then "-> \(.url) " else "" end) + "(\(.id // "no id"), \(.state))"'
        # Without --wait: how to follow it.
        [ -n "$wait_" ] || [ "$i" -lt "$count" ] || echo "Follow it: deploys watch $p${did:+ $did}${pv:+ --preview}"
      fi
      # The next member of a group starts once this one is live.
      if [ -n "$wait_" ] || [ "$i" -lt "$count" ]; then
        # A start without an id (Netlify: the build did not show up in time) cannot be followed: the newest would be the old one.
        # With --json the watch lines go to stderr: stdout stays JSON lines.
        wrc=0; [ -n "$did" ] || { group_json_out "$count"; echo "${ERED}Error:${EPLAIN} could not follow $p: the platform named no deploy id$([ "$i" -ge "$count" ] || echo "; the rest of the group was not started")" >&2; exit 3; }
        if [ "$json" = 1 ]; then "$SELF" watch "$p" ${did:+"$did"} ${pv:+--preview} ${wto:+--timeout "$wto"} >&2 || wrc=$?
        else "$SELF" watch "$p" ${did:+"$did"} ${pv:+--preview} ${wto:+--timeout "$wto"} || wrc=$?; fi
        # The journal says how a waited production deploy ended, with its time (journal_finish, lib/locking.sh).
        [ -n "$pv" ] || journal_finish "$plat" "${p#*:}" "$wrc" "$((SECONDS - began))" "$did" "${sha:-$(printf '%s' "$ex" | jq -r '.sha // empty' 2>/dev/null)}" "$pid"
        if [ "$wrc" != 0 ]; then
          group_json_out "$count"
          rest=""; [ "$i" -ge "$count" ] || rest="; the rest of the group was not started"
          follow_stopped "$wrc" "$p" "$rest"
        fi
      fi
      # FEA-072: a group with "checks": true asks each member's site (deploys verify, never a
      # rollback) once it is live; with "stopOnFail": true a failed check stops the rest.
      if [ -n "$vfy" ]; then group_verify "$p" "$count" "$i"
      elif [ -z "$pv" ] && [ "$(echo "$gopts" | jq -r '.checks')" = true ]; then
        if [ "$json" = 1 ]; then vout=2; else vout=1; fi
        if ! "$SELF" verify "$p" --no-rollback >&"$vout"; then
          if [ "$(echo "$gopts" | jq -r '.stopOnFail')" = true ] && [ "$i" -lt "$count" ]; then
            group_json_out "$count"
            die "$p fails its check; the rest of the group was not started (stopOnFail)"
          fi
          echo "$p fails its check$([ "$i" -lt "$count" ] && echo "; the group goes on (no stopOnFail)")." >&2
        fi
      fi
    done
    group_json_out "$count"
}
