#!/bin/bash
# deploys settings (lib/x-settings.sh): export and import of the settings files, never a key.
. "$(dirname "$0")/lib.sh"
echo '{"budget":25}' > "$DEPLOYS_CONFIG/budget.json"
echo '{"groups":{"a":["x","y"]}}' > "$DEPLOYS_CONFIG/groups.json"
echo '{"token":"ghp_abcdefgh12345678"}' > "$DEPLOYS_CONFIG/prices.json"
echo 'not json' > "$DEPLOYS_CONFIG/rules.json"
echo 'https://hooks.slack.com/services/T000/B000/XXXX' > "$DEPLOYS_CONFIG/hook-urls"
doc="$tmp/s.json"
err="$(cli settings export --out "$doc" 2>&1)"
expect "export holds the settings files" "$(jq -c '.files | keys' "$doc")" '["budget.json","groups.json","providers.json","vercel-repos.json"]'
has "a file with a key is left out and said so" "$err" "Left out prices.json"
has "invalid JSON is left out" "$err" "Left out rules.json"
case "$(cat "$doc")" in *ghp_*|*slack*) fail "no secret in the export" "found one" ;; *) ok "no secret in the export" ;; esac
expect "the file is 0600" "$(stat -c %a "$doc" 2>/dev/null || stat -f %Lp "$doc")" "600"
# import into a second config
export DEPLOYS_CONFIG="$tmp/two"; mkdir -p "$DEPLOYS_CONFIG"; echo '{"budget":5}' > "$DEPLOYS_CONFIG/budget.json"
out="$(cli settings import "$doc")"
has "dry run says changed" "$out" "changed  budget.json"
has "dry run says new" "$out" "new      groups.json"
expect "dry run writes nothing" "$(cat "$DEPLOYS_CONFIG/budget.json")" '{"budget":5}'
cli settings import "$doc" --yes >/dev/null
expect "import replaces" "$(jq -c . "$DEPLOYS_CONFIG/budget.json")" '{"budget":25}'
expect "the old file is kept" "$(cat "$DEPLOYS_CONFIG/budget.json.bak")" '{"budget":5}'
has "a second import is the same" "$(cli settings import "$doc")" "same     budget.json"
echo '{"deployCenterSettings":1,"files":{"../evil":{}}}' > "$tmp/bad.json"
cli settings import "$tmp/bad.json" --yes >/dev/null 2>&1; expect "an unknown name is refused" "$?" "1"
echo '{}' > "$tmp/no.json"; cli settings import "$tmp/no.json" >/dev/null 2>&1; expect "a foreign file is refused" "$?" "1"
printf '{"deployCenterSettings":1,"files":{"rules.json window.json":{}}}' > "$tmp/bad2.json"
cli settings import "$tmp/bad2.json" --yes >/dev/null 2>&1; expect "adjacent names are no name" "$?" "1"
printf '{"deployCenterSettings":1,"files":{"window.json\\nbudget.json":{}}}' > "$tmp/bad3.json"
cli settings import "$tmp/bad3.json" --yes >/dev/null 2>&1; expect "a key with a newline is refused" "$?" "1"
expect "nothing was written by the refused imports" "$(ls "$DEPLOYS_CONFIG" | awk '/window/{n++} END{print n+0}')" "0"
# a long, secret-free prompt travels; an escaped key does not
long="$(head -c 6000 /dev/zero | tr '\0' 'a')"
jq -n --arg t "$long" '{tasks:[{text:$t}]}' > "$DEPLOYS_CONFIG/tasks.json"
cli settings export | jq -e '.files | has("tasks.json")' >/dev/null; expect "a 6000-character prompt is exported" "$?" "0"
printf '{"tasks":[{"text":"\\u0067hp_abcdefgh12345678"}]}' > "$DEPLOYS_CONFIG/tasks.json"
cli settings export 2>/dev/null | jq -e '.files | has("tasks.json")' >/dev/null; expect "an escaped key is left out" "$?" "1"
printf '{"tasks":[{"text":"TOKEN='"'"'%s'"'"'"}]}' "$long" > "$DEPLOYS_CONFIG/tasks.json"
cli settings export 2>/dev/null | jq -e '.files | has("tasks.json")' >/dev/null; expect "a long quoted value after a name is left out" "$?" "1"
echo 'not json' > "$DEPLOYS_CONFIG/rules.json"; echo '{"deployCenterSettings":1,"files":{"rules.json":{}}}' > "$tmp/r.json"
has "an unreadable local file is changed, not new" "$(cli settings import "$tmp/r.json")" "changed  rules.json"
echo '{"deputies":{"team-web":{"deputy":"sam"}}}' > "$DEPLOYS_CONFIG/deputies.json"; echo '{"writes":"preview"}' > "$DEPLOYS_CONFIG/mcp-policy.json"
expect "stand-ins and the MCP policy travel" "$(cli settings export 2>/dev/null | jq -c '[.files | has("deputies.json", "mcp-policy.json")]')" "[true,true]"
own="vercel-repos health-paths autofix-never model-rule claude-prices cards subscriptions cost-centers memos pins stars muted-errors"
for f in $own; do echo '{"web":"acme/web"}' > "$DEPLOYS_CONFIG/$f.json"; done
out="$(cli settings export 2>/dev/null)"
for f in $own; do expect "$f.json travels" "$(jq --arg f "$f.json" '.files | has($f)' <<<"$out")" "true"; done
# the shape `vercel autodeploy-off` writes: ids and all, nothing the secret mask takes for a key
echo '{"shop-web":{"org":"acme","repo":"shop-web","repoId":123456789,"ref":"main","offAt":1790000000},"shop-api":{"type":"gitlab","repo":"acme/shop-api","projectId":4567,"ref":"main"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
expect "a real vercel-repos.json travels whole" "$(cli settings export 2>/dev/null | jq -c '.files["vercel-repos.json"] | [."shop-web".repoId, ."shop-api".repo]')" '[123456789,"acme/shop-api"]'
cli settings >/dev/null 2>&1; expect "no subcommand exits 2" "$?" "2"
has "listed in more" "$(cli more)" "settings"
exit "$fails"
