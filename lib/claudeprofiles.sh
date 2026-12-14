# shellcheck shell=bash
# lib/claudeprofiles.sh — saved Claude accounts for Deploy Center's own Claude calls (conflicts, fixes, the limit probe).
#
#   deploys prs claude accounts [--json]   the saved accounts: name, email, plan, weekly use when known, which is in use
#   deploys prs claude add <name> [--no-open] a new account folder; opens Terminal to sign in to it once (claude auth login)
#   deploys prs claude login <name>        sign in to that folder again (Terminal)
#   deploys prs claude use <name|default>  the account Deploy Center uses from now on; default = the CLI's own login
#   deploys prs claude remove <name>       signs that folder out and deletes it
#
# Each account is its own CLI folder (CLAUDE_CONFIG_DIR) under claude-profiles/ in the config folder: signed in once,
# kept. `deploys` exports the one in use (claude.json .active). Nothing switches by itself: the person picks.
# The Claude app keeps its own account. Weekly use per email comes from the limit probe (claude-usage.json).

cp_file() { printf '%s' "$CONFIG_DIR/claude.json"; }
cp_dir() { printf '%s' "${CLAUDE_PROFILES_DIR:-$CONFIG_DIR/claude-profiles}"; }
cp_active() { jq -r '.active // "default"' "$(cp_file)" 2>/dev/null || echo default; }
cp_name_ok() { [[ "${1:-}" =~ ^[A-Za-z0-9_-]{1,32}$ ]] && [ "$1" != default ]; }

# cp_auth <folder or "">: {"loggedIn", "email", "plan"} of that CLI folder ("" = the CLI's own login). Local, no network.
cp_auth() {
  local b; b="$(sc_claude_bin 2>/dev/null)"; [ -n "$b" ] || { echo '{"loggedIn":false}'; return; }
  if [ -n "$1" ]; then CLAUDE_CONFIG_DIR="$1" perl -e 'alarm shift; exec @ARGV or die' 10 "$b" auth status </dev/null 2>/dev/null
  else env -u CLAUDE_CONFIG_DIR perl -e 'alarm shift; exec @ARGV or die' 10 "$b" auth status </dev/null 2>/dev/null; fi \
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

prs_profiles_main() {
  local d; d="$(cp_dir)"
  case "${1:-accounts}" in
    accounts)
      if [ "${2:-}" = --json ] || [ "${json:-0}" = 1 ]; then cp_list_json; return; fi
      cp_list_json | jq -r '.[] | "\(if .active then "*" else " " end) \(.name)  \(if .loggedIn then "\(.email) (\(.plan))" else "not signed in" end)\(if .usage.week != null then "  week \((.usage.week * 100) | floor) %" else "" end)"' ;;
    add|login)
      cp_name_ok "${2:-}" || die_usage "deploys prs claude $1 <name> (letters, digits, - and _)"
      [ "$1" = login ] || [ ! -d "$d/$2" ] || die "An account named $2 is there already: deploys prs claude login $2"
      mkdir -p "$d/$2" && chmod 700 "$d" "$d/$2"
      if [ "${3:-}" = --no-open ]; then printf '%s\n' "$d/$2"; return 0; fi   # the app opens its own sign-in window
      cp_terminal_login "$d/$2"
      echo "Sign in to the account in the Terminal window (browser). Then: deploys prs claude use $2" ;;
    use)
      [ "${2:-}" = default ] || { cp_name_ok "${2:-}" && [ -d "$d/$2" ]; } || die_usage "deploys prs claude use <name|default> (deploys prs claude accounts)"
      jq -n --arg a "$2" '{active: $a}' | atomic_write "$(cp_file)" || die "Could not write $(cp_file)"
      echo "Deploy Center uses the Claude account $2 from now on."
      PRS_CLAUDE=""; : "$PRS_CLAUDE" ;;   # read again by prs_claude_down (lib/prsfix.sh)
    remove)
      cp_name_ok "${2:-}" && [ -d "$d/$2" ] || die_usage "deploys prs claude remove <name>"
      local out_ok=1
      CLAUDE_CONFIG_DIR="$d/$2" perl -e 'alarm shift; exec @ARGV or die' 20 "$(sc_claude_bin)" auth logout </dev/null >/dev/null 2>&1 || out_ok=""
      rm -rf "${d:?}/$2"
      [ "$(cp_active)" != "$2" ] || jq -n '{active: "default"}' | atomic_write "$(cp_file)"
      echo "Removed $2."
      [ -n "$out_ok" ] || echo "Signing out failed: its sign-in may still be in the keychain (Keychain Access, search \"Claude Code-credentials\")." >&2 ;;
    *) die_usage "deploys prs claude accounts [--json] | add <name> | login <name> | use <name|default> | remove <name>" ;;
  esac
}

# The model of each kind of Claude run: checks and summaries run on Haiku, only runs that repair code on Sonnet.
# models.json in the config folder overrides one kind: {"scan":"sonnet","autofix":"opus","conflicts":…,"checkfix":…}.
claude_model() {  # claude_model <kind> <default>
  local m=""
  [ ! -f "$CONFIG_DIR/models.json" ] || m="$(jq -r --arg k "$1" '.[$k] // empty | strings | select(test("^[A-Za-z0-9._-]+$"))' "$CONFIG_DIR/models.json" 2>/dev/null)" || m=""
  printf '%s' "${m:-$2}"
}
