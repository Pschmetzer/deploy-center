#!/bin/bash
# deploys deploy-at --after-pr (lib/x-deploy-at.sh): one deploy once the named pull requests are merged. A made-up
# provider and a stand-in gh; no network, no real account.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
export FAKE_HEAD="$tmp/head" FAKE_CALLS="$tmp/calls" GHD="$tmp/ghd"
mkdir -p "$GHD" "$tmp/bin"
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"Fake","noun":"project","defaultOn":false,"keyEnv":["FAKE_KEY"],"keychain":"deploy-center-fake","caps":{"off":false,"sha":true,"cancel":false,"rollback":false,"logs":false,"preview":false}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"shop","id":"s1","deployable":true,"repo":"acme/shop","ref":"main","lastSha":"1111111","headSha":"%s"}]\n' "$(cat "$FAKE_HEAD")"; }
fake_has() { case "$1" in shop) echo s1;; *) return 1;; esac; }
fake_deploy_json() { echo "deploy $*" >> "$FAKE_CALLS"; printf '{"id":"d1","state":"building"}\n'; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
# The stand-in gh: pull requests in pr-<n>.json, comparisons in cmp-<a>-<b>.json, the pull requests of a commit in of-<sha>.
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
[ "$1" = api ] || exit 1
case "$2" in
  repos/acme/shop/pulls/*) cat "$GHD/pr-${2##*/}.json" 2>/dev/null || exit 1 ;;
  repos/acme/shop/compare/*) f="$GHD/cmp-$(printf '%s' "${2##*/}" | sed 's/\.\.\./-/').json"
    if [ "${3:-}" = --jq ]; then jq -r .status "$f" 2>/dev/null || exit 1; else cat "$f" 2>/dev/null || exit 1; fi ;;
  repos/acme/shop/commits/*/pulls) s="${2%/pulls}"; cat "$GHD/of-${s##*/}" 2>/dev/null || true ;;
  *) exit 1 ;;
esac
G
printf '#!/bin/bash\ncase "$1" in print) exit 1;; esac; exit 0\n' > "$tmp/bin/launchctl"
chmod +x "$tmp/bin/"*
export PATH="$tmp/bin:$PATH" DEPLOYS_NO_GITHUB=1 TZ=UTC DEPLOYS_NOW=1799056800
c() { bash "$inst/deploys" "$@" 2>&1; }
pr() {  # pr <n> <open|merged|closed> [merge sha] [base]
  jq -nc --argjson n "$1" --arg s "$2" --arg m "${3:-}" --arg b "${4:-main}" '{number: $n, title: "Change \($n)", state: (if $s == "open" then "open" else "closed" end),
    merged_at: (if $s == "merged" then "2027-01-04T11:00:00Z" else null end), merge_commit_sha: $m, base: {ref: $b}}' > "$GHD/pr-$1.json"
}
cmp() {  # cmp <from> <to> [sha:message ...]
  local f="$GHD/cmp-$1-$2.json"; shift 2
  printf '%s\n' "$@" | jq -Rnc '[inputs | select(. != "") | split(":") | {sha: .[0], commit: {message: .[1]}}]
    | {status: (if length == 0 then "identical" else "ahead" end), total_commits: length, commits: .}' > "$f"
}
starts() { grep -c 'deploy s1' "$FAKE_CALLS" 2>/dev/null || true; }
plans() { jq length "$DEPLOYS_CONFIG/deploy-at.json" 2>/dev/null || echo 0; }
A="--after-pr acme/shop#1,acme/shop#2"
: > "$FAKE_CALLS"
echo aaaaaaa1 > "$FAKE_HEAD"; pr 1 open; pr 2 open
cmp 1111111 aaaaaaa1 "aaaaaaa1:Older fix that waits"

out="$(c deploy-at shop $A)"
has "preview: the pull requests" "$out" "acme/shop#2  open"
has "preview: the other waiting commits" "$out" "Older fix that waits"
has "preview: nothing planned without --yes" "$out" "Nothing was planned"
expect "preview: no plan" "$(plans)" 0
c deploy-at shop 18:00 $A >/dev/null; expect "a time with --after-pr: exit 2" "$?" 2
c deploy-at shop --after-pr "nonsense" >/dev/null; expect "no pull request: exit 2" "$?" 2
pr 3 closed; c deploy-at shop --after-pr acme/shop#3 --yes >/dev/null; expect "a closed one is refused" "$?" 1
pr 4 open "" dev; has "a pull request into another branch is refused" "$(c deploy-at shop --after-pr acme/shop#4 --yes)" "not into main"
has "planned" "$(c deploy-at shop $A --yes)" "Planned (until"
has "list" "$(c deploy-at list)" "after merge of acme/shop#1,acme/shop#2"
has "agenda" "$(c agenda --days 31)" "once acme/shop#1, acme/shop#2 merged"

