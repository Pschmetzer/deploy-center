#!/bin/bash
# deploys dev (lib/x-dev.sh): the dev server is a small perl listener or a sleep started by this test.
. "$(dirname "$0")/lib.sh"
command -v lsof >/dev/null 2>&1 || { echo "skip: no lsof"; exit 0; }
export DEPLOYS_DEV_WAIT=10
repo="$tmp/shop"; wt="$tmp/shop-wt"; other="$tmp/other"
git init -q "$repo"; git -C "$repo" -c user.name=t -c user.email=t@users.noreply.github.com commit -q --allow-empty -m a
git -C "$repo" worktree add -q -b feature "$wt"; git init -q "$other"; mkdir -p "$wt/.deploy-center"
repo="$(cd "$repo" && pwd -P)"; wt="$(cd "$wt" && pwd -P)"
# a repository file that names a command is never run
echo '{"run":"touch '"$tmp"'/foreign"}' > "$wt/.deploy-center/test-login.json"
out="$(cli dev start shop "$wt" 2>&1)"; expect "no setting: exit 1" "$?" "1"
has "no setting: says where" "$out" "test-logins-config.json"
expect "no setting: the repo's command did not run" "$([ -e "$tmp/foreign" ] && echo ran || echo no)" "no"

server='perl -MIO::Socket::INET -e '\''my $s = IO::Socket::INET->new(LocalAddr => "127.0.0.1", LocalPort => $ENV{PORT}, Listen => 1) or die; sleep 60'\'''
jq -n --arg c "$server" --arg p "$repo" '{shop: {run: $c, path: $p}, dies: {run: "echo boom; exit 3", path: $p}, deaf: {run: "sleep 60 & sleep 60", path: $p}}' > "$DEPLOYS_CONFIG/test-logins-config.json"
out="$(cli dev start shop "$other" 2>&1)"; has "a folder of another repository is refused" "$out" "not a worktree of"
j="$(cli dev start shop "$wt" --json)"
expect "start: listens, in the worktree" "$(jq -c '[.listening, .dir == "'"$wt"'", .url == "http://localhost:\(.port)"]' <<<"$j")" "[true,true,true]"
pid="$(jq -r .pid <<<"$j")"
has "start: twice is refused" "$(cli dev start shop "$wt" 2>&1)" "already runs"
expect "list" "$(cli dev list --json | jq -c '[.[].project]')" '["shop"]'
has "stop: by folder" "$(cli dev stop "$wt")" "Stopped shop"
expect "stop: the process is gone" "$(kill -0 "$pid" 2>/dev/null && echo runs || echo gone)" "gone"

out="$(cd "$wt" && bash "$OLDPWD/deploys" dev start dies 2>&1)"; has "a command that ends shows its output" "$out" "boom"
expect "no record is left" "$(cli dev list --json)" "[]"

# a record whose pid is another process now is not stopped
sleep 30 & stranger=$!
mkdir -p "$DEPLOYS_CONFIG/dev"
jq -nc --argjson p "$stranger" --arg d "$wt" '{pid: $p, started: "Thu Jan  1 00:00:00 1970", project: "shop", dir: $d, port: 3999}' > "$DEPLOYS_CONFIG/dev/$stranger.json"
has "a reused pid: nothing to stop" "$(cli dev stop --all)" "Nothing to stop."
expect "a reused pid keeps running" "$(kill -0 "$stranger" 2>/dev/null && echo runs || echo gone)" "runs"
kill "$stranger" 2>/dev/null

# the whole group goes, children included
j="$(DEPLOYS_DEV_WAIT=1 cli dev start deaf "$wt" --json)"; g="$(jq -r .pid <<<"$j")"
expect "not listening yet is said" "$(jq -r .listening <<<"$j")" "false"
cli dev stop deaf >/dev/null
expect "stop: no member of the group is left" "$(ps -axo pgid=,stat= | awk -v g="$g" '$1 == g && $2 !~ /^Z/' | wc -l | tr -d ' ')" "0"

# test logins: a "run"-only entry does not hide the description of the repository
echo '{"command":"npm run seed","url":"http://localhost:3000"}' > "$wt/.deploy-center/test-login.json"
jq -n --arg p "$wt" '{shop: {run: "x", path: $p}}' > "$DEPLOYS_CONFIG/test-logins-config.json"
r="$(cd . && bash -c 'CONFIG_DIR="$DEPLOYS_CONFIG"; . lib/logintests.sh; tl_checkout() { printf %s "$1"; }; tl_checkout() { printf %s "'"$wt"'"; }; tl_describe shop; echo "$TL_SRC $TL_CMD"')"
expect "test logins still read the repository's description" "$r" "repo npm run seed"
[ "$fails" = 0 ] && echo "All dev tests passed." || { echo "$fails failed"; exit 1; }
