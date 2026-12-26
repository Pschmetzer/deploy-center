# shellcheck shell=bash
# lib/dispatchaccounts.sh — `deploys dispatch` on every saved Claude account: a cloud session is started with the account's
# own sign-in (`claude --cloud`), so an account needs no routine. Your own tasks (`dispatch start`) go out before the backlog.
#
#   deploys dispatch start --repo <owner/name> [--sessions <1-10>] [--model haiku|sonnet|opus] --yes <task>... | -
#   deploys dispatch show <session>                 what a cloud session has to do and its pull requests, read from GitHub
#   deploys dispatch wait <session> [--json]        ends once each of your tasks in that session has a result
#                            your tasks (- reads one per line from stdin) as cloud sessions, shared out over the accounts;
#                            without --sessions at most 3 of them. What finds no room waits and goes out with the next tick.
#   deploys dispatch accounts [--json]   each saved account: week used, new quota, sessions out, allowed or not
#   deploys dispatch waiting [--json] | drop <id>   your tasks that wait for room; take one back
#   deploys dispatch approve   asks Claude once per account whether it may work in the start folder; you answer
#
# The start folder (cloud-start/repos) only gets the address of the repo and its branch name: no file of a project is
# checked out into it, the cloud clones from GitHub itself. Claude asks once per account whether the folder is trusted; the
# answer is yours, here it is only read. An account whose week is used up still takes a session and then does nothing
# with it, so the use of every account is asked again at most an hour before (one tiny Claude call each).
# Sourced by lib/x-dispatch.sh; uses cp_* (lib/claudeprofiles.sh), tasks_*, git_net, limit_run, job_lock*, atomic_write.

DISPATCH_OWN="$CONFIG_DIR/dispatch-own.json"
DISPATCH_ACCTS=""   # dispatch_accounts of this run
DISPATCH_REPO_WHY="GitHub did not hand out"   # the start failed for this repo only

dispatch_start_dir() { printf '%s' "$CONFIG_DIR/cloud-start/repos"; }

# dispatch_allowed <profile folder>: Claude is set up there and the person trusted the start folder.
dispatch_allowed() {
  jq -e --arg r "$(dispatch_start_dir)" '.hasCompletedOnboarding == true and .projects[$r].hasTrustDialogAccepted == true' "$1/.claude.json" >/dev/null 2>&1
}

