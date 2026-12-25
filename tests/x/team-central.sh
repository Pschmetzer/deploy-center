#!/bin/bash
# DEPLOYS_TEAM_FILE_REPO (lib/teamwindow.sh team_central): one central deploy-center.json instead of the repos' own files.
# The cases are ios/Tests/fixtures/team/central-cases.json, the table the iPhone app's teamFileRepo is checked with too.
. "$(dirname "$0")/lib.sh"
export FIX="$PWD/ios/Tests/fixtures/team/central-cases.json" CALLS="$tmp/calls.log"
export DEPLOYS_NOW="tue 10:00 2026-11-10"
mkdir -p "$tmp/bin"; : > "$CALLS"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift;; -H|--cache) shift;; -*) ;; *) path="$1";; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
file() { jq -c ".$1" "$FIX" | jq -Rs '{sha:"f1x", content:@base64}' | answer; }
case "$path" in
  user) echo '{"login":"dev-one"}' | answer ;;
  repos/acme/team-rules/contents/deploy-center.json) [ -z "${GH_CENTRAL_DOWN:-}" ] || { echo "gh: Server Error (HTTP 500)" >&2; exit 1; }; file central ;;
  repos/acme/shop/contents/deploy-center.json) file own ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"
jq -n '["web","docs","playground"] | map({key:., value:{org:"acme", repo:"shop"}}) | from_entries' > "$DEPLOYS_CONFIG/vercel-repos.json"

central="$(jq -r .centralRepo "$FIX")"
config() { if [ "$1" = true ]; then DEPLOYS_TEAM_FILE_REPO="$central" cli config --json; else cli config --json; fi; }
with="$(config true)"; : > "$CALLS.central"; grep contents "$CALLS" > "$CALLS.central"
without="$(config false)"
while IFS= read -r c; do
  name="$(jq -r .name <<<"$c")"; eff="$without"; [ "$(jq -r .central <<<"$c")" != true ] || eff="$with"
  got="$(jq -cS --arg p "$(jq -r .project <<<"$c")" '.projects[$p] as $x | {approvals:$x.approvals.value, freeze:[$x.freeze.value // [] | .[].reason],
    window:($x.window.value != null), ignored:$x.ignored.value, observers:.observers.value}' <<<"$eff")"
  expect "$name" "$got" "$(jq -cS '{approvals, freeze, window, ignored, observers}' <<<"$c")"
done < <(jq -c '.cases[]' "$FIX")

expect "central: the repo's own file is not asked" "$(grep -c 'repos/acme/shop/' "$CALLS.central")" "0"
expect "central: its repo is not the project's repo" "$(jq -c '[.projects.web.repo.value, .projects.api.repo.value]' <<<"$with")" '["acme/shop",null]'
expect "central: the one source" "$(jq -c '[.sources[].repo]' <<<"$with")" '["acme/team-rules"]'
expect "central: team list names it alone" "$(DEPLOYS_TEAM_FILE_REPO="$central" cli team list)" "$central"

out="$(DEPLOYS_TEAM_FILE_REPO=nonsense cli config --json 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "a value that is no owner/name is an error" || fail "a value that is no owner/name is an error" "exit 0: $out"
has "and says what to set" "$out" "DEPLOYS_TEAM_FILE_REPO must be owner/name"

# A central file that cannot be read and was never read: a deploy is refused, like a broken repo file.
rm -rf "$DEPLOYS_CONFIG/team-cache"
out="$(GH_CENTRAL_DOWN=1 DEPLOYS_TEAM_FILE_REPO="$central" bash -c 'DEPLOYS_LIB=1 . ./deploys; set +e; team_gate vercel web acme/shop main' 2>&1)"; rc=$?
[ "$rc" != 0 ] && ok "unreadable central file: refused" || fail "unreadable central file: refused" "exit 0: $out"
has "unreadable central file: says which" "$out" "$central: "
[ "$fails" = 0 ]
