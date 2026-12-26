# shellcheck shell=bash
# lib/verify.sh - `deploys watch` and `deploys verify`, moved out of the script (it had grown past its ceiling in
# scripts/check-size.sh). Each is a function that takes the arguments the command had (the command word first), so
# `exit` and `die` end the script as they did in the case branch. Sourced by deploys; uses its helpers (watch_line,
# watch_final, watch_json, duration_s, resolve, site_url_of, journal_add, team_*, die_usage ...) and its globals.

watch_final() { case "$1" in ready|failed|canceled) return 0;; esac; return 1; }
# A wait of <n> seconds, a little different each time (up to a third more): twenty watches started together
# must not ask a platform at the same second for ever.
watch_jitter() { echo $(( $1 + RANDOM % ($1 / 3 + 1) )); }
# --json: the one line at the end of a watch: {project, id, phase, state, url}. phase: ready, failed, canceled,
# timeout (--timeout passed) or unreachable (the platform could not be asked). Nothing without --json.
watch_json() {  # watch_json <phase> <project> <id> [state] [url]
  [ "${json:-0}" = 1 ] || return 0
  jq -nc --arg ph "$1" --arg p "$2" --arg id "${3:-}" --arg st "${4:-$1}" --arg u "${5:-}" \
    '{project:$p, id:(if $id == "" then null else $id end), phase:$ph, state:$st, url:(if $u == "" then null else $u end)}'
}
# lib/locking.sh has the faster version (one reading of the process table); this is for a lib sourced alone.
declare -F proc_descendants >/dev/null || proc_descendants() { local c; for c in $(pgrep -P "$1" 2>/dev/null); do proc_descendants "$c"; echo "$c"; done; }
# A process and everything below it, deepest first (vercel CLI -> node -> a native program, not only two levels).
watch_kill_tree() {  # watch_kill_tree <pid>
  local c
  for c in $(proc_descendants "$1") "$1"; do kill -TERM "$c" 2>/dev/null || true; done
}
# Ctrl-C of `watch a --and b`: every background watch and what it started.
watch_stop_all() {
  local j
  for j in $(jobs -p); do watch_kill_tree "$j"; done
  return 0
}
watch_took() {
  if [ "$1" -ge 3600 ]; then printf '%dh%02dm\n' $(($1 / 3600)) $(($1 % 3600 / 60))
  elif [ "$1" -ge 60 ]; then echo "$(($1 / 60))m$(($1 % 60))s"; else echo "${1}s"; fi
}

# verify --notify pagerduty. The routing key: DEPLOYS_PAGERDUTY_KEY, else the keychain item; never a command line word.
verify_pd_key() {
  local k="${DEPLOYS_PAGERDUTY_KEY:-}"
  [ -n "$k" ] || k="$(security find-generic-password -a "${USER:-$(id -un)}" -s deploy-center-pagerduty -w 2>/dev/null)" || k=""
  [[ "$k" =~ ^[A-Za-z0-9]{20,64}$ ]] || return 1
  printf '%s' "$k"
}
# verify_alert <trigger|resolve> <key> <project> <codes> <url>: one incident per project, under the dedup key of
# `notify.sh --event`, so either one resolves it. A send that fails is said and never changes verify's exit code.
verify_alert() {
  local act="$1" key="$2" p="$3" codes="$4" u="${5%%[?#]*}"
  case "$u" in *://*@*) u="${u%%://*}://${u##*@}" ;; esac   # a user:password in --url stays here
  # shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
  WEBHOOK_BODY="$(jq -nc --arg a "$act" --arg p "$p" --arg c "$codes" --arg u "$u" '{event_action:$a, dedup_key:"deploy-center/\($p)"}
    + (if $a == "trigger" then {payload:{summary:("\($p) fails its check (\($c) from \($u))" | .[0:1024]), source:"deploy-center", component:$p, severity:"error"}} else {} end)')"
  # shellcheck disable=SC2034  # read by a file that sources this one, or that this one sources
  { WEBHOOK_TYPE="application/json"; WEBHOOK_LINK=""; WEBHOOK_EVENT=deploy; }
  DEPLOYS_PAGERDUTY_KEY="$key" webhook_send "${DEPLOYS_PAGERDUTY_URL:-https://events.pagerduty.com/v2/enqueue}" pagerduty >&2 \
    || echo "verify: PagerDuty was not told ($act); the result of the check is unchanged." >&2
}

