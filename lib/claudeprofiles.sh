# shellcheck shell=bash
# lib/claudeprofiles.sh — saved Claude accounts for Deploy Center's own Claude calls (conflicts, fixes, the limit probe).
#
#   deploys prs claude accounts [--json]   the saved accounts: name, email, plan, weekly use when known, which is in use
#   deploys prs claude add <name> [--no-open] a new account folder; opens Terminal to sign in to it once (claude auth login)
#   deploys prs claude login <name>        sign in to that folder again (Terminal)
#   deploys prs claude use <name|default>  the account Deploy Center uses from now on; default = the CLI's own login
#   deploys prs claude remove <name>       signs that folder out and deletes it
#
#   deploys prs claude plan [--probe] [--json]  every account: week used, reset, which is next (--probe asks each
#                                          account first, one tiny Claude call each)
#   deploys prs claude auto on|off|status  switch by itself: always the account with room whose week resets soonest, so
#                                          no weekly quota runs out unused; a full or blocked one is left ("auto" in claude.json)
#   deploys prs claude auto run            probe the account in use and switch if another one is due (the perf agent, 15 min)
#
# Each account is its own CLI folder (CLAUDE_CONFIG_DIR) under claude-profiles/ in the config folder: signed in once,
# kept. `deploys` exports the one in use (claude.json .active). Nothing switches by itself unless `auto` is on.
# The Claude app keeps its own account. Weekly use per email comes from the limit probe (claude-usage.json).

cp_file() { printf '%s' "$CONFIG_DIR/claude.json"; }
cp_dir() { printf '%s' "${CLAUDE_PROFILES_DIR:-$CONFIG_DIR/claude-profiles}"; }
cp_active() { jq -r '.active // "default"' "$(cp_file)" 2>/dev/null || echo default; }
cp_name_ok() { [[ "${1:-}" =~ ^[A-Za-z0-9_-]{1,32}$ ]] && [ "$1" != default ]; }

# cp_auth <folder or "">: {"loggedIn", "email", "plan"} of that CLI folder ("" = the CLI's own login). Local, no network.
cp_auth() {
  local b; b="$(sc_claude_bin 2>/dev/null)"; [ -n "$b" ] || { echo '{"loggedIn":false}'; return; }
  # A signed-out CLI can print its JSON and exit 1: that exit must not add the fallback as a second line.
  { if [ -n "$1" ]; then CLAUDE_CONFIG_DIR="$1" perl -e 'alarm shift; exec @ARGV or die' 10 "$b" auth status </dev/null 2>/dev/null
  else env -u CLAUDE_CONFIG_DIR perl -e 'alarm shift; exec @ARGV or die' 10 "$b" auth status </dev/null 2>/dev/null; fi || true; } \
    | jq -c '{loggedIn: (.loggedIn == true), email: (.email // ""), plan: (.planTier // .subscriptionType // "")}' 2>/dev/null \
    | tail -1 | grep . || echo '{"loggedIn":false}'
}

cp_list_json() {
  local d act n rows="[]" a usage
  d="$(cp_dir)"; act="$(cp_active)"
  usage="$(jq -c 'if type == "object" then . else {} end' "$CONFIG_DIR/claude-usage.json" 2>/dev/null)" || usage=""
  [ -n "$usage" ] || usage='{}'
  local t; t="$(mktemp -d)"
  cp_auth "" > "$t/default" </dev/null &
  for n in "$d"/*/; do
    [ -d "$n" ] || continue; n="${n%/}"; n="${n##*/}"; cp_name_ok "$n" || continue
    cp_auth "$d/$n" > "$t/p-$n" </dev/null &
  done
  wait
  a="$(cat "$t/default")"
  rows="$(jq -c --argjson a "$a" --arg act "$act" '. + [{name: "default", folder: null} + $a + {active: ($act == "default")}]' <<<"$rows")"
  for n in "$d"/*/; do
    [ -d "$n" ] || continue; n="${n%/}"; n="${n##*/}"; cp_name_ok "$n" || continue
    a="$(cat "$t/p-$n" 2>/dev/null)"; [ -n "$a" ] || a="$(cp_auth "$d/$n")"
    rows="$(jq -c --argjson a "$a" --arg n "$n" --arg act "$act" '. + [{name: $n, folder: $n} + $a + {active: ($act == $n)}]' <<<"$rows")"
  done
  rm -rf "${t:?}"
  # A week whose reset time has passed is used up no more: an account not in use is not probed, so its last
  # figure (e.g. 100 %) stayed until someone switched to it. Past the reset it counts as 0 %, next reset a week on.
  jq -c --argjson u "$usage" --argjson now "$(if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${CP_NOW:-}" ]; then echo "$CP_NOW"; else date +%s; fi)" 'map(. + {usage: (if (.email // "") != "" then $u[.email] else null end)}
      | if (.usage.resetsAt // null) != null and .usage.resetsAt <= $now
        then .usage += {week: 0, resetsAt: (.usage.resetsAt + 604800 * (((($now - .usage.resetsAt) / 604800) | floor) + 1)), reset: true}
        else . end)' <<<"$rows"
}

