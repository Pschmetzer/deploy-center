# shellcheck shell=bash
# lib/x-setup.sh — `deploys setup`: a first-run checklist. What is set up, and the one command for the next step.
#
#   deploys setup [--offline] [--json]
#
# Seven steps, in the order a new user takes them: the tools (jq, gh), a platform connected, auto-deploy off everywhere,
# the guard that keeps it off, a first deploy by hand, and two that are up to you: a deploy window and a daily deploy.
# Read from `doctor`, `list --auto`, `guard status`, the journal, window.json and `schedule status`; --offline leaves out
# the one step that asks the platforms (auto-deploy). Reads only: nothing is turned on or off, nothing deploys. Exit 0.
# Sourced by deploys; uses SELF, CONFIG_DIR, journal_file, json, die_usage.
# x-command: setup | a first-run checklist: what is set up and the command for the next step (reads only) | deploys setup [--offline] [--json]

# setup_row <id> <state: done|todo|optional|unknown> <title> <says> [<next command>] [<detail>]: detail is the variable part
# of says (the platforms, a count, a missing tool), so the app can say it in its own language.
# <next command> is copied and run as it stands (the app's copy button): a command only, never words around it.
setup_row() { jq -nc --arg i "$1" --arg s "$2" --arg t "$3" --arg w "$4" --arg n "${5:-}" --arg d "${6:-}" '{id:$i, state:$s, title:$t, says:$w, next:(if $n == "" then null else $n end), detail:(if $d == "" then null else $d end)}'; }

