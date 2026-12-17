#!/bin/bash
# deploys why (lib/x-why.sh): every reason this Mac knows, offline, from made-up settings and journal; reads only.
. "$(dirname "$0")/lib.sh"
set +e
now=$(date +%s)
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
o="$(cli why web --offline)"
has "nothing holds a fresh project" "$o" "Nothing on this Mac holds it back"
has "the window check" "$o" "✓ the deploy window is open (none is set)"
expect "json: nothing held" "$(cli why web --offline --json | jq -c '[.held, .offline, (.checks | map(.check) | index("window") != null)]')" "[0,true,true]"
# every reason at once
echo '["web"]' > "$DEPLOYS_CONFIG/ignored.json"
printf '{"web": %s}' "$((now + 7200))" > "$DEPLOYS_CONFIG/snoozed.json"
printf '{"web": {"reason":"release freeze","at":"2026-12-01T10:00:00Z"}}' > "$DEPLOYS_CONFIG/project-locks.json"
printf '{"deny":[{"days":["mon","tue","wed","thu","fri","sat","sun"],"from":"00:00","to":"23:59","reason":"all week"}]}' > "$DEPLOYS_CONFIG/window.json"
printf '{"at":"%s","platform":"Vercel","name":"web","result":"failed","detail":"build error"}\n' "$(at $((now - 7200)))" > "$DEPLOYS_JOURNAL"
j="$(cli why web --offline --json)"
expect "json: the held checks" "$(jq -c '[.checks[] | select(.holds) | .check]' <<<"$j")" '["ignore","snooze","lock","window","failed"]'
expect "json: held count" "$(jq .held <<<"$j")" "5"
expect "json: how to clear the lock" "$(jq -r '.checks[] | select(.check == "lock") | .clear' <<<"$j")" "deploys unlock web"
o="$(cli why vercel:web --offline)"
has "text: ignore and its fix" "$o" "✗ left out of changed and deploy-changed for good (deploys ignore)  → deploys ignore web --undo"
has "text: snooze" "$o" "→ deploys snooze web --undo"
has "text: the lock's reason" "$o" "release freeze"
has "text: the window" "$o" "the deploy window is closed: all week"
has "text: the failure" "$o" "the newest deploy failed 2 h ago (build error)"
has "text: the count" "$o" "5 thing(s) hold it back."
expect "another project is held only by the window and nothing else" "$(cli why api --offline --json | jq -c '[.checks[] | select(.holds) | .check]')" '["window"]'
DEPLOYS_READONLY=1 cli why api --offline --json > "$tmp/ro"
expect "observer mode holds" "$(jq -r '.checks[] | select(.check == "observer") | .holds' "$tmp/ro")" "true"
cli why >/dev/null 2>&1; expect "no project: usage" "$?" "2"
cli why 'we b' >/dev/null 2>&1; expect "a bad name is refused" "$?" "1"
cli why web --bogus >/dev/null 2>&1; expect "an unknown option: usage" "$?" "2"
expect "nothing was written" "$(ls "$DEPLOYS_CONFIG" | grep -v team-cache | sort | tr '\n' ' ')" "ignored.json project-locks.json providers.json snoozed.json vercel-repos.json window.json "
# online: the answer of explain (a stand-in deploys)
printf '#!/bin/bash\ncase "$1" in explain) echo "no: live commit abc1234 is the branch head" ;; esac\n' > "$tmp/self"; chmod +x "$tmp/self"
rm -f "$DEPLOYS_CONFIG"/*.json "$DEPLOYS_JOURNAL"; printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_why_main web' _ "$tmp/self" 2>&1)"
has "online: nothing new holds it" "$out" "✗ nothing to deploy: live commit abc1234 is the branch head"
printf '#!/bin/bash\ncase "$1" in explain) echo "yes: live abc1234, branch def5678, 3 commits, 1 PRs waiting" ;; esac\n' > "$tmp/self"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_why_main web' _ "$tmp/self" 2>&1)"
has "online: something new" "$out" "✓ there is something new to deploy (live abc1234, branch def5678, 3 commits, 1 PRs waiting)"
has "online: nothing holds it" "$out" "Nothing holds it back: deploy it with deploys deploy web"
echo '["vercel:shop"]' > "$DEPLOYS_CONFIG/ignored.json"
expect "a platform:name ignore counts for the bare name" "$(cli why shop --offline --json | jq -c '[.checks[] | select(.check == "ignore") | .holds]')" '[true]'
rm -f "$DEPLOYS_CONFIG/ignored.json"
has "more lists it" "$(cli more)" "why"
exit "$fails"
