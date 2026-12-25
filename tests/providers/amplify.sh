#!/bin/bash
# Tests for providers/amplify.sh. No network: aws, curl, security and sleep are stand-ins.
# Run: bash tests/providers/amplify.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { [[ "$2" == *"$3"* ]] && ok "$1" || fail "$1" "[$3] not in [$2]"; }
hasnt() { [[ "$2" != *"$3"* ]] && ok "$1" || fail "$1" "[$3] should not be in [$2]"; }

FIX="$PWD/tests/fixtures/amplify"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" CALLS="$tmp/calls.log" ROUTES="$tmp/routes" FIX
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG"

# A stand-in for the aws CLI. $ROUTES holds lines "<service> <command> <args regex> <fixture>[:rc][,...]":
# the first line that matches answers; a list answers its items in turn (the last one repeats).
# A nonzero rc prints the fixture on stderr, as the CLI does. Every call is logged, without
# "--output json". A regex cannot hold spaces: "." stands in for one.
cat > "$tmp/bin/aws" <<'AWS'
#!/bin/bash
[ "${1:-}" = --version ] && { echo "aws-cli/2.31.0 Python/3.13 Darwin/25 source/arm64"; exit 0; }
args=(); skip=0
for a in "$@"; do
  [ "$skip" = 1 ] && { skip=0; continue; }
  [ "$a" = --output ] && { skip=1; continue; }
  args+=("$a")
