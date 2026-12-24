# shellcheck shell=bash
# lib/x-nightly-tests.sh — `deploys nightly-tests` (also `deploys nightly tests`): a full test of each repo's branch every
# night in a Claude Code cloud session, one session per repo, which fixes what is really broken and opens one pull request.
#
#   deploys nightly-tests [list] [--json]          the repos of the nightly check, the time of each, on or off, the last send
#   deploys nightly-tests sync [--model sonnet|haiku|opus]   one task per repo in tasks.json (new ones come in off), times spread anew
#   deploys nightly-tests on|off <owner/repo>... | --all      switch the nightly test of repos on or off (sync runs first)
#   deploys nightly-tests window [HH:MM-HH:MM]     the window the times are spread over (00:00-06:00 by default)
#   deploys nightly-tests prompt                   the text each session gets (the block nightly-full-test)
#   deploys nightly-tests status --json            everything above, for the app
#
# Built on two parts that are there already. The repos are those of the nightly check (`deploys nightly list`, lib/nightly.sh:
# every GitHub repo of a project, without paused, ignored and `nightly skip` ones). The send is `deploys tasks`
# (lib/x-tasks.sh): each repo gets a daily task "nt-<repo>" with the block nightly-full-test, and the local launchd job
# of `deploys tasks schedule on` sends a task when its time has come to the routine of the Claude account signed in
# at that moment (Claude account > Use, else the CLI's login). So a night after a switch of accounts runs on the
# new one; no cloud routine of a fixed account fires on its own. The times are spread evenly over the window, sorted by
# repo, so the sessions do not all start at once. A Mac that slept sends a missed time when it wakes, up to six hours late.
# Nothing is merged or deployed: the session opens a pull request, the merge stays where it is (your merge train).
# Sourced by deploys; uses ng_repos (lib/nightly.sh), tasks_conf, tasks_write, tasks_locked, tasks_state, tasks_de, tasks_schedule
# (lib/x-tasks.sh), CONFIG_DIR, atomic_write, require_write, table, die, die_usage, json.
# x-command: nightly-tests | every night one cloud session per repo tests its branch fully (lint, typecheck, test, build), fixes real failures and opens a PR | deploys nightly-tests [list|sync|on|off|window|prompt|status] [--json]

NT_BLOCK="nightly-full-test"
NT_FILE="$CONFIG_DIR/nightly-tests.json"   # {window:"HH:MM-HH:MM"}

