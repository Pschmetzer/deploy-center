# shellcheck shell=bash
# lib/x-local-apps.sh — `deploys local-apps`: Mac apps of your own, built and installed again after a merge.
#
#   deploys local-apps [status] [--json]      each app: what is installed, what waits, whether updates are automatic
#   deploys local-apps run <app> --yes        fetch, build, install and restart this one now
#   deploys local-apps tick --yes             one pass over all apps (what the schedule runs every minute)
#   deploys local-apps schedule on|off|status turning it on is the consent to build by itself
#
# Off without local-apps.json in the config folder:
#   {"apps": [{"name": "Shop Helper", "repo": "~/Code/shop-helper", "branch": "main", "build": "./build.sh",
#              "product": "build/Shop Helper.app", "install": "~/Applications/Shop Helper.app"}]}
# A newer commit on the branch is built in a temporary worktree while the load guard is green, and put in place with a
# rename; the version before stays beside it. A running app is asked to quit (never killed) once you have not used it for
# 5 minutes, then opened again; one that does not quit is asked again 10 minutes later. If the new one does not stay
# open, the version before comes back and that commit is left alone. An app that is not running is not opened.
# Sourced by deploys; uses dispatch_green (lib/x-dispatch.sh), job_on, job_lock, git_net, limit_run, build_secret_env,
# journal_add, af_notify, atomic_write, require_write, die, die_usage.
# x-command: local-apps | your own Mac apps built, installed and restarted after a merge, with the version before kept | deploys local-apps [status|run <app> --yes|tick --yes|schedule on|off|status] [--json]
# shellcheck source=lib/netbound.sh
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"

LOCALAPPS_FILE="$CONFIG_DIR/local-apps.json"
LOCALAPPS_STATE="$CONFIG_DIR/local-apps-state.json"
LOCALAPPS_LABEL="app.deploycenter.local-apps"
LOCALAPPS_USAGE='Usage: deploys local-apps [status|run <app> --yes|tick --yes|schedule on|off|status] [--json]'

localapps_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
localapps_secs() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_LOCALAPPS_WAIT:-}" ]; then echo "$DEPLOYS_LOCALAPPS_WAIT"; else echo "$1"; fi; }