watch_main() {
    # watch <project> [<deploy id>] [--preview] [--timeout 30m] [--interval 6s] [--quiet] [--json]
    # Follow one deploy until it is live or failed: the given one, or the newest (production, or
    # any target with --preview). If the newest is already finished, say so instead of "done".
    # Exit 0 live, 1 failed or canceled, 3 the platform could not be asked (or its answer not read) five times
    # in a row, or the key was refused (401/403: no waiting for that), 4 --timeout passed before it finished (it may
    # still go live; default: no limit). --json: one line at the end, {project,id,phase,state,url}; phase tells
    # failed from canceled. --quiet: no progress lines.
    p="${2:?Usage: deploys watch <project> [<deploy id>] [--preview] [--timeout 30m] [--interval 6s] [--quiet] [--json]}"; did=""; pv=""; maxw=""; wpoll=6
    # watch a --and b --and c: each followed at the same time (at most six at once), every line starting with its
    # project; the exit code is 1 if any failed, else 4 if any timed out, else 3 if any could not be asked, else 0.
    case " $* " in
      *" --and "*)
        wnames=("$p"); wshared=(); set -- "${@:3}"
        while [ $# -gt 0 ]; do
          case "$1" in
            --and) [ -n "${2:-}" ] || die_usage "--and takes a project name"; case "$2" in -*) die_usage "--and takes a project name";; esac; wnames+=("$2"); shift ;;
            *) wshared+=("$1") ;;
          esac; shift
        done
        # A deploy id belongs to one project: handing it to every project would watch the wrong (or no) deploy.
        wprev=""
        for wa in ${wshared[@]+"${wshared[@]}"}; do
          case "$wa" in -*) ;; *) case "$wprev" in --timeout|--interval) ;; *) die "A deploy id belongs to one project; with --and, watch the newest deploy of each (drop \"$wa\")." ;; esac ;; esac
          wprev="$wa"
        done
        wd="$(mktemp -d)"; wi=0
        # Ctrl-C: the background watches ignore SIGINT (a shell starts them so), so each is stopped here, with
        # what it started; and the folder goes on every way out.
        trap_fn exit_rmrf "$wd"
        trap 'watch_stop_all; exit 130' INT TERM
        for wn in "${wnames[@]}"; do
          wi=$((wi + 1))
          # At most six at once: a long list must not ask a platform for twenty answers every few seconds.
          while [ "$(jobs -r | wc -l | tr -d ' ')" -ge 6 ]; do sleep 0.2; done
          if [ "$json" = 1 ]; then
            # --json: each watch writes its one JSON line to its own file (no prefix); the lines leave as one array.
            ( "$SELF" watch "$wn" ${wshared[@]+"${wshared[@]}"} --json > "$wd/$wi.json" 2>"$wd/$wi.err"; echo $? > "$wd/$wi" ) &
          else
            ( "$SELF" watch "$wn" ${wshared[@]+"${wshared[@]}"} 2>&1; echo $? > "$wd/$wi" ) | watch_prefix "$wn" &
          fi
        done
        wait
        if [ "$json" = 1 ]; then
          for ((wi = 1; wi <= ${#wnames[@]}; wi++)); do cat "$wd/$wi.json" 2>/dev/null; done | jq -sc '.'
          # Why one is missing or failed, said per project on stderr (stdout stays the array).
          for ((wi = 1; wi <= ${#wnames[@]}; wi++)); do [ ! -s "$wd/$wi.err" ] || watch_prefix "${wnames[wi - 1]}" < "$wd/$wi.err" >&2; done
        fi
        wrc=0
        for ((wi = 1; wi <= ${#wnames[@]}; wi++)); do
          c="$(cat "$wd/$wi" 2>/dev/null || echo 3)"
          case "$c" in 0) ;; 1) wrc=1 ;; 4) [ "$wrc" = 1 ] || wrc=4 ;; *) [ "$wrc" = 1 ] || [ "$wrc" = 4 ] || wrc=3 ;; esac
        done
        exit "$wrc" ;;
    esac
    set -- "${@:3}"
    wquiet="${DEPLOYS_QUIET:-}"
    while [ $# -gt 0 ]; do
      case "$1" in
        --preview) pv=1 ;;
        --quiet) wquiet=1 ;;
        --timeout) maxw="$(duration_s "${2:-}")" || die_usage "--timeout takes a time: 90s, 30m or 2h"; shift ;;
        --interval) wpoll="$(duration_s "${2:-}")" || die_usage "--interval takes a time: 5s or 1m"; [ "$wpoll" -ge 2 ] || die_usage "--interval is 2 seconds or more"; shift ;;
        -*) die "Unknown option $1. Usage: deploys watch <project> [<deploy id>] [--preview] [--timeout 30m] [--interval 6s] [--quiet] [--json]" ;;
        *) did="$1" ;;
      esac; shift
    done
    [ "$json" != 1 ] || wquiet=1
    resolve "$p"; plat="$PLAT"
    # A provider that needs calls to find the project (Amplify) finds it once; without an answer the loop asks as before.
    if declare -F "${plat}_pin" >/dev/null; then wpin="$("${plat}_pin" "$PID" 2>/dev/null)" || wpin=""; [ -z "$wpin" ] || PID="$wpin"; fi
    first=1; misses=0; wstaged=0; waited=0; t0=$SECONDS; poll="$wpoll"; werr="$(mktemp)"; trap_fn exit_rm "$werr"; wlast=""
    while :; do
      if [ -n "$maxw" ] && [ "$waited" -ge "$maxw" ]; then
        echo "${ERED}Error:${EPLAIN} $p has not finished after $(watch_took "$waited") (--timeout); it may still go live: deploys watch $p${did:+ $did}" >&2
        watch_json timeout "$p" "${wlast:-$did}"; exit 4
      fi
      # The platform's own complaint is kept (not thrown away): a refused key ends the watch at once, and a
      # rate limit makes the wait longer instead of counting as a miss.
      : > "$werr"
      if [ -n "$did" ]; then raw="$("${plat}_status" "$PID" "$did" 2>"$werr")" || raw=""
      else raw="$("${plat}_latest" "$PID" ${pv:+--preview} 2>"$werr")" || raw=""; fi
      s="$(watch_line "$raw")"
      if [ -z "$s" ]; then
        if grep -qE 'HTTP (401|403)' "$werr" 2>/dev/null; then
          echo "${ERED}Error:${EPLAIN} $plat refused the key, so the deploy cannot be followed: $(grep -E 'HTTP (401|403)' "$werr" | head -n 1 | cut -c1-200)" >&2
          watch_json unreachable "$p" "${wlast:-$did}"; exit 3
        fi
        if grep -qiE 'HTTP 429|rate limit' "$werr" 2>/dev/null; then
          poll=$((poll * 2)); [ "$poll" -le 120 ] || poll=120
          [ -n "$wquiet" ] || printf '%s  (%s asks to slow down: next try in %ss)\n' "$(date +%H:%M:%S)" "$plat" "$poll" >&2
          sleep "$poll"; waited=$((waited + poll)); continue
        fi
        # A network blip is not a failed deploy: try again, and give up only after five in a row.
        # An answer whose phase cannot be read counts the same: it must never mean "wait for ever".
        misses=$((misses + 1))
        wwhy="$(grep -v '^[[:space:]]*$' "$werr" 2>/dev/null | tail -n 1 | cut -c1-160)"
        if [ -n "$raw" ]; then printf '%s  (could not read the answer of %s, try %s of 5)\n' "$(date +%H:%M:%S)" "$plat" "$misses" >&2
        else printf '%s  (could not ask %s, try %s of 5%s)\n' "$(date +%H:%M:%S)" "$plat" "$misses" "${wwhy:+: $wwhy}" >&2; fi
        [ "$misses" -lt 5 ] || { echo "Error: ${ERED}could not reach $plat; the deploy itself may be fine${EPLAIN}" >&2; watch_json unreachable "$p" "${wlast:-$did}"; exit 3; }
        sleep "$(watch_jitter "$poll")"; waited=$((waited + poll)); [ $((SECONDS - t0)) -le "$waited" ] || waited=$((SECONDS - t0)); [ "$waited" -lt 120 ] || [ "$poll" -ge 15 ] || poll=15; continue
      fi
      misses=0; poll="$wpoll"; IFS=$'\t' read -r id ph st <<<"$s"; wlast="$id"
      dbg "watch $p ($plat): id=$id phase=$ph state=$st, next ask in ${poll}s"
      [ "$id" != "none" ] || die "No deploy of $p found"
      # What the platform said beside a failed state (Vercel: why it blocked the deploy).
      [ "$ph" != failed ] || cat "$werr" >&2
      # Vercel moves the domains a moment after READY: a STAGED one is asked again for about 30 s. Still so, it is
      # built but not live (after a rollback, or the domains are not assigned by themselves).
      if [ "$st" = STAGED ]; then
        wstaged=$((wstaged + 1))
        if [ "$wstaged" -le 5 ]; then sleep 6; waited=$((waited + 6)); continue; fi
        echo "${ERED}Error:${EPLAIN} $p is built, not live: production still serves an older deploy. Put it live: deploys vercel promote $PID $id" >&2
        watch_json failed "$p" "$id" "$st"; exit 1   # "ready" would count as live in `follow` and for any reader of --json
      fi
      if [ "$first" = 1 ] && [ -z "$did" ] && watch_final "$ph"; then
        [ -n "$wquiet" ] || echo "Nothing is building for $p. The newest deploy ($id) is $st."
        u=""; [ "$ph" != ready ] || [ "${json:-0}" != 1 ] || { u="$( ("${plat}_url" "$PID") 2>/dev/null || true)"; case "$u" in http*) ;; *) u="" ;; esac; }
        watch_json "$ph" "$p" "$id" "$st" "$u"
        case "$ph" in ready) exit 0;; *) exit 1;; esac
      fi
      first=0
      # The time since watch began, once there is some.
      [ -n "$wquiet" ] || printf '%s  %s%s\n' "$(date +%H:%M:%S)" "$st" "$([ "$waited" = 0 ] || echo "  ($(watch_took "$waited"))")"
      case "$ph" in
        # Built but held back (Vercel's deployment checks): a warning, and no "Live:".
        ready) case "$st" in *"not live"*) echo "Warning: $p: $st" >&2; watch_json ready "$p" "$id" "$st"; exit 0 ;; esac
               [ -n "${DEPLOYS_NO_LIVE_HOOKS:-}" ] || ! declare -F sentry_live >/dev/null || sentry_live "$plat" "$PNAME" "${pv:-}" || true
               [ -n "${DEPLOYS_NO_LIVE_HOOKS:-}" ] || ! declare -F ticket_status_live >/dev/null || ticket_status_live "$plat" "$PNAME" "${pv:-}" || true
               u="$( ("${plat}_url" "$PID") 2>/dev/null || true)"; case "$u" in http*) [ -n "$wquiet" ] && [ "$json" != 1 ] && echo "$u" || { [ -n "$wquiet" ] || echo "Live: $u"; } ;; *) u="" ;; esac
               watch_json ready "$p" "$id" "$st" "$u"; exit 0 ;;
        failed|canceled) watch_json "$ph" "$p" "$id" "$st"; exit 1 ;;
      esac
      sleep "$(watch_jitter "$poll")"; waited=$((waited + poll)); [ $((SECONDS - t0)) -le "$waited" ] || waited=$((SECONDS - t0)); [ "$waited" -lt 120 ] || [ "$poll" -ge 15 ] || poll=15
    done
}

