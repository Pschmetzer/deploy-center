#!/bin/bash
# deploys identity and deploys team whoami (lib/x-identity.sh): the role, phone and break-glass answers against
# ios/Tests/fixtures/identity/cases.json (the cases the iPhone's Roles.swift is checked with too), Vercel user to GitHub
# login, journal lines mapped, teams from a fake gh (kept an hour), and --force bound to breakGlassTeams. Made-up names.
. "$(dirname "$0")/lib.sh"
cases=ios/Tests/fixtures/identity/cases.json
jq .file "$cases" > "$tmp/deploy-center.json"
f="$tmp/deploy-center.json"
while IFS='|' read -r login teams want; do
  got="$(cli identity whoami --file "$f" --login "$login" --teams "$teams" --json | jq -c '[.role, .source, .phone, .breakGlass]')"
  expect "fixture: $login" "$got" "$want"
done < <(jq -r '.cases[] | [.login, (.teams | join(",")), ([.role, .source, .phone, .breakGlass] | tojson)] | join("|")' "$cases")
while IFS=$'\t' read -r v g; do
  if [ "$g" = null ]; then cli identity of "$v" --file "$f" >/dev/null 2>&1; expect "of $v: not listed, exit 1" "$?" "1"
  else expect "of $v" "$(cli identity of "$v" --file "$f")" "$g"; fi
done < <(jq -r '.vercel | to_entries[] | [.key, (.value // "null")] | @tsv' "$cases")
expect "map: byGithub added" "$(printf '%s\n%s\n' '{"by":"devone","name":"shop"}' '{"by":"dev-two"}' | cli identity map --file "$f" | jq -c '.byGithub // null' | tr '\n' ' ')" '"dev-one" null '
t="$(cli identity --file "$f" --login dev-one --teams "@acme/release")"
has "text: role and source" "$t" "Role:         deployer (from @acme/release)"
has "text: display name" "$t" "GitHub login: dev-one (Dev One)"
has "text: read only" "$t" "Deploy Center only reads"
has "text: what the role may, from docs/roles.json" "$t" "May:          See projects, builds and logs, Deploy a preview, Deploy to production"
# no roles map: a deployer, as before; a file without anything
echo '{}' > "$tmp/empty.json"
expect "no roles: deployer" "$(cli identity --file "$tmp/empty.json" --login x --teams "" --json | jq -c '[.role, .phone, .breakGlass]')" '["deployer",true,true]'
# teams from gh, kept an hour; unreadable teams
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  "api user/teams?per_page=100") [ -n "${GH_NO_ORG:-}" ] && { echo "gh: Resource not accessible (HTTP 403)" >&2; exit 1; }
    echo '[{"slug":"Release","organization":{"login":"Acme"}},{"slug":"all","organization":{"login":"acme"}}]' ;;
  "api user --jq .login") echo dev-one ;;
  *) exit 1 ;;
esac
GH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" GH_LOG="$tmp/gh.log"
expect "teams from gh" "$(cli identity --file "$f" --login dev-one --json | jq -c '[.teams, .role]')" '[["@acme/all","@acme/release"],"deployer"]'
cli identity --file "$f" --login dev-one --json >/dev/null
expect "kept an hour: gh asked once" "$(grep -c 'user/teams' "$GH_LOG")" "1"
expect "unreadable teams: viewer, said so" "$(GH_NO_ORG=1 cli identity --file "$f" --login dev-three --json | jq -c '[.teams, .role, .teamsUnreadable]')" '[null,"viewer",true]'
has "team whoami" "$(cd "$tmp" && bash "$OLDPWD/deploys" team whoami --login dev-two --teams "")" "Role:         admin (from dev-two)"
cli identity whoami --login "a b" >/dev/null 2>&1; expect "a bad login: exit 2" "$?" "2"
# --force and breakGlassTeams
. lib/x-identity.sh
die() { echo "$*"; return 1; }
identity_file() { cat "$tmp/deploy-center.json"; }; identity_policy_files() { identity_file | jq -c '[{repo:"acme/shop", config:.}]'; }
identity_teams() { case "$1" in dev-four) echo '["@acme/oncall"]' ;; *) echo '["@acme/release"]' ;; esac; }
identity_force_ok dev-four >/dev/null; expect "force: a break-glass team" "$?" "0"
identity_force_ok dev-two >/dev/null; expect "force: an admin" "$?" "0"
has "force: anyone else is refused" "$(identity_force_ok dev-one)" "--force is only for an admin or a member of @acme/oncall"
identity_file() { echo '{}'; }; identity_policy_files() { identity_file | jq -c '[{repo:"acme/shop", config:.}]'; }
identity_force_ok dev-one >/dev/null; expect "force: without breakGlassTeams as before" "$?" "0"
# requireSignedCommits (the fixture's file has it)
identity_file() { cat "$tmp/deploy-center.json"; }; identity_policy_files() { identity_file | jq -c '[{repo:"acme/shop", config:.}]'; }
gh() { case "$*" in *"commits/aaa"*) echo true ;; *"commits/bbb"*) echo false ;; *) return 1 ;; esac; }
identity_signed_ok shop acme/shop aaa >/dev/null; expect "signed: a verified commit" "$?" "0"
has "signed: an unsigned commit stops" "$(identity_signed_ok shop acme/shop bbb)" "is not signed"
has "signed: not readable stops too" "$(identity_signed_ok shop acme/shop ccc)" "could not be read"
expect "signed: --force goes past it" "$(DEPLOYS_FORCE_REASON=hotfix identity_signed_ok shop acme/shop bbb; echo $?)" "0"
identity_file() { echo '{}'; }; identity_policy_files() { identity_file | jq -c '[{repo:"acme/shop", config:.}]'; }
identity_signed_ok shop acme/shop bbb >/dev/null; expect "signed: without the rule as before" "$?" "0"
# several team files: one cannot switch another's rule off; the list of the deployed repo speaks for it
identity_policy_files() { echo '[{"repo":"acme/rules","config":{"requireSignedCommits":true,"breakGlassTeams":["@acme/oncall"]}},
  {"repo":"zed/own","config":{"requireSignedCommits":false,"breakGlassTeams":[],"roles":{"dev-one":"admin"}}},
  {"repo":"acme/api","config":{"breakGlassTeams":["@acme/release"]}}]'; }
has "signed: a later file cannot switch it off" "$(identity_signed_ok shop acme/shop bbb)" "is not signed"
has "force: every list counts for a repo without one" "$(identity_force_ok dev-four acme/shop)" "a member of @acme/release"
has "force: an admin of another file only" "$(identity_force_ok dev-one acme/shop)" "a member of @acme/oncall"
identity_force_ok dev-one acme/API >/dev/null; expect "force: the list of the deployed repo" "$?" "0"
has "listed in more" "$(cli more)" "identity"
exit "$fails"
