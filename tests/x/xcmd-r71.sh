#!/bin/bash
# Round 71 (docs/IDEEN-71.md): the integrations. A stand-in `deploys` answers; nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e

# A stand-in CLI: status --json from $FAKE_STATUS with exit $FAKE_RC, changed --json an empty list.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/deploys" <<'SH'
#!/bin/bash
case "$1" in
  status) printf '%s\n' "$FAKE_STATUS"; exit "${FAKE_RC:-0}" ;;
  changed) echo '[]' ;;
  *) echo '[]' ;;
esac
SH
chmod +x "$tmp/bin/deploys"
export DEPLOYS="$tmp/bin/deploys" DEPLOYS_PROMPT_DIR="$tmp/prompt"
crashed='[{"platform":"railway","name":"api","phase":"failed","state":"CRASHED","building":false,"changed":false}]'
live='[{"platform":"railway","name":"api","phase":"ready","state":"SUCCESS","building":false,"changed":false}]'

# A failed build with a state that has no "fail" in it (CRASHED) is failed, not live.
o="$(FAKE_STATUS="$crashed" bash integrations/swiftbar/deploys.5m.sh 2>&1)"
has "swiftbar: CRASHED is failed" "$(head -n 1 <<<"$o")" "✗"
o="$(FAKE_STATUS="$crashed" bash integrations/prompt/deploys-prompt.sh --refresh --waybar 2>&1)"
expect "waybar: CRASHED is failed" "$(jq -r .class <<<"$o" 2>/dev/null)" "failed"
o="$(FAKE_STATUS="$crashed" bash integrations/fzf/deploys-fzf.sh --list 2>&1)"
has "fzf: CRASHED is failed" "$o" "✗"
o="$(FAKE_STATUS="$live" bash integrations/swiftbar/deploys.5m.sh 2>&1)"
has "swiftbar: a ready one is live" "$(head -n 1 <<<"$o")" "✓"

# Nothing read (an empty list and exit 1, an expired token) is no "everything is live".
o="$(FAKE_STATUS='[]' FAKE_RC=1 bash integrations/swiftbar/deploys.5m.sh 2>&1)"
has "swiftbar: nothing read" "$o" "Could not read the projects"
rm -rf "$tmp/prompt"
o="$(FAKE_STATUS='[]' FAKE_RC=1 bash integrations/prompt/deploys-prompt.sh --refresh --waybar 2>&1)"
expect "waybar: nothing read is not live" "$(jq -r .class <<<"$o" 2>/dev/null | grep -c '^live$')" "0"
o="$(FAKE_STATUS='[]' FAKE_RC=1 bash integrations/fzf/deploys-fzf.sh --list 2>&1)"; rc=$?
has "fzf: nothing read" "$o" "Could not read the projects"
o="$(FAKE_STATUS='[]' FAKE_RC=1 bash integrations/alfred/deploys-filter.sh "" 2>&1)"
has "alfred: nothing read" "$o" "Could not read the projects"
o="$(FAKE_STATUS='[]' FAKE_RC=0 bash integrations/swiftbar/deploys.5m.sh 2>&1)"
expect "swiftbar: an empty list that was read is fine" "$(grep -c 'Could not read' <<<"$o")" "0"