# dispatch_accounts <state>: [{name, email, account, week, resetsAt, ready, allowed, coolUntil, out}] of the saved accounts.
dispatch_accounts() {
  local rows n id allowed="{}" ids="{}"
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_DISPATCH_ACCOUNTS:-}" ]; then rows="$DEPLOYS_DISPATCH_ACCOUNTS"
  else
    # Only the CLI's own login: nothing to share out, and nobody is asked.
    { declare -F cp_list_json && ls -d "$(cp_dir)"/*/; } >/dev/null 2>&1 || { echo '[]'; return 0; }
    rows="$(cp_list_json | cp_rank)" || rows='[]'
    for n in $(jq -r '.[] | select(.name != "default") | .name' <<<"$rows"); do
      id="$(tasks_folder_account "$(cp_dir)/$n")"; ids="$(jq -c --arg n "$n" --arg i "$id" '.[$n] = $i' <<<"$ids")"
      ! dispatch_allowed "$(cp_dir)/$n" || allowed="$(jq -c --arg n "$n" '.[$n] = true' <<<"$allowed")"
    done
    rows="$(jq -c --argjson ids "$ids" --argjson al "$allowed" 'map(select(.name != "default" and .loggedIn == true) | {name, email, account: ($ids[.name] // ""),
      week: (.usage.week // null), resetsAt: (.usage.resetsAt // null), ready, allowed: ($al[.name] == true)} | select(.account != ""))' <<<"$rows")"
  fi
  jq -c --argjson st "$1" --argjson now "$(dispatch_now)" --argjson ttl "$(dispatch_conf | jq .ttlHours)" '
    [$st.bundles[]? | select(.place == "cloud" and (.status == "fired" or .status == "unclear" or .status == "pending") and ($now - .at) < $ttl * 3600) | .account] as $out
    | map(.account as $a | . + {out: ([$out[] | select(. == $a)] | length), coolUntil: (($st.cooldown[$a] // 0) | if . > $now then . else null end)})' <<<"$rows"
}

# dispatch_accounts_load <state>: DISPATCH_ACCTS for this run, after a fresh look at the quotas when the last is an hour old.
dispatch_accounts_load() {
  [ -z "$DISPATCH_ACCTS" ] || return 0
  local stamp="$CONFIG_DIR/dispatch/quota.stamp" now last
  if [ "${DEPLOYS_TESTING:-}" != 1 ] && declare -F cp_probe_all >/dev/null; then
    now="$(date +%s)"; last="$(cat "$stamp" 2>/dev/null)" || last=0; [[ "$last" =~ ^[0-9]+$ ]] || last=0
    if [ $((now - last)) -ge 3600 ]; then mkdir -p "$CONFIG_DIR/dispatch"; echo "$now" > "$stamp"; cp_probe_all; fi
  fi
  DISPATCH_ACCTS="$(dispatch_accounts "$1")" || DISPATCH_ACCTS='[]'
}

# dispatch_order <state> <routine accounts, one a line>: "<account>\t<profile>" in the order to try, profile empty for a routine.
# The fewest sessions out for the quota that is left first, so an account with a fresh week takes more than one that is nearly
# used up. A saved account whose week is used up is no candidate, its routine neither: it would take the session and do nothing.
dispatch_order() {
  jq -rn --arg r "$2" --argjson ac "${DISPATCH_ACCTS:-[]}" --argjson st "$1" --argjson now "$(dispatch_now)" --argjson ttl "$(dispatch_conf | jq .ttlHours)" '
    [$st.bundles[]? | select(.place == "cloud" and (.status == "fired" or .status == "unclear" or .status == "pending") and ($now - .at) < $ttl * 3600) | .account] as $out
    | [$ac[] | select(.ready and .allowed) | {a: .account, p: .name, free: (1 - (.week // 0.5))}] as $cli
    | [$ac[] | select(.ready | not) | .account] as $full
    | $cli + [$r | split("\n")[] | select(. != "") | . as $a | select(($full | index($a)) == null and all($cli[]; .a != $a)) | {a: $a, p: "", free: 0.5}]
    | sort_by(.a as $a | (([$out[] | select(. == $a)] | length) + 1) / ([.free, 0.01] | max)) | .[] | "\(.a)\t\(.p)"'
}

# dispatch_cli_answer <exit> <text file>: what `claude --cloud` printed, as "<code>\t<json>" like the routine API: 200 with the
# session, 429 full, 401 it needs the person (sign in, trust, GitHub), 000 no clear answer (the session may run).
dispatch_cli_answer() {
  local url flat
  url="$(grep -oE 'https://claude\.ai/code/session_[A-Za-z0-9]+' "$2" | head -1)" || url=""
  if [ -n "$url" ]; then printf '200\t%s\n' "$(jq -cn --arg u "$url" '{claude_code_session_url: $u}')"; return 0; fi
  # The terminal moves the cursor instead of printing blanks, so words can stand together.
  flat="$(LC_ALL=C sed $'s/\x1b\\[[0-9;?]*[a-zA-Z]//g' "$2" | LC_ALL=C tr -cd '[:alnum:]/' | tr '[:upper:]' '[:lower:]')"
  case "$flat" in
    *toomany*|*concurrent*|*sessionlimit*|*usagelimit*|*ratelimit*|*weeklylimit*|*limitreached*) printf '429\t{}\n' ;;
    *trustthisfolder*|*choosethetextstyle*|*notloggedin*|*/login*|*signin*|*tokenhasbeenrevoked*|*githubisntconnected*|*githubisnotconnected*) printf '401\t{}\n' ;;
    *) if [ "$1" = 124 ] || [ "$1" = 0 ]; then printf '000\t{}\n'; else printf '403\t{}\n'; fi ;;
  esac
}