done
line="${args[*]}"; echo "aws $line" >> "$CALLS"
svc="${args[0]:-}"; cmd="${args[1]:-}"; rest="${args[*]:2}"
[ "$svc $cmd" = "configure get" ] && { echo "${FAKE_REGION:-}"; [ -n "${FAKE_REGION:-}" ]; exit; }
n=0
while read -r rs rc re fx; do
  n=$((n+1)); [ -n "$rs" ] || continue
  [ "$rs" = "$svc" ] && [ "$rc" = "$cmd" ] && [[ " $rest " =~ $re ]] || continue
  c="$(cat "$ROUTES.$n" 2>/dev/null || echo 0)"; echo $((c+1)) > "$ROUTES.$n"
  IFS=, read -ra list <<< "$fx"; i=$c; [ "$i" -lt "${#list[@]}" ] || i=$(( ${#list[@]} - 1 ))
  f="${list[$i]}"; code=0; case "$f" in *:*) code="${f##*:}"; f="${f%%:*}";; esac
  if [ "$code" = 0 ]; then cat "$FIX/$f"; else echo; cat "$FIX/$f" >&2; fi
  exit "$code"
done < "$ROUTES"
echo "An error occurred (BadRequestException): no route in test for: $line" >&2; exit 254
AWS
# curl only fetches log links here: https://logs.example/<name>?... answers log-<name>.txt.
cat > "$tmp/bin/curl" <<'CURL'
#!/bin/bash
# The signed link comes in a config on stdin (-K -), never as an argument: read it from there.
url="${*: -1}"
case " $* " in *" -K - "*) cu="$(sed -n 's/^url = "\(.*\)"$/\1/p')"; [ -z "$cu" ] || url="$cu" ;; esac
echo "curl $url" >> "$CALLS"
name="${url#https://logs.example/}"; name="${name%%\?*}"
[ -f "$FIX/log-$name.txt" ] || { echo "curl: (22) The requested URL returned error: 403" >&2; exit 22; }
cat "$FIX/log-$name.txt"
CURL
# security: -i logs what it is given; find-generic-password answers $FAKE_KEYCHAIN, or "not found".
cat > "$tmp/bin/security" <<'SEC'
#!/bin/bash
echo "security $*" >> "$CALLS"
[ "$1" = -i ] && cat >> "$CALLS"
if [ "$1" = find-generic-password ]; then [ -n "${FAKE_KEYCHAIN:-}" ] || exit 44; echo "$FAKE_KEYCHAIN"; fi
exit 0
SEC
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH"
unset AWS_PROFILE AWS_REGION AWS_DEFAULT_REGION FAKE_KEYCHAIN FAKE_REGION
export DEPLOYS_AMPLIFY_PROFILE=deployer

# Fresh routes and call log for each case.
routes() { rm -f "$ROUTES".*; : > "$CALLS"; printf '%s\n' "$@" > "$ROUTES"; }
calls() { grep -c -- "$1" "$CALLS" 2>/dev/null || true; }
amp() { bash providers/amplify.sh "$@"; }

# The usual account: Shop (main + dev, custom domain), blog (production branch by stage), static (no Git).
STD=(
  "amplify list-apps . apps.json"
  "amplify get-app d1shop0001 get-app-shop.json"
  "amplify list-branches d1shop0001 branches-shop.json"
  "amplify list-branches d2blog0002 branches-blog.json"
  "amplify list-branches d3static003 branches-none.json"
  "amplify list-jobs d1shop0001 jobs-shop.json"
  "amplify list-jobs d2blog0002 jobs-blog.json"
  "amplify list-domain-associations d1shop0001 domains-shop.json"
  "amplify list-domain-associations . domains-none.json"
)

# --- phase mapping and times ---
# shellcheck source=../../providers/amplify.sh
. providers/amplify.sh
while IFS=$'\t' read -r want got s; do expect "phase $s" "$got" "$want"; done \
  < <(jq -r "$AMP_JQ"' .[] | [.want, ({status:.s} | amp_phase), .s] | @tsv' "$FIX/statuses.json")
expect "phase: no status" "$(jq -n "$AMP_JQ"' {} | amp_phase')" null
expect "time: Z" "$(jq -n "$AMP_JQ"' "2026-01-01T10:00:00Z" | amp_t')" 1767261600
expect "time: fraction and +01:00" "$(jq -n "$AMP_JQ"' "2026-01-02T05:04:05.123000+01:00" | amp_t')" 1767326645
expect "time: -05:30" "$(jq -n "$AMP_JQ"' "2026-01-01T04:30:00-05:30" | amp_t')" 1767261600
expect "time: epoch number" "$(jq -n "$AMP_JQ"' 1767261600.5 | amp_t')" 1767261600
expect "time: junk is null" "$(jq -n "$AMP_JQ"' "yesterday" | amp_t')" null

# --- meta ---
expect "meta: caps" "$(amp meta | jq -c '.caps')" '{"off":true,"sha":true,"cancel":true,"rollback":true,"logs":true,"preview":true}'
expect "meta: not a default provider" "$(amp meta | jq '.default')" false
expect "meta: keychain item" "$(amp meta | jq -r '.keychain')" deploy-center-amplify

# --- ready: opt-in ---
expect "ready: with a profile" "$(amplify_ready && echo y || echo n)" y
expect "ready: AWS_PROFILE alone does not opt in" "$(DEPLOYS_AMPLIFY_PROFILE='' AWS_PROFILE=x amplify_ready && echo y || echo n)" n
expect "ready: keychain opts in" "$(DEPLOYS_AMPLIFY_PROFILE='' FAKE_KEYCHAIN=work amplify_ready && echo y || echo n)" y
expect "ready: no aws CLI" "$(PATH=/nonexistent amplify_ready && echo y || echo n)" n

# --- profile and region are passed on ---
routes "amplify list-apps . apps-dupe.json"
amp json >/dev/null 2>&1
has "profile: --profile from DEPLOYS_AMPLIFY_PROFILE" "$(head -n 1 "$CALLS")" "--profile deployer"
: > "$CALLS"; DEPLOYS_AMPLIFY_PROFILE='' AWS_PROFILE=other AWS_REGION=eu-west-1 amp json >/dev/null 2>&1
l="$(head -n 1 "$CALLS")"
hasnt "profile: AWS_PROFILE is left to the CLI" "$l" "--profile"
has "region: AWS_REGION is passed" "$l" "--region eu-west-1"
: > "$CALLS"; DEPLOYS_AMPLIFY_PROFILE='' FAKE_KEYCHAIN=work amp json >/dev/null 2>&1
has "profile: from the keychain" "$(grep '^aws' "$CALLS" | head -n 1)" "--profile work"
: > "$CALLS"; DEPLOYS_AMPLIFY_PROFILE=default amp json >/dev/null 2>&1
hasnt "profile: default means the default chain" "$(head -n 1 "$CALLS")" "--profile"

# --- several regions ---
export DEPLOYS_AMPLIFY_REGIONS="eu-central-1, us-east-1"
routes "amplify list-apps us-east-1 apps-dupe.json" "${STD[@]}"
out="$(amp json)"
expect "regions: each one is listed" "$(calls 'list-apps .*--region eu-central-1'):$(calls 'list-apps .*--region us-east-1')" 1:1
expect "regions: the apps of both, in one list" "$(jq 'length' <<<"$out")" "$(( $(jq '.apps | length' "$FIX/apps.json") + $(jq '.apps | length' "$FIX/apps-dupe.json") ))"
routes "amplify list-apps us-east-1 err-creds.txt:253" "${STD[@]}"
amp json >/dev/null 2>&1; expect "regions: one that cannot be read fails the list" "$?" 1
routes "amplify get-app eu-central-1 err-notfound.txt:254" "amplify get-app us-east-1 get-app-shop.json" "${STD[@]}"
amp latest d1shop0001/main >/dev/null; expect "regions: an id is found in its region" "$?:$(calls 'list-jobs .*--region us-east-1')" 0:1
routes "${STD[@]}"
bad="$(DEPLOYS_AMPLIFY_REGIONS='eu-central-1;x' amp json 2>&1)"; expect "regions: nonsense is refused without a call" "$?:$(calls aws)" 1:0
has "regions: and says why" "$bad" "is not an AWS region"
unset DEPLOYS_AMPLIFY_REGIONS
expect "regions: the command keeps them" "$(amplify_cli_regions eu-central-1,us-east-1 >/dev/null; amp_regions | paste -sd, -)" "eu-central-1,us-east-1"
expect "regions: none goes back to one" "$(amplify_cli_regions none >/dev/null; amp_regions | wc -l | tr -d ' ')" 0

# --- errors say what to fix ---
routes "amplify list-apps . err-creds.txt:253"
out="$(amp json 2>&1)"; rc=$?
expect "no credentials: stops" "$rc" 1
has "no credentials: says what to do" "$out" "no AWS credentials"
routes "amplify list-apps . err-region.txt:253"
has "no region: says what to do" "$(amp json 2>&1)" "set AWS_REGION"
routes "amplify list-apps . err-expired.txt:254"
has "expired: says sso login" "$(amp json 2>&1)" "aws sso login --profile deployer"
out="$(PATH=/usr/bin:/bin amp json 2>&1)"
has "no CLI: says install it" "$out" "brew install awscli"

# --- json ---
routes "${STD[@]}"
out="$(amp json)"; rc=$?
expect "json: runs" "$rc" 0
expect "json: sorted by name" "$(echo "$out" | jq -c 'map(.name)')" '["blog","Shop","static"]'
s="$(echo "$out" | jq -c '.[] | select(.name=="Shop")')"
expect "json: contract fields" "$(echo "$s" | jq -c 'keys')" \
  '["auto","dashboardUrl","deployable","domain","fetchError","fetchWarn","id","lastAt","lastMsg","lastSha","lastState","latestId","latestSha","liveAt","name","paused","phase","ref","repo","url"]'
expect "json: id is app/branch" "$(echo "$s" | jq -r .id)" "d1shop0001/main"
expect "json: auto is enableAutoBuild" "$(echo "$s" | jq .auto)" true
expect "json: custom domain of the branch" "$(echo "$s" | jq -r '.domain + " " + .url')" "www.example.com https://www.example.com"
expect "json: phase and state of the newest job" "$(echo "$s" | jq -r '.phase + " " + .lastState')" "building RUNNING"
expect "json: lastAt in seconds" "$(echo "$s" | jq .lastAt)" 1767326645
expect "json: liveAt is the newest succeeded job's time" "$(echo "$s" | jq '.liveAt | type')" '"number"'
expect "json: live commit is the newest succeeded" "$(echo "$s" | jq -r '.lastSha + " " + .lastMsg')" "bbbb222 feat: b"
expect "json: repo and ref" "$(echo "$s" | jq -r '.repo + "@" + .ref')" "me/shop@main"
expect "json: dashboard" "$(echo "$s" | jq -r .dashboardUrl)" "https://eu-central-1.console.aws.amazon.com/amplify/apps/d1shop0001/branches/main/deployments"
expect "json: deployable" "$(echo "$s" | jq -c '[.deployable, .paused, .fetchError, .fetchWarn]')" '[true,false,null,null]'
# PRV-109: the domains cannot be read: the default address, said so, and still deployable.
routes "amplify list-apps . apps.json" "amplify get-app d1shop0001 get-app-shop.json" "amplify list-branches d1shop0001 branches-shop.json" \
  "amplify list-branches d2blog0002 branches-blog.json" "amplify list-branches d3static003 branches-none.json" \
  "amplify list-jobs d1shop0001 jobs-shop.json" "amplify list-jobs d2blog0002 jobs-blog.json" \
  "amplify list-domain-associations d1shop0001 err-notfound.txt:254" "amplify list-domain-associations . domains-none.json"
w="$(amp json | jq -c '.[] | select(.name=="Shop")')"
has "json: unread domains are a fetchWarn" "$(echo "$w" | jq -r .fetchWarn)" "custom domains could not be read"
expect "json: unread domains are not an error" "$(echo "$w" | jq -c '[.deployable, .fetchError, (.domain | test("example.com$") | not)]')" '[true,null,true]'
expect "json: read domains, no fetchWarn" "$(amp json | jq -c '[.[] | select(.name=="blog") | .fetchWarn]')" '[null]'
routes "${STD[@]}"
b="$(echo "$out" | jq -c '.[] | select(.name=="blog")')"
expect "json: production branch by stage" "$(echo "$b" | jq -c '[.id, .auto, .phase, .repo]')" '["d2blog0002/release",false,"canceled","gitlab.com/me/blog"]'
expect "json: default domain" "$(echo "$b" | jq -r .url)" "https://release.d2blog0002.amplifyapp.com"
expect "json: no succeeded build, no live commit" "$(echo "$b" | jq -c '[.lastSha, .lastMsg]')" '[null,null]'
st="$(echo "$out" | jq -c '.[] | select(.name=="static")')"
expect "json: no Git, no branch: not deployable" "$(echo "$st" | jq -c '[.deployable, .auto, .id, .phase, .ref]')" '[false,false,"d3static003",null,null]'
has "json: no branch is a fetchError" "$(echo "$st" | jq -r .fetchError)" "no production branch"
expect "json: no jobs asked for an app without a branch" "$(calls 'list-jobs --app-id d3static003')" 0
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 err-notfound.txt:254" "amplify list-branches d2blog0002 branches-blog.json" \
  "amplify list-branches d3static003 branches-two.json" "amplify list-jobs . jobs-blog.json" "amplify list-domain-associations . domains-none.json"
out="$(amp json)"; rc=$?
expect "json: one app failing does not stop the list" "$rc/$(echo "$out" | jq length)" "0/3"
has "json: the failure is that app's fetchError" "$(echo "$out" | jq -r '.[] | select(.name=="Shop") | .fetchError')" "NotFoundException"
expect "json: failing app is not deployable" "$(echo "$out" | jq '.[] | select(.name=="Shop") | .deployable')" false
expect "json: two branches, none production: no guess" "$(echo "$out" | jq -c '.[] | select(.name=="static") | [.ref, .deployable]')" '[null,false]'

# With the production branch off, what still builds on a push is said on the row; with it on, nothing is.
jq '.branches[0].enableAutoBuild = false' "$FIX/branches-shop.json" > "$FIX/.branches-half.json"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 .branches-half.json" "amplify list-branches d2blog0002 branches-blog.json" \
  "amplify list-branches d3static003 branches-none.json" "amplify list-jobs . jobs-none.json" "amplify list-domain-associations . domains-none.json"
expect "json: manual, but dev and new branches still build" "$(amp json | jq -c '.[] | select(.name=="Shop") | [.auto, .fetchWarn]')" \
  '[false,"1 other branch and new branches still build on push (deploys amplify off Shop --all)"]'
rm -f "$FIX/.branches-half.json"
routes "${STD[@]}"
expect "json: auto on, no such note" "$(amp json | jq -c '.[] | select(.name=="Shop") | .fetchWarn')" null

# --- resolving names ---
routes "${STD[@]}"
expect "has: by name gives <appId>/<branch>" "$(amp has Shop)" d1shop0001/main
expect "has: by app id" "$(amp has d2blog0002)" d2blog0002/release
expect "has: unknown" "$(amp has nope && echo y || echo n)" n
routes "amplify list-apps . apps-dupe.json"
out="$(amp latest Shop 2>&1)"; rc=$?
expect "two apps with one name: stops" "$rc" 1
has "two apps with one name: lists the ids" "$out" "d9shop0009"

# --- off / on ---
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify update-branch d1shop0001 update-off.json"
out="$(amp off Shop 2>"$tmp/err")"; rc=$?
expect "off: done" "$rc/$out" "0/Amplify: main of Shop no longer builds on push"
has "off: --no-enable-auto-build on main" "$(grep update-branch "$CALLS")" "--app-id d1shop0001 --branch-name main --no-enable-auto-build"
expect "off: only the production branch" "$(calls update-branch)" 1
has "off: warns about other auto-building branches" "$(cat "$tmp/err")" "dev"
expect "off: a plain off is written down, for on --all" "$(jq -c .d1shop0001 "$DEPLOYS_CONFIG/amplify-off.json")" '{"branches":[],"newBranches":false}'
rm -f "$DEPLOYS_CONFIG/amplify-off.json"
routes "amplify get-app d1shop0001 get-app-shop.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify update-branch d1shop0001 update-off.json"
amp off d1shop0001/dev >/dev/null 2>&1
expect "off: another branch is not written down" "$([ -e "$DEPLOYS_CONFIG/amplify-off.json" ] && echo written || echo no)" no
amp off d1shop0001/main >/dev/null 2>&1
expect "off <appId>/<production branch> (the guard's way) is written down" "$(jq -c 'keys' "$DEPLOYS_CONFIG/amplify-off.json")" '["d1shop0001"]'
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify update-branch d1shop0001 update-off.json" "amplify update-app d1shop0001 update-app.json"
out="$(amp off Shop --all 2>&1)"; rc=$?
expect "off --all: every branch" "$rc/$(calls update-branch)" "0/2"
has "off --all: dev too" "$(grep update-branch "$CALLS" | tail -n 1)" "--branch-name dev --no-enable-auto-build"
has "off --all: new branches too" "$(grep update-app "$CALLS")" "--no-enable-branch-auto-build"
# IDEAS 40: --all alone names no app; --all in front of the app is the same as behind it.
routes
out="$(amp off --all 2>&1)"; rc=$?
expect "off --all without an app: usage, nothing asked" "$rc:$(case "$out" in (*"Usage: deploys amplify off <app> [--all]"*) echo usage;; esac):$(grep -c amplify "$CALLS")" "2:usage:0"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify update-branch d1shop0001 update-off.json" "amplify update-app d1shop0001 update-app.json"
out="$(amp off --all Shop 2>&1)"; rc=$?
expect "off --all <app>: every branch too" "$rc/$(calls update-branch)" "0/2"
routes "amplify get-app d1shop0001 get-app-shop.json" "amplify list-branches d1shop0001 branches-shop-off.json"
out="$(amp off d1shop0001/main 2>/dev/null)"
expect "off: already manual, nothing changed" "$out/$(calls update-branch)" "Amplify: main of d1shop0001/main was already manual/0"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify update-branch d1shop0001 update-on.json"
out="$(amp off Shop 2>&1)"; rc=$?
expect "off: still on after the call: stops" "$rc" 1
has "off: and says so" "$out" "still shows it on"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop-off.json" "amplify update-branch d1shop0001 update-on.json" "amplify update-app d1shop0001 update-app.json"
out="$(amp on Shop)"
has "on: --enable-auto-build" "$(grep update-branch "$CALLS" | head -n 1)" "--branch-name main --enable-auto-build"
# PRV-062: the off --all above wrote down dev and the new-branch setting; on turns both back on.
has "on: undoes off --all for dev" "$(grep update-branch "$CALLS" | tail -n 1)" "--branch-name dev --enable-auto-build"
has "on: and for new branches" "$(grep update-app "$CALLS")" "--enable-branch-auto-build"
expect "on: then forgets it" "$(jq -c '.d1shop0001 // "gone"' "$DEPLOYS_CONFIG/amplify-off.json")" '"gone"'
: > "$CALLS"; out="$(amp on Shop)"
expect "on: without an earlier off --all only the production branch" "$(calls update-branch):$(calls update-app)" "1:0"

# --- deploy ---
routes "${STD[@]}" "amplify start-job d1shop0001 start-job.json"
out="$(amp deploy-json Shop)"; rc=$?
expect "deploy: runs" "$rc" 0
expect "deploy: result" "$(echo "$out" | jq -c '[.id, .phase, .state, .branch, .url]')" '["13","queued","PENDING","main","https://www.example.com"]'
j="$(grep start-job "$CALLS")"
has "deploy: RELEASE on the production branch" "$j" "--app-id d1shop0001 --branch-name main --job-type RELEASE"
hasnt "deploy: no commit without --sha" "$j" "--commit-id"
out="$(amp deploy-json Shop 2>&1)"; rc=$?
expect "deploy: a second start within a minute is refused" "$rc/$(calls start-job)" "1/1"
has "deploy: says why" "$out" "being started already"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify start-job d1shop0001 start-job-sha.json"
out="$(amp deploy-json Shop --sha aaaa111)"
has "deploy --sha: commit id passed" "$(grep start-job "$CALLS")" "--commit-id aaaa111"
expect "deploy --sha: the commit comes back" "$(echo "$out" | jq -r .sha)" aaaa111
out="$(amp deploy-json Shop --sha 'x; rm' 2>&1)"; rc=$?
expect "deploy --sha: not a hash, refused" "$rc/$(calls start-job)" "1/1"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify start-job d1shop0001 start-job.json"
out="$(amp deploy-json Shop --preview --branch dev)"
has "preview: other branch" "$(grep start-job "$CALLS")" "--branch-name dev"
expect "preview: its domain" "$(echo "$out" | jq -r .url)" "https://dev.example.com"
out="$(amp deploy-json Shop --preview 2>&1)"; rc=$?
expect "preview: needs a branch" "$rc" 1
out="$(amp deploy-json Shop --preview --branch main 2>&1)"; rc=$?
expect "preview: not the production branch" "$rc" 1
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}"
out="$(amp deploy-json static 2>&1)"; rc=$?
expect "deploy: no Git, refused before any start" "$rc/$(calls start-job)" "1/0"

