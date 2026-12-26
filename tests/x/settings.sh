#!/bin/bash
# deploys settings (lib/x-settings.sh): export and import of the settings files, never a key.
. "$(dirname "$0")/lib.sh"
echo '{"budget":25}' > "$DEPLOYS_CONFIG/budget.json"
echo '{"groups":{"a":["x","y"]}}' > "$DEPLOYS_CONFIG/groups.json"
echo '{"token":"ghp_abcdefgh12345678"}' > "$DEPLOYS_CONFIG/prices.json"
echo 'not json' > "$DEPLOYS_CONFIG/rules.json"
echo 'https://hooks.slack.com/services/T000/B000/XXXX' > "$DEPLOYS_CONFIG/hook-urls"
doc="$tmp/s.json"
err="$(cli settings export --out "$doc" 2>&1)"
expect "export holds the settings files" "$(jq -c '.files | keys' "$doc")" '["budget.json","groups.json","providers.json","vercel-repos.json"]'
has "a file with a key is left out and said so" "$err" "Left out prices.json"
has "invalid JSON is left out" "$err" "Left out rules.json"
case "$(cat "$doc")" in *ghp_*|*slack*) fail "no secret in the export" "found one" ;; *) ok "no secret in the export" ;; esac
expect "the file is 0600" "$(stat -c %a "$doc" 2>/dev/null || stat -f %Lp "$doc")" "600"
# import into a second config
export DEPLOYS_CONFIG="$tmp/two"; mkdir -p "$DEPLOYS_CONFIG"; echo '{"budget":5}' > "$DEPLOYS_CONFIG/budget.json"
out="$(cli settings import "$doc")"
has "dry run says changed" "$out" "changed  budget.json"
has "dry run says new" "$out" "new      groups.json"
expect "dry run writes nothing" "$(cat "$DEPLOYS_CONFIG/budget.json")" '{"budget":5}'
cli settings import "$doc" --yes >/dev/null
expect "import replaces" "$(jq -c . "$DEPLOYS_CONFIG/budget.json")" '{"budget":25}'
expect "the old file is kept" "$(cat "$DEPLOYS_CONFIG/budget.json.bak")" '{"budget":5}'
has "a second import is the same" "$(cli settings import "$doc")" "same     budget.json"
echo '{"deployCenterSettings":1,"files":{"../evil":{}}}' > "$tmp/bad.json"
cli settings import "$tmp/bad.json" --yes >/dev/null 2>&1; expect "an unknown name is refused" "$?" "1"
echo '{}' > "$tmp/no.json"; cli settings import "$tmp/no.json" >/dev/null 2>&1; expect "a foreign file is refused" "$?" "1"
printf '{"deployCenterSettings":1,"files":{"rules.json window.json":{}}}' > "$tmp/bad2.json"
cli settings import "$tmp/bad2.json" --yes >/dev/null 2>&1; expect "adjacent names are no name" "$?" "1"
printf '{"deployCenterSettings":1,"files":{"window.json\\nbudget.json":{}}}' > "$tmp/bad3.json"
cli settings import "$tmp/bad3.json" --yes >/dev/null 2>&1; expect "a key with a newline is refused" "$?" "1"
expect "nothing was written by the refused imports" "$(ls "$DEPLOYS_CONFIG" | awk '/window/{n++} END{print n+0}')" "0"
# a long, secret-free prompt travels; an escaped key does not
long="$(head -c 6000 /dev/zero | tr '\0' 'a')"
jq -n --arg t "$long" '{tasks:[{text:$t}]}' > "$DEPLOYS_CONFIG/tasks.json"
cli settings export | jq -e '.files | has("tasks.json")' >/dev/null; expect "a 6000-character prompt is exported" "$?" "0"
printf '{"tasks":[{"text":"\\u0067hp_abcdefgh12345678"}]}' > "$DEPLOYS_CONFIG/tasks.json"
cli settings export 2>/dev/null | jq -e '.files | has("tasks.json")' >/dev/null; expect "an escaped key is left out" "$?" "1"
printf '{"tasks":[{"text":"TOKEN='"'"'%s'"'"'"}]}' "$long" > "$DEPLOYS_CONFIG/tasks.json"
cli settings export 2>/dev/null | jq -e '.files | has("tasks.json")' >/dev/null; expect "a long quoted value after a name is left out" "$?" "1"
echo 'not json' > "$DEPLOYS_CONFIG/rules.json"; echo '{"deployCenterSettings":1,"files":{"rules.json":{}}}' > "$tmp/r.json"
has "an unreadable local file is changed, not new" "$(cli settings import "$tmp/r.json")" "changed  rules.json"
echo '{"deputies":{"team-web":{"deputy":"sam"}}}' > "$DEPLOYS_CONFIG/deputies.json"; echo '{"writes":"preview"}' > "$DEPLOYS_CONFIG/mcp-policy.json"
expect "stand-ins and the MCP policy travel" "$(cli settings export 2>/dev/null | jq -c '[.files | has("deputies.json", "mcp-policy.json")]')" "[true,true]"
own="vercel-repos health-paths autofix-never model-rule claude-prices cards subscriptions cost-centers memos pins stars muted-errors"
for f in $own; do echo '{"web":"acme/web"}' > "$DEPLOYS_CONFIG/$f.json"; done
out="$(cli settings export 2>/dev/null)"
for f in $own; do expect "$f.json travels" "$(jq --arg f "$f.json" '.files | has($f)' <<<"$out")" "true"; done
# the shape `vercel autodeploy-off` writes: ids and all, nothing the secret mask takes for a key
echo '{"shop-web":{"org":"acme","repo":"shop-web","repoId":123456789,"ref":"main","offAt":1790000000},"shop-api":{"type":"gitlab","repo":"acme/shop-api","projectId":4567,"ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
expect "a real vercel-repos.json travels whole" "$(cli settings export 2>/dev/null | jq -c '.files["vercel-repos.json"] | [."shop-web".repoId, ."shop-api".repo]')" '[123456789,"acme/shop-api"]'
cli settings >/dev/null 2>&1; expect "no subcommand exits 2" "$?" "2"
has "listed in more" "$(cli more)" "settings"
# Lists kept by hand travel too, one of them without .json.
export DEPLOYS_CONFIG="$tmp/three"; mkdir -p "$DEPLOYS_CONFIG"
for f in stars.json cards.json subscriptions.json retire.json health-paths.json sys-watch.json stuck-checks.json tasks-routines \
    vercel-repos.json pins.json cost-centers.json env-diff.json model-rule.json long-sessions.json autofix-never.json; do echo '{"a":1}' > "$DEPLOYS_CONFIG/$f"; done
