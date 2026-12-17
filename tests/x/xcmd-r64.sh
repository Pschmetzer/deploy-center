#!/bin/bash
# Round 64 (docs/IDEEN-64.md): attack-mode, purge, render-scale, render-job journal lines, autofix-stale, shortcuts,
# new-projects, comment-live, maintenance, bursts, by-platform, savings-card. Stand-ins only; nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# Settings changes are no deploys: journaled as "other", not "live", and not "Started …".
for f in x-attack-mode x-purge x-render-scale x-render-job; do
  expect "$f: not journaled as live" "$(grep -c 'journal_cli [a-z]* "\$[a-z]*" live' lib/$f.sh)" 0
done
expect "render-job: no \"Started\" detail" "$(grep -c '"Started a one-off' lib/x-render-job.sh)" 0

# attack-mode: --hours has a ceiling.
expect "attack-mode --hours 2562047788015: a wrong call" "$(cli attack-mode shop on --hours 2562047788015 --yes >/dev/null 2>&1; echo $?)" 2
expect "attack-mode --hours 169: a wrong call" "$(cli attack-mode shop on --hours 169 --yes >/dev/null 2>&1; echo $?)" 2

# autofix-stale: GitHub not answering is no "nothing stale".
mkdir -p "$tmp/bin"; printf '#!/bin/bash\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
o="$(PATH="$tmp/bin:$PATH" strict 'all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"web\",\"phase\":\"ready\",\"repo\":\"acme/web\"}]"; }; x_autofix_stale_main' 2>&1)"; rc=$?
expect "autofix-stale: gh failed: exit 1" "$rc" 1
has "autofix-stale: names the repo" "$o" "Could not read the pull requests of acme/web"

# shortcuts: one line the patterns cannot read does not empty the list.
cat > "$tmp/s.swift" <<'S'
ShortcutGroup(name: L("Main window", "Hauptfenster"), entries: [
  .init(keys: "⌘R", title: L("Refresh", "Aktualisieren")),
  .init(keys: shortcutFor(.reload), title: L("Reload all", "Alles neu laden")),
  .init(keys: "⌘F", title: L("Find", "Suchen")),
S
expect "shortcuts: an odd line is skipped" "$(strict 'shortcuts_from "$1" en ""' "$tmp/s.swift" | jq -c '[.groups[0].name, (.groups[0].entries | length)]')" '["Main window",2]'

# new-projects: a damaged file is not the first look and stays as it is.
printf '["vercel:p1"' > "$DEPLOYS_CONFIG/seen-projects.json"
printf '#!/bin/bash\n[ "$1" = list ] && echo %s\n' "'[{\"platform\":\"vercel\",\"name\":\"p1\"},{\"platform\":\"vercel\",\"name\":\"p2\"}]'" > "$tmp/self"; chmod +x "$tmp/self"
o="$(strict 'SELF="$1"; x_new_projects_main' "$tmp/self" 2>&1)"; rc=$?
expect "new-projects: a damaged file: exit 1" "$rc" 1
expect "new-projects: and left as it was" "$(cat "$DEPLOYS_CONFIG/seen-projects.json")" '["vercel:p1"'

# bursts: a value too large is a wrong call.
expect "bursts --factor 1000: exit 2" "$(cli bursts --factor 1000 >/dev/null 2>&1; echo $?)" 2

# by-platform: the first column is not as wide as the title.
o="$(strict 'by_platform_print' <<<'{"days":30,"platforms":[{"platform":"Vercel","projects":1,"deploys":2,"failures":0,"failureRate":0,"medianSeconds":60}]}')"
expect "by-platform: a narrow first column" "$(sed -n 3p <<<"$o" | awk '{print (length($0) < 60)}')" 1

# savings-card: one build.
has "savings-card: 1 build" "$(strict 'savings_card_from "$1" md' '{"total":{"skipped":1},"since":"2026-12-01"}')" "**1 build skipped**"

# maintenance: an odd answer from Render is a clear error, not a jq one.
o="$(strict 'render_id_of() { echo srv-1; }; render_call() { echo "<html>busy</html>"; }; x_maintenance_main api' 2>&1)"; rc=$?
expect "maintenance: an odd answer: exit 1" "$rc" 1
has "maintenance: says so" "$o" "Could not read the service api"

# comment-live: every comment failed is exit 1; a damaged file is refused.
mkdir -p "$tmp/cl"; printf '#!/bin/bash\nexit 1\n' > "$tmp/cl/gh"; chmod +x "$tmp/cl/gh"
cl='live_last_or_die() { echo "{\"platform\":\"vercel\",\"name\":\"web\",\"repo\":\"acme/web\",\"at\":\"2026-12-14\",\"sha\":\"abcdef1234\",\"prs\":[{\"n\":5},{\"n\":6}]}"; }; require_write() { :; }'
o="$(PATH="$tmp/cl:$PATH" strict "$cl"'; x_comment_live_main web --yes' 2>&1)"; rc=$?
expect "comment-live: all failed: exit 1" "$rc" 1
expect "comment-live: a PR without a title has no null" "$(PATH="$tmp/cl:$PATH" strict "$cl"'; x_comment_live_main web' 2>&1 | grep -c 'null')" 0

[ "$fails" -eq 0 ] && echo "All round 64 tests passed." || { echo "$fails failed"; exit 1; }