# watch_prefix <name>: each line of stdin as "[<name>] <line>", as it arrives. Plain bash: not every system has perl.
watch_prefix() { local l; while IFS= read -r l || [ -n "$l" ]; do printf '[%s] %s\n' "$1" "$l"; done; }

# verify_live_errors: each check of verify_main (vtargets, vd, vn, badlimit, plat, p) into `live-errors check`.
verify_live_errors() {
  local i t path code cbad c
  for ((i = 1; i <= vn; i++)); do
    t="${vtargets[i]}"; path="${t#*://}"; case "$path" in */*) path="/${path#*/}" ;; *) path=/ ;; esac
    cbad="$(cat "$vd/$i.bad" 2>/dev/null)"; code=""
    if [ "${cbad:-$tries}" -lt "$badlimit" ]; then [ ! -s "$CONFIG_DIR/live-errors.json" ] || code=ok
    else for c in $(cat "$vd/$i.codes" 2>/dev/null); do [ "$c" = 000 ] || code="$c"; done; fi
    [ -z "$code" ] || "$SELF" live-errors check "$plat:$p" "$path" "$code" </dev/null >/dev/null 2>&1 || true
  done
}

# group_verify <project> <members> <position>: `deploy --verify`, once a member is live: `verify --no-rollback`.
# A failed check ends the deploy (and a group) with 1, a check that could not be made with 3. It never rolls back.
group_verify() {
  local rc=0 out=1 rest=""
  [ "$json" != 1 ] || out=2
  "$SELF" verify "$1" --no-rollback >&"$out" || rc=$?
  [ "$rc" != 0 ] || return 0
  group_json_out "$2"
  [ "$3" -ge "$2" ] || rest="; the rest of the group was not started"
  [ "$rc" = 2 ] || { echo "${ERED}Error:${EPLAIN} $1 is live but could not be checked$rest" >&2; exit 3; }
  die "$1 is live but fails its check$rest. Nothing was rolled back; to go back: deploys rollback $1"
}

# The blank page, console and click path checks.
# shellcheck source=lib/verify-page.sh
. "$(dirname "${BASH_SOURCE[0]}")/verify-page.sh"

