#!/bin/bash
# deploys deploy-at (lib/x-deploy-at.sh): one deploy later, agreed to with --yes for the commit seen then.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
export FAKE_HEAD="$tmp/head" FAKE_CALLS="$tmp/calls"
echo "abc1234def" > "$FAKE_HEAD"; : > "$FAKE_CALLS"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":false,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"shop","id":"s1","deployable":true,"repo":"acme/shop","ref":"main","lastSha":"0000000","headSha":"%s"}]\n' "$(cat "$FAKE_HEAD")"; }
fake_has() { case "$1" in shop) echo s1;; *) return 1;; esac; }
fake_deploy_json() { echo "deploy $*" >> "$FAKE_CALLS"; printf '{"id":"d1","state":"building"}\n'; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>&1; }
export DEPLOYS_NO_GITHUB=1 TZ=UTC
# a stand-in launchctl: the plan installs a job, and on the macOS runner that must not reach the real launchd
mkdir -p "$tmp/lc"; printf '#!/bin/bash\necho "$*" >> "%s/lc/calls"; case "$1" in print) exit 1;; esac; exit 0\n' "$tmp" > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"
export PATH="$tmp/lc:$PATH"
# 2027-01-04 10:00 UTC, a Monday
export DEPLOYS_NOW=1799056800
out="$(c deploy-at shop 18:00)"
has "without --yes: the plan is shown" "$out" "Would deploy fake:shop at 2027-01-04 18:00"
has "and the commit it covers" "$out" "abc1234"
has "nothing planned" "$(c deploy-at list)" "No deploy is planned."
out="$(c deploy-at shop 18:00 --yes)"
has "with --yes it is planned" "$out" "Planned: fake:shop deploys at 2027-01-04 18:00"
expect "stored with the commit" "$(jq -c '.[0] | [.name, .at, .sha, .grace]' "$DEPLOYS_CONFIG/deploy-at.json")" '["shop",1799085600,"abc1234def",1800]'
has "list: the short commit only" "$(c deploy-at list)" "fake:shop                    at abc1234 (starts"
expect "the job is written" "$(ls "$HOME/Library/LaunchAgents")" "app.deploycenter.deploy-at.plist"
expect "list --json" "$(c deploy-at list --json | jq length)" "1"
has "09:00 is over today, so tomorrow" "$(c deploy-at shop 09:00)" "2027-01-05 09:00"
has "a date and time" "$(c deploy-at shop '2027-01-06 07:30')" "2027-01-06 07:30"
c deploy-at shop "2027-01-20 10:00" >/dev/null; expect "more than 7 days: exit 1" "$?" "1"
c deploy-at shop "2026-12-01 10:00" >/dev/null; expect "a time that is over: exit 1" "$?" "1"
c deploy-at shop tonight >/dev/null; expect "no time: exit 2" "$?" "2"
c deploy-at shop 18:00 --grace 1m >/dev/null; expect "too short a grace: exit 2" "$?" "2"
# --sha: the commit the caller saw; a head that moved since plans nothing
out="$(c deploy-at shop 19:00 --sha 1111111 --yes)"; expect "--sha of another commit: exit 1" "$?" "1"
has "--sha of another commit: says the branch moved" "$out" "moved"
expect "--sha of another commit: the plan is unchanged" "$(jq -c '.[0].at' "$DEPLOYS_CONFIG/deploy-at.json")" "1799085600"
has "--sha of the head is accepted" "$(c deploy-at shop 18:00 --sha abc1234def --yes)" "Planned: fake:shop"
c deploy-at shop 18:00 --sha abc1234def --any-commit >/dev/null; expect "--sha with --any-commit: exit 2" "$?" "2"
# the tick before the time does nothing
c deploy-at tick >/dev/null
expect "before the time: nothing started" "$(wc -l < "$FAKE_CALLS" | tr -d ' ')" "0"
# at the time, the same head: it deploys once
export DEPLOYS_NOW=1799085700
has "at the time it deploys" "$(c deploy-at tick)" "Deploying fake:shop"
expect "one start" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
c deploy-at tick >/dev/null
expect "never twice" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
expect "the list is empty" "$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" "0"
expect "and the job is gone" "$(ls "$HOME/Library/LaunchAgents" | wc -l | tr -d ' ')" "0"
# a host that can deploy a given commit gets the agreed one, not what is pushed meanwhile
sed -i.bak 's/"sha":false/"sha":true/' "$inst/providers/fake.sh"
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes >/dev/null
export DEPLOYS_NOW=1799085700
c deploy-at tick >/dev/null
expect "pinned to the agreed commit" "$(tail -n 1 "$FAKE_CALLS")" "deploy s1 --sha abc1234def"
mv "$inst/providers/fake.sh.bak" "$inst/providers/fake.sh"
# two ticks at once start a plan once
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes >/dev/null
export DEPLOYS_NOW=1799085700
: > "$FAKE_CALLS"
# a tick that cannot get the lock takes nothing (another tick may be starting the plan)
: > "$DEPLOYS_CONFIG/deploy-at.json.lock"
c deploy-at tick >/dev/null 2>&1
expect "no lock: nothing started" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "0"
expect "no lock: the plan stays" "$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" "1"
rm -f "$DEPLOYS_CONFIG/deploy-at.json.lock"
c deploy-at tick >/dev/null & c deploy-at tick >/dev/null & c deploy-at tick >/dev/null & wait
expect "two ticks at once: one start" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
echo "deploy s1 (earlier)" > "$FAKE_CALLS"
# the branch moved: skipped and journaled
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes >/dev/null
echo "fff9999aaa" > "$FAKE_HEAD"
export DEPLOYS_NOW=1799085700
has "a moved branch is skipped" "$(c deploy-at tick)" "not at abc1234 as agreed"
expect "no start" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
has "the journal says so" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "branch moved"
# the host cannot be read: the plan waits for the next tick instead of being dropped as "moved"
echo "abc1234def" > "$FAKE_HEAD"
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes >/dev/null
: > "$FAKE_HEAD"
export DEPLOYS_NOW=1799085700
has "unreadable: tried again" "$(c deploy-at tick)" "Could not read fake:shop"
expect "unreadable: the plan stays" "$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" "1"
expect "unreadable: no start" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
DEPLOYS_NOW=1799096400 c deploy-at tick >/dev/null
has "unreadable past the grace: said so" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "host could not be read"
expect "unreadable past the grace: the plan is gone" "$(jq length "$DEPLOYS_CONFIG/deploy-at.json")" "0"
echo "abc1234def" > "$FAKE_HEAD"
# missed: the Mac was asleep
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes --any-commit >/dev/null
expect "--any-commit stores no commit" "$(jq -c '.[0].sha' "$DEPLOYS_CONFIG/deploy-at.json")" "null"
has "list: any commit, with its grace" "$(c deploy-at list)" "any commit (starts until 30 min after)"
export DEPLOYS_NOW=1799096400
has "too late is skipped" "$(c deploy-at tick)" "are over"
expect "still no start" "$(grep -c 'deploy s1' "$FAKE_CALLS")" "1"
# cancel
export DEPLOYS_NOW=1799056800
c deploy-at shop 18:00 --yes >/dev/null
has "cancel" "$(c deploy-at cancel shop)" "Cancelled"
c deploy-at cancel shop >/dev/null; expect "cancel of nothing: exit 1" "$?" "1"
c deploy-at nosuch 18:00 --yes >/dev/null; expect "an unknown project: exit 1" "$?" "1"
has "listed in more" "$(c more)" "deploy-at"
c deploy-at shop "2027-02-30 18:00" >/dev/null 2>&1; expect "a day that does not exist is refused" "$?" "2"
has "a time that is over is tomorrow" "$(c deploy-at shop 09:00)" "2027-01-05 09:00"
has "on the long day just after midnight, tomorrow is the next date" "$(DEPLOYS_NOW=1792881600 TZ=Europe/Berlin c deploy-at shop 00:30)" "2026-10-26 00:30"
exit "$fails"