# dispatch_cli <profile> <repo> <text file> <model>: starts a cloud session with that account; prints dispatch_cli_answer.
dispatch_cli() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_DISPATCH_CLI:-}" ]; then "$DEPLOYS_DISPATCH_CLI" "$@"; return; fi
  local r b out rc=0 bin t cleanenv=(-u ANTHROPIC_API_KEY) g=(-c credential.helper= -c 'credential.helper=!gh auth git-credential')
  bin="$(sc_claude_bin 2>/dev/null)"; [ -n "$bin" ] || { printf '403\t{}\n'; return 0; }
  r="$(dispatch_start_dir)"; mkdir -p "$r"
  # New for every start: after the history of another repo the fetch of this one fails.
  rm -rf "${r:?}/.git"
  git init -q "$r" >/dev/null 2>&1 && git -C "$r" remote add origin "https://github.com/$2.git" || { printf '403\t{}\n'; return 0; }
  b="$(DEPLOYS_GIT_NET_SECS=60 git_net -C "$r" "${g[@]}" ls-remote --symref origin HEAD 2>/dev/null | sed -n 's#^ref: refs/heads/\(.*\)[[:space:]]HEAD$#\1#p')" || b=""
  [ -n "$b" ] || { printf 'repo\t{}\n'; return 0; }
  DEPLOYS_GIT_NET_SECS=60 git_net -C "$r" "${g[@]}" fetch -q --no-tags --depth 1 --filter=tree:0 origin "+refs/heads/$b:refs/remotes/origin/$b" >/dev/null 2>&1 \
    && git -C "$r" update-ref "refs/heads/$b" "refs/remotes/origin/$b" && git -C "$r" symbolic-ref HEAD "refs/heads/$b" || { printf 'repo\t{}\n'; return 0; }
  while IFS= read -r t; do [ -z "$t" ] || cleanenv+=(-u "$t"); done < <(build_secret_env)
  out="$(mktemp)"
  # It wants a terminal: script gives it one. Nobody answers a question there, the time limit ends it.
  ( cd "$r" && limit_run 60 "" env "${cleanenv[@]}" CLAUDE_CONFIG_DIR="$(cp_dir)/$1" script -q /dev/null "$bin" --model "$4" --cloud "$(cat "$3")" ) </dev/null >"$out" 2>&1 || rc=$?
  dispatch_cli_answer "$rc" "$out"; rm -f "$out"
}

# --- your own tasks ---
dispatch_own() { { [ -s "$DISPATCH_OWN" ] && jq -c 'if type == "array" then . else [] end' "$DISPATCH_OWN" 2>/dev/null; } || echo '[]'; }

# dispatch_own_edit <jq filter> [jq args]: one change of the list; the app and the tick may both write.
dispatch_own_edit() {
  local lock="$CONFIG_DIR/locks/dispatch-own" f="$1" rc=0; shift
  mkdir -p "$CONFIG_DIR/locks"; json_keep "$DISPATCH_OWN" 'type == "array"'
  job_lock_wait "$lock" 10 || die "The list of your tasks is in use; try again."
  ( umask 077; dispatch_own | jq -c "$@" "$f" | atomic_write "$DISPATCH_OWN" ) || rc=1
  job_unlock "$lock"; return "$rc"
}

dispatch_own_prompt() {  # dispatch_own_prompt <repo> <items>
  jq -r --arg r "$1" '
    "Tasks for \($r) from its owner, one after the other:\n", (to_entries[] | "\(.key + 1). [dc-task:\(.value.id)] \(.value.text)"), "",
    "Put the marker of its task (for example [dc-task:\(.[0].id)]) into the body of each pull request.",
    "First check the default branch and the open pull requests: what is built already is not built again.",
    "Work on a new branch, one pull request per task. Commit and push after every task, so nothing is lost if the session ends early.",
    "Before each push: rebase on the current default branch and run the full type check of the project; push only when it passes.",
    "Nobody answers questions here: decide yourself and say in the pull request what you chose. Never deploy, never merge, never force-push."' <<<"$2"
}