# cp_terminal_login <folder>: opens Terminal with the sign-in for that folder (the person signs in there, in the browser).
cp_terminal_login() {
  local cmd; cmd="CLAUDE_CONFIG_DIR=$(printf '%q' "$1") $(printf '%q' "$(sc_claude_bin)") auth login"
  if [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "would open Terminal: $cmd"; return 0; fi
  osascript -e "tell application \"Terminal\" to do script \"$(printf '%s' "$cmd" | sed 's/\\/\\\\/g; s/"/\\"/g')\"" -e 'tell application "Terminal" to activate' >/dev/null 2>&1 \
    || echo "Run this in Terminal: $cmd"
}

# Asks every signed-in account once, so the plan has its current use (the account in use last: the probe's own file,
# claude-account.json, then describes it again).
cp_probe_all() {
  local d cur n
  d="$(cp_dir)"; cur="$(cp_active)"
  for n in default "$d"/*/; do
    [ "$n" = default ] || { [ -d "$n" ] || continue; n="${n%/}"; n="${n##*/}"; cp_name_ok "$n" || continue; }
    [ "$n" = "$cur" ] || cp_probe_one "$n"
  done
  cp_probe_one "$cur"
}
cp_probe_one() {  # cp_probe_one <name>: in its own shell, so the account of this run stays
  ( if [ "$1" = default ]; then unset CLAUDE_CONFIG_DIR; else CLAUDE_CONFIG_DIR="$(cp_dir)/$1"; export CLAUDE_CONFIG_DIR; fi
    prs_claude_probe ) >/dev/null 2>&1 || true
}

