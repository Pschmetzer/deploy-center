#!/bin/bash
# Backlog batch: preflight PATH, provider-status lists, session-actions matching, settings export/import. Nothing online.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] lacks [$3]"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
run() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }

# --- 1 preflight: node_modules/.bin is on the PATH; 127 says "npm install"
p="$tmp/proj"; mkdir -p "$p/node_modules/.bin"
printf '#!/bin/sh\necho fakebuild-ran\n' > "$p/node_modules/.bin/fakebuild"; chmod +x "$p/node_modules/.bin/fakebuild"
printf '{"buildCommand":"fakebuild"}' > "$p/vercel.json"
out="$(run x_preflight_main "$p" --yes 2>&1)"; rc=$?
expect "preflight finds node_modules/.bin" "$rc" 0
has "preflight output of the local program" "$out" "fakebuild-ran"
printf '{"buildCommand":"no-such-program-xyz"}' > "$p/vercel.json"
out="$(run x_preflight_main "$p" --yes 2>&1)"; rc=$?
expect "preflight 127 exit kept" "$rc" 127
has "preflight 127 says npm install" "$out" "npm install"
case "$out" in *"fix this before you pay"*) echo "FAIL 127 is not a build error"; fails=$((fails+1)) ;; *) echo "ok   127 is not called a build error" ;; esac

# --- 3/4/5 provider-status: lists, not-checked rows, own pages, full "known" list
out="$(run x_provider_status_main nope 2>&1)"
has "known list holds more than github" "$out" "vercel"
has "known list holds fly" "$out" "fly"
has "known list holds heroku (link only)" "$out" "heroku"
echo '{"enabled":["fly","railway","heroku","koyeb"]}' > "$DEPLOYS_CONFIG/providers.json"
export PATH="$tmp/bin:$PATH"; mkdir -p "$tmp/bin"
printf '#!/bin/sh\nexit 22\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
out="$(run x_provider_status_main --json 2>&1)"
expect "railway not checked" "$(jq -r '.providers[] | select(.provider=="railway") | .indicator' <<<"$out")" notchecked
expect "koyeb not checked, not left out" "$(jq -r '.providers[] | select(.provider=="koyeb") | .indicator' <<<"$out")" notchecked
expect "fly asked (unknown without answer)" "$(jq -r '.providers[] | select(.provider=="fly") | .indicator' <<<"$out")" unknown
expect "heroku not in the feeds" "$(run pstatus_url heroku; echo $?)" 1
out="$(run x_provider_status_main add my-db https://status.example.com/ 2>&1)"; has "add says added" "$out" "Added my-db"
expect "add stored without slash" "$(cat "$DEPLOYS_CONFIG/status-pages.txt")" "my-db=https://status.example.com"
out="$(run x_provider_status_main add bad http://x.example 2>&1)"; has "add refuses http" "$out" "https"
out="$(run x_provider_status_main add vercel https://x.example.com 2>&1)"; has "add refuses built-in name" "$out" "built-in"
out="$(run x_provider_status_main --json 2>&1)"
expect "own page is asked by default" "$(jq -r '.providers[] | select(.provider=="my-db") | .indicator' <<<"$out")" unknown
out="$(run x_provider_status_main pages 2>&1)"; has "pages lists yours" "$out" "yours     my-db"
echo '[{"id":"openai-unassigned","service":"openai","projects":["a"]}]' > "$DEPLOYS_CONFIG/balances.json"
out="$(run x_provider_status_main suggest 2>&1)"; has "suggest from balances scan" "$out" "add openai https://status.openai.com"
out="$(run x_provider_status_main remove my-db 2>&1)"; has "remove" "$out" "Removed"
expect "removed" "$(grep -c my-db "$DEPLOYS_CONFIG/status-pages.txt")" 0

# --- 6 the three site checks ask six sites at once
mkdir -p "$tmp/slow"
printf '#!/bin/bash\nsleep 1\nfor a in "$@"; do u="$a"; done\nprintf "404 0 %%s" "$u"\n' > "$tmp/slow/curl"; chmod +x "$tmp/slow/curl"
sites='['; for i in 1 2 3 4 5 6; do sites="$sites{\"platform\":\"vercel\",\"name\":\"s$i\",\"domain\":\"s$i.example.com\",\"url\":null},"; done; sites="${sites%,}]"
t0="$(date +%s)"
out="$(PATH="$tmp/slow:$PATH" DEPLOYS_LIB=1 bash -c ". ./deploys 2>/dev/null; set +e; all_json() { echo '$sites'; }; json=1; x_notfound_check_main --exit-zero" 2>&1)"
el=$(( $(date +%s) - t0 ))
expect "notfound-check: six sites in one wave" "$([ "$el" -le 3 ] && echo fast || echo "slow ${el}s")" fast
expect "notfound-check: all six rows" "$(jq '.sites | length' <<<"$out" 2>/dev/null || jq -c . <<<"$out" | head -c 200)" 6
t0="$(date +%s)"
out="$(PATH="$tmp/slow:$PATH" DEPLOYS_LIB=1 bash -c ". ./deploys 2>/dev/null; set +e; all_json() { echo '$sites'; }; json=1; x_redirect_check_main --exit-zero" 2>&1)"
el=$(( $(date +%s) - t0 ))
expect "redirect-check: six domains, four addresses each, in one wave" "$([ "$el" -le 3 ] && echo fast || echo "slow ${el}s")" fast
expect "redirect-check: six domains listed" "$(jq '.domains | length' <<<"$out" 2>/dev/null)" 6

# --- 2 stale-previews: one gh call per repo; preview-links asks projects six at a time
mkdir -p "$tmp/sp"
cat > "$tmp/sp/self" <<'S'
#!/bin/bash
case "$1 ${2:-} ${3:-}" in
  "list --json ") echo '[{"platform":"vercel","name":"shop","repo":"acme/shop"}]' ;;
  "vercel previews shop") echo '[{"id":"a","pr":"41","branch":"x","url":"https://a.example.dev","phase":"ready","at":1789900000},{"id":"b","pr":"40","branch":"y","url":"https://b.example.dev","phase":"ready","at":1789900000},{"id":"c","pr":"7","branch":"z","url":"https://c.example.dev","phase":"ready","at":1789900000}]' ;;
esac
S
cat > "$tmp/sp/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *"pulls?state=all"*) echo "41 merged"; echo "40 closed" ;;
  *pulls/7*) echo open ;;
esac
G
chmod +x "$tmp/sp/self" "$tmp/sp/gh"; export GH_LOG="$tmp/gh2.log"; : > "$GH_LOG"
out="$(PATH="$tmp/sp:$PATH" DEPLOYS_NOW=1790000000 DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_stale_previews_main' _ "$tmp/sp/self" 2>/dev/null)"
expect "stale: merged and closed from the one list" "$(jq -c 'map([.pr, .why])' <<<"$out")" '[["41","merged"],["40","closed"]]'
expect "stale: one list call, one single call for the PR the list lacks" "$(grep -c 'pulls?state=all' "$GH_LOG") $(grep -c 'pulls/7' "$GH_LOG") $(grep -c 'pulls/41\|pulls/40' "$GH_LOG")" "1 1 0"
out="$(PATH="$tmp/sp:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_preview_links_main --all' _ "$tmp/sp/self" 2>/dev/null)"
expect "preview-links still lists every preview" "$(jq length <<<"$out")" 3
exit "$fails"