# `changed` exits 1 and leaves a project of unknown state out: that project is not "live" or "up to date".
mkdir -p "$tmp/partial"
printf '#!/bin/bash\ncase "$1" in status) printf "%%s\\n" "$FAKE_STATUS" ;; changed) echo "[]"; exit 1 ;; *) echo "[]" ;; esac\n' > "$tmp/partial/deploys"
chmod +x "$tmp/partial/deploys"
o="$(DEPLOYS="$tmp/partial/deploys" FAKE_STATUS="$live" bash integrations/alfred/deploys-filter.sh "" 2>&1)"
expect "alfred: a project left out by a failed changed is unknown" "$(jq -r '.items[0].subtitle' <<<"$o")" "Waiting state unknown · railway"
o="$(DEPLOYS="$tmp/partial/deploys" FAKE_STATUS="$live" DEPLOYS_LANG=en bash integrations/fzf/deploys-fzf.sh --list 2>&1)"
has "fzf: a project left out by a failed changed is unknown" "$o" "live? (waiting not read)"
o="$(DEPLOYS="$tmp/partial/deploys" FAKE_STATUS="$live" DEPLOYS_LANG=en bash integrations/swiftbar/deploys.5m.sh 2>&1)"
has "swiftbar: a failed changed is no 'everything is live'" "$o" "Waiting state unknown"
o="$(DEPLOYS="$tmp/partial/deploys" DEPLOYS_PROMPT_DIR="$tmp/prompt-partial" FAKE_STATUS="$live" bash integrations/prompt/deploys-prompt.sh --refresh --prometheus 2>&1)"
has "prompt: a failed changed leaves the waiting count unknown" "$o" "deploycenter_prompt_waiting_known 0"

# badge: a CRASHED newest build is "build failed", never a green "up to date".
printf '%s' '[{"platform":"railway","name":"api","lastState":"CRASHED","phase":"failed","lastAt":1765700000,"liveAt":1765600000}]' > "$tmp/list.json"
bash integrations/badge/badge.sh "$tmp/badges" "$tmp/list.json" >/dev/null 2>&1
has "badge: CRASHED is a failed build" "$(cat "$tmp"/badges/*.svg 2>/dev/null)" "build failed"

# badge: a state that could not be read is a grey "unknown", not "up to date" and not "never deployed".
printf '%s' '[{"name":"nohead","deployable":true,"headSha":null,"headAt":null,"headError":"HTTP 401","liveAt":1765600000,"changed":false},{"name":"nolive","deployable":true,"fetchError":"HTTP 500","changed":false},{"name":"image","deployable":true,"noRepo":"no git repo","headSha":null,"headAt":null,"liveAt":1765600000,"changed":false}]' > "$tmp/list.json"
DEPLOYS_LANG=en bash integrations/badge/badge.sh "$tmp/unk" "$tmp/list.json" >/dev/null 2>&1
expect "badge: no branch head is unknown and grey" "$(jq -r '[.message, .color] | join(" | ")' "$tmp/unk/nohead.json")" "2025-12-13 · unknown | 6e6e6e"
expect "badge: an unreadable live deploy is not 'not yet'" "$(jq -r .message "$tmp/unk/nolive.json")" "unknown"
expect "badge: a project without a repo stays up to date" "$(jq -r .color "$tmp/unk/image.json")" "2e7d32"

# digest: nothing listed because not all was read closes no issue, does not say "nothing waiting" and fails.
printf '#!/bin/bash\necho "$*" >> "%s"\necho "[]"\n' "$tmp/gh.calls" > "$tmp/partial/gh"; chmod +x "$tmp/partial/gh"
o="$(PATH="$tmp/partial:$PATH" DEPLOYS="$tmp/partial/deploys" DEPLOYS_LANG=en DEPLOYS_DIGEST_REPO=acme/ops bash integrations/digest/digest.sh --issue 2>&1)"; rc=$?
expect "digest: an unreadable state fails the run" "$rc" "1"
has "digest: the open digests stay" "$o" "left as they are"
expect "digest: gh closes nothing" "$(cat "$tmp/gh.calls" 2>/dev/null | grep -c 'issue close\|issue list')" "0"
o="$(DEPLOYS="$tmp/partial/deploys" DEPLOYS_LANG=en bash integrations/digest/digest.sh 2>/dev/null)"
has "digest: says that the state could not be read" "$o" "could not be read completely"
expect "digest: and not that all is live" "$(grep -c 'Nothing waiting' <<<"$o")" "0"