cli settings export --out "$tmp/three.json" >/dev/null 2>&1
expect "hand-kept lists travel" "$(jq '.files | length' "$tmp/three.json")" "15"
expect "also the one without .json" "$(jq -c '.files["tasks-routines"]' "$tmp/three.json")" '{"a":1}'
# Every config file the CLI names either travels or is listed here as state, a cache, a key or bound to this Mac.
stays="
access-review.json actions-audit-cache.json agent-builds.json agents.json ai-usage.json amplify-off.json
answers.json api-shape.json approvals-state.json autodeploy-allow.json autofix-bisect.json autofix-hangs.json
autofix-main-history.json autofix-main-on.json autofix-main.json autofix-schedule.json autofix-stopped.json
autofix.json autoship-state.json balances-state.json balances.json build-cache.json chroma-sync.json
claims.json claude-account.json claude-auth-kept.json claude-prices.json claude-quality-cache.json
claude-usage.json claude.json clean.json cloud-move.json cloudflare.json codex-fixall.json codex-fixes.json
codex-settings.json codex-state.json comment-live.json comment-next.json compact.json companion-sync.json
deploy-at.json deps-cache.json dispatch-state.json dispatch.json dns-watch.json dora-cache.json
failed-shas.json focus.json hook-state.json hooks.json latest.json leaks-state.json loadguard-state.json
login-items.json logins-state.json logins.json main-check-config.json main-check.json mcp-shared-prev.json
merges-cache.json models.json muted-errors.json night-queue.json nightly-tests.json notify-state.json
opus-saver.json overlap-state.json page-weight.json pr-size-cache.json prepared.json prisma-heal.json
prs-state.json rdap-cache.json render-names.json render-off-mode.json render-off.json render-owners.json
repos-clean-last.json repos-last.json rescue-last.json rescue-state.json rescue.json route-check.json
runtimes-cache.json scan.json schedule-every.json schedule-skip.json seen-projects.json session-sleep.json settings-backup-problem.json
snoozed.json speed-state.json stale-branches-cache.json stranded-last.json stranded-rescued.json
tasks-state.json test-logins-approved.json test-logins-config.json test-logins.json triggers-unchecked.json
waiting-nudged.json webhook-check.json
apple.json archive-queue.json claude-accounts.json cloud-sessions-hidden.json cloud-sessions.json
desktop-sessions.json env-diff-cache.json local-sessions.json nudge.json perf.json wake-state.json
live-errors.json page-checks.json todo.json railway-triggers.json workers-off.json argocd-off.json argocd.json coolify.json local-apps.json local-apps-state.json migrate.json migrate-state.json
autodeploy-once.json guard-history.json logins-notified.json claude-perms.json rolled-back.json
sentry-sent.json ticket-status-done.json vitals.json dispatch-own.json approval-reminded.json all-clear.json site-state.json kev-cache.json preview-label.json own-hooks.json vacation.json trial.json otel-sent.json"
travels="$(sed -n 's/^SETTINGS_FILES="\(.*\)"$/\1/p' lib/x-settings.sh)"
# also the nested form ${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/x.json, which ends in two braces
unsorted="$(grep -rhoE '(\$\{?(CONFIG_DIR|DEPLOYS_CONFIG)\}?(:-[^}]*\})?|\.config/deploys\}+)/[A-Za-z0-9._-]+' deploys lib providers |sed -E 's#.*/##; s/\.$//' | grep -E '\.json$' | sort -u |
  while read -r f; do case " $(echo $travels $stays) " in (*" $f "*) ;; (*) printf '%s ' "$f" ;; esac; done)"
expect "a new config file is added to SETTINGS_FILES or to the exceptions" "$unsorted" ""

exit "$fails"
