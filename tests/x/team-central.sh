#!/bin/bash
# The central team repo (DEPLOYS_TEAM_FILE_REPO or team-file-repo): its file counts for every project, no project repo's
# file is read, and one that cannot be read or named refuses. No network: gh is a stand-in. Made-up names only.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/bin" "$tmp/files/acme/rules" "$tmp/files/acme/shop"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
[ "${1:-}" = api ] || exit 1; shift
path=""; jqx=""
while [ $# -gt 0 ]; do case "$1" in --jq) jqx="$2"; shift ;; -H|--cache) shift ;; -*) ;; *) path="$1" ;; esac; shift; done
answer() { if [ -n "$jqx" ]; then jq -r "$jqx"; else cat; fi; }
case "$path" in
  user) echo '{"login":"dev-one"}' | answer ;;
  repos/*/contents/*)
    repo="${path#repos/}"; repo="${repo%%/contents/*}"; file="${path#*/contents/}"
    [ "$repo" != "${GH_DOWN:-}" ] || { echo "gh: Server Error (HTTP 500)" >&2; exit 1; }
    [ -f "$FILES/$repo/$file" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
    jq -n --rawfile c "$FILES/$repo/$file" '{sha:"f1x", content:($c | @base64)}' | answer ;;
  *) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" CALLS="$tmp/calls" FILES="$tmp/files"
unset DEPLOYS_TEAM_FILE_REPO DEPLOYS_NO_GITHUB
: > "$CALLS"
echo '{"approvals":2,"projects":{"web":{"health":"/central"}}}' > "$FILES/acme/rules/deploy-center.json"
echo '{"approvals":1,"observers":["dev-one"],"projects":{"web":{"health":"/own"}}}' > "$FILES/acme/shop/deploy-center.json"
echo '{"web":{"org":"acme","repo":"shop","ref":"main"},"api":{"org":"acme","repo":"shop","ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
q() { cli config --json 2>/dev/null | jq -r "$1"; }

expect "without a central repo the project repo's file counts" "$(q '.projects.web.approvals | "\(.value) \(.from)"')" "1 acme/shop:deploy-center.json"
expect "…and its observers" "$(q .readonly.value)" "true"

export DEPLOYS_TEAM_FILE_REPO=acme/rules
: > "$CALLS"
expect "central: its file speaks for a project it does not name" "$(q '.projects.api.approvals | "\(.value) \(.from)"')" "2 acme/rules:deploy-center.json"
expect "central: its project entry counts" "$(q '.projects.web.health.value')" "/central"
expect "central: the project keeps its own repo" "$(q '.projects.web.repo.value')" "acme/shop"
expect "central: the repo file's observers do not count" "$(q .readonly.value)" "false"
expect "central: only the central repo is a source" "$(q '[.sources[].repo] | join(",")')" "acme/rules"
expect "central: no project repo's file is asked for" "$(grep -c 'repos/acme/shop/contents' "$CALLS")" "0"
expect "team list: the central repo alone" "$(cli team list | tr '\n' ' ')" "acme/rules "
has "team add: says only the central repo counts" "$(cli team add acme/tools 2>&1)" "only its deploy-center.json counts"
out="$(cli team validate acme/shop 2>&1)"; expect "team validate still reads the repo named" "$?:${out##*: }" "0:ok"

unset DEPLOYS_TEAM_FILE_REPO
echo 'acme/rules' > "$DEPLOYS_CONFIG/team-file-repo"
expect "the file team-file-repo does the same" "$(q '.projects.api.approvals.value')" "2"
expect "the variable wins over the file" "$(DEPLOYS_TEAM_FILE_REPO=acme/shop q '.projects.api.approvals.value')" "1"
rm "$DEPLOYS_CONFIG/team-file-repo"