# --- status / latest ---
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
expect "latest: newest job" "$(amp latest Shop | jq -c '[.id, .phase, .sha, .msg, .createdAt]')" '["12","building","cccc333","feat: c",1767326645]'
has "latest: one job asked for" "$(grep list-jobs "$CALLS")" "--max-items 1"
expect "latest: the contract line (deploys watch reads it)" "$(bash -c '. ./providers/amplify.sh; amplify_latest Shop' 2>&1)" "12	building	RUNNING"
expect "status: by id" "$(amp status Shop 12 | jq -c '[.id, .phase, .status]')" '["12","failed","FAILED"]'
routes "${STD[@]}" "amplify list-jobs d1shop0001 jobs-none.json"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify list-jobs . jobs-none.json"
out="$(amp latest Shop 2>&1)"; rc=$?
expect "latest: none is null (people)" "$rc:$out" "0:null"
out="$(bash -c '. ./providers/amplify.sh; amplify_latest Shop' 2>&1)"; rc=$?
expect "latest: none is the contract's none line" "$rc:$out" "0:none		none"

# --- history: the last jobs as a table (deploys history) ---
routes "${STD[@]}"
out="$(table() { cat; }; amplify_history Shop 5 2>&1)"
expect "history: header" "$(echo "$out" | head -n 1)" "$(printf 'WHEN (UTC)\tSTATE\tCOMMIT\tTRIGGER\tTOOK\tBRANCH')"
has "history: n asked as max-items" "$(grep list-jobs "$CALLS")" "--max-items 5"
expect "history: running, an offset time read as UTC, no TOOK" "$(echo "$out" | sed -n 2p)" "$(printf '2026-01-02 04:04\tRUNNING\tcccc333\tweb_hook\t-\tmain')"
expect "history: a finished job took end - start" "$(echo "$out" | sed -n 3p | cut -f2-5)" "$(printf 'SUCCEED\tbbbb222\trelease\t300s')"
expect "history: no end time, no TOOK" "$(echo "$out" | sed -n 5p | cut -f2,5)" "$(printf 'FAILED\t-')"
expect "history: one line per job plus the header" "$(echo "$out" | grep -c .)" 6
routes "${STD[@]}"
out="$(table() { cat; }; amplify_history d1shop0001/dev 2 2>&1)"
expect "history: <appId>/<branch> reads that branch" "$(grep -c 'list-jobs --app-id d1shop0001 --branch-name dev' "$CALLS")" 1
expect "history: at most n rows" "$(echo "$out" | grep -c .)" 3
( amplify_history Shop -1 ) >/dev/null 2>&1; expect "history: a negative number is refused" "$?" 1