# Alfred rollback: a finished preview is not what is live, and Coolify's "finished" counts as live.
printf '#!/bin/bash\ncase "$1" in status) echo %s ;; history) echo %s ;; *) exit 1 ;; esac\n' "'"'[{"platform":"coolify","name":"web"}]'"'" "'"'[{"state":"finished","env":"pr-12","commit":"pr00000"},{"state":"finished","env":"production","commit":"aaaaaaa"},{"state":"finished","env":"production","commit":"bbbbbbb"}]'"'" > "$tmp/hist"; chmod +x "$tmp/hist"
o="$(DEPLOYS="$tmp/hist" bash integrations/alfred/deploys-rollback.sh "web " | jq -r '[.items[].title] | join("|")')"
has "alfred rollback: the live one is production" "$o" "aaaaaaa"
has "alfred rollback: and goes back to the one before" "$o" "Would go back to: bbbbbbb"

# statuspage/push.sh: the phase decides; a queued or building one is left alone.
printf '#!/bin/bash\necho %s\n' "'"'[{"name":"a","platform":"amplify","phase":"ready","lastState":"SUCCEED"},{"name":"d","platform":"digitalocean","phase":"ready","lastState":"ACTIVE"},{"name":"c","platform":"cloudflare","phase":"ready","lastState":"deploy:success"},{"name":"f","platform":"koyeb","phase":"failed","lastState":"STOPPED"},{"name":"q","platform":"render","phase":"queued","lastState":"created"}]'"'" > "$tmp/pushcli"; chmod +x "$tmp/pushcli"
printf '%s' '{"provider":"statuspage","page":"pg1","components":{"a":"c1","d":"c2","c":"c3","f":"c4","q":"c5"}}' > "$tmp/push.json"
o="$(DEPLOYS="$tmp/pushcli" bash integrations/statuspage/push.sh --config "$tmp/push.json" 2>&1)"
for n in a d c; do has "push: a ready one is operational ($n)" "$o" "would set $n ("; done
expect "push: all three ready ones go to operational" "$(grep -c 'to operational' <<<"$o")" "3"
has "push: a failed phase is an outage" "$o" "would set f (c4) to partial_outage"
expect "push: a queued one is left alone" "$(grep -c 'would set q ' <<<"$o")" "0"

# statuspage.sh without a journal: the history's previews are not on the public page.
rows='{"at":1765600000,"state":"error","env":"pr-3"},{"at":1765600100,"state":"error","env":"preview"},{"at":1765600200,"state":"error","trigger":"deploy-preview"},{"at":1765600300,"state":"error","trigger":"branch-deploy"},{"at":1765600400,"state":"error","target":"preview"},{"at":1765600500,"state":"ready","env":"production"},{"at":1765600600,"state":"ready","trigger":"production","target":"production"}'
printf '#!/bin/bash\ncase "$1" in history) echo "[$ROWS]" ;; status|list) echo %s ;; *) echo "[]" ;; esac\n' "'"'[{"name":"web","platform":"netlify","phase":"ready","lastState":"ready"}]'"'" > "$tmp/hcli"; chmod +x "$tmp/hcli"
printf '%s' '{"projects":["web"]}' > "$tmp/page.json"
page() { rm -rf "$tmp/site"; ROWS="$1" DEPLOYS="$tmp/hcli" DEPLOYS_LANG=en DEPLOYS_JOURNAL="$tmp/nojournal" bash integrations/statuspage/statuspage.sh --config "$tmp/page.json" --out "$tmp/site" >/dev/null 2>&1; cat "$tmp"/site/index.html; }
o="$(page "$rows")"
expect "statuspage: no failed preview on the page" "$(grep -o 'deploy failed<' <<<"$o" | wc -l | tr -d ' ')" "0"
expect "statuspage: the two production deploys are" "$(grep -o 'went live' <<<"$o" | wc -l | tr -d ' ')" "2"

# statuspage.sh without a journal: every host's word for a deploy that went live counts.
o="$(page "$(printf '{"at":17656%s,"state":"%s"},' 00000 deactivated 01000 SUCCEED 02000 HEALTHY 03000 finished 04000 FINALIZED 05000 SUPERSEDED | sed 's/,$//')")"
expect "statuspage: older live deploys stay on the page" "$(grep -o 'went live' <<<"$o" | wc -l | tr -d ' ')" "6"