c deploy-at tick >/dev/null; expect "open: nothing starts" "$(starts):$(plans)" "0:1"
pr 1 merged bbbbbbb1; c deploy-at tick >/dev/null; expect "one of two merged: waits" "$(starts):$(plans)" "0:1"
# both merged; the host does not show the second merge yet
pr 2 merged ccccccc1; echo bbbbbbb1 > "$FAKE_HEAD"; cmp bbbbbbb1 bbbbbbb1
cmp ccccccc1 bbbbbbb1; jq '.status = "behind"' "$GHD/cmp-ccccccc1-bbbbbbb1.json" > "$tmp/j" && mv "$tmp/j" "$GHD/cmp-ccccccc1-bbbbbbb1.json"
has "the head lags: waits" "$(c deploy-at tick)" "does not hold the merge"
echo ccccccc1 > "$FAKE_HEAD"; cmp bbbbbbb1 ccccccc1 "ccccccc1:Merge 2"; cmp ccccccc1 ccccccc1
cmp aaaaaaa1 ccccccc1 "ddddddd1:Work in 1" "bbbbbbb1:Merge 1" "ccccccc1:Merge 2"
echo 'acme/shop#1' > "$GHD/of-ddddddd1"
has "all merged, only their commits: deploys" "$(c deploy-at tick)" "Deploying fake:shop"
expect "pinned to the head" "$(tail -n 1 "$FAKE_CALLS")" "deploy s1 --sha ccccccc1"
c deploy-at tick >/dev/null; expect "exactly once" "$(starts):$(plans)" "1:0"

# a commit of somebody else came in: told, not deployed
echo aaaaaaa1 > "$FAKE_HEAD"; pr 1 open; pr 2 open; c deploy-at shop $A --yes >/dev/null
pr 1 merged bbbbbbb1; pr 2 merged ccccccc1; echo eeeeeee1 > "$FAKE_HEAD"
cmp bbbbbbb1 eeeeeee1 x:y; cmp ccccccc1 eeeeeee1 x:y
cmp aaaaaaa1 eeeeeee1 "bbbbbbb1:Merge 1" "ccccccc1:Merge 2" "eeeeeee1:Someone else pushed"
has "a foreign commit stops it" "$(c deploy-at tick)" "Someone else pushed"
expect "no start, plan gone" "$(starts):$(plans)" "1:0"
has "journaled" "$(tail -n 1 "$DEPLOYS_JOURNAL")" "none of the named pull requests"
echo aaaaaaa1 > "$FAKE_HEAD"; pr 1 open; pr 2 open; c deploy-at shop $A --yes --any-commit >/dev/null
pr 1 merged bbbbbbb1; pr 2 merged ccccccc1; echo eeeeeee1 > "$FAKE_HEAD"
c deploy-at tick >/dev/null; expect "--any-commit deploys it" "$(starts)" 2

# closed without a merge, expiry, cancel, GitHub not readable
pr 1 open; pr 2 open; echo aaaaaaa1 > "$FAKE_HEAD"; c deploy-at shop $A --yes >/dev/null
rm "$GHD/pr-2.json"; has "GitHub not read: waits" "$(c deploy-at tick)" "Could not read acme/shop#2"
expect "plan kept" "$(plans)" 1
pr 2 closed; has "closed without a merge: said" "$(c deploy-at tick)" "closed without a merge"
expect "no start after close" "$(starts):$(plans)" "2:0"
pr 2 open; c deploy-at shop $A --yes >/dev/null
has "expired after 7 days" "$(DEPLOYS_NOW=$((1799056800 + 700000)) c deploy-at tick)" "did not all merge within 7 days"
expect "gone" "$(plans)" 0
c deploy-at shop $A --yes >/dev/null; has "cancel" "$(c deploy-at cancel shop)" "Cancelled"
exit "$fails"