# --- cancel ---
routes "${STD[@]}" "amplify stop-job d1shop0001 stop-job.json"
out="$(amp cancel Shop)"
has "cancel: the running job" "$(grep stop-job "$CALLS")" "--branch-name main --job-id 12"
expect "cancel: canceled" "$(echo "$out" | jq -r .phase)" canceled
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify list-jobs . jobs-done.json" "amplify stop-job . stop-job.json"
out="$(amp cancel Shop 2>&1)"; rc=$?
expect "cancel: nothing running, nothing stopped" "$rc/$(calls stop-job)" "1/0"
routes "${STD[@]}" "amplify stop-job . stop-job.json"
amp cancel Shop 9 >/dev/null
has "cancel: a given job" "$(grep stop-job "$CALLS")" "--job-id 9"

# --- rollback ---
routes "${STD[@]}"
expect "rollback target: the newest good build of another commit than the live one" \
  "$(bash -c 'set -euo pipefail; . providers/amplify.sh; amplify_rollback_target "$1"' _ Shop | jq -c '[.id, .sha, .createdAt, .wasLive, .liveId]')" '["8","aaaa111",1767085200,true,"11"]'
expect "rollback target: starts nothing" "$(calls start-job)" 0
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify start-job d1shop0001 start-job-sha.json"
out="$(amp rollback Shop 2>"$tmp/err")"; rc=$?
expect "rollback: runs" "$rc" 0
j="$(grep start-job "$CALLS")"
has "rollback: the previous good commit, not a rebuild of the live one" "$j" "--commit-id aaaa111"
has "rollback: a message that says so" "$j" "Rollback to aaaa111: fix: a"
has "rollback: RELEASE on main" "$j" "--branch-name main --job-type RELEASE"
expect "rollback: list-jobs looked far enough back" "$(grep -c 'list-jobs.*--max-items 50' "$CALLS")" 1
has "rollback: says what it rebuilds" "$(cat "$tmp/err")" "rebuilding Shop at aaaa111"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify start-job d1shop0001 start-job-sha.json"
amp rollback Shop 9 >/dev/null 2>&1
has "rollback: to a given job's commit" "$(grep start-job "$CALLS")" "--commit-id dddd444"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify start-job d1shop0001 start-job-sha.json"
amp rollback Shop 0123abcd >/dev/null 2>&1
has "rollback: to a sha not in the list" "$(grep start-job "$CALLS")" "--commit-id 0123abcd"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "amplify list-apps . apps.json" "amplify get-app d1shop0001 get-app-shop.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify list-jobs d1shop0001 jobs-r36.json" "amplify start-job d1shop0001 start-job-sha.json"
amp rollback Shop 8 >/dev/null 2>&1
has "R36: a job id is a job, not a commit that starts with its digits" "$(grep start-job "$CALLS")" "--commit-id aaaa111"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify list-jobs . jobs-done.json" "amplify start-job . start-job.json"
out="$(amp rollback Shop 2>&1)"; rc=$?
expect "rollback: only one good commit, nothing to go back to" "$rc/$(calls start-job)" "1/0"
# Digits only: a job past the 50 read, a commit, or not known.
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify get-job --job-id.1234567 get-job.json" "amplify start-job d1shop0001 start-job-sha.json"
amp rollback Shop 1234567 >/dev/null 2>&1
has "rollback: seven digits are the job of that number when there is one" "$(grep start-job "$CALLS")" "--commit-id cccc333"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify get-job --job-id.1234567 err-notfound.txt:254" "amplify start-job d1shop0001 start-job-sha.json"
amp rollback Shop 1234567 >/dev/null 2>&1
has "rollback: and a commit when there is no such job" "$(grep start-job "$CALLS")" "--commit-id 1234567"
rm -rf "$DEPLOYS_CONFIG/locks"
routes "${STD[@]}" "amplify get-job --job-id.1234567 err-offline.txt:255" "amplify start-job d1shop0001 start-job-sha.json"
out="$(amp rollback Shop 1234567 2>&1)"; rc=$?
expect "rollback: not checkable, nothing is started" "$rc/$(calls start-job)/$(printf '%s' "$out" | grep -c 'could not check whether 1234567')" "1/0/1"