# setup_steps [offline]: one JSON line per step.
setup_steps() {
  local off="${1:-}" d g s n jf w
  d="$("$SELF" doctor 2>/dev/null)"; jq -e 'type == "object"' >/dev/null 2>&1 <<<"$d" || d='{}'
  # 1. tools
  if [ "$(jq -r '.jq // false' <<<"$d")" != true ]; then setup_row tools todo "Tools" "jq is missing (everything needs it)" "brew install jq" jq
  elif [ "$(jq -r '.githubCli // false' <<<"$d")" != true ]; then setup_row tools todo "Tools" "the GitHub CLI is missing: without it nothing knows what waits" "brew install gh && gh auth login" gh
  elif [ "$(jq -r '.githubLoggedIn // false' <<<"$d")" != true ]; then setup_row tools todo "Tools" "gh is not logged in: without it nothing knows what waits" "gh auth login" gh-login
  else setup_row tools "done" "Tools" "jq and the GitHub CLI are there and logged in"; fi
  # 2. a platform
  n="$(jq -r '[(if .vercelLoggedIn == true then "Vercel" else empty end), (if .renderKeyOk == true or (.renderKeyOk == null and .renderKey == true) then "Render" else empty end),
      ((.providers // {}) | to_entries[] | select(.key != "vercel" and .key != "render" and .value.keyOk == true) | .key)] | unique | join(", ")' <<<"$d" 2>/dev/null)" || n=""
  if [ -n "$n" ]; then setup_row platform "done" "A platform" "connected: $n" "" "$n"
  else setup_row platform todo "A platform" "no platform is connected yet: log in to Vercel, or see deploys render set-key and deploys providers" "vercel login"; fi
  # 3. auto-deploy off
  if [ -n "$off" ]; then setup_row autodeploy unknown "Auto-deploy off" "not asked (--offline)" "deploys list --auto" offline
  elif [ -z "$n" ]; then setup_row autodeploy unknown "Auto-deploy off" "connect a platform first" "" no-platform
  else
    local auto cmd
    auto="$("$SELF" list --auto --json 2>/dev/null)" || auto=""
    w="$(jq -r 'if type == "array" then length else "?" end' <<<"$auto" 2>/dev/null)" || w="?"
    # one command per platform that still has such a project, joined so the whole line runs
    cmd="$(jq -r '[.[] | .platform // "" | ascii_downcase | select(test("^[a-z0-9-]+$"))] | unique | map("deploys \(.) autodeploy-off --all") | join(" && ")' <<<"$auto" 2>/dev/null)" || cmd=""
    case "$w" in
      0) setup_row autodeploy "done" "Auto-deploy off" "no project builds on every push any more" ;;
      ''|'?') setup_row autodeploy unknown "Auto-deploy off" "the platforms could not be asked" "deploys list --auto" ;;
      *) setup_row autodeploy todo "Auto-deploy off" "$w project(s) still build on every push" "${cmd:-deploys list --auto}" "$w" ;;
    esac
  fi
  # 4. the guard
  g="$("$SELF" guard status --json 2>/dev/null | jq -r '.enabled // false' 2>/dev/null)" || g=false
  if [ "$g" = true ]; then setup_row guard "done" "The guard" "turns auto-deploy off again every 30 minutes where someone turned it on"
  else setup_row guard todo "The guard" "off: a teammate or a dashboard click can turn auto-deploy on again unnoticed" "deploys guard schedule on"; fi
  # 5. a first deploy by hand
  jf="$(journal_all_file)"
  # one jq, no pipe: grep -q would end jq with SIGPIPE, and pipefail made it "nothing went live"
  if [ -s "$jf" ] && jq -Rne 'any(inputs | fromjson? | objects; (.platform | IN("cli", "claude", "disk") | not) and (.result == "live" or .result == "forced"
      or (.result == "other" and (.detail // "" | tostring | startswith("Started")))))' "$jf" >/dev/null 2>&1; then
    setup_row first-deploy "done" "A deploy by hand" "the journal has deploys from here"
  else setup_row first-deploy todo "A deploy by hand" "nothing was deployed from here yet: see what waits, then deploy it (the command only shows the list; add --yes to start it)" "deploys deploy-changed"; fi
  # 6. a deploy window (yours to choose)
  if [ -s "$CONFIG_DIR/window.json" ]; then setup_row window "done" "A deploy window" "window.json says when deploys are closed"
  else setup_row window optional "A deploy window" "up to you: close deploys at times nobody watches (Friday afternoon, the night)" "deploys freeze add fri 15:00"; fi
  # 7. a daily deploy (yours to choose)
  s="$("$SELF" schedule status --json 2>/dev/null | jq -r '(.scheduled // false) or (.every.scheduled // false)' 2>/dev/null)" || s=false
  if [ "$s" = true ]; then setup_row schedule "done" "A daily deploy" "deploy-changed runs by itself on your schedule"
  else setup_row schedule optional "A daily deploy" "up to you: deploy what changed once a day without a click (off by default)" "deploys schedule daily 09:00 --when-green"; fi
}

x_setup_main() {
  local off="" rows
  while [ "$#" -gt 0 ]; do
    case "$1" in --offline) off=1 ;; *) die_usage "Usage: deploys setup [--offline] [--json]" ;; esac
    shift
  done
  rows="$(setup_steps "$off" | jq -sc '.')"
  if [ "${json:-0}" = 1 ]; then
    jq -c '{done:([.[] | select(.state == "done")] | length), todo:([.[] | select(.state == "todo")] | length),
      next:([.[] | select(.state == "todo")][0].id // null), steps:.}' <<<"$rows"
    return 0
  fi
  echo "Setting up Deploy Center:"
  jq -r 'to_entries[] | .key as $k | .value |
    "  \(if .state == "done" then "✓" elif .state == "todo" then "✗" elif .state == "optional" then "○" else "?" end) \($k + 1). \(.title): \(.says)"
    + (if .state != "done" and .next then "\n       → \(.next)" else "" end)' <<<"$rows"
  jq -r '([.[] | select(.state == "todo")]) as $t | if ($t | length) == 0 then "Everything needed is set up. ○ marks what is up to you."
    else "Next: \($t[0].next // $t[0].title)" end' <<<"$rows"
}