# dispatch_own_run <state>: sends your waiting tasks, one session per group, until no account has room. Prints the state; what went
# out is off the list. Only under the lock of the tick.
dispatch_own_run() {
  local st="$1" g bid repo status why
  while IFS= read -r g; do
    [ -n "$g" ] || continue
    repo="$(jq -r '.[0].repo' <<<"$g")"
    bid="$(printf 'own%s%s' "$(dispatch_now)" "$(jq -r 'map(.id) | join("")' <<<"$g")" | cksum | awk '{printf "%08x", $1}')"
    st="$(dispatch_cloud "$bid" "$repo" "$g" "$st")"
    status="$(jq -r --arg b "$bid" 'first(.bundles[]? | select(.id == $b) | .status) // ""' <<<"$st")"
    why="$(jq -r '.lastWhy // ""' <<<"$st")"
    st="$(jq -c --arg b "$bid" 'del(.lastWhy) | .bundles = ((.bundles // []) | map(if .id == $b then .own = true | .track = true else . end))' <<<"$st")"
    printf '%s\n' "$st" | dispatch_state_save
    if [ -z "$status" ]; then
      dispatch_own_edit 'map(if .group == $g then .why = $w else . end)' --arg g "$(jq -r '.[0].group' <<<"$g")" --arg w "$why"
      # A repo that cannot be read holds up only its own tasks.
      case "$why" in "$DISPATCH_REPO_WHY"*) continue ;; *) break ;; esac
    fi
    dispatch_own_edit 'map(select(.group != $g))' --arg g "$(jq -r '.[0].group' <<<"$g")"
  done < <(dispatch_own | jq -c 'group_by(.group) | sort_by(.[0].at) | .[]')
  printf '%s\n' "$st"
}