# --- watch: the project is found once ---
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
expect "pin: app and branch" "$(bash -c '. providers/amplify.sh; amplify_pin "$1"' _ Shop)" "d1shop0001/main"
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
expect "status: a pinned project" "$(bash -c '. providers/amplify.sh; amplify_status d1shop0001/main 12')" "$(printf '12\tfailed\tFAILED')"
expect "status: costs one call, no list of apps or branches" "$(grep -c '^aws ' "$CALLS")/$(calls list-apps)/$(calls get-app)" "1/0/0"
routes "${STD[@]}"
bash -c '. providers/amplify.sh; amplify_latest d1shop0001/main' >/dev/null
expect "latest: a pinned project costs one call" "$(grep -c '^aws ' "$CALLS")" 1

# --- logs ---
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
out="$(amp logs Shop)"; rc=$?
expect "logs: runs" "$rc" 0
expect "logs: every step, prefixed" "$(echo "$out" | head -n 1)/$(echo "$out" | tail -n 1)" "BUILD  # Starting phase: preBuild/DEPLOY  Error: artifact too large"
expect "logs: steps without a log are skipped" "$(echo "$out" | grep -c VERIFY)" 0
hasnt "logs: the signed link is never printed" "$out" "X-Amz-Signature"
expect "logs: tail" "$(amp logs Shop 2 | tr '\n' '|')" "DEPLOY  Deploying|DEPLOY  Error: artifact too large|"
routes "${STD[@]}" "amplify get-job --job-id.7 get-job-expired.json"
out="$(amp logs Shop 60 7)"
has "logs: an expired link says so" "$out" "could not be read"
hasnt "logs: and keeps it secret" "$out" "secret3"