nt_window() {
  local w=""; [ -s "$NT_FILE" ] && w="$(jq -r 'if type == "object" then .window // "" else "" end' "$NT_FILE" 2>/dev/null || true)"
  [[ "$w" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || w="00:00-06:00"; echo "$w"
}

# nt_id <owner/repo>: the task id, "nt-" and the repo in a-z, 0-9 and -; a long name is cut and keeps a checksum.
nt_id() {
  # nt_id <owner/repo> [sum]: with "sum" the checksum of the original name is always added (nt_plan does it for repos
  # whose names look the same in a-z, 0-9 and -, like acme/web-ui and acme/web_ui; the other ids stay as they were).
  local s; s="$(printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -c 'a-z0-9' '-' | tr -s '-')"; s="${s#-}"; s="${s%-}"
  if [ "${#s}" -gt 37 ] || [ "${2:-}" = sum ]; then s="${s:0:28}-$(printf '%s' "$1" | cksum | cut -d' ' -f1)"; s="${s:0:37}"; fi
  echo "nt-$s"
}

# The repos (unique, sorted) with their branch: "<owner/repo>\t<branch>". The first branch of a repo counts.
nt_repos() { ng_repos | awk -F '\t' 'NF >= 1 && $1 != "" && !seen[$1]++' | LC_ALL=C sort; }

nt_block_text() {
  if tasks_de; then cat <<'DE'
Nächtlicher Volltest. Teste den Branch, der in der Zeile "Task:" oben nach "Nightly full test:" steht (sonst main): git fetch origin, dann origin/<branch> auschecken.
1. Finde die eigenen Befehle des Projekts (package.json-Skripte, turbo.json, Makefile, CI-Konfiguration, Xcode/Swift-Pakete nur wenn sie hier laufen) und führ sie alle aus: Lint, Typecheck, Tests, Build. Mit Turborepo: turbo run lint typecheck test build. Sind TURBO_TOKEN und TURBO_TEAM gesetzt, ist der gemeinsame Remote-Cache an: nutze ihn.
2. Ist alles grün: nichts ändern, keinen Pull Request öffnen; schreib nur "main ist grün" und die Befehle.
3. Jeden echten Fehler an der Ursache beheben. Nie einen Test oder eine Prüfung abschalten, keine Regel lockern, keine Wiederholungen zum Verdecken. Ein Fehler, der nur aus dieser Umgebung kommt (fehlendes Secret, Netz, ein Dienst), ist kein Bug: im Bericht nennen und lassen.
4. Alle Fixes in einen Pull Request vom Branch nightly-fix/<Datum>: je Fehler die Ursache und der Befehl, der jetzt durchläuft. Vorher gh pr list lesen: was ein offener nightly-fix-PR schon behebt, nicht doppelt.
DE
  else cat <<'EN'
Nightly full test. Test the branch named after "Nightly full test:" in the "Task:" line above (main when none): git fetch origin, then check out origin/<branch>.
1. Find the project's own commands (package.json scripts, turbo.json, Makefile, the CI config; Xcode and Swift packages only when they run here) and run them all: lint, typecheck, tests, build. With Turborepo: turbo run lint typecheck test build. When TURBO_TOKEN and TURBO_TEAM are set, the shared remote cache is on: use it.
2. When everything is green: change nothing and open no pull request; only say "main is green" and the commands you ran.
3. Fix each real failure at its cause. Never switch a test or a check off, never loosen a rule, never add retries to hide it. A failure that only comes from this environment (a missing secret, the network, a service) is no bug: name it in the summary and leave it.
4. Put all fixes into one pull request from the branch nightly-fix/<date>: for each failure its cause and the command that now passes. Read gh pr list first: what an open nightly-fix pull request fixes already is not done twice.
EN
  fi
}

# nt_plan <window> <model>: stdin the repos (nt_repos); prints [{id, repo, branch, at}] with the times spread over the
# window (the end is not in it; a window over midnight wraps). Pure.
nt_plan() {
  local w="$1" a b n i=0 len m rows="" repo br
  a="${w%-*}"; b="${w#*-}"; a=$((10#${a%:*} * 60 + 10#${a#*:})); b=$((10#${b%:*} * 60 + 10#${b#*:}))
  len=$(( (b - a + 1440) % 1440 )); [ "$len" -gt 0 ] || len=1440
  local lines; lines="$(cat)"; n="$(printf '%s\n' "$lines" | grep -c .)" || n=0
  local dups="" tid
  dups="$(while IFS=$'\t' read -r repo br; do [ -z "$repo" ] || nt_id "$repo"; done <<< "$lines" | LC_ALL=C sort | uniq -d)"
  while IFS=$'\t' read -r repo br; do
    [ -n "$repo" ] || continue
    m=$(( (a + i * len / n) % 1440 )); i=$((i + 1))
    tid="$(nt_id "$repo")"; if grep -qxF -- "$tid" <<<"$dups"; then tid="$(nt_id "$repo" sum)"; fi
    rows="$rows$(jq -nc --arg id "$tid" --arg r "$repo" --arg b "${br:-main}" --arg at "$(printf '%02d:%02d' $((m / 60)) $((m % 60)))" '{id:$id, repo:$r, branch:$b, at:$at}')"$'\n'
  done <<< "$lines"
  printf '%s' "$rows" | jq -sc '.'
}

# nt_apply <plan> <block text> <model>: stdin tasks.json; the block and the nt- tasks as the plan says. A task that is there
# keeps on/off, its model and its account; a new one comes in off. nt- tasks of repos no longer in the list go. Pure.
nt_apply() {
  jq -c --argjson plan "$1" --arg text "$2" --arg model "$3" --arg bid "$NT_BLOCK" '
    .blocks = ([.blocks[] | select(.id != $bid)] + [{id:$bid, name:"Nightly full test", text:$text}])
    | def mine: (.id | startswith("nt-")) and ((.blocks // []) == [$bid]);   # generated here: it uses this block
    (reduce (.tasks[] | select(mine)) as $t ({}; .[$t.id] = $t)) as $old
    | .tasks = ([.tasks[] | select(mine | not)]
        + [$plan[] | . as $p | ($old[$p.id] // {on:false, model:$model}) as $o
           | {id:$p.id, repo:$p.repo, name:"Nightly full test: \($p.branch)", blocks:[$bid],
              schedule:{kind:"daily", at:$p.at, days:[1,2,3,4,5,6,7]}, model:($o.model // $model), on:($o.on // false)}
             + (if ($o.account // null) != null then {account:$o.account} else {} end)])'
}

nt_sync() {  # nt_sync <model>: under the tasks lock (the caller takes it)
  local plan repos
  # A provider that could not be read would make its repos look gone, and their tasks (on/off, account) would be removed.
  repos="$(NG_STRICT=1 nt_repos)" || die "nightly-tests sync: a platform could not be read, so the list of repos is incomplete; nothing was changed."
  plan="$(printf '%s\n' "$repos" | nt_plan "$(nt_window)" "$1")"
  tasks_conf | nt_apply "$plan" "$(nt_block_text)" "$1" | tasks_write
  echo "$plan" | jq length
}

# The rows of list and status: the plan joined with tasks.json and the last send of each task.
nt_rows() {
  local plan; plan="$(nt_repos | nt_plan "$(nt_window)" sonnet)"
  tasks_conf | jq -c --argjson plan "$plan" --argjson st "$(tasks_state)" '
    (reduce (.tasks[] | select(.id | startswith("nt-"))) as $t ({}; .[$t.id] = $t)) as $have
    | [$plan[] | . as $p | ($have[$p.id] // null) as $t
       | ([$st.fires[] | select(.task == $p.id)] | last) as $f
       | {repo, branch, id, at:(if $t then $t.schedule.at else $p.at end), synced:($t != null), on:(($t.on // false) == true),
          model:($t.model // null), lastAt:($f.at // null), lastStatus:($f.status // null), lastSession:($f.session // $f.url // null),
          lastError:(if $f == null or $f.status == "fired" then null
            elif ($f.error // null) != null then $f.error
            elif $f.reason == "no-token" then "the routine \($f.routine) has no token"
            elif $f.status == "needs-setup" then "no Claude account has a routine with a token"
            elif $f.status == "ratelimited" then "rate limited"
            else null end)}]'
}

nt_scheduled() { [ "$(json=1 tasks_schedule status 2>/dev/null | jq -r '.scheduled // false' 2>/dev/null)" = true ]; }

nt_switch() {  # nt_switch on|off <repo>... | --all
  local to="$1" all=0 want="[]" r n; shift
  [ "$#" -gt 0 ] || die "Usage: deploys nightly-tests $to <owner/repo>... | --all"
  for r in "$@"; do
    case "$r" in --all) all=1 ;; -*) die_usage "unknown option: $r" ;;
      *) [[ "$r" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "not a repo: $r"
         want="$(jq -c --arg r "$r" '. + [$r]' <<<"$want")" ;; esac
  done
  require_write "nightly-tests $to"
  tasks_locked
  # Switching off does not need the list of repos: a host that cannot be read must not keep a test running.
  if [ "$to" = on ]; then nt_sync sonnet >/dev/null; else (nt_sync sonnet) >/dev/null 2>&1 || true; fi
  local miss; miss="$(tasks_conf | jq -r --argjson w "$want" '[.tasks[] | select(.id | startswith("nt-")) | .repo] as $h | $w[] | select(. as $x | $h | index($x) | not)')"
  [ -z "$miss" ] || die "Not in the repos of the nightly check: $(echo "$miss" | paste -sd' ' -) (deploys nightly list; deploys nightly unskip <repo>)"
  n="$(tasks_conf | jq -r --argjson w "$want" --argjson all "$all" '[.tasks[] | select((.id | startswith("nt-")) and ($all == 1 or (.repo as $r | $w | index($r))))] | length')"
  tasks_conf | jq -c --argjson w "$want" --argjson all "$all" --argjson on "$([ "$to" = on ] && echo true || echo false)" \
    '.tasks |= map(if (.id | startswith("nt-")) and ($all == 1 or (.repo as $r | $w | index($r))) then .on = $on else . end)' | tasks_write
  if [ "$to" = on ]; then
    echo "The nightly full test is on for $n repo(s)."
    nt_scheduled || echo "Tasks do not go out by themselves yet: deploys tasks schedule on (a local job; it sends with the Claude account in use)."
  else echo "The nightly full test is off for $n repo(s)."; fi
}

nt_list() {
  local rows; rows="$(nt_rows)"
  if [ "${json:-0}" = 1 ]; then echo "$rows"; return 0; fi
  if [ "$(jq length <<<"$rows")" = 0 ]; then echo "No repo in the nightly check (deploys nightly list)."; return 0; fi
  jq -r '.[] | [.repo, .branch, .at, (if .on then "on" elif .synced then "off" else "-" end), (if .lastAt then "\(.lastStatus) \(.lastAt)" else "-" end)] | @tsv' <<<"$rows" \
    | (printf 'REPO\tBRANCH\tAT\tON\tLAST SEND\n'; cat) | table
  jq -r '[.[] | select(.lastError != null)] | sort_by(.lastAt) | last // empty | "Last problem (\(.repo), \(.lastAt | todate)): \(.lastError)"' <<<"$rows"
  echo "Window $(nt_window). Switch one on: deploys nightly-tests on <owner/repo> (or --all)."
}

x_nightly_tests_main() {
  local cmd="${1:-list}"; [ "$#" -eq 0 ] || shift
  declare -F ng_repos >/dev/null || die "nightly-tests needs lib/nightly.sh next to deploys."
  declare -F tasks_write >/dev/null || die "nightly-tests needs lib/x-tasks.sh next to deploys."
  case "$cmd" in
    list) [ "$#" -eq 0 ] || die "Usage: deploys nightly-tests list [--json]"; nt_list ;;
    status) jq -nc --argjson rows "$(nt_rows)" --arg w "$(nt_window)" --argjson s "$(nt_scheduled && echo true || echo false)" \
              '{window:$w, scheduled:$s, block:"'"$NT_BLOCK"'", repos:$rows}' ;;
    sync)
      local model=sonnet
      while [ "$#" -gt 0 ]; do case "$1" in --model) model="${2:-}"; shift ;; *) die "Usage: deploys nightly-tests sync [--model sonnet|haiku|opus]" ;; esac; shift; done
      case "$model" in sonnet|haiku|opus) ;; *) die_usage "--model takes sonnet, haiku or opus" ;; esac
      require_write "nightly-tests sync"; tasks_locked
      echo "$(nt_sync "$model") repo(s) have a nightly test task (new ones are off), spread over $(nt_window)." ;;
    on|off) nt_switch "$cmd" "$@" ;;
    window)
      if [ "$#" -eq 0 ]; then nt_window; return 0; fi
      [[ "$1" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]-([01][0-9]|2[0-3]):[0-5][0-9]$ ]] && [ "${1%-*}" != "${1#*-}" ] || die "Usage: deploys nightly-tests window HH:MM-HH:MM (e.g. 00:00-06:00)"
      require_write "nightly-tests window"
      mkdir -p "$CONFIG_DIR"; jq -nc --arg w "$1" '{window:$w}' | atomic_write "$NT_FILE"
      tasks_locked; nt_sync sonnet >/dev/null
      echo "The nightly tests are spread over $1." ;;
    prompt) nt_block_text ;;
    *) die "Usage: deploys nightly-tests [list|sync|on|off|window|prompt|status] [--json]" ;;
  esac
}