dispatch_own_start() {
  local repo="" n="" yes="" text="" model="" a st lock items now use='Usage: deploys dispatch start --repo <owner/name> [--sessions <1-10>] [--model haiku|sonnet|opus] --yes <task>... | -'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; shift ;;
      --sessions) n="${2:-}"; [[ "$n" =~ ^([1-9]|10)$ ]] || die_usage "$use"; shift ;;
      --model) model="${2:-}"; case "$model" in haiku|sonnet|opus) ;; *) die_usage "$use" ;; esac; shift ;;
      --yes|-y) yes=1 ;;
      -) text="$text$(cat)"$'\n' ;;
      --) shift; for a in "$@"; do text="$text${a//$'\n'/ }"$'\n'; done; break ;;
      -*) die_usage "$use" ;;
      *) text="$text${1//$'\n'/ }"$'\n' ;;
    esac
    [ "$#" -eq 0 ] || shift
  done
  [[ "$repo" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*/[A-Za-z0-9_.-]+$ ]] || die_usage "$use"
  [ -n "$yes" ] || die_usage "deploys dispatch start starts Claude sessions: add --yes."
  require_write "dispatch start"
  now="$(dispatch_now)"
  # Neighbours stay together: they are often about the same thing and would collide in two sessions.
  items="$(printf '%s' "$text" | jq -Rnc --arg r "$repo" --arg n "$n" --arg m "$model" --argjson now "$now" --arg k "$now-$$" '
    [inputs | sub("^\\s*([-*•]|[0-9]+[.)])\\s+"; "") | gsub("^\\s+|\\s+$"; "") | select(. != "")] as $t
    | ([if $n == "" then 3 else ($n | tonumber) end, ($t | length)] | min) as $s
    | $t | to_entries | map({id: "own-\($k)-\(.key)", repo: $r, text: .value, group: "\($k)-\(.key * $s / ($t | length) | floor)", at: $now, own: true} + (if $m == "" then {} else {model: $m} end))')"
  [ "$(jq length <<<"$items")" -gt 0 ] || die_usage "$use"
  dispatch_own_edit '. + $new' --argjson new "$items" || die "Cannot write $DISPATCH_OWN"
  mkdir -p "$CONFIG_DIR/locks"; lock="$CONFIG_DIR/locks/dispatch"
  # A tick that reads the backlogs can hold the lock for minutes: the tasks are saved and go out with the next one.
  if job_lock_wait "$lock" 45; then
    trap_fn job_unlock "$lock"
    st="$(dispatch_state)"; dispatch_accounts_load "$st"
    dispatch_own_run "$st" >/dev/null
  fi
  a="$(jq -c --argjson ids "$(jq -c 'map(.id)' <<<"$items")" --argjson own "$(dispatch_own)" --argjson ac "${DISPATCH_ACCTS:-[]}" '
    ([$own[] | select(.id as $i | $ids | index($i))]) as $w
    | {tasks: ($ids | length), waiting: ($w | length), why: ($w | map(.why // empty) | first // (if ($w | length) > 0 then "a hand-out is running; they go out with the next one" else null end)),
       started: [.bundles[]? | select(.own == true and any(.tasks[]?; . as $t | $ids | index($t))) | .account as $a | {repo, status, session, tasks: (.tasks | length), account: (first($ac[] | select(.account == $a) | .name) // $a)}]}' <<<"$(dispatch_state)")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$a"; return 0; fi
  jq -r '(.started[] | "  \(.tasks) task(s) on \(.account)  \(.session // "no clear answer: it may run")"), (if .waiting > 0 then "  \(.waiting) task(s) wait: \(.why)" else empty end)' <<<"$a"
}

# dispatch_approve: Claude opens once per account in the start folder and is closed as soon as the person's answer is saved.
dispatch_approve() {
  [ -t 0 ] || die "deploys dispatch approve asks questions: run it in Terminal."
  local d mail w t bin r; bin="$(sc_claude_bin)"; r="$(dispatch_start_dir)"; mkdir -p "$r"
  [ -n "$bin" ] || die "The Claude Code CLI is not installed: npm i -g @anthropic-ai/claude-code"
  t="$(mktemp)"; trap_fn exit_rm "$t"
  for d in "$(cp_dir)"/*/; do
    d="${d%/}"; [ -f "$d/.claude.json" ] || continue
    mail="$(jq -r '.oauthAccount.emailAddress // "?"' "$d/.claude.json")"
    if dispatch_allowed "$d"; then echo "ok    $mail"; continue; fi
    printf '\n=== %s ===\nClaude asks whether you trust the folder %s.\nIt holds no project files. Choose "Yes, I trust this folder"; it goes on by itself then.\nReturn to begin, s to skip: ' "$mail" "$r"
    local a; read -r a; [ "$a" != s ] || continue
    : > "$t"
    ( while ! dispatch_allowed "$d"; do sleep 1; done; sleep 2; w="$(cat "$t")"
      for p in $(pgrep -P $$); do [ "$p" = "$w" ] || kill "$p" 2>/dev/null; done ) &
    w=$!; echo "$w" > "$t"
    ( cd "$r" && CLAUDE_CONFIG_DIR="$d" exec "$bin" ) || true
    kill "$w" 2>/dev/null; stty sane 2>/dev/null; printf '\033[?1049l\033[?25h\033[?2004l\033[?1000l\033[?1002l\033[?1003l\033[?1006l\033[0m\n'
    if dispatch_allowed "$d"; then echo "ok    $mail"; else echo "open  $mail"; fi
  done
}

# --- what became of your own tasks ---
# A pull request belongs to a task when its body carries the session's link (as lib/dsesscloud.sh reads it) or the task's
# marker; only branches of the repo itself count, and only pull requests opened after the hand-out.

# dispatch_follow_prs <slug> <since>: [{number, url, state: open|merged, sessions, marks, at}] of the pull requests changed
# since then (at most 3 pages of 100); 1 when GitHub could not be read.
dispatch_follow_prs() {
  local p page all='[]'
  for p in 1 2 3; do
    page="$(gh api "repos/$1/pulls?state=all&sort=updated&direction=desc&per_page=100&page=$p" </dev/null 2>/dev/null)" || return 1
    jq -e 'type == "array"' >/dev/null 2>&1 <<<"$page" || return 1
    all="$(printf '%s\n%s\n' "$all" "$page" | jq -sc 'add')" || return 1
    jq -e --argjson s "$2" 'length == 100 and ((.[-1].updated_at // "" | fromdateiso8601? // 0) >= $s)' >/dev/null <<<"$page" || break
  done
  jq -c 'map(select(.head.repo.full_name != null and .head.repo.full_name == .base.repo.full_name)
    | select(.state == "open" or .merged_at != null) | (.body // "") as $b
    | {number, url: .html_url, state: (if .merged_at then "merged" else "open" end), at: (.created_at | fromdateiso8601? // 0),
       sessions: [$b | scan("claude\\.ai/code/(?:session|cse)_([A-Za-z0-9]+)") | .[0]], marks: [$b | scan("dc-task:(own-[0-9]+-[0-9]+-[0-9]+)") | .[0]]})' <<<"$all"
}

# dispatch_follow [<session id>]: looks for the pull requests of your tasks that are out, sets each hand-out to pr, merged
# or noresult (resultHours after it went out) and says so once each. Hand-outs from before this was noted are updated
# without a message. Only under the dispatch lock. 1 when a repo could not be read: nothing of it changes.
dispatch_follow() {
  local st now hours want="${1:-}" repos repo since prs rc=0 msgs="" m
  st="$(dispatch_state)"; now="$(dispatch_now)"; hours="$(dispatch_conf | jq -r .resultHours)"
  # Which hand-outs are still looked at: merged is final; a pull request for 30 days, no result for 7.
  repos="$(jq -r --arg w "$want" --argjson now "$now" '
    [.bundles[]? | select(.own == true and .place == "cloud" and ($w == "" or ((.session // "") | endswith("_" + $w))))
      | select((.status == "fired" or .status == "unclear" or .status == "pending") and (.track == true or ($now - .at) < 2592000)
          or (.status == "pr" and ($now - .at) < 2592000) or (.status == "noresult" and ($now - .at) < 604800))]
    | group_by(.repo) | .[] | "\(.[0].repo)\t\([.[].at] | min)\t\([.[].id] | join(" "))"' <<<"$st")"
  [ -n "$repos" ] || return 0
  local ids
  while IFS=$'\t' read -r repo since ids; do
    prs="$(dispatch_follow_prs "$repo" "$since")" || { rc=1; continue; }
    st="$(jq -c --slurpfile p <(printf '%s' "$prs") --arg ids " $ids " --argjson now "$now" --argjson h "$hours" '
      .bundles |= map(if .id as $i | $ids | contains(" \($i) ") then . as $b
        | ((.session // "") | split("_") | last // "") as $sid
        | [$p[0][] | select(.at >= $b.at - 60) | select(($sid != "" and (.sessions | index($sid))) or any(.marks[]; . as $m | $b.tasks | index($m)))] as $mine
        | (any($mine[].marks[]; . as $m | $b.tasks | index($m))) as $marked
        | .results = (reduce $b.tasks[] as $t ({};
            [$mine[] | select(($marked | not) or (.marks | index($t)))] as $c
            | ((first($c[] | select(.state == "merged")) // first($c[])) // null) as $pr
            | ($b.results[$t] // null) as $old
            | (if $pr != null then {state: (if $pr.state == "merged" then "merged" else "pr" end), pr: $pr.number, url: $pr.url}
               elif $old.state == "merged" then $old
               # not in what was read (changed longest ago): as before; read and closed without a merge: no result
               elif $old != null and ($p[0] | length) >= 300 then $old else null end) as $r
            | if $r == null then . else .[$t] = $r end))
        | (.results as $r | all($b.tasks[]; . as $t | $r[$t] != null)) as $all
        | .status = (if $all then (if all(.results[]; .state == "merged") then "merged" else "pr" end)
                     elif .status == "noresult" or ($now - .at) >= $h * 3600 then "noresult"
                     elif .status == "pr" then "fired" else .status end)
        else . end)' <<<"$st")" || { rc=1; continue; }
  done <<<"$repos"
  msgs="$(jq -r '.bundles[]? | select(.own == true and .track == true)
    | if (.status == "pr" or .status == "merged") and .told.done != true then
        "Dispatch: your \(.tasks | length) task(s) for \(.repo) are done: \([.results[].url] | unique | join(" "))"
      elif .status == "noresult" and .told.none != true then
        "Dispatch: no result for \((.tasks | length) - (.results // {} | length)) of \(.tasks | length) task(s) for \(.repo)\(if .session then ": \(.session)" else "" end)"
      else empty end' <<<"$st")"
  st="$(jq -c '.bundles |= ((. // []) | map(if .own != true or .track != true then .
    elif .status == "pr" or .status == "merged" then .told.done = true elif .status == "noresult" then .told.none = true else . end))' <<<"$st")"
  # Saved before it is said: a run that dies here says nothing twice.
  printf '%s\n' "$st" | dispatch_state_save || return 1
  while IFS= read -r m; do
    [ -n "$m" ] || continue
    journal_add claude "" other "$m" 2>/dev/null || true
    ! declare -F af_notify >/dev/null || af_notify "$m" >/dev/null || true
  done <<<"$msgs"
  return "$rc"
}

# dispatch_own_orders <only repo>: your tasks that went out, as items of `dispatch list`: the open ones and those of the
# last 7 days.
dispatch_own_orders() {
  dispatch_state | jq -c --arg r "$1" --argjson now "$(dispatch_now)" '
    [.bundles[]? | select(.own == true) | select((.status != "merged" and .status != "noresult") or ($now - .at) < 604800)
      | select($r == "" or (.repo | ascii_downcase) == ($r | ascii_downcase))
      | . as $b | range(0; .tasks | length) as $k | .tasks[$k] as $t | ($b.results[$t] // null) as $res
      | {id: $t, repo: $b.repo, own: true, place: "cloud", text: ($b.texts[$k]? // $t), session: $b.session,
         status: ($res.state // (if $b.status == "noresult" then "noresult" else "fired" end)),
         why: (if $res then $res.url elif $b.status == "noresult" then "no pull request found" else "out \(($now - $b.at) / 60 | floor) min" end)}
      + (if $res then {pr: $res.pr, url: $res.url} else {} end)]'
}

# dispatch_wait <session id or address>: looks every DEPLOYS_DISPATCH_WAIT_SECS (60) until each task of the session has a
# result. Exit 0 when each has a pull request, 1 when one has none.
dispatch_wait() {
  local id="${1:-}" every="${DEPLOYS_DISPATCH_WAIT_SECS:-60}" lock="$CONFIG_DIR/locks/dispatch" b said=""
  id="${id##*/}"; id="${id/#cse_/session_}"
  [[ "$id" =~ ^session_[A-Za-z0-9]+$ ]] && [ "$#" -eq 1 ] || die_usage "Usage: deploys dispatch wait <session> [--json]"
  [[ "$every" =~ ^[0-9]+$ ]] || every=60
  id="${id#session_}"; mkdir -p "$CONFIG_DIR/locks"
  while :; do
    # A tick holds the lock: it looks itself.
    if [ -z "${DEPLOYS_READONLY:-}" ] && job_lock "$lock"; then
      if ! dispatch_follow "$id"; then [ -n "$said" ] || echo "dispatch: GitHub did not answer; trying again." >&2; said=1; fi
      job_unlock "$lock"
    fi
    b="$(dispatch_state | jq -c --arg s "$id" '[.bundles[]? | select(.own == true and ((.session // "") | endswith("_" + $s)))]')"
    [ "$(jq length <<<"$b")" -gt 0 ] || die "No task of yours went to this session (deploys dispatch list)."
    jq -e 'all(.[]; .status == "pr" or .status == "merged" or .status == "noresult")' >/dev/null <<<"$b" && break
    sleep "$every"
  done
  b="$(jq -c '{session: .[0].session, repo: .[0].repo, done: all(.[]; .status != "noresult"),
    tasks: [.[] | . as $b | range(0; .tasks | length) as $k | .tasks[$k] as $t | ($b.results[$t] // null) as $r
      | {id: $t, text: ($b.texts[$k]? // $t), state: ($r.state // "noresult"), pr: $r.pr, url: $r.url}]}' <<<"$b")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$b"
  else jq -r '.tasks[] | "  \(.state)  \(.text[0:90])\(if .url then "  \(.url)" else "" end)"' <<<"$b"; fi
  jq -e .done >/dev/null <<<"$b"
}

# dispatch_accounts_main <accounts|waiting|drop|start|approve> ...
# dispatch_show <session id or address>: no sign-in at claude.ai needed. A pull request belongs to the session when its body
# names the session or the marker of one of its tasks.
dispatch_show() {
  local id="${1:-}" b prs
  id="${id##*/}"; id="${id/#cse_/session_}"
  [[ "$id" =~ ^session_[A-Za-z0-9]+$ ]] && [ "$#" -eq 1 ] || die_usage "Usage: deploys dispatch show <session> [--json]"
  b="$(dispatch_state | jq -c --arg s "$id" --argjson now "$(dispatch_now)" --argjson ttl "$(dispatch_conf | jq .ttlHours)" '
    [.bundles[]? | select((.session // "") | sub("/cse_"; "/session_") | endswith("/" + $s))] | last // empty
    | {repo, account, at, model, out: (.status == "fired" and ($now - .at) < $ttl * 3600), tasks: ([.tasks, (.texts // [])] | transpose | map({id: .[0], text: .[1]}))}')"
  [ -n "$b" ] || die "Deploy Center did not start this session."
  prs="$(gh api "repos/$(jq -r .repo <<<"$b")/pulls?state=all&sort=created&direction=desc&per_page=100&page=1" </dev/null 2>/dev/null)" || die "GitHub did not answer (gh auth status)."
  prs="$(for p in 2 3; do gh api "repos/$(jq -r .repo <<<"$b")/pulls?state=all&sort=created&direction=desc&per_page=100&page=$p" </dev/null 2>/dev/null || true; done | cat <(printf '%s' "$prs") - \
    | jq -s --argjson b "$b" --arg s "$id" 'add // [] | unique_by(.number) | reverse | map(select((.created_at | fromdateiso8601) >= $b.at)
      | (.title + "\n" + (.body // "")) as $t | [$b.tasks[].id | select(. as $i | $t | contains("dc-task:" + $i))] as $of
      | select(($t | contains($s)) or ($of | length) > 0)
      | {number, title, url: .html_url, body: (.body // "")[0:6000], state: (if .merged_at then "merged" else .state end), tasks: $of, updated: (.updated_at | fromdateiso8601)})')"
  b="$(printf '%s' "$prs" | jq -c --argjson b "$b" '. as $p | $b | .prs = $p
    | .tasks |= map(. as $t | .state = ([$p[] | select(.tasks | index($t.id)) | .state] | if index("merged") then "merged" elif index("open") then "open" else null end))')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$b"; return 0; fi
  jq -r '"\(.repo)  \(.tasks | length) task(s), \(if .out then "working" else "done or stopped" end)", (.tasks[] | "  \(.state // "-")  \(.text // .id)"),
    (.prs[] | "  #\(.number)  \(.state)  \(.title)  \(.url)")' <<<"$b"
}

dispatch_accounts_main() {
  local sub="$1" q; shift
  case "$sub" in
    start) dispatch_own_start "$@" ;;
    approve) dispatch_approve ;;
    show) dispatch_show "$@" ;;
    wait) dispatch_wait "$@" ;;
    accounts)
      q="$(dispatch_accounts "$(dispatch_state)")"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$q"; return 0; fi
      LC_ALL=C jq -r 'if length == 0 then "No saved Claude account is signed in (deploys prs claude accounts)." else .[] | "\(.name)  \(.email // "")  week \(if .week == null then "?" else "\(.week * 100 | floor) %" end)\(if .resetsAt then ", new quota \(.resetsAt | strflocaltime("%a %d %b %H:%M"))" else "" end), \(.out) out\(if .allowed | not then ", not allowed yet: deploys dispatch approve" elif .ready | not then ", full" elif .coolUntil then ", takes no more right now" else "" end)" end' <<<"$q" ;;
    waiting)
      q="$(dispatch_own)"
      if [ "${json:-0}" = 1 ]; then printf '%s\n' "$q"; return 0; fi
      jq -r 'if length == 0 then "No task of yours waits." else .[] | "\(.id)  \(.repo)  \(.text[0:90])\(if .why then "  (\(.why))" else "" end)" end' <<<"$q" ;;
    drop)
      [ -n "${1:-}" ] || die_usage "deploys dispatch drop <id> (deploys dispatch waiting)"
      dispatch_own | jq -e --arg i "$1" 'any(.[]; .id == $i)' >/dev/null || die "No waiting task $1 (deploys dispatch waiting)"
      dispatch_own_edit 'map(select(.id != $i))' --arg i "$1" && echo "Taken back." ;;
  esac
}