# PRV-110: only the end of a step's log is asked for; a cut-off first line is left out.
cat > "$tmp/bin/curl-range" <<'CURL'
#!/bin/bash
hdr=""; prev=""; for a in "$@"; do [ "$prev" = -D ] && hdr="$a"; prev="$a"; done
cat > /dev/null
echo "curl $*" >> "$CALLS"
printf 'HTTP/1.1 206 Partial Content\r\nContent-Range: bytes 4000-4099/4100\r\n\r\n' > "$hdr"
printf 'tial line\nwhole line\n'
CURL
chmod +x "$tmp/bin/curl-range"
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
out="$(mkdir -p "$tmp/rb"; cp "$tmp/bin/curl-range" "$tmp/rb/curl"; PATH="$tmp/rb:$PATH" DEPLOYS_AMPLIFY_LOG_BYTES=100 amp logs Shop)"
has "logs: only the end is asked for" "$(grep -m 1 '^curl ' "$CALLS")" "Range: bytes=-100"
expect "logs: the cut-off first line is left out" "$(echo "$out" | grep -c 'tial line'):$(echo "$out" | grep -c 'whole line')" "0:2"

# An empty log answers the range with 416: asked again without one, not "expired".
printf '#!/bin/bash\ncat >/dev/null\necho "curl $*" >> "$CALLS"\ncase "$*" in *Range*) exit 22;; esac\nexit 0\n' > "$tmp/rb/curl"
routes "${STD[@]}" "amplify get-job --job-id.12 get-job.json"
out="$(PATH="$tmp/rb:$PATH" amp logs Shop)"
expect "logs: an empty step log is not an expired link" "$(echo "$out" | grep -c 'could not be read'):$(grep -c '^curl ' "$CALLS")" "0:4"

