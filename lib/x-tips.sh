# shellcheck shell=bash
# lib/x-tips.sh — `deploys tips`: one hint per call on something this Mac has never used, so the commands that help are found
# without reading the whole help.
#
#   deploys tips            one hint (the next one in turn; each is shown once before any comes again)
#   deploys tips --all      every hint for what is not used yet
#   deploys tips --json     the same as --all, as JSON: [{name, command, text}]
#
# "Not used yet" is read from what the use leaves behind: a settings file in the config folder (window.json, rules.json ...)
# or a line in the journal (a rollback). A hint without such a trace comes in turn too. Which hint came last is kept in
# tips-shown (names only). Read only otherwise. Sourced by deploys; uses CONFIG_DIR, journal_file, die_usage, json.
# x-command: tips | one hint per call on a command this Mac has never used (from the settings files and the journal) | deploys tips [--all] [--json]

# name|trace|command|text. The trace: file:<name in the config folder, there and not empty or []>, journal:<regex on
# result and detail>, fn:<a function that must exist for the hint to count>, has:journal (offered only with a journal), or - for none. Several with "+".
TIPS_TABLE='window|file:window.json|deploys freeze add fri 15:00|Close deploys on Friday afternoons and at night; `deploys window` says whether it is open now.
rules|file:rules.json|deploys rules check|Let rules decide what the daily deploy takes and what it holds (docs/SAFE-DEPLOY.md).
budget|file:budget.json|deploys budget set 50|A monthly build budget: deploy-changed --yes stops before going over it; `deploys forecast` shows where the month ends.
schedule|file:schedule.json|deploys schedule daily 09:00 --when-green|Deploy what waits once a day, only when CI is green.
groups|file:groups.json|deploys group add web api shop|Your own ordered groups: each member waits until the one before it is live.
ignore|file:ignored.json|deploys ignore <project>|Leave a project out of changed and deploy-changed for good.
snooze|file:snoozed.json+fn:x_snooze_main|deploys snooze <project> 2d|Leave a project out of changed for a while; it comes back by itself.
deploy-at|file:deploy-at.json+fn:x_deploy_at_main|deploys deploy-at <project> 18:00 --yes|One deploy later today, agreed to now for the commit you see now.
zones|file:zones.json+fn:x_zones_main|deploys zones --zones Europe/Berlin,America/New_York|The closed times of the deploy window in the time zones of your team.
lock|file:project-locks.json|deploys lock <project> "why"|Close one project for starts until it is unlocked.
prepare|file:prepare.json|deploys prepare on 08:30 --when-green|A morning job that checks what waits, so the first deploy of the day is quick.
autoship|file:autoship.json|deploys autoship on|Deploy by itself only when every waiting commit meets your rules.
guard|file:guard.json|deploys guard status|Auto-deploy back on somewhere? The guard turns it off again.
nightly|file:nightly.json|deploys nightly schedule on 03:00|A security check on every repo each night; only new findings count.
team|file:team-repos|deploys team add <owner/repo>|Share the window, groups and ignored projects with your team in a deploy-center.json.
rollback|journal:rollback|deploys rollback <project>|Production back to the deploy before, on whichever platform it is on.
verify|file:health-paths.json+journal:Check failed|deploys verify <project> --path /health|After a deploy: ask the site three times; on a 5xx or no answer it says so.
outages|-|deploys outages --days 30|Every outage of the last days with start, end and length, longest first.
health|-|deploys health|A score from 0 to 100 per project from failures, recovery and the age of what is live.
preview|-|deploys preview <project>|What a production deploy would do (commits, files, risk, rules, window, budget) before it starts.
digest|-|deploys digest|The last week from the journal: deploys, failures and what auto-deploy off saved.
backup|has:journal+file:backups|deploys journal backup|A checked copy of the journal in the config folder; `deploys journal restore latest` puts it back, and doctor --text says when it is old.
settings|-|deploys settings export --out settings.json|Move the settings of this Mac to another one, without keys.
more|-|deploys more|The extra commands, one line each.'

# tips_used <trace>: 0 when what the trace names shows the feature was used (or cannot be offered here).
tips_used() {
  local t part f j; t="$1"
  [ "$t" != - ] || return 1
  local IFS='+'
  for part in $t; do
    case "$part" in
      fn:*) declare -F "${part#fn:}" >/dev/null || return 0 ;;
      has:journal) [ -s "$(journal_file)" ] || return 0 ;;   # only offered once there is a journal to copy
      file:*) f="$CONFIG_DIR/${part#file:}"
        if [ -d "$f" ]; then [ -z "$(ls -A "$f" 2>/dev/null)" ] || return 0
        elif [ -s "$f" ]; then case "$(tr -d ' \n\t' < "$f" 2>/dev/null)" in ""|"[]"|"{}") ;; *) return 0 ;; esac; fi ;;
      journal:*) j="$(journal_all_file)"
        [ ! -s "$j" ] || ! grep -iqE -- "\"(result|detail)\":\"[^\"]*${part#journal:}" "$j" 2>/dev/null || return 0 ;;
    esac
  done
  return 1
}

# tips_open: name<TAB>command<TAB>text of every hint whose feature is not used yet, in the order of the table.
tips_open() {
  local n tr c x
  while IFS='|' read -r n tr c x; do
    [ -n "$n" ] || continue
    tips_used "$tr" || printf '%s\t%s\t%s\n' "$n" "$c" "$x"
  done <<<"$TIPS_TABLE"
}

x_tips_main() {
  local all=0 open shown pick f
  while [ "$#" -gt 0 ]; do
    case "$1" in --all) all=1 ;; *) die_usage "Usage: deploys tips [--all] [--json]" ;; esac
    shift
  done
  open="$(tips_open)"
  if [ "${json:-0}" = 1 ]; then
    printf '%s\n' "$open" | jq -Rnc '[inputs | select(length > 0) | split("\t") | {name:.[0], command:.[1], text:.[2]}]'; return 0
  fi
  [ -n "$open" ] || { echo "No hint left: this Mac already uses everything the hints know. All commands: deploys help"; return 0; }
  if [ "$all" = 1 ]; then printf '%s\n' "$open" | awk -F'\t' '{ printf "  %s\n    %s\n", $2, $3 }'; return 0; fi
  # The next one not shown yet; once every open hint was shown, the turn starts again.
  f="$CONFIG_DIR/tips-shown"; shown="$(cat "$f" 2>/dev/null || true)"
  pick="$(printf '%s\n' "$open" | TIPS_SHOWN="$shown" awk -F'\t' 'BEGIN { n = split(ENVIRON["TIPS_SHOWN"], a, "\n"); for (i = 1; i <= n; i++) seen[a[i]] = 1 } !($1 in seen) { print; exit }')"
  if [ -z "$pick" ]; then : > "$f" 2>/dev/null || true; pick="$(printf '%s\n' "$open" | head -n 1)"; fi
  printf '%s\n' "${pick%%$'\t'*}" >> "$f" 2>/dev/null || true
  printf '%s\n' "$pick" | awk -F'\t' '{ printf "Tip: %s\n  %s\n", $3, $2 }'
  echo "($(printf '%s\n' "$open" | grep -c .) hints for what this Mac does not use yet: deploys tips --all)"
}
