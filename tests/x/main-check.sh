#!/bin/bash
# deploys main-check (lib/x-main-check.sh): a red main names the merged PRs, a green one does not; never a gate.
# A made-up origin with merge commits, a stand-in for deploys (the perf level), no real account.
. "$(dirname "$0")/lib.sh"
set +e
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@users.noreply.github.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@users.noreply.github.com
export DEPLOYS_NOTIFY=0 DEPLOYS_NOW=1790000000
o="$tmp/origin.git"; c="$tmp/clone"
git init -q --bare -b main "$o"; git clone -q "$o" "$c" 2>/dev/null; cd "$c" || exit 1
echo GOOD > check.txt; git add .; git commit -qm init; git push -q origin HEAD:main
merge() {  # <n> <branch> <content>
  git switch -q -c "$2" main; echo "$3" > check.txt; git commit -qam "change $2"; git switch -q main
  git merge -q --no-ff -m "Merge pull request #$1 from acme/$2" "$2"; git push -q origin main
}
cd - >/dev/null || exit 1
level=green
cat > "$tmp/self" <<S
#!/bin/bash
[ "\$1 \$2" = "perf status" ] && echo '{"level":"'\$(cat "$tmp/level")'"}'
S
chmod +x "$tmp/self"; echo green > "$tmp/level"
mkdir -p "$DEPLOYS_CONFIG"
printf '{"repos":{"acme/web":{"dir":"%s","cmd":"grep -q GOOD check.txt"}}}' "$c" > "$DEPLOYS_CONFIG/main-check-config.json"
run() { DEPLOYS_LIB=1 bash -c ' a=("$@"); set --; . ./deploys 2>/dev/null; set +e; SELF="${a[0]}"; json="${a[1]}"; x_main_check_main "${a[@]:2}"' _ "$tmp/self" "$@"; }

j="$(run 1 2>&1)"
expect "green main" "$(jq -c 'map([.repo, .ok])' <<<"$j")" '[["acme/web",true]]'
has "text of the state" "$(run 0 status 2>&1)" "main is green"
has "the same commit is checked once" "$(run 0 2>&1)" "nothing new to check"
(cd "$c" && merge 7 feat-a "GOOD 7" && merge 8 feat-b "bad 8" && merge 9 feat-c "bad 9")
out="$(run 0 2>&1)"
has "red main says so" "$out" "main is RED"
has "suspects since the last green" "$out" "#9 feat-c, #8 feat-b, #7 feat-a"
has "a fix job is named" "$out" "deploys main-check prompt acme/web"
has "never a gate" "$out" "nothing is held back"
expect "status keeps the suspects" "$(run 1 status | jq -c '.["acme/web"].suspects | map(.pr)')" "[9,8,7]"
has "prompt names the suspects" "$(run 0 prompt acme/web 2>&1)" "- #8 feat-b"
echo yellow > "$tmp/level"; (cd "$c" && merge 10 feat-d "GOOD 10")
has "not green: nothing runs" "$(run 0 2>&1)" "the Mac is not green (yellow)"
expect "forced while not green: it runs" "$(run 1 --force 2>&1 | jq -c 'map(.ok)')" "[true]"
echo green > "$tmp/level"; (cd "$c" && merge 11 feat-e "bad 11")
run 0 >/dev/null 2>&1
run 0 prompt acme/web >/dev/null 2>&1; expect "prompt of a red main is fine" "$?" "0"
# As deploys runs it (set -e): a repo already checked, or one that cannot be read, does not end the run.
printf '{"repos":{"acme/aaa":{"dir":"%s","cmd":"true"},"acme/bbb":{"dir":"%s/gone","cmd":"true"},"acme/web":{"dir":"%s","cmd":"grep -q GOOD check.txt"}}}' "$c" "$tmp" "$c" > "$DEPLOYS_CONFIG/main-check-config.json"
strict() { DEPLOYS_LIB=1 bash -c ' a=("$@"); set --; . ./deploys 2>/dev/null; set -euo pipefail; SELF="${a[0]}"; json=0; x_main_check_main "${a[@]:1}"' _ "$tmp/self" "$@" 2>&1; }
strict --repo acme/aaa >/dev/null
(cd "$c" && merge 12 feat-f "GOOD 12"); strict --repo acme/aaa >/dev/null
has "set -e: the repos after a checked and an unreadable one are checked" "$(strict)" "acme/web: main is green"
# A missing tool or a hanging command proves nothing about main: not red, and the run says so.
printf '{"repos":{"acme/web":{"dir":"%s","cmd":"no-such-tool-acme"}}}' "$c" > "$DEPLOYS_CONFIG/main-check-config.json"
out="$(run 0 --force 2>&1)"; rc=$?
has "a command that is not found: not checked" "$out" "acme/web: could not be checked (exit 127"
expect "... exit 1, and main stays as it was" "$rc:$(run 1 status | jq -r '.["acme/web"].ok')" "1:true"
printf '{"repos":{"acme/web":{"dir":"%s","cmd":"sleep 30"}}}' "$c" > "$DEPLOYS_CONFIG/main-check-config.json"
has "a command that hangs is stopped" "$(DEPLOYS_MAIN_CHECK_SECS=1 run 0 --force 2>&1)" "could not be checked (exit 124: over 1s)"
rm "$DEPLOYS_CONFIG/main-check-config.json"
has "nothing configured" "$(run 0 --force 2>&1)" "nothing configured"
run 0 --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "main-check"
exit "$fails"