# PRV-106: twenty jobs without a success: a hundred are asked for, the live commit is found.
mkdir -p "$tmp/fx106"; cp -R "$FIX"/. "$tmp/fx106/"
jq -n '{jobSummaries: [range(20) | {jobId: "\(100 - .)", status: "FAILED", commitId: "ffff\(.)", startTime: "2026-01-02T03:04:05Z"}]}' > "$tmp/fx106/jobs-20.json"
jq '.jobSummaries += [{jobId: "60", status: "SUCCEED", commitId: "good123", commitMessage: "fix: ok", startTime: "2026-01-01T03:04:05Z"}]' "$tmp/fx106/jobs-20.json" > "$tmp/fx106/jobs-100.json"
routes "amplify list-apps . apps.json" "amplify list-branches d1shop0001 branches-shop.json" "amplify list-branches d2blog0002 branches-blog.json" \
  "amplify list-branches d3static003 branches-none.json" "amplify list-jobs d1shop0001.*--max-items.100 jobs-100.json" \
  "amplify list-jobs d1shop0001 jobs-20.json" "amplify list-jobs d2blog0002 jobs-blog.json" "amplify list-domain-associations . domains-none.json"
out="$(FIX="$tmp/fx106" amp json | jq -c '.[] | select(.name=="Shop") | [.lastSha, .phase]')"
expect "json: no success in 20 jobs: 100 are asked for" "$out:$(calls 'list-jobs --app-id d1shop0001 --branch-name main --max-items 100')" '["good123","failed"]:1'
expect "json: blog (a success in its few jobs) is not asked again" "$(calls 'list-jobs --app-id d2blog0002 --branch-name release --max-items 100')" 0

