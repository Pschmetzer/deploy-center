#!/bin/bash
# deploys pin (lib/x-pin.sh): known-good commits per project, from a made-up journal; restore starts nothing without --yes.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-20T10:00:00Z","platform":"Vercel","name":"web","result":"live","sha":"1111111aaaaaaa","deployId":"dpl_old"}
{"at":"2026-09-21T10:00:00Z","platform":"Vercel","name":"web","result":"failed","sha":"2222222bbbbbbb","deployId":"dpl_bad"}
{"at":"2026-09-21T11:00:00Z","platform":"Vercel","name":"web","result":"live","sha":"3333333ccccccc","deployId":"dpl_good"}
{"at":"2026-09-22T09:00:00Z","platform":"Vercel","name":"web","result":"failed","sha":"4444444ddddddd"}
{"at":"2026-09-22T09:00:00Z","platform":"Render","name":"api","result":"live"}
J
has "no pins yet" "$(cli pin)" "No pins"
expect "no pins, json" "$(cli pin --json)" "[]"
has "pin --live takes the newest deploy that worked" "$(cli pin web --live "before the big refactor")" "Pinned 3333333 as known good for web"
expect "the stored pin" "$(jq -c '.web | [.sha, .deployId, .platform, .note, .at]' "$DEPLOYS_CONFIG/pins.json")" '["3333333ccccccc","dpl_good","Vercel","before the big refactor",1790000000]'
cli pin api --live >/dev/null 2>&1; expect "pin --live without a commit in the journal is refused" "$?" "1"
cli pin vercel:web 1111111 >/dev/null 2>&1; expect "pin by commit takes the deploy of that commit from the journal" "$(jq -c '."vercel:web" | [.sha, .deployId, .platform]' "$DEPLOYS_CONFIG/pins.json")" '["1111111","dpl_old","Vercel"]'
has "so restore rolls back without a build" "$(cli pin restore vercel:web)" "would roll production back to deploy dpl_old"
cli pin vercel:web 2222222 >/dev/null 2>&1; expect "a failed deploy of the commit is not taken" "$(jq -c '."vercel:web".deployId' "$DEPLOYS_CONFIG/pins.json")" "null"
cli pin vercel:web --remove >/dev/null 2>&1
has "pin by commit" "$(cli pin api ABCDEF1234 "safe")" "Pinned abcdef1 as known good for api"
cli pin api notacommit >/dev/null 2>&1; expect "a note without a commit is refused" "$?" "2"
cli pin 'we b' abcdef1 >/dev/null 2>&1; expect "a bad name is refused" "$?" "2"
cli pin web abcdef1 "token sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" >/dev/null 2>&1; expect "a secret in the note is refused" "$?" "1"
expect "the refused note left the pin alone" "$(jq -r '.web.sha' "$DEPLOYS_CONFIG/pins.json")" "3333333ccccccc"
expect "list --json, newest first" "$(cli pin list --json | jq -c 'map(.project)')" '["web","api"]'
has "list text" "$(cli pin list)" "3333333"
has "one pin" "$(cli pin web)" "known good  3333333 (before the big refactor)"
expect "one pin by platform:name" "$(cli pin vercel:web --json | jq -r .sha)" "3333333ccccccc"
expect "no pin, json" "$(cli pin blog --json)" "null"
# restore: without --yes only words
o="$(cli pin restore web)"; has "restore without --yes names the rollback" "$o" "would roll production back to deploy dpl_good"; has "and starts nothing" "$o" "Nothing was started."
has "restore of a pin without deploy id builds the commit" "$(cli pin restore api)" "would build commit abcdef1 again"
cli pin restore blog >/dev/null 2>&1; expect "restore without a pin is refused" "$?" "1"
cli pin restore >/dev/null 2>&1; expect "restore without a project: usage" "$?" "2"
# with --yes it hands over to rollback / deploy: a stand-in deploys records the call
printf '#!/bin/bash\necho "CALLED $*"\n' > "$tmp/self"; chmod +x "$tmp/self"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_pin_main restore web --yes' _ "$tmp/self" 2>&1)"
expect "restore --yes rolls back to the pinned deploy" "$out" "CALLED rollback vercel:web dpl_good --yes"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_pin_main restore api --yes' _ "$tmp/self" 2>&1)"
expect "restore --yes without deploy id builds the commit" "$out" "CALLED deploy api --sha abcdef1234 --yes"
# rollback --dry-run names the pin
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; json=0; nosuch_rollback_lookup() { echo "{}"; }; rollback_dry nosuch id1 web dpl_x' 2>&1)"
has "rollback --dry-run names the pin" "$out" "known good  3333333"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; json=1; nosuch_rollback_lookup() { echo "{}"; }; rollback_dry nosuch id1 web dpl_x' 2>&1)"
expect "rollback --dry-run --json carries the pin" "$(jq -r .pin.sha <<<"$out")" "3333333ccccccc"
has "remove" "$(cli pin web --remove)" "forgotten"
expect "removed" "$(jq -c 'keys' "$DEPLOYS_CONFIG/pins.json")" '["api"]'
echo '{broken' > "$DEPLOYS_CONFIG/pins.json"
expect "a damaged file reads as no pins" "$(cli pin --json)" "[]"
cli pin web abcdef1 >/dev/null 2>&1; expect "and is kept as .bak on the next write" "$(cat "$DEPLOYS_CONFIG/pins.json.bak")" "{broken"
has "more lists it" "$(cli more)" "pin"
# the same name on two platforms: a pin, its restore and its removal stay on the platform named
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-20T10:00:00Z","platform":"Vercel","name":"web","result":"live","sha":"1111111aaaaaaa","deployId":"dpl_V"}
not json
{"at":"2026-09-21T10:00:00Z","platform":"Render","name":"web","result":"live","sha":"5555555eeeeeee","deployId":"dep-R"}
J
rm -f "$DEPLOYS_CONFIG/pins.json"
cli pin vercel:web --live >/dev/null 2>&1; expect "pin --live takes the named platform, past a broken line" "$(jq -r '."vercel:web".deployId' "$DEPLOYS_CONFIG/pins.json")" "dpl_V"
has "the other platform has no pin" "$(cli pin restore render:web 2>&1)" "has no pin"
cli pin web --remove >/dev/null 2>&1; expect "remove by bare name takes the entry that matched" "$(jq -c keys "$DEPLOYS_CONFIG/pins.json")" '[]'
cli pin --all --live >/dev/null 2>&1; expect "pin --all --live: one per platform" "$(jq -c 'keys' "$DEPLOYS_CONFIG/pins.json")" '["render:web","vercel:web"]'
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; forced=1 force_reason="hot fix"; x_pin_main restore render:web --yes' _ "$tmp/self" 2>&1)"
expect "restore hands --force on" "$out" "CALLED rollback render:web dep-R --yes --force hot fix"
printf '{"api":{"sha":"9999999aaaaaaa","deployId":"uuid-1","platform":"Coolify","at":1}}' > "$DEPLOYS_CONFIG/pins.json"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_pin_main restore api --yes' _ "$tmp/self" 2>&1)"
expect "Coolify rolls back to the commit" "$out" "CALLED rollback coolify:api 9999999aaaaaaa --yes"
printf '{"api":{"sha":"9999999aaaaaaa","deployId":"rel-1","platform":"Fly.io","at":1}}' > "$DEPLOYS_CONFIG/pins.json"
has "no rollback there: the commit is built again" "$(cli pin restore api)" "would build commit 9999999 again"
exit "$fails"
