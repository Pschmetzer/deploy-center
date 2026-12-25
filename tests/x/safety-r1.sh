#!/bin/bash
# The keys hooks.d scripts do not get, the size of autofix.json, checks asked four at a time, journal verify and archive,
# deploy-at +2h. No network. Run: bash tests/x/safety-r1.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
lib() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; '"$1"; }

# --- hooks.d ---
h="$DEPLOYS_CONFIG/hooks.d"; mkdir -p "$h"; chmod 700 "$h"
cat > "$h/pre-deploy-env" <<'H'
#!/bin/sh
echo "render=${RENDER_API_KEY-none} ai=${DEPLOYS_ANTHROPIC_API_KEY-none} gh=${GH_TOKEN-none} own=${MY_TOKEN-none} p=$DEPLOYS_PROJECT"
[ -z "$FAIL" ]
H
chmod 700 "$h/pre-deploy-env"
export RENDER_API_KEY=fake-r DEPLOYS_ANTHROPIC_API_KEY=fake-a GH_TOKEN=fake-g MY_TOKEN=fake-m
run='hook_run pre-deploy render shop abc 2>&1'
expect "a hook gets its own variables, no host key" "$(lib "$run")" "render=none ai=none gh=fake-g own=fake-m p=shop"
expect "DEPLOYS_HOOK_ENV passes one on" "$(DEPLOYS_HOOK_ENV="RENDER_API_KEY" lib "$run")" "render=fake-r ai=none gh=fake-g own=fake-m p=shop"
out="$(FAIL=1 lib "$run"'; echo "rc=$?"')"
expect "a hook that fails still stops the start" "$(printf '%s\n' "$out" | tail -1)" "rc=1"
expect "and is told which keys it did not get, not their values" "$(printf '%s\n' "$out" | grep 'do not get' | grep -c 'RENDER_API_KEY'),$(printf '%s\n' "$out" | grep -c 'fake-[ra]')" "1,0"
unset RENDER_API_KEY DEPLOYS_ANTHROPIC_API_KEY GH_TOKEN MY_TOKEN; rm -r "$h"

# --- autofix.json ---
fires='jq -nc "{fires:([{platform:\"render\",project:\"old\",n:0},{platform:\"render\",project:\"old\",n:1}] + [range(2;1202) | {platform:\"vercel\",project:\"web\",n:.}]), last:5}" | af_save'
lib "$fires"
expect "autofix.json: the newest 1000 and the last one of a quiet project" "$(jq -c '[(.fires | length), .fires[0].n, .fires[1].n, .fires[-1].n, .last]' "$DEPLOYS_CONFIG/autofix.json")" "[1001,1,202,1201,5]"
lib 'echo "{\"fires\":[{\"n\":1}]}" | af_save'
expect "a short one is kept as it is" "$(jq -c . "$DEPLOYS_CONFIG/autofix.json")" '{"fires":[{"n":1}]}'
expect "a broken answer does not replace the file" "$(lib 'echo "{" | af_save 2>/dev/null; echo $?'; jq -c . "$DEPLOYS_CONFIG/autofix.json")" '1
{"fires":[{"n":1}]}'

# --- ci_many ---
mkdir "$tmp/ci"
out="$(TMPD="$tmp/ci" lib 'ci_of() { echo "$1@$2"; sleep 0.5; }; s=$(date +%s); printf "%s\037%s\037%s\n" 1 me/a s1 2 "" s2 3 me/c s3 4 me/d s4 5 me/e s5 | ci_many "$TMPD"; [ $(( $(date +%s) - s )) -le 2 ] && echo fast')"
expect "ci_many: together, not one after the other" "$out" fast
expect "ci_many: each answer under its key; no repo is unknown" "$(cat "$tmp/ci/1" "$tmp/ci/5"; jq -r .state "$tmp/ci/2")" "me/a@s1
me/e@s5
unknown"

# --- journal verify and archive ---
lib 'for i in 1 2 3 4 5 6; do journal_add vercel "p$i" live "x é"; done' >/dev/null 2>&1
J="$DEPLOYS_JOURNAL"
v() { cli journal verify --json 2>/dev/null; }
expect "verify: every line is linked" "$(v)" '{"lines":6,"linked":5,"unlinked":0,"broken":[],"truncated":false}'
expect "archive: without --yes nothing moves" "$(cli journal archive --keep 2 | grep -c 'Would move the 4 oldest of 6'),$(wc -l < "$J" | tr -d ' ')" "1,6"
cp "$J" "$tmp/whole"; cli journal archive --keep 2 --yes >/dev/null
expect "archive: the lines are moved unchanged" "$(cat "$(dirname "$J")"/journal-archive-*.jsonl "$J" | cmp - "$tmp/whole" && echo same)" same
expect "archive: only you can read it" "$(ls -l "$(dirname "$J")"/journal-archive-*.jsonl | cut -c1-10)" "-rw-------"
expect "archive: the chain holds, the reports count both" "$(v | jq -c '[.lines, .broken, .truncated]') $(cli export --format json | jq '.journal | length')" '[2,[],false] 6'
expect "archive: a second time there is nothing to move" "$(cli journal archive --keep 2 --yes | grep -c 'nothing to move')" 1
cp "$tmp/whole" "$J"; sed -i.bak '3s/p3/pX/' "$J"
expect "verify: a changed line" "$(v | jq -c .broken)" "[4]"
cp "$tmp/whole" "$J"; printf 'no json\n{"at":"x"}\n' >> "$J"
fast="$(v)"
mkdir "$tmp/bin"; printf '#!/bin/sh\nexit 1\n' > "$tmp/bin/perl"; chmod +x "$tmp/bin/perl"
expect "verify: the same answer without perl" "$(PATH="$tmp/bin:$PATH" v)" "$fast"
rm "$(dirname "$J")"/journal-archive-*.jsonl; head -5 "$tmp/whole" > "$J"
expect "verify: an end that was cut off" "$(v | jq -c .truncated)" true

# --- deploy-at +2h ---
expect "deploy-at: +2h and +30m are from now" "$(lib 'deployat_parse +2h 1000; deployat_parse +30m 1000; deployat_parse +2x 1000 || echo no')" "8200
2800
no"

echo
[ "$fails" = 0 ] && echo "All safety tests passed." || { echo "$fails failed."; exit 1; }