gate() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; team_gate vercel web acme/shop main 0123456789012345678901234567890123456789 || exit 1' 2>&1; }
rm -rf "$DEPLOYS_CONFIG/team-cache"
out="$(DEPLOYS_TEAM_FILE_REPO=acme/rules GH_DOWN=acme/rules gate)"; rc=$?
has "a central file that cannot be read refuses" "$rc:$out" "1:"
has "…and says which one" "$out" "acme/rules"
out="$(DEPLOYS_TEAM_FILE_REPO='not a repo' gate)"; rc=$?
has "a value that is no owner/name refuses" "$rc:$out" "1:"
has "…and says so" "$out" "is not owner/name"
: > "$DEPLOYS_CONFIG/team-file-repo"
out="$(gate)"; rc=$?
has "an empty team-file-repo refuses, it is not 'no rules'" "$rc:$out" "1:"
rm -f "$DEPLOYS_CONFIG/team-file-repo"; rm -rf "$DEPLOYS_CONFIG/team-cache"
out="$(DEPLOYS_TEAM_FILE_REPO=acme/rules DEPLOYS_NO_GITHUB=1 gate)"; rc=$?
has "a central file never read refuses, without GitHub too" "$rc:$out" "1:"
has "…and says so" "$out" "never read"
out="$(DEPLOYS_TEAM_FILE_REPO=$'bad\nrepo' gate)"; rc=$?
has "a central value with a line break refuses" "$rc:$out" "1:"
# A copy kept under another spelling (what a case-insensitive disk hands out) is still the central one.
mkdir -p "$DEPLOYS_CONFIG/team-cache"; chmod 700 "$DEPLOYS_CONFIG/team-cache"
echo '{"repo":"acme/rules","path":"deploy-center.json","fetchedAt":4000000000}' > "$DEPLOYS_CONFIG/team-cache/acme_Rules.json"
out="$(DEPLOYS_TEAM_FILE_REPO=acme/Rules DEPLOYS_NO_GITHUB=1 gate)"; rc=$?
has "another spelling, no file kept: refuses" "$rc:$out" "1:"
has "…as a missing file" "$out" "it has no deploy-center.json"
rm -rf "$DEPLOYS_CONFIG/team-cache"

# A viewer of a project's file does not take its planned deploy back.
echo '{"roles":{"dev-one":"viewer"},"projects":{"web":{}}}' > "$FILES/acme/shop/deploy-center.json"
echo '{"roles":{"dev-one":"deployer"},"projects":{"docs":{}}}' > "$FILES/acme/rules/deploy-center.json"
cli team add acme/rules >/dev/null 2>&1
has "a viewer cannot cancel a planned deploy of that project" "$(cli deploy-at cancel web 2>&1)" "Observer mode (viewer"
has "…but one of a project they may deploy" "$(cli deploy-at cancel docs 2>&1)" "No deploy of \"docs\" is planned"
rm -f "$DEPLOYS_CONFIG/team-repos"; rm -rf "$DEPLOYS_CONFIG/team-cache"

# --- the table the iPhone's rules are checked with too (ios/Tests/team-central-tests.swift) ---
cases=ios/Tests/fixtures/team/central-cases.json
unset DEPLOYS_TEAM_FILE_REPO; rm -f "$DEPLOYS_CONFIG/team-file-repo" "$DEPLOYS_CONFIG/team-repos"
jq .files.central "$cases" > "$FILES/acme/rules/deploy-center.json"
jq .files.repo "$cases" > "$FILES/acme/shop/deploy-center.json"
jq '[.cases[].project] | unique | map({key:., value:{org:"acme", repo:"shop", ref:"main"}}) | from_entries' "$cases" > "$DEPLOYS_CONFIG/vercel-repos.json"
export DEPLOYS_TEAM_REFRESH=1
n="$(jq '.cases | length' "$cases")"; i=0
while [ "$i" -lt "$n" ]; do
  c="$(jq -c ".cases[$i]" "$cases")"; i=$((i+1))
  repo=""; [ "$(jq -r .central <<<"$c")" != true ] || repo=acme/rules
  got="$(DEPLOYS_TEAM_FILE_REPO="$repo" cli config --json 2>/dev/null | jq -cS --arg p "$(jq -r .project <<<"$c")" '.projects[$p] as $x
    | {approvals:$x.approvals.value, dismissStale:($x.dismissStale.value // false), ignored:$x.ignored.value,
       freezes:([($x.freeze.value // [])[].reason] | sort), observers:(.observers.value | sort)}')"
  expect "fixture: $(jq -r .name <<<"$c")" "$got" "$(jq -cS 'del(.name, .central, .project)' <<<"$c")"
done
exit "$fails"