verify_main() {
    # verify <project> [--path /health] [--rollback-after 10] [--no-rollback] [--url <address>]
    # Once the newest deploy is ready: ask the site three times, 5 s apart. When every answer is
    # 5xx or none (a timeout), the check failed (as in the app: a fresh service may answer 502 for a
    # moment); then a countdown, and production goes back unless --no-rollback or Ctrl-C.
    # Exit 0 healthy, 1 failed and rolled back, 2 failed and not rolled back, 3 nothing was checked
    # (unknown project, not live, no address, a wrong option): a script must never read an error
    # as "rolled back". Redirects are followed (up to 5); with --path a 4xx fails as well.
    # --expect 200 (or 2xx): only that answer is healthy, so a 401 from deployment protection fails
    # too; an expected 3xx is asked without following. --follow is the default now (kept for scripts).
    die() { echo "${ERED}Error:${EPLAIN} $*" >&2; exit 3; }
    p="$2"; path=""; after=10; norb=""; url=""; expect=""; follow=(-L --max-redirs 5); tries=3; every=5; need=1; mtime=20; wto=30m; vmatch=""; vnot=""; vheader=""; vjpath=""; vjeq=""; vbypass=""; certdays=""; warmup=0; retryconn=""; vnotify=""; vblank=""; vaccept=""; vconsole=""; PAGE_JSON=""; CONSOLE_JSON=""; vscript=""; SCRIPT_STATE=""; swhy=""; shift 2
    while [ $# -gt 0 ]; do
      case "$1" in
        --path) [ -n "${2:-}" ] || die "--path takes a path. Usage: deploys verify <project> --path /health"; path="$2"; shift ;;
        --rollback-after) [ $# -ge 2 ] || die "--rollback-after takes seconds. Usage: deploys verify <project> --rollback-after 10"; after="$2"; shift ;;
        --no-rollback) norb=1 ;;
        --url) [ -n "${2:-}" ] || die "--url takes an address. Usage: deploys verify <project> --url https://…"; url="$2"; shift ;;
        --expect) [ $# -ge 2 ] || die "--expect takes a status like 200 or 2xx"; expect="$2"; shift
          case "$expect" in [1-5][0-9][0-9]|[1-5]xx) ;; *) die "--expect takes a status like 200 or 2xx" ;; esac ;;
        --follow) follow=(-L --max-redirs 5) ;;
        # How hard it asks: --tries answers (default 3), --every seconds apart (5), at least --need of them good (1;
        # a slow cold start wants fewer tries, a strict check wants all), each answer within --max-time seconds (20).
        --tries) tries="${2:-}"; shift; case "$tries" in ''|*[!0-9]*|0) die "--tries takes a number of answers, 1 or more" ;; esac; tries="$((10#$tries))"; [ "$tries" -le 20 ] || die "--tries is at most 20" ;;
        --every) every="${2:-}"; shift; case "$every" in ''|*[!0-9]*) die "--every takes seconds, a number" ;; esac; every="$((10#$every))" ;;
        --need) need="${2:-}"; shift; case "$need" in ''|*[!0-9]*|0) die "--need takes how many good answers are enough, 1 or more" ;; esac; need="$((10#$need))" ;;
        --max-time) mtime="${2:-}"; shift; case "$mtime" in ''|*[!0-9]*|0) die "--max-time takes seconds, 1 or more" ;; esac; mtime="$((10#$mtime))" ;;
        # More than the status: --match <text> (the answer holds it), --header 'Name: part' (a response header has it),
        # --cert-days N (the TLS certificate lasts N more days), --warmup 30s (a fresh service may need a moment: asked
        # every two seconds until it answers), --retry-connrefused (curl asks again while the connection is refused).
        --match) [ -n "${2:-}" ] || die "--match takes the text the answer must contain"; vmatch="$2"; shift ;;
        # --not-contains <text>: the answer must not hold it (an error page that answers 200, "Application error").
        --not-contains) [ -n "${2:-}" ] || die "--not-contains takes the text the answer must not contain"; vnot="$2"; shift ;;
        # --json-path <path>: the answer is JSON and holds a value there (a jq path, e.g. .status); --json-equals <text>
        # makes it that value ("ok"). --bypass: send the project's deployment-protection bypass token (header
        # x-vercel-protection-bypass) so a protected page is really checked and not answered 401 by the wall; the token
        # comes from DEPLOYS_BYPASS_TOKEN or the keychain entry deploy-center-bypass-<project>, never from the command line.
        --json-path) [ -n "${2:-}" ] || die "--json-path takes a jq path like .status"; vjpath="$2"; shift
          case "$vjpath" in .*) ;; *) die "--json-path takes a jq path like .status or .db.ok" ;; esac
          case "$vjpath" in *[!A-Za-z0-9_.\[\]\"-]*) die "--json-path takes only a plain path like .status or .db.ok" ;; esac ;;
        --json-equals) [ $# -ge 2 ] || die "--json-equals takes the value the --json-path must have"; vjeq="$2"; shift ;;
        --bypass) vbypass=1 ;;
        # --blank-check: did the home page lose most of its text or HTML since the last good run? It only reports.
        --blank-check) vblank=1 ;;
        --accept-page) vaccept=1 ;;
        # --console: the home page in a browser without a window; console errors the last good run did not have. It only reports.
        --console) vconsole=1 ;;
        # --script <file>: a click path of your own, run once the site answers; when it fails, the check failed.
        --script) [ -n "${2:-}" ] || die "--script takes a file"; vscript="$2"; shift ;;
        # --notify pagerduty: a failed check opens an incident, a healthy one resolves it. Nothing when nothing was checked.
        --notify) case "${2:-}" in pagerduty) vnotify=1 ;; pagerduty:*) die "The routing key does not belong on a command line: set DEPLOYS_PAGERDUTY_KEY (or the keychain item deploy-center-pagerduty) and use --notify pagerduty" ;; *) die "--notify takes pagerduty" ;; esac; shift ;;
        --header) vheader="${2:-}"; shift; case "$vheader" in *:*) ;; *) die "--header takes 'Name: part of the value'" ;; esac ;;
        --cert-days) certdays="${2:-}"; shift; case "$certdays" in ''|*[!0-9]*|0) die "--cert-days takes a number of days, 1 or more" ;; esac; certdays="$((10#$certdays))" ;;
        --warmup) warmup="$(duration_s "${2:-}")" || die "--warmup takes a time: 30s or 2m"; shift; [ "$warmup" -le 600 ] || die "--warmup is at most 10m" ;;
        --retry-connrefused) retryconn=1 ;;
        # How long to wait for the build to finish before checking (default 30m): a stuck build must not hold this for ever.
        --watch-timeout) wto="${2:-}"; shift; duration_s "$wto" >/dev/null 2>&1 || die "--watch-timeout takes a time: 90s, 30m or 2h" ;;
        *) die "Unknown option $1. Usage: deploys verify <project> [--path /health] [--expect 200|2xx] [--follow] [--tries 3] [--every 5] [--need 1] [--max-time 20] [--match <text>] [--json-path .status [--json-equals ok]] [--bypass] [--header 'Name: part'] [--cert-days N] [--warmup 30s] [--retry-connrefused] [--blank-check] [--console] [--accept-page] [--script <file>] [--watch-timeout 30m] [--rollback-after 10] [--no-rollback] [--url <address>] [--notify pagerduty] [--json]" ;;
      esac
      shift
    done
    [ -z "$vjeq" ] || [ -n "$vjpath" ] || die "--json-equals needs --json-path"
    [ "$need" -le "$tries" ] || die "--need $need is more than --tries $tries: no check could pass"
    # The check failed when this many answers are bad (with the defaults: all three).
    badlimit=$((tries - need + 1))
    [ "$every" != 0 ] || [ "$tries" = 1 ] || echo "verify: --every 0 asks all $tries times with no pause, so they see the same moment" >&2
    case "$after" in ''|*[!0-9]*) die "--rollback-after takes seconds, a number";; esac
    after="$((10#$after))"   # 08 is eight: bash would read it as a bad octal number mid-countdown
    # "<p>:<name>" works too: the platform from it, the bare name for its API.
    # The platform's own id for its calls, the bare name for people and the journal.
    safe_arg "$p"; resolve "$p"; plat="$PLAT"; vid="$PID"; p="$PNAME"
    # A missing key is said before anything is waited for, not when the site is already down.
    pdkey=""
    if [ -n "$vnotify" ]; then
      pdkey="$(verify_pd_key)" || die "--notify pagerduty needs the routing key of an Events API v2 integration: DEPLOYS_PAGERDUTY_KEY or the keychain item deploy-center-pagerduty"
      declare -F notify_post_lib >/dev/null && notify_post_lib || die "--notify needs integrations/lib/post.sh next to deploys"
    fi
    [ -z "$vconsole" ] || verify_console_ready || die "--console needs Node.js and the browser driver: deploys site-walk setup"
    if [ -n "$vscript" ]; then
      [ -f "$vscript" ] || die "No such script: $vscript"
      case "$vscript" in *.js|*.mjs|*.cjs) command -v node >/dev/null 2>&1 || die "--script needs Node.js for $vscript" ;; *) [ -x "$vscript" ] || die "$vscript is not executable (chmod +x), and not a .js, .mjs or .cjs file" ;; esac
    fi
    # A check while the build still runs would test what was live before.
    # nothing_checked <reason> <message>: exit 3 as before; --json says which of the ways to "nothing checked" it was.
    nothing_checked() {
      [ "${json:-0}" != 1 ] || jq -nc --arg p "$p" --arg r "$1" '{project:$p, checked:false, reason:$r, healthy:null, rolledBack:false, cancelled:false}'
      die "$2"
    }
    # The bypass header goes in a file (curl -H @file), so the token never stands on a command line.
    bypasshdr=()
    if [ -n "$vbypass" ]; then
      btok="${DEPLOYS_BYPASS_TOKEN:-}"
      [ -n "$btok" ] || btok="$(security find-generic-password -a "$USER" -s "deploy-center-bypass-$p${KC_SUFFIX:-}" -w 2>/dev/null)" || btok=""
      [ -n "$btok" ] || die "--bypass needs a token: set DEPLOYS_BYPASS_TOKEN or store one in the keychain (service deploy-center-bypass-$p)"
      case "$btok" in *[!A-Za-z0-9._~-]*) die "The bypass token has characters a header cannot carry" ;; esac
    fi
    # `rollback --wait` has followed its own deploy, and the newest one is the version it left (it may even have
    # failed): the site is asked as it is.
    wrc=0; [ -n "${DEPLOYS_VERIFY_NOW:-}" ] || "$SELF" watch "$plat:$p" --timeout "$wto" >&2 || wrc=$?
    case "$wrc" in
      0) ;;
      4) nothing_checked watch-timeout "The newest deploy of $p did not finish within $wto (--watch-timeout); nothing was checked" ;;
      3) nothing_checked unreachable "The newest deploy of $p could not be asked about; nothing was checked" ;;
      *) nothing_checked not-live "The newest deploy of $p is not live; nothing to check" ;;
    esac
    # A failed lookup is "no address known", with the hint below, not a silent stop.
    local urlgiven="$url"
    [ -n "$url" ] || url="$(site_url_of "$vid" "$plat")" || url=""
    [ -n "$url" ] || nothing_checked no-address "No address known for $p (give one with --url)"
    # FEA-033: without --path, the project's `checks` in deploy-center.json (["/health",
    # {"path":"/api","expect":"2xx"}]) are each asked; one failing fails the check. HTTP only:
    # a shared file never names a command to run here.
    clist=""
    if [ -z "$path" ] && team_on; then
      clist="$(team_effective 2>/dev/null | jq -r --arg p "$p" --arg e "$expect" '(.projects[$p].checks.value // [])
        | if type == "array" then .[] else empty end
        | if type == "string" then {path:.} elif type == "object" and (.path | type) == "string" then . else empty end
        | select(.path | test("^/?[A-Za-z0-9._~!$&()*+,;=:@%/?-]*$"))
        | "\(.path)\u001f\(.expect // $e | tostring)"' 2>/dev/null)" || clist=""
    fi
    # Without --path or checks: the health path of the shared config (deploy-center.json "health").
    if [ -z "$clist" ] && [ -z "$path" ] && team_on; then
      path="$(team_eff_once | jq -r --arg n "$p" '.projects[$n].health.value // empty | strings' 2>/dev/null)" || path=""
      [ -z "$path" ] || echo "Checking $path (health in the shared config)" >&2
    fi
    # Else the path `deploys health-paths --save` found for this project on this Mac (health-paths.json).
    if [ -z "$clist" ] && [ -z "$path" ] && [ -f "$CONFIG_DIR/health-paths.json" ]; then
      path="$(jq -r --arg n "$p" 'first(to_entries[] | select(.key == $n or (.key | endswith(":" + $n))) | .value) // empty | strings | select(test("^/[A-Za-z0-9._~/-]{0,100}$"))' "$CONFIG_DIR/health-paths.json" 2>/dev/null)" || path=""
      [ -z "$path" ] || echo "Checking $path (found by deploys health-paths)" >&2
    fi
    # Fields split by \037 (unit separator): a tab is whitespace to read and would drop an empty path.
    [ -n "$clist" ] || clist="$path"$'\037'"$expect"
    codes=""; target=""; cjson="[]"; failed=0
    # Every check is asked at the same time (at most six): a project with five paths takes as long as the slowest.
    vd="$(mktemp -d)"; trap_fn exit_rmrf "$vd"; vn=0; vtargets=()
    if [ -n "$vbypass" ]; then printf 'x-vercel-protection-bypass: %s\n' "$btok" > "$vd/bypass.hdr"; chmod 600 "$vd/bypass.hdr"; bypasshdr=(-H "@$vd/bypass.hdr"); unset btok; fi
    rcargs=(); [ -z "$retryconn" ] || rcargs=(--retry 3 --retry-connrefused --retry-delay 2)
    verify_check() {  # verify_check <n>: asks one check <tries> times; its files are $vd/<n>.codes .bad .log .why
      local n="$1" ctarget="$2" cexp="$3" cpath="$4" i c rc cbad=0 ccodes="" why="" whys="" log="$vd/$1.log" w=0 cfollow chdr
      cfollow=(${follow[@]+"${follow[@]}"}); case "$cexp" in 3*) cfollow=() ;; esac
      # --warmup: a service that was just deployed may need a moment; ask every two seconds until it answers at all.
      # Wall time, not the sleeps alone: each try can take up to --max-time.
      w="$SECONDS"
      while [ $((SECONDS - w)) -lt "$warmup" ]; do
        c="$(curl -sS -o /dev/null -w '%{http_code}' --proto =http,https --proto-redir =https --connect-timeout 5 --max-time "$mtime" -A "DeployCenter (verify)" "$ctarget" 2>/dev/null)" || true
        case "${c:-000}" in 000|5*) [ $((SECONDS - w + 2)) -le "$warmup" ] || break; sleep 2 ;; *) break ;; esac
      done
      # The body is kept only for --match, and then no more than 10 MB of it: a huge answer must not fill the disk.
      local keep=(-o /dev/null); [ -z "$vmatch$vnot$vjpath" ] || keep=(--max-filesize 10485760 -o "$vd/$n.body")
      for ((i = 1; i <= tries; i++)); do
        rc=0; why=""; : > "$vd/$n.body"
        # no-cache: a CDN in front must ask the new deploy, not answer from what it kept of the old one.
        c="$(curl -sS "${keep[@]}" -D "$vd/$n.hdr" -H 'Cache-Control: no-cache' ${bypasshdr[@]+"${bypasshdr[@]}"} -w '%{http_code}' --proto =http,https --proto-redir =https ${cfollow[@]+"${cfollow[@]}"} ${rcargs[@]+"${rcargs[@]}"} --connect-timeout 10 --max-time "$mtime" -A "DeployCenter (verify)" "$ctarget" 2>"$vd/$n.err")" || rc=$?
        [ -n "$c" ] || c=000
        # Why there was no answer, in words: not found, refused, timed out, a TLS problem.
        if [ "$c" = 000 ]; then case "$rc" in
          6) why="DNS: the name was not found" ;; 7) why="the connection was refused" ;; 28) why="timed out after ${mtime}s" ;;
          35|51|58|59|60|77|83) why="TLS problem (certificate or handshake)" ;; 0) ;; *) why="curl exit $rc" ;; esac; fi
        ccodes="$ccodes${ccodes:+ }$c"
        local bad=0
        if [ -n "$cexp" ]; then
          case "$cexp" in *xx) [ "${c:0:1}" = "${cexp:0:1}" ] || bad=1 ;; *) [ "$c" = "$cexp" ] || bad=1 ;; esac
        else case "$c" in 000|5*) bad=1;; 4*) [ -z "$cpath" ] || bad=1;; esac; fi
        # --match <text>: the answer must hold it; --header 'Name: part': a header must have it.
        # grep reads from a process, not a pipe: with grep -q after head, a match early in a big answer ended head (SIGPIPE) and pipefail turned it into "does not contain".
        if [ "$bad" = 0 ] && [ -n "$vmatch" ] && ! grep -qF -- "$vmatch" < <(head -c 1048576 "$vd/$n.body" 2>/dev/null); then bad=1; why="the answer does not contain \"$vmatch\""; [ "$rc" != 63 ] || why="the answer is over 10 MB: --match could not read it"; fi
        if [ "$bad" = 0 ] && [ -n "$vnot" ] && grep -qF -- "$vnot" < <(head -c 1048576 "$vd/$n.body" 2>/dev/null); then bad=1; why="the answer contains \"$vnot\""; fi
        # --json-path: the answer must be JSON with a value (not null/false) at the path, or the --json-equals one.
        if [ "$bad" = 0 ] && [ -n "$vjpath" ]; then
          if ! head -c 1048576 "$vd/$n.body" 2>/dev/null | jq -e . >/dev/null 2>&1; then bad=1; why="the answer is not JSON"
          elif [ -n "$vjeq" ]; then
            head -c 1048576 "$vd/$n.body" | jq -e --arg v "$vjeq" "(try ($vjpath) catch null) | tostring == \$v" >/dev/null 2>&1 || { bad=1; why="$vjpath is not \"$vjeq\" in the answer"; }
          else
            head -c 1048576 "$vd/$n.body" | jq -e "(try ($vjpath) catch null) | . != null and . != false" >/dev/null 2>&1 || { bad=1; why="$vjpath is missing or empty in the answer"; }
          fi
        fi
        if [ "$bad" = 0 ] && [ -n "$vheader" ]; then
          chdr="$(tr -d '\r' < "$vd/$n.hdr" 2>/dev/null | awk 'BEGIN { RS = ""; ORS = "\n" } { b = $0 } END { print b }')"
          printf '%s\n' "$chdr" | grep -iqF -- "${vheader%%:*}:" && printf '%s\n' "$chdr" | grep -i -- "^${vheader%%:*}:" | grep -iqF -- "$(printf '%s' "${vheader#*:}" | sed 's/^ *//')" \
            || { bad=1; why="the header ${vheader%%:*} is missing or lacks \"$(printf '%s' "${vheader#*:}" | sed 's/^ *//')\""; }
        fi
        cbad=$((cbad + bad)); [ -z "$why" ] || whys="$whys${whys:+; }$why"
        echo "$(date +%H:%M:%S)  $c${why:+ ($why)}  $ctarget" >> "$log"
        [ "$i" = "$tries" ] || sleep "$every"
      done
      # Without a path a 404 passes (only 5xx and no answer fail), but it often means the address is wrong.
      case " $ccodes " in *" 404 "*) [ -n "$cpath$cexp" ] || echo "Note: $ctarget answers 404. That does not fail the check without --path, but the address may be wrong (--url, --path)." >> "$log" ;; esac
      # --cert-days N: the TLS certificate must be good for N more days (the check fails, it is not rolled back for it alone... it is a failed check).
      if [ -n "$certdays" ]; then
        case "$ctarget" in https://*)
          if command -v openssl >/dev/null 2>&1; then
            local h="${ctarget#https://}"; h="${h%%[/?#]*}"; h="${h##*@}"; local port=443 at sni=()
            # [::1] and [::1]:8443: an IPv6 address has colons of its own and stands in brackets.
            case "$h" in
              \[*\]:*) port="${h##*]:}"; h="${h#[}"; h="${h%%]*}" ;;
              \[*\]) h="${h#[}"; h="${h%]}" ;;
              *:*) port="${h##*:}"; h="${h%%:*}" ;;
            esac
            # A server name (SNI) is sent for names only, never for an address.
            case "$h" in *:*) at="[$h]:$port" ;; *) at="$h:$port"; case "$h" in *[!0-9.]*) sni=(-servername "$h") ;; esac ;; esac
            # At most 10 s: openssl has no timeout of its own and can hang on a half-open connection.
            if ! with_timeout 10 openssl s_client -connect "$at" ${sni[@]+"${sni[@]}"} </dev/null 2>/dev/null | openssl x509 -noout -checkend $((certdays * 86400)) >/dev/null 2>&1; then
              cbad=$tries; whys="$whys${whys:+; }the certificate of $h ends within $certdays days (or could not be read)"
              echo "$(date +%H:%M:%S)  cert  $h: ends within $certdays days (or could not be read)" >> "$log"
            fi
          else echo "verify: --cert-days needs openssl, which is not here; the certificate was not checked" >> "$log"; fi ;;
        esac
      fi
      printf '%s' "$ccodes" > "$vd/$n.codes"; printf '%s' "$cbad" > "$vd/$n.bad"; printf '%s' "$whys" > "$vd/$n.why"
    }
    while IFS=$'\037' read -r cpath cexp <&3; do
      case "$cexp" in ''|[1-5][0-9][0-9]|[1-5]xx) ;; *) echo "verify: \"$cexp\" is not a status like 200 or 2xx; the check of $cpath counts 5xx" >&2; cexp="" ;; esac
      case "$cpath" in ''|/*) ;; *) cpath="/$cpath";; esac
      ctarget="${url%/}$cpath"; [ -n "$cpath" ] || ctarget="$url"
      vn=$((vn + 1)); vtargets[vn]="$ctarget"
      while [ "$(jobs -r | wc -l | tr -d ' ')" -ge 6 ]; do sleep 0.2; done
      verify_check "$vn" "$ctarget" "$cexp" "$cpath" &
    done 3<<< "$clist"
    wait
    for ((vi = 1; vi <= vn; vi++)); do
      ctarget="${vtargets[vi]}"; ccodes="$(cat "$vd/$vi.codes" 2>/dev/null)"; cbad="$(cat "$vd/$vi.bad" 2>/dev/null)"; cbad="${cbad:-$tries}"
      [ ! -s "$vd/$vi.log" ] || cat "$vd/$vi.log" >&2
      [ -n "$ccodes" ] || ccodes="000"
      cjson="$(echo "$cjson" | jq -c --arg u "$ctarget" --arg c "$ccodes" --arg w "$(cat "$vd/$vi.why" 2>/dev/null)" --argjson h "$([ "$cbad" -lt "$badlimit" ] && echo true || echo false)" \
        '. + [{url:$u, codes:($c | split(" ") | map(tonumber)), healthy:$h} + (if $w != "" then {why:($w | split("; "))} else {} end)]')"
      # The first failing check (else the first) is the one named, as one check was before.
      if [ -z "$target" ] || { [ "$cbad" -ge "$badlimit" ] && [ "$failed" = 0 ]; }; then target="$ctarget"; codes="$ccodes"; fi
      [ "$cbad" -lt "$badlimit" ] || failed=$((failed + 1))
    done
    # The page's own looks, only while it answers: compared with the last good run, told, never a reason to roll back.
    if [ "$failed" = 0 ] && [ -n "$vblank" ]; then verify_blank "$plat:$p $url" "$url" "$vaccept" ${bypasshdr[@]+"${bypasshdr[@]}"}; fi
    if [ "$failed" = 0 ] && [ -n "$vconsole" ]; then verify_console "$plat:$p $url" "$url" "$vaccept"; fi
    # The click path runs only against a site that answers. Its failure is the deploy's failure: the countdown below.
    if [ "$failed" = 0 ] && [ -n "$vscript" ]; then
      verify_script "$vscript" "$url" "$p"
      [ "$SCRIPT_STATE" != notrun ] || nothing_checked script "The click path $vscript could not run (a module, the browser or its interpreter is missing), so nothing was checked and nothing is rolled back"
      if [ "$SCRIPT_STATE" = failed ]; then failed=1; swhy="; $SCRIPT_WHY"; fi
    fi
    report() {  # report <healthy> <rolledBack> <cancelled> <exit code>
      if [ "$json" = 1 ]; then
        jq -n --arg p "$p" --arg u "$target" --arg c "$codes" --argjson h "$1" --argjson r "$2" --argjson x "$3" --argjson cs "$cjson" --argjson s "${SENTRY_NEW:-null}" --argjson pg "${PAGE_JSON:-null}" --argjson co "${CONSOLE_JSON:-null}" --arg ss "$SCRIPT_STATE" --argjson sr "${SCRIPT_RC:-0}" \
          '{project:$p, url:$u, codes:($c | split(" ") | map(tonumber)), healthy:$h, rolledBack:$r, cancelled:$x, checks:$cs} + (if $s == null then {} else {sentry:$s} end) + (if $pg == null then {} else {page:$pg} end) + (if $co == null then {} else {console:$co} end) + (if $ss == "" then {} else {script:{healthy:($ss == "ok"), exit:$sr}} end)'
      fi
      # What the live site answered goes to `deploys live-errors`: a failed check can then become a fix pull request the
      # same way an error in the log does. Only the project's own address (not --url), and only real answers: no answer
      # at all may be this Mac's network. At the end, so a rollback never waits for it.
      [ -n "$urlgiven" ] || verify_live_errors
      exit "$4"
    }
    # New Sentry issues since the live deploy (lib/x-sentry.sh): asked before any rollback, decides nothing.
    local SENTRY_NEW=""
    sentry_note() { [ -z "${plat:-}" ] || ! declare -F sentry_new >/dev/null || sentry_new "$plat" "$p" || true; }
    if [ "$failed" = 0 ]; then
      [ "$json" = 1 ] || echo "${GREEN}ok${PLAIN}: $p answers ($codes)."
      sentry_note
      [ -z "$pdkey" ] || verify_alert resolve "$pdkey" "$p" "$codes" "$target"
      report true false false 0
    fi
    [ "$json" = 1 ] || echo "${RED}$p fails its check${PLAIN} ($codes from $target$swhy)."
    sentry_note
    if [ -n "$norb" ]; then
      [ -z "$pdkey" ] || verify_alert trigger "$pdkey" "$p" "$codes" "$target"
      [ "$json" = 1 ] || echo "Not rolled back (--no-rollback)."; report false false false 2
    fi
    # Not one check got any answer (a name not found, a timeout, refused: with the DNS still cached a dropped
    # network only times out) and this Mac cannot reach the network either: nothing was checked, so nothing is
    # rolled back. $codes is the named check only, so every check's codes are read.
    if [[ "$(cat "$vd"/*.codes 2>/dev/null)" != *[1-9]* ]]; then
      nrc=0; curl -sS -o /dev/null --connect-timeout 5 --max-time 8 "${DEPLOYS_NET_PROBE:-http://captive.apple.com}" >/dev/null 2>&1 </dev/null || nrc=$?
      case "$nrc" in 6|7|28) nothing_checked network "This Mac cannot reach the network, so $p was not checked and nothing is rolled back" ;; esac
    fi
    # Told before the countdown: a rollback can take a while, and may fail.
    [ -z "$pdkey" ] || verify_alert trigger "$pdkey" "$p" "$codes" "$target"
    # A host that cannot roll back from here (Fly, Koyeb, Northflank, a deploy hook) gets no countdown: say so at once.
    if ! meta_flag "$plat" rollback; then
      rlabel="$(meta_str "$plat" label 2>/dev/null)"; rlabel="${rlabel:-$plat}"
      rlink="$( ("${plat}_url" "$vid" --dashboard) 2>/dev/null | head -n 1 || true)"; case "$rlink" in https://*) ;; *) rlink="" ;; esac
      [ "$json" = 1 ] || echo "$rlabel cannot roll back from here, so you have to do it yourself${rlink:+: $rlink}" >&2
      journal_add "$plat" "$p" failed "Check failed ($codes$swhy); $rlabel cannot roll back from here"
      report false false false 2
    fi
    stop=""; trap 'stop=1' INT TERM
    for ((s = after; s > 0; s--)); do
      # On a terminal one line that counts down; in a log (no terminal) one line each, not carriage returns.
      if [ -t 2 ]; then printf '\rRolling back %s in %2d s – Ctrl-C to stop ' "$p" "$s" >&2
      else printf 'Rolling back %s in %2d s – Ctrl-C to stop\n' "$p" "$s" >&2; fi
      sleep 1 || true   # Ctrl-C ends sleep with 130: the lines below must still run
      [ -z "$stop" ] || break
    done
    trap - INT TERM
    [ "$after" = 0 ] || ! [ -t 2 ] || echo >&2
    if [ -n "$stop" ]; then
      [ "$json" = 1 ] || echo "Rollback stopped; $p stays on the deploy that failed its check."
      journal_add "$plat" "$p" skipped "Check failed ($codes$swhy), rollback stopped by hand"
      report false false true 2
    fi
    if out="$(DEPLOYS_NO_JOURNAL=1 "$SELF" "$plat" rollback "$vid" --yes 2>&1)"; then
      journal_add "$plat" "$p" other "Rolled back: $target answered $codes$swhy"
      [ "$json" = 1 ] || echo "Rolled back $p to the deploy before."
      report false true false 1
    fi
    echo "$out" >&2
    journal_add "$plat" "$p" failed "Check failed ($codes$swhy) and the rollback failed too"
    report false false false 2
}

# rollback_wait <platform> <provider id> <name> <--timeout or ""> <words and flags of the provider run>...:
# `deploys rollback <p> --wait`, already confirmed. Rolls back, follows the deploy the host names (watch) and then
# checks the site (verify --no-rollback). Exit 0 live and healthy, 1 rollback, deploy or check failed, 3 cannot be
# followed or checked, 4 --timeout. With --json stdout is the rollback's answer; watch and verify talk on stderr.
rollback_wait() {
  local plat="$1" pid="$2" name="$3" max="" out did t0 left lrc misses=0 rc=0 o=1; shift 3
  [ -z "$1" ] || max="$(duration_s "$1")"; shift
  [ "$json" != 1 ] || o=2
  # --json inside: the deploy id is read from the answer.
  out="$(DEPLOYS_JOURNAL_NAME="${name#*:}" "$SELF" "$plat" rollback "$pid" "$@" --yes --json)" || { rc=$?; [ "$json" != 1 ] || printf '%s\n' "$out"; exit "$rc"; }
  if [ "$json" = 1 ]; then printf '%s\n' "$out"; else cli_say rollback "$plat" "$pid" "$out"; fi
  did="$(printf '%s' "$out" | jq -r '.id // empty' 2>/dev/null)" || did=""
  [ -n "$did" ] || { echo "${ERED}Error:${EPLAIN} could not follow $name: the platform named no deploy id. Look later: deploys verify $name --no-rollback" >&2; exit 3; }
  t0=$SECONDS
  # A host whose rollback only moves production to an old deploy (Vercel): that deploy reads "ready" at once,
  # so first wait until production really points at it.
  if declare -F "${plat}_rollback_live" >/dev/null; then
    while :; do
      lrc=0; "${plat}_rollback_live" "$pid" "$did" || lrc=$?
      [ "$lrc" != 0 ] || break
      if [ "$lrc" = 1 ]; then misses=0; else
        misses=$((misses + 1))
        [ "$misses" -lt 5 ] || { echo "${ERED}Error:${EPLAIN} could not ask $plat whether $name serves $did; the rollback itself may be fine" >&2; exit 3; }
      fi
      if [ -n "$max" ] && [ $((SECONDS - t0)) -ge "$max" ]; then
        echo "${ERED}Error:${EPLAIN} $name is not back yet (--timeout): production does not serve $did" >&2; exit 4
      fi
      [ -n "${DEPLOYS_QUIET:-}" ] || [ "$json" = 1 ] || printf '%s  waiting for production to serve %s\n' "$(date +%H:%M:%S)" "$did"
      sleep 6
    done
  fi
  left=""; [ -z "$max" ] || { left=$((max - (SECONDS - t0))); [ "$left" -ge 1 ] || left=1; }
  # The old version going live again is no new release: no Sentry report, no ticket status.
  DEPLOYS_NO_LIVE_HOOKS=1 "$SELF" watch "$name" "$did" ${left:+--timeout "${left}s"} >&"$o" || follow_stopped "$?" "$name" ""
  DEPLOYS_VERIFY_NOW=1 "$SELF" verify "$name" --no-rollback >&"$o" || rc=$?
  [ "$rc" != 2 ] || rc=1   # verify's "failed, not rolled back", as `deploy --verify` reports it
  exit "$rc"
}

# rollback_pin <project>: its known-good pin (lib/x-pin.sh) as JSON, or null.
rollback_pin() { local v=""; ! declare -F pin_get >/dev/null || v="$(pin_get "$1" 2>/dev/null)"; printf '%s\n' "${v:-null}"; }

# rollback_dry <platform> <provider id> <name> [<deploy>]: `deploys rollback <p> --dry-run`. Names the deploy a rollback would
# go back to (its id, commit, age, whether it was live) and starts nothing. A provider with <p>_rollback_target answers
# from the same choice its rollback makes; any other says it cannot tell ahead and shows the last deploys instead.
# `deploy <group> --json` (deploys): the starts so far as one array (GROUP_STARTS), for a group only.
group_json_out() { [ "$json" != 1 ] || [ "$1" -le 1 ] || echo "$GROUP_STARTS"; }
# A start that failed has said why on stderr; that stays the last line for one project.
group_stop() {  # group_stop <project> <members in the group>
  group_json_out "$2"
  [ "$2" -le 1 ] || echo "$1 did not start; the rest of the group was not started." >&2
  exit 1
}

# rollback_args <rollback|cancel> <words after the project>: sets RB_ARGS. A deploy id, --to <id> (the same),
# --yes (nothing to confirm here; taken for scripts), --dry-run for rollback. Anything else starting with -
# would reach the host as a deploy id (`deploys rollback web --yes` posted /rollback/--yes): refused.
rollback_args() {
  local verb="$1" use; shift; RB_ARGS=(); RB_WAIT=""; RB_TIMEOUT=""
  use="Usage: deploys $verb <project> [<deploy>]"; [ "$verb" != rollback ] || use="$use [--dry-run] [--wait [--timeout 30m]]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) ;;
      --wait) [ "$verb" = rollback ] || die_usage "Unknown option --wait. $use"; RB_WAIT=1 ;;
      --timeout) [ "$verb" = rollback ] || die_usage "Unknown option --timeout. $use"
        duration_s "${2:-}" >/dev/null || die_usage "--timeout takes a time: 90s, 30m or 2h. $use"; RB_TIMEOUT="$2"; shift ;;
      --to) [ -n "${2:-}" ] || die_usage "--to takes a deploy id. $use"; RB_ARGS+=("$2"); shift ;;
      --dry-run) [ "$verb" = rollback ] || die_usage "Unknown option --dry-run. $use"; RB_ARGS+=("$1") ;;
      -*) die_usage "Unknown option $1. $use" ;;
      *) RB_ARGS+=("$1") ;;
    esac; shift
  done
  [ -z "$RB_WAIT" ] || case " ${RB_ARGS[*]-} " in *" --dry-run "*) die_usage "--wait does not go with --dry-run, which starts nothing. $use" ;; esac
  local w n=0; for w in ${RB_ARGS[@]+"${RB_ARGS[@]}"}; do [ "$w" = --dry-run ] || n=$((n + 1)); done
  [ "$n" -le 1 ] || die_usage "One deploy at a time. $use"
}

# provider_rb_words <verb> <platform> <id> <name> [<words>...]: `deploys <host> rollback|cancel <name> ...` reads its
# words like the generic form (RB_ARGS): --dry-run only looks and ends here; no other dash word reaches the host as an id.
provider_rb_words() {
  local verb="$1" plat="$2" pid="$3" name="$4" w want=""; shift 4
  rollback_args "$verb" "$@"
  [ -z "$RB_WAIT$RB_TIMEOUT" ] || die_usage "--wait goes with: deploys rollback $name"
  for w in ${RB_ARGS[@]+"${RB_ARGS[@]}"}; do case "$w" in --dry-run) ;; *) [ -n "$want" ] || want="$w" ;; esac; done
  case " ${RB_ARGS[*]-} " in *" --dry-run "*) rollback_dry "$plat" "$pid" "$name" "$want"; exit $? ;; esac
}
# cancel_pick <name> <platform> <id> <words after the project>: without a deploy id among them, RB_ARGS gets the newest
# deploy of the project when it is queued or building (the hosts' cancel endpoints take a deploy id, not a project id);
# a finished one is refused. A host that cannot say leaves the words as they were.
cancel_pick() {
  local name="$1" plat="$2" pid="$3" lt lid lph; shift 3
  [ -z "$(printf '%s\n' "$@" | grep -v '^-' | head -n 1 || true)" ] || return 0
  # watch_line: some hosts answer in tabs, others in JSON (which may be several lines).
  lt="$(watch_line "$("$SELF" "$plat" latest "$pid" 2>/dev/null)")" || lt=""; [ -n "$lt" ] || return 0
  lid="${lt%%$'\t'*}"; lph="${lt#*$'\t'}"; lph="${lph%%$'\t'*}"
  case "$lph" in
    queued|building) RB_ARGS=("$lid" ${RB_ARGS[@]+"${RB_ARGS[@]}"}) ;;
    *) lt="$(watch_line "$("$SELF" "$plat" latest "$pid" --preview 2>/dev/null)")" || lt=""   # a preview is canceled by its id only
      case "${lt#*$'\t'}" in queued*|building*) die "$name: no production deploy is running, but a preview is; nothing was canceled. To cancel it: deploys cancel $name ${lt%%$'\t'*}" ;; esac
      die "$name: no deploy is running (the newest one is ${lph:-none}); nothing was canceled." ;;
  esac
}

rollback_dry() {
  local plat="$1" pid="$2" name="$3" want="${4:-}" label t now
  label="$(meta_str "$plat" label 2>/dev/null)"; [ -n "$label" ] || label="$plat"
  if [ -n "$want" ]; then
    t="$(jq -nc --arg i "$want" '{id:$i, sha:null, createdAt:null, wasLive:null, liveId:null, asked:true}')"
  elif declare -F "${plat}_rollback_target" >/dev/null; then
    t="$("${plat}_rollback_target" "$pid")" || return 1
  else
    if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$name" --arg pl "$label" --argjson pin "$(rollback_pin "$name")" '{project:$p, platform:$pl, target:null, known:false, started:false, pin:$pin}'; return 0; fi
    echo "$label does not say ahead which deploy a rollback of $name goes back to (its rollback picks it). The last deploys:"
    "$SELF" history "$plat:$name" 5 2>/dev/null || "$SELF" history "$name" 5 2>/dev/null || echo "  (the history could not be read)"
    ! declare -F pin_line >/dev/null || pin_line "$name"
    echo "Nothing was rolled back. To do it: deploys rollback $name"
    return 0
  fi
  now="$(date +%s)"
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg p "$name" --arg pl "$label" --argjson now "$now" --argjson pin "$(rollback_pin "$name")" '{project:$p, platform:$pl, known:true, started:false, pin:$pin,
      target:(del(.projectId, .asked) + {ageSeconds:(if (.createdAt | type) == "number" then $now - .createdAt else null end)})}' <<<"$t"
    return 0
  fi
  jq -r --arg p "$name" --arg pl "$label" --argjson now "$now" '
    def ago: if . == null then "unknown" else ($now - .) as $s | if $s < 3600 then "\($s / 60 | floor) min ago" elif $s < 172800 then "\($s / 3600 | floor) h ago" else "\($s / 86400 | floor) days ago" end end;
    (if .asked then "A rollback of \($p) (\($pl)) to the deploy you named:" else "A rollback of \($p) (\($pl)) would go back to:" end),
    "  deploy    \(.id)",
    "  commit    \(if .sha then .sha[0:7] else "unknown" end)",
    "  made      \(if .createdAt then "\(.createdAt | strftime("%Y-%m-%d %H:%M")) UTC (\(.createdAt | ago))" else "unknown" end)",
    "  was live  \(if .wasLive == true then "yes" elif .wasLive == false then "no (never production)" else "unknown" end)",
    (if .liveId then "  live now  \(.liveId)" else empty end)' <<<"$t"
  # Retention removes old deploys: say until when this one is there to go back to (a warning only, no stop).
  if [ "$plat" = vercel ] && declare -F vercel_expires >/dev/null; then
    local x; x="$(vercel_expires "$pid" "$(jq -r .id <<<"$t")" 2>/dev/null)" || x=""
    [[ "$x" =~ ^[0-9]+$ ]] && jq -rn --argjson x "$x" --argjson now "$now" '(($x - $now) / 86400 | floor) as $d
      | "  kept till \($x | strftime("%Y-%m-%d")) by the retention setting\(if $d <= 7 then " - WARNING: gone in \([$d, 0] | max) day\(if ([$d, 0] | max) == 1 then "" else "s" end), then this rollback is not possible" else "" end)"'
  fi
  ! declare -F pin_line >/dev/null || pin_line "$name"
  echo "Nothing was rolled back. To do it: deploys rollback $name${want:+ $want}"
}

# cron_step <minutes>: the nearest interval a cron step keeps exactly (it divides an hour, or whole hours a day; ties go
# to the shorter one). `schedule every` prints it when there is no launchd: */45 would run at :00 and :45.
cron_step() {
  local want="$1" best=1 d diff bestd=999999
  for d in 1 2 3 4 5 6 10 12 15 20 30 60 120 180 240 360 480 720 1440; do
    diff=$(( d > want ? d - want : want - d ))
    if [ "$diff" -lt "$bestd" ]; then best="$d"; bestd="$diff"; fi
  done
  echo "$best"
}

# follow_stopped <watch's exit code> <project> <what follows>: the end of `deploy --wait` when watch did not end live.
# 3 is "the platform could not be asked" (the deploy may be fine), 4 is --timeout (it may still go live).
follow_stopped() {
  if [ "$1" = 3 ]; then echo "${ERED}Error:${EPLAIN} could not follow $2 to the end$3" >&2; exit 3; fi
  if [ "$1" = 4 ]; then echo "${ERED}Error:${EPLAIN} $2 is not live yet (--timeout)$3" >&2; exit 4; fi
  die "$2 did not go live$3"
}