# The plan from cp_rank's list (stdin): {auto, next, accounts}. next is null when no account has room.
cp_plan() {
  jq -c --argjson auto "$(if cp_auto_on; then echo true; else echo false; fi)" '
    {auto: $auto, next: ([.[] | select(.ready)][0].name // null),
     accounts: [.[] | {name, active: (.active == true), ready, week: (.usage.week // null), resetsAt: (.usage.resetsAt // null),
                       blockedUntil: (.usage.blockedUntil // null)}]}'
}
cp_plan_print() {  # stdin: cp_plan
  LC_ALL=C jq -r '
    def when: if . == null then "reset unknown" else "resets \(strflocaltime("%a %d %b %H:%M"))" end;
    .next as $n | (.accounts[] | "\(if .name == $n then "next" else "    " end)  \(.name)\(if .active then " (in use)" else "" end): "
      + (if .week == null then "use unknown" else "\(.week * 100 | floor) % used" end) + ", " + (.resetsAt | when)
      + (if .ready then "" else " - full or signed out" end)),
    (if $n == null then "No account has room right now." else "Use \($n) next: its unused quota runs out first." end),
    (if .auto then "Switching by itself is on." else "Switch by itself: deploys prs claude auto on" end)'
}

# cp_set <key> <value>: one setting in claude.json, the others kept ("true"/"false" become booleans).
cp_set() {
  local old; old="$(jq -c 'if type == "object" then . else {} end' "$(cp_file)" 2>/dev/null)" || old=""
  [ -n "$old" ] || old='{}'
  jq -c --arg k "$1" --arg v "$2" '.[$k] = (if $v == "true" then true elif $v == "false" then false else $v end)' <<<"$old" \
    | atomic_write "$(cp_file)"
}
cp_auto_on() { [ "$(jq -r '.auto // false' "$(cp_file)" 2>/dev/null)" = true ]; }

# The accounts in the order they should be used (stdin: cp_list_json): signed in, the week not used up and not blocked
# first, among them the soonest reset (its unused quota runs out first), then the one in use. One row per email.
cp_rank() {
  jq -c --argjson now "$(if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${CP_NOW:-}" ]; then echo "$CP_NOW"; else date +%s; fi)" '
    [.[] | . + {ready: (.loggedIn and (.usage.week // 0) < 0.995 and (.usage.blockedUntil // 0) <= $now)}]
    | group_by(if (.email // "") == "" then .name else .email end) | map(sort_by(.active | not)[0])
    | sort_by([(.ready | not), (.usage.resetsAt // 1e12), (.active | not)])'
}

# Takes the first ready account when it is not the one in use: saved, exported for this run, noted and told.
CP_SWITCHED=""
cp_switch() {
  CP_SWITCHED=""
  local list cur next
  list="$(cp_list_json | cp_rank)" || return 0
  cur="$(cp_active)"
  next="$(jq -r '[.[] | select(.ready)][0] | if . == null or .active then "" else .name end' <<<"$list")"
  [ -n "$next" ] && [ "$next" != "$cur" ] || return 0
  cp_set active "$next" || return 0
  if [ "${DEPLOYS_KEEP_CLAUDE_CONFIG:-}" != 1 ]; then
    if [ "$next" = default ]; then unset CLAUDE_CONFIG_DIR; else CLAUDE_CONFIG_DIR="$(cp_dir)/$next"; export CLAUDE_CONFIG_DIR; fi
  fi
  CP_SWITCHED="$next"
  echo "Claude account: $cur -> $next"
  journal_add claude "account" other "Claude account switched from $cur to $next" 2>/dev/null || true
  ! declare -F af_notify >/dev/null || af_notify "Deploy Center uses the Claude account $next now (was $cur). / Claude-Konto gewechselt: jetzt $next." >/dev/null
}

# From perf tick, every 15 minutes, in the background (the probe is one tiny Claude call).
cp_auto_tick() {
  declare -F compact_tick >/dev/null && compact_tick
  cp_auto_on || return 0
  local stamp="$PERF_DIR/claude-auto.stamp" now last
  now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ $(( now - last )) -ge 900 ] || return 0
  declare -F disk_detach >/dev/null || return 0
  mkdir -p "$PERF_DIR"; echo "$now" > "$stamp"
  disk_detach "$PERF_DIR/clean.log" prs claude auto run
}

prs_profiles_main() {
  local d; d="$(cp_dir)"
  case "${1:-accounts}" in
    accounts)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then cp_list_json; return; fi
      cp_list_json | jq -r '.[] | "\(if .active then "*" else " " end) \(.name)  \(if .loggedIn then "\(.email) (\(.plan))" else "not signed in" end)\(if .usage.week != null then "  week \((.usage.week * 100) | floor) %" else "" end)"' ;;
    add|login)
      cp_name_ok "${2:-}" || die_usage "deploys prs claude $1 <name> (letters, digits, - and _)"
      [ "$1" = login ] || [ ! -d "$d/$2" ] || die "An account named $2 is there already: deploys prs claude login $2"
      # Before the folder exists: without the CLI the sign-in cannot run, and a second `add` would say "there already".
      [ -n "$(sc_claude_bin)" ] || die "The Claude Code CLI is not installed: npm i -g @anthropic-ai/claude-code, then deploys prs claude $1 $2"
      mkdir -p "$d/$2" && chmod 700 "$d" "$d/$2"
      if [ "${3:-}" = --no-open ]; then printf '%s\n' "$d/$2"; return 0; fi   # the app opens its own sign-in window
      cp_terminal_login "$d/$2"
      echo "Sign in to the account in the Terminal window (browser). Then: deploys prs claude use $2" ;;
    use)
      [ "${2:-}" = default ] || { cp_name_ok "${2:-}" && [ -d "$d/$2" ]; } || die_usage "deploys prs claude use <name|default> (deploys prs claude accounts)"
      cp_set active "$2" || die "Could not write $(cp_file)"
      echo "Deploy Center uses the Claude account $2 from now on."
      PRS_CLAUDE=""; : "$PRS_CLAUDE" ;;   # read again by prs_claude_down (lib/prsfix.sh)
    remove)
      cp_name_ok "${2:-}" && [ -d "$d/$2" ] || die_usage "deploys prs claude remove <name>"
      local out_ok=1
      CLAUDE_CONFIG_DIR="$d/$2" perl -e 'alarm shift; exec @ARGV or die' 20 "$(sc_claude_bin)" auth logout </dev/null >/dev/null 2>&1 || out_ok=""
      rm -rf "${d:?}/$2"
      [ "$(cp_active)" != "$2" ] || cp_set active default
      echo "Removed $2."
      [ -n "$out_ok" ] || echo "Signing out failed: its sign-in may still be in the keychain (Keychain Access, search \"Claude Code-credentials\")." >&2 ;;
    plan)
      local probe="" j="" a
      for a in "${@:2}"; do case "$a" in --probe) probe=1 ;; --json) j=1 ;; *) die_usage "deploys prs claude plan [--probe] [--json]" ;; esac; done
      [ -z "$probe" ] || cp_probe_all
      local p; p="$(cp_list_json | cp_rank | cp_plan)" || return 1
      if [ -n "$j" ] || [ "${json:-0}" = 1 ]; then echo "$p"; else cp_plan_print <<<"$p"; fi ;;
    auto)
      case "${2:-status}" in
        on) cp_set auto true && echo "Deploy Center switches by itself to the account with room whose week resets soonest." ;;
        off) cp_set auto false && echo "The Claude account stays as picked." ;;
        status) on_json cp_auto_on || if cp_auto_on; then echo on; else echo off; fi ;;
        run) prs_claude_probe; cp_switch; [ -n "$CP_SWITCHED" ] || echo "Staying with $(cp_active)." ;;
        *) die_usage "deploys prs claude auto on|off|status|run" ;;
      esac ;;
    *) die_usage "deploys prs claude accounts [--json] | plan [--probe] | auto on|off|status | add <name> | login <name> | use <name|default> | remove <name>" ;;
  esac
}

# The model of each kind of Claude run: checks and summaries run on Haiku, only runs that repair code on Sonnet.
# models.json in the config folder overrides one kind: {"scan":"sonnet","autofix":"opus","conflicts":…,"checkfix":…}.
claude_model() {  # claude_model <kind> <default>
  local m=""
  [ ! -f "$CONFIG_DIR/models.json" ] || m="$(jq -r --arg k "$1" '.[$k] // empty | strings | select(test("^[A-Za-z0-9._-]+$"))' "$CONFIG_DIR/models.json" 2>/dev/null)" || m=""
  printf '%s' "${m:-$2}"
}
