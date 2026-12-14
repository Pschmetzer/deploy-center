#!/bin/bash
# IDEEN-12 E, round 1: `deploys where --support` (a block for an issue, no names) and `deploys report --md`.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
printf '#!/bin/bash\necho "should not be asked" >&2; exit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
out="$(cli where --support)"; rc=$?
expect "where --support: exit 0" "$rc" 0
has "where --support: a Markdown heading" "$out" "### Deploy Center"
has "where --support: the version" "$out" "version      $(cat VERSION 2>/dev/null || echo)"
has "where --support: a config folder outside home is not named" "$out" "config       (a folder of your own: DEPLOYS_CONFIG)"
has "where --support: the config folder with ~" "$(DEPLOYS_CONFIG="$HOME/cfg" cli where --support)" "config       ~/cfg"
has "where --support: no GitHub login" "$out" "github login no"
has "where --support: a version that cannot be read" "$out" "gh           unknown"
case "$out" in *"$tmp"*) fail "where --support: no home path" "$out" ;; *) ok "where --support: no home path" ;; esac
# The settings files: set or not, never their contents (IDEEN-44-5-12 #6, #13).
printf '{"writes":"preview","allowProjects":["secret-shop"]}' > "$DEPLOYS_CONFIG/mcp-policy.json"
printf '{"deputies":{"team-secret":{"deputy":"person-secret"}}}' > "$DEPLOYS_CONFIG/deputies.json"
sup="$(cli where --support)"
has "where --support: mcp-policy is set" "$sup" "mcp-policy   set"
has "where --support: deputies is set" "$sup" "deputies     set"
has "where --support: owners not set" "$sup" "owners       not set"
expect "where --support: no name from those files" "$(grep -c 'secret' <<<"$sup")" 0
rm -f "$DEPLOYS_CONFIG/mcp-policy.json" "$DEPLOYS_CONFIG/deputies.json"
cli where --support extra >/dev/null 2>&1; expect "where --support extra: exit 2" "$?" 2
expect "deploys support: the same block" "$(cli support)" "$out"
cli where elsewhere >/dev/null 2>&1; expect "where with a stray word: exit 2" "$?" 2

now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '{"at":"%s","platform":"vercel","name":"shop|web","result":"live","seconds":95}\n{"at":"%s","platform":"vercel","name":"shop|web","result":"failed"}\n' "$now" "$now" > "$DEPLOYS_JOURNAL"
md="$(cli report --md --no-savings)"
has "report --md: a heading" "$md" "## Deploy report:"
has "report --md: the totals table" "$md" "| Deploys | 1 | 0 |"
has "report --md: a | in a name is escaped" "$md" '| shop\|web | vercel | 1 | 1 | 1.6 |'
has "report --md: the slowest build" "$md" '- 1m 35s: shop\|web (vercel)'
: > "$DEPLOYS_JOURNAL"
has "report --md: an empty month" "$(cli report --month --md --no-savings)" "Nothing in the journal for this time."

# deploys team invite (IDEEN-12 E #54): the lines to send, nothing installed.
inv="$(cli team invite acme/web)"
has "team invite: the install line" "$inv" "curl -fsSL https://deploycenter.app/install.sh | sh"
has "team invite: the repo" "$inv" "deploys team add acme/web"
cli team invite >/dev/null 2>&1; expect "team invite without a shared repo: exit 1" "$?" 1
cli team invite 'a b' >/dev/null 2>&1; expect "team invite: a bad repo is refused" "$?" 1
exit "$fails"