# --- url ---
routes "${STD[@]}"
expect "url: custom domain" "$(amp url Shop)" "https://www.example.com"
expect "url: default domain" "$(amp url blog)" "https://release.d2blog0002.amplifyapp.com"
routes "amplify list-apps . apps.json" "amplify list-branches d3static003 branches-two.json"
expect "url: no production branch" "$(amp url static 2>/dev/null || echo stop)" stop
routes "${STD[@]}"
expect "url: dashboard" "$(amp url blog --dashboard)" "https://eu-central-1.console.aws.amazon.com/amplify/apps/d2blog0002/branches/release/deployments"

# --- set-key ---
routes "sts get-caller-identity --profile.work sts.json"
out="$(echo work | DEPLOYS_AMPLIFY_PROFILE='' amp set-key)"; rc=$?
expect "set-key: works" "$rc" 0
has "set-key: tried with that profile" "$(grep sts "$CALLS")" "--profile work"
has "set-key: saved to the keychain" "$(cat "$CALLS")" "add-generic-password -U -a $USER -s deploy-center-amplify -w \"work\""
routes "sts get-caller-identity . err-creds.txt:253"
out="$(echo nope | DEPLOYS_AMPLIFY_PROFILE='' amp set-key 2>&1)"; rc=$?
expect "set-key: a profile that does not sign in is not saved" "$rc/$(calls add-generic-password)" "1/0"
: > "$CALLS"; out="$(echo AKIAIOSFODNN7EXAMPLE | DEPLOYS_AMPLIFY_PROFILE='' amp set-key 2>&1)"; rc=$?
expect "set-key: an access key is refused" "$rc/$(calls 'sts ')" "1/0"
has "set-key: and says where keys go" "$out" "aws configure"

# --- doctor ---
routes "sts get-caller-identity . sts.json"
out="$(FAKE_REGION=eu-central-1 amp doctor)"
expect "doctor: ready" "$(echo "$out" | jq -c '[.cli, .credentialsValid, .profile, .profileSource, .region, .enabled, .note]')" \
  '[true,true,"deployer","environment","eu-central-1",true,"ready"]'
expect "doctor: identity" "$(echo "$out" | jq -r .identity)" "arn:aws:iam::123456789012:user/deployer"
routes "sts get-caller-identity . err-creds.txt:253"
has "doctor: cannot sign in" "$(amp doctor | jq -r .note)" "cannot sign in"
routes "sts get-caller-identity . err-offline.txt:255"
has "doctor: no answer is said, not a refused sign-in (creds reads it)" "$(amp doctor | jq -r .error)" "no answer"
expect "doctor: without the CLI" "$(PATH=/usr/bin:/bin amp doctor | jq -c '[.cli, .note]')" '[false,"install the aws CLI: brew install awscli"]'

echo
if [ "$fails" = 0 ]; then echo "All amplify provider tests passed."; else echo "$fails failed."; exit 1; fi