# approve-deploy.yml: both platforms of a name approved is fine; one of two is refused.
both() { jq -nr --argjson req "$1" --argjson list "$2" "$(sed -n "/both=\"\$(echo \"\$list\" | jq -r --argjson req \"\$req\" '/,/' --argjson list/p" integrations/digest/examples/approve-deploy.yml | sed "1s/.*jq -r --argjson req \"\$req\" '//; \$s/' --argjson list.*//")"; }
l='[{"name":"web","platform":"vercel"},{"name":"web","platform":"render"}]'
expect "approve: both platforms approved" "$(both '["render:web","vercel:web"]' "$l")" ""
expect "approve: one of two is refused" "$(both '["vercel:web"]' "$l")" "vercel:web"
has "approve: the issue route allows the event it checked" "$(grep -c "allow-untrusted-event: \${{ github.event_name == 'issues'" integrations/digest/examples/approve-deploy.yml)" "1"
has "approve: a failed deploy step is no 'nothing to deploy'" "$(grep -c 'OUTCOME: \${{ steps.dc.outcome }}' integrations/digest/examples/approve-deploy.yml)" "1"

# Agent rules: no promise of a --yes lock that deploys does not have.
expect "agent rules: no --yes promise" "$(grep -c 'Starting needs `--yes`\|no start$' integrations/agent-rules/.cursor/rules/deploy-center.mdc integrations/agent-rules/README.md | awk -F: '{s+=$2} END {print s}')" "0"

# rofi: the log command gets the project as an argument, not inside a shell string.
has "rofi: argv" "$(grep -c "sh -c '\"\$0\" logs \"\$1\"" integrations/rofi/deploys-rofi.sh)" "1"

# prompt: an old cache says how old in the tooltip (Waybar, genmon); a fresh one does not.
mkdir -p "$tmp/pold" && echo '{"failed":1,"building":0,"waiting":0,"known":true,"at":1000}' > "$tmp/pold/prompt.json"
has "prompt: old cache shows its age" "$(DEPLOYS_PROMPT_DIR="$tmp/pold" bash integrations/prompt/deploys-prompt.sh --waybar | jq -r .tooltip)" "as of"
has "prompt: old cache shows its age (de)" "$(DEPLOYS_LANG=de DEPLOYS_PROMPT_DIR="$tmp/pold" bash integrations/prompt/deploys-prompt.sh --genmon)" "Stand vor"
echo "{\"failed\":1,\"building\":0,\"waiting\":0,\"known\":true,\"at\":$(date +%s)}" > "$tmp/pold/prompt.json"
expect "prompt: fresh cache has no age" "$(DEPLOYS_PROMPT_DIR="$tmp/pold" bash integrations/prompt/deploys-prompt.sh --waybar | jq -r .tooltip)" "Deploy Center: 1 failed"


# Railway and Northflank names can be project/service: not left out of the menu, not refused.
slash='[{"platform":"railway","name":"shop/web","phase":"failed","state":"CRASHED","building":false,"changed":false}]'
o="$(FAKE_STATUS="$slash" bash integrations/swiftbar/deploys.5m.sh 2>&1)"
has "swiftbar: a failed project/service counts" "$(head -n 1 <<<"$o")" "✗1"
has "swiftbar: a project/service is listed" "$o" "shop/web — "
o="$(DEPLOYS="$tmp/none" bash integrations/alfred/deploys-open.sh "open railway:shop/web" 2>&1)"
expect "alfred open: project/service is a project" "$(grep -c 'Not a project' <<<"$o")" "0"
o="$(bash integrations/alfred/deploys-open.sh "open ../x" 2>&1)"
has "alfred open: a path is not a project" "$o" "Not a project"

[ "$fails" -eq 0 ] && echo "All round 71 tests passed." || { echo "$fails failed"; exit 1; }