# localapps_list: the valid entries, one JSON object a line, "~" already the home folder. A bad one is named on stderr.
localapps_list() {
  [ -s "$LOCALAPPS_FILE" ] || return 0
  jq -e '.apps | type == "array"' "$LOCALAPPS_FILE" >/dev/null 2>&1 || die "$LOCALAPPS_FILE is not {\"apps\": [...]} (damaged JSON?)"
  jq -c --arg h "$HOME" '.apps[] | objects
    | def s: if type == "string" then sub("^~/"; $h + "/") else "" end;
    {name: (.name // "" | tostring), repo: (.repo | s), branch: (.branch // "main" | tostring), build: (.build // "" | tostring),
     install: (.install | s | sub("/$"; "")), product: (.product // "build/\(.name).app" | tostring)}' "$LOCALAPPS_FILE" \
    | while IFS= read -r a; do
        if jq -e '(.name | test("^[^/\\\\\"]+$")) and (.repo | startswith("/")) and (.branch | test("^[A-Za-z0-9._][A-Za-z0-9._/-]*$")) and .build != ""
            and (.install | test("^/.+/[^/]+\\.app$")) and (.product | test("\\.app/?$") and (startswith("/") | not) and (test("(^|/)\\.\\.(/|$)") | not))' <<<"$a" >/dev/null; then
          printf '%s\n' "$a"
        else echo "local-apps: entry \"$(jq -r .name <<<"$a")\" in $LOCALAPPS_FILE is not complete (name, repo folder, build, product, install ending in .app); skipped." >&2; fi
      done
}

localapps_state() { { [ -s "$LOCALAPPS_STATE" ] && jq -c 'if type == "object" then . else {} end' "$LOCALAPPS_STATE" 2>/dev/null; } || echo '{}'; }
localapps_get() { localapps_state | jq -r --arg a "$1" --arg k "$2" '.[$a][$k] // empty'; }
# localapps_set <app> <jq filter on the app's entry> [jq args]
localapps_set() {
  local a="$1" f="$2"; shift 2
  ( umask 077; localapps_state | jq -c --arg a "$a" "$@" ".[\$a] = ((.[\$a] // {}) | $f)" | atomic_write "$LOCALAPPS_STATE" )
}
# localapps_say <app> <words>: once, not again every minute while nothing changes (the job log and the app show the last line).
localapps_say() {
  [ "$LOCALAPPS_FORCE" != 1 ] && [ "$(localapps_get "$1" said)" = "$2" ] && return 0
  localapps_set "$1" '.said = $w' --arg w "$2"
  echo "[$(date '+%Y-%m-%d %H:%M')] $1: $2"
}

# The path goes to awk in its environment: a grep for it would find its own command line.
localapps_running() { ps -axo command= 2>/dev/null | P="$1/Contents/MacOS/" awk 'index($0, ENVIRON["P"]) { f = 1 } END { exit !f }'; }
# localapps_in_use <install>: the app is in front and there was input in the last 5 minutes.
localapps_in_use() {
  local front idle
  front="$(lsappinfo info -only bundlepath "$(lsappinfo front 2>/dev/null)" 2>/dev/null)" || front=""
  case "$front" in *"\"$1\""*) ;; *) return 1 ;; esac
  idle="$(ioreg -c IOHIDSystem 2>/dev/null | awk '/HIDIdleTime/ { printf "%d", $NF / 1000000000; exit }')"
  [ "${idle:-0}" -lt 300 ]
}
# localapps_wait <running|gone> <install> <seconds>
localapps_wait() {
  local i=0 max="$3"
  while :; do
    if localapps_running "$2"; then [ "$1" != running ] || return 0; else [ "$1" != gone ] || return 0; fi
    [ "$i" -lt "$max" ] || return 1
    sleep 1; i=$((i + 1))
  done
}

localapps_previous() { printf '%s/.%s.previous' "${1%/*}" "${1##*/}"; }

# localapps_build <app JSON> <commit>: builds in a temporary worktree and puts the result at <install> by renames.
# 0 done; 1 the build or the copy failed (the log says why), nothing changed.
localapps_build() {
  local a="$1" sha="$2" name repo install product build tmp log new prev rc=0 v cleanenv=()
  name="$(jq -r .name <<<"$a")"; repo="$(jq -r .repo <<<"$a")"; install="$(jq -r .install <<<"$a")"
  product="$(jq -r .product <<<"$a")"; build="$(jq -r .build <<<"$a")"
  mkdir -p "$CONFIG_DIR/local-apps"; chmod 700 "$CONFIG_DIR/local-apps"
  log="$CONFIG_DIR/local-apps/$(printf '%s' "$name" | tr -c 'A-Za-z0-9._-' '_').log"
  tmp="$(mktemp -d)"
  git -C "$repo" -c core.hooksPath=/dev/null worktree add -q --detach "$tmp/w" "$sha" </dev/null >"$log" 2>&1 || { rm -rf "$tmp"; return 1; }
  # A build needs no token of this shell.
  while IFS= read -r v; do [ -z "$v" ] || cleanenv+=(-u "$v"); done < <(! declare -F build_secret_env >/dev/null || build_secret_env)
  ( cd "$tmp/w" && limit_run 1800 "local-apps: build stopped after 30 minutes" env ${cleanenv[@]+"${cleanenv[@]}"} bash -c "$build" ) </dev/null >>"$log" 2>&1 || rc=$?
  new="${install%/*}/.${install##*/}.new"; prev="$(localapps_previous "$install")"
  if [ "$rc" = 0 ] && [ -d "$tmp/w/$product/Contents/MacOS" ]; then
    mkdir -p "${install%/*}" && rm -rf "$new" && if command -v ditto >/dev/null 2>&1; then ditto "$tmp/w/$product" "$new"; else cp -Rp "$tmp/w/$product" "$new"; fi >>"$log" 2>&1 || rc=1
  else [ "$rc" != 0 ] || echo "local-apps: the build left no app at $product" >>"$log"; rc=1; fi
  git -C "$repo" worktree remove --force "$tmp/w" >/dev/null 2>&1 || true
  rm -rf "$tmp"
  [ "$rc" = 0 ] || { rm -rf "$new"; return 1; }
  # An update on top of one that was never restarted keeps the last version that ran, not the untried one.
  if [ -d "$install" ] && [ -z "$(localapps_get "$name" since)" ]; then
    rm -rf "$prev" && mv "$install" "$prev" || { rm -rf "$new"; return 1; }
    localapps_set "$name" '.previous = (.installed // "")'
  else rm -rf "$install"; fi
  mv "$new" "$install" || { [ ! -d "$prev" ] || mv "$prev" "$install"; return 1; }
}

# localapps_rollback <app> <install> <commit that failed>: the version before comes back and is opened.
localapps_rollback() {
  local prev; prev="$(localapps_previous "$2")"
  localapps_set "$1" '.bad = $s | del(.since, .used, .refused)' --arg s "$3"
  if [ ! -d "$prev" ]; then localapps_say "$1" "the new version does not stay open, and there is no version before it"; return 1; fi
  rm -rf "$2" && mv "$prev" "$2" || { localapps_say "$1" "the version before could not be put back: $prev"; return 1; }
  localapps_set "$1" '.installed = (.previous // "") | del(.previous)'
  open "$2" >/dev/null 2>&1 || true
  localapps_say "$1" "${3:0:7} did not stay open: the version before is back"
  journal_add cli "$1" other "local-apps: ${3:0:7} did not stay open, the version before is back" 2>/dev/null || true
  ! declare -F af_notify >/dev/null || af_notify "$1: the new version did not stay open. The version before is back." >/dev/null || true
  return 1
}

# localapps_restart <app JSON>: an installed update whose app still runs the version before.
localapps_restart() {
  local name install now used refused sha
  name="$(jq -r .name <<<"$1")"; install="$(jq -r .install <<<"$1")"; now="$(localapps_now)"
  [ -n "$(localapps_get "$name" since)" ] || return 0
  sha="$(localapps_get "$name" installed)"
  if ! localapps_running "$install"; then
    localapps_set "$name" 'del(.since, .used, .refused)'
    localapps_say "$name" "${sha:0:7} is installed; the app is closed and was not opened"; return 0
  fi
  if [ "$LOCALAPPS_FORCE" != 1 ]; then
    if localapps_in_use "$install"; then localapps_set "$name" '.used = $n' --argjson n "$now"; fi
    used="$(localapps_get "$name" used)"
    if [ $((now - ${used:-0})) -lt 300 ]; then localapps_say "$name" "${sha:0:7} is installed; restarts when you have not used the app for 5 minutes"; return 0; fi
    refused="$(localapps_get "$name" refused)"
    [ -z "$refused" ] || [ $((now - refused)) -ge 600 ] || return 0
  fi
  # Asked, never killed: an app with unsaved work may say no.
  limit_run 20 "" "$(type -P osascript)" -e 'on run argv' -e 'tell application (item 1 of argv) to quit' -e 'end run' "$name" >/dev/null 2>&1 || true
  if ! localapps_wait gone "$install" "$(localapps_secs 30)"; then
    localapps_set "$name" '.refused = $n' --argjson n "$now"
    localapps_say "$name" "the app did not quit; asked again in 10 minutes"; return 0
  fi
  open "$install" >/dev/null 2>&1 || true
  # Running, and still there a few seconds later: a crash at start is not "runs".
  if localapps_wait running "$install" "$(localapps_secs 30)" && sleep "$(localapps_secs 10)" && localapps_running "$install"; then
    localapps_set "$name" 'del(.since, .used, .refused)'
    localapps_say "$name" "restarted with ${sha:0:7}"
    journal_add cli "$name" other "local-apps: updated to ${sha:0:7} and restarted" 2>/dev/null || true
    return 0
  fi
  localapps_rollback "$name" "$install" "$sha"
}

# localapps_app <app JSON>: one pass. LOCALAPPS_FORCE=1 (run): fetch now, no wait for the load or for you.
localapps_app() {
  local a="$1" name repo branch install sha now fetched why
  name="$(jq -r .name <<<"$a")"; repo="$(jq -r .repo <<<"$a")"; branch="$(jq -r .branch <<<"$a")"; install="$(jq -r .install <<<"$a")"
  now="$(localapps_now)"
  git -C "$repo" rev-parse --git-dir >/dev/null 2>&1 || { localapps_say "$name" "$repo is not a git checkout"; return 1; }
  fetched="$(localapps_get "$name" fetched)"
  if [ "$LOCALAPPS_FORCE" = 1 ] || [ $((now - ${fetched:-0})) -ge 600 ]; then
    if git_net -C "$repo" -c core.hooksPath=/dev/null fetch -q --no-tags origin "+refs/heads/$branch:refs/remotes/origin/$branch" </dev/null >/dev/null 2>&1; then
      localapps_set "$name" '.fetched = $n' --argjson n "$now"
    else localapps_say "$name" "could not fetch origin/$branch"; fi
  fi
  sha="$(git -C "$repo" rev-parse -q --verify "refs/remotes/origin/$branch^{commit}" 2>/dev/null)" || { localapps_say "$name" "origin/$branch is not there"; return 1; }
  # "run" tries a commit that failed before once more; the schedule leaves it.
  if { [ "$sha" != "$(localapps_get "$name" installed)" ] || [ ! -d "$install" ]; } && { [ "$LOCALAPPS_FORCE" = 1 ] || [ "$sha" != "$(localapps_get "$name" bad)" ]; }; then
    if [ "$LOCALAPPS_FORCE" != 1 ] && ! why="$(dispatch_green)"; then
      localapps_say "$name" "${sha:0:7} waits for the Mac: $why"
    else
      localapps_say "$name" "building ${sha:0:7}"
      if ! localapps_build "$a" "$sha"; then
        localapps_set "$name" '.bad = $s' --arg s "$sha"
        localapps_say "$name" "${sha:0:7} could not be built or installed (log: $CONFIG_DIR/local-apps/); the version before stays"
        ! declare -F af_notify >/dev/null || af_notify "$name: ${sha:0:7} could not be built. The version before stays." >/dev/null || true
        return 1
      fi
      # "used" starts now: the app is watched for 5 minutes before it is asked to quit.
      localapps_set "$name" '.installed = $s | .since = $n | .used = $n | del(.bad, .refused)' --arg s "$sha" --argjson n "$now"
      localapps_say "$name" "installed ${sha:0:7}"
      localapps_running "$install" || { localapps_set "$name" 'del(.since, .used)'; return 0; }
    fi
  elif [ "$LOCALAPPS_FORCE" = 1 ] && [ -z "$(localapps_get "$name" since)" ]; then
    localapps_say "$name" "up to date (${sha:0:7})"
  fi
  localapps_restart "$a"
}

localapps_scheduled() {
  [ -f "$(job_plist "$LOCALAPPS_LABEL")" ] && { ! command -v launchctl >/dev/null 2>&1 || launchctl print "gui/$(id -u)/$LOCALAPPS_LABEL" >/dev/null 2>&1; }
}

localapps_status() {
  local a name install sha running out='[]' on=false
  ! localapps_scheduled || on=true
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    name="$(jq -r .name <<<"$a")"; install="$(jq -r .install <<<"$a")"
    running=false; ! localapps_running "$install" || running=true
    sha="$(git -C "$(jq -r .repo <<<"$a")" rev-parse -q --verify "refs/remotes/origin/$(jq -r .branch <<<"$a")^{commit}" 2>/dev/null)" || sha=""
    out="$(jq -c --argjson a "$a" --argjson s "$(localapps_state)" --arg h "$sha" --argjson r "$running" \
      '($s[$a.name] // {}) as $e | . + [{name: $a.name, install: $a.install, installed: ($e.installed // null), latest: (if $h == "" then null else $h end),
        running: $r, restartPending: ($e.since != null), last: ($e.said // null)}]' <<<"$out")"
  done < <(localapps_list)
  if [ "${json:-0}" = 1 ]; then jq -n --argjson a "$out" --argjson on "$on" '{scheduled: $on, apps: $a}'; return 0; fi
  if [ "$(jq length <<<"$out")" = 0 ]; then echo "Off: no app in $LOCALAPPS_FILE."; return 0; fi
  jq -r '.[] | "\(.name)  installed \(.installed // "?" | .[0:7]), latest known \(.latest // "?" | .[0:7])\(if .running then ", running" else "" end)\(if .restartPending then ", restart pending" else "" end)\(if .last then "  (\(.last))" else "" end)"' <<<"$out"
  [ "$on" = true ] || echo "Automatic updates are off: deploys local-apps schedule on"
}

x_local_apps_main() {
  local sub="${1:-status}" app="" yes="" a found="" rc=0 lock
  [ "$#" -eq 0 ] || shift
  LOCALAPPS_FORCE=0
  case "$sub" in
    status) [ "$#" -eq 0 ] || die_usage "$LOCALAPPS_USAGE"; localapps_status; return ;;
    schedule)
      case "${1:-status}" in
        on) require_write "local-apps schedule"; [ -s "$LOCALAPPS_FILE" ] || die "Write your apps into $LOCALAPPS_FILE first (docs/CLI.md)."
            job_on "$LOCALAPPS_LABEL" 60 DeployCenter-local-apps local-apps tick --yes
            ! command -v launchctl >/dev/null 2>&1 || echo "Deploy Center now updates these apps after a merge (log: ~/Library/Logs/DeployCenter-local-apps.log)." ;;
        off) job_off "$LOCALAPPS_LABEL"; echo "Local apps are no longer updated by themselves." ;;
        status) if localapps_scheduled; then echo on; else echo off; fi ;;
        *) die_usage "$LOCALAPPS_USAGE" ;;
      esac
      return ;;
    run|tick) ;;
    *) die_usage "$LOCALAPPS_USAGE" ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes|-y) yes=1 ;;
      -*) die_usage "$LOCALAPPS_USAGE" ;;
      *) [ "$sub" = run ] && [ -z "$app" ] || die_usage "$LOCALAPPS_USAGE"; app="$1" ;;
    esac
    shift
  done
  [ "$sub" != run ] || { [ -n "$app" ] || die_usage "$LOCALAPPS_USAGE"; LOCALAPPS_FORCE=1; }
  [ -n "$yes" ] || die_usage "deploys local-apps $sub builds and restarts apps: add --yes."
  require_write "local-apps $sub"
  [ -s "$LOCALAPPS_FILE" ] || { [ "$sub" = tick ] && return 0; die "Off: there is no $LOCALAPPS_FILE."; }
  mkdir -p "$CONFIG_DIR/locks"; lock="$CONFIG_DIR/locks/local-apps"
  job_lock "$lock" || { [ "$sub" = tick ] && return 0; die "An update is running already; try again in a moment."; }
  trap_fn job_unlock "$lock"
  while IFS= read -r a; do
    [ -n "$a" ] || continue
    [ -z "$app" ] || [ "$(jq -r .name <<<"$a")" = "$app" ] || continue
    found=1
    localapps_app "$a" </dev/null || rc=1
  done < <(localapps_list)
  [ -z "$app" ] || [ -n "$found" ] || die "No app \"$app\" in $LOCALAPPS_FILE."
  [ "$sub" = tick ] || return "$rc"
}
