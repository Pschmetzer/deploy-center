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

# --- 8/9/10 settings: team repos and observer travel; a damaged file is carried over; an import keeps every original
st="$tmp/st"; mkdir -p "$st"
cfg() { DEPLOYS_CONFIG="$st/$1"; export DEPLOYS_CONFIG; mkdir -p "$DEPLOYS_CONFIG"; }
cfg a; echo '{"budget":25}' > "$DEPLOYS_CONFIG/budget.json"; echo '{"x":1}' > "$DEPLOYS_CONFIG/rules.json"
printf 'acme/shop\nacme/docs\nnot a repo\n../x\n' > "$DEPLOYS_CONFIG/team-repos"; : > "$DEPLOYS_CONFIG/readonly"
doc="$st/doc.json"; run settings_export_doc > "$doc" 2>/dev/null
expect "export carries the valid team repos only" "$(jq -j '.text["team-repos"]' "$doc" | tr '\n' ' ')" "acme/shop acme/docs "
expect "export carries observer mode" "$(jq .observer "$doc")" true
cfg b; echo '{"budget":5}' > "$DEPLOYS_CONFIG/budget.json"; echo 'acme/shop' > "$DEPLOYS_CONFIG/team-repos"
out="$(run settings_import "$doc" 0)"
has "dry run names the repos that come" "$out" "adds: acme/docs"
has "dry run names observer mode" "$out" "observer mode would be switched on"
expect "diff names the new repo" "$(run settings_diff "$doc" | jq -sc 'map(select(.file=="team-repos") | .there)')" '["acme/docs"]'
run settings_import "$doc" 1 >/dev/null
expect "import adds the repo, keeps the own" "$(sort "$DEPLOYS_CONFIG/team-repos" | tr '\n' ' ')" "acme/docs acme/shop "
expect "import switches observer mode on" "$([ -e "$DEPLOYS_CONFIG/readonly" ] && echo on)" on
expect "first original kept as .bak" "$(cat "$DEPLOYS_CONFIG/budget.json.bak")" '{"budget":5}'
# a second import must not destroy the original
echo '{"budget":99}' > "$DEPLOYS_CONFIG/budget.json"
run settings_import "$doc" 1 >/dev/null
expect ".bak still the first original" "$(cat "$DEPLOYS_CONFIG/budget.json.bak")" '{"budget":5}'
expect "the second replaced file has its own dated copy" "$(cat "$DEPLOYS_CONFIG"/budget.json.bak.* | jq -r .budget | sort -n | tr '\n' ' ')" "5 99 "
# an import never switches observer mode off
jq 'del(.observer)' "$doc" > "$st/doc2.json"; run settings_import "$st/doc2.json" 1 >/dev/null
expect "observer mode stays on" "$([ -e "$DEPLOYS_CONFIG/readonly" ] && echo on)" on
# bad team repo line: refused, nothing written
jq '.text["team-repos"] = "acme/ok\n../etc/passwd\n"' "$doc" > "$st/bad.json"; echo '{"budget":1}' > "$DEPLOYS_CONFIG/budget.json"
run settings_import "$st/bad.json" 1 >/dev/null 2>&1; expect "a bad repo line is refused" "$?" 1
expect "nothing written by the refused import" "$(cat "$DEPLOYS_CONFIG/budget.json")" '{"budget":1}'
jq '.text.other = "x"' "$doc" > "$st/bad2.json"; run settings_import "$st/bad2.json" 1 >/dev/null 2>&1; expect "an unknown text name is refused" "$?" 1
# a stop in the middle: the second target cannot be written (a directory is in its way) -> nothing was replaced
cfg c; echo '{"budget":7}' > "$DEPLOYS_CONFIG/budget.json"; mkdir -p "$DEPLOYS_CONFIG/groups.json.tmp.$$"
printf '{"deployCenterSettings":1,"files":{"budget.json":{"budget":8},"groups.json":{"g":1}}}' > "$st/two.json"
run settings_import "$st/two.json" 1 >/dev/null 2>&1; rc=$?
expect "all or nothing: fails" "$([ "$rc" != 0 ] && echo failed)" failed
expect "all or nothing: first file untouched" "$(cat "$DEPLOYS_CONFIG/budget.json")" '{"budget":7}'
rmdir "$DEPLOYS_CONFIG/groups.json.tmp.$$"
# backup: a damaged file is carried over from the last backup, said, and the exit code is 1
cfg d; echo '{"rules":[1]}' > "$DEPLOYS_CONFIG/rules.json"; echo '{"budget":3}' > "$DEPLOYS_CONFIG/budget.json"
bd="$st/d/bk"; run settings_backup "$bd" 14 >/dev/null 2>&1; expect "a clean backup ends 0" "$?" 0
expect "no problem note after a clean backup" "$(ls "$DEPLOYS_CONFIG/settings-backup-problem.json" 2>/dev/null | wc -l | tr -d ' ')" 0
echo 'damaged {' > "$DEPLOYS_CONFIG/rules.json"; echo '{"budget":4}' > "$DEPLOYS_CONFIG/budget.json"; sleep 1
out="$(DEPLOYS_NOTIFY=0 run settings_backup "$bd" 14 2>&1)"; rc=$?
expect "a damaged file: exit 1" "$rc" 1
has "says what was taken over" "$out" "rules.json"
newest="$(ls "$bd" | sort | tail -n 1)"
expect "the newest backup still holds rules.json from the last one" "$(jq -c '.files["rules.json"]' "$bd/$newest")" '{"rules":[1]}'
expect "and the new budget" "$(jq -c '.files["budget.json"]' "$bd/$newest")" '{"budget":4}'
has "doctor says it" "$(run settings_backup_doctor)" "incomplete"
echo '{"rules":[2]}' > "$DEPLOYS_CONFIG/rules.json"; sleep 1; run settings_backup "$bd" 14 >/dev/null 2>&1
expect "a complete backup clears the note" "$(run settings_backup_doctor)" ""

# --- 7 session-actions: reads and stash are no damage, a real deploy and push are
sa="$tmp/sa"; mkdir -p "$sa/p"; export DEPLOYS_CLAUDE_PROJECTS="$sa"
nowt="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
sline() { jq -nc --arg t "$nowt" "$@"; }
sbash() { sline --arg i "$1" --arg c "$2" '{type:"assistant", timestamp:$t, cwd:"/made/up/shop", message:{id:$i, content:[{type:"tool_use", id:$i, name:"Bash", input:{command:$c}}]}}'; }
sres() { sline --arg i "$1" '{type:"user", timestamp:$t, message:{role:"user", content:[{type:"tool_result", tool_use_id:$i, content:"ok", is_error:false}]}}'; }
n=0; { for c in "deploys deploy-diff shop" "deploys rollback-prs" "deploys deploy-changed" "git stash push -m x" "git -C /x stash push" "deploys deploy shop --yes" "deploys vercel rollback shop" "deploys deploy-changed --yes" "git push origin main" "deploys deploy"; do
  n=$((n+1)); sbash "i$n" "$c"; sres "i$n"; done; } > "$sa/p/s1.jsonl"
out="$(run x_session_actions_main --json 2>/dev/null)"
expect "only the real ones count" "$(jq -c '.actions | map(.command) | sort' <<<"$out")" '["deploys deploy","deploys deploy shop --yes","deploys deploy-changed --yes","deploys vercel rollback shop","git push origin main"]'

# --- review follow-ups
printf '{"buildCommand":"fakebuild"}' > "$p/vercel.json"; here="$PWD"
out="$(cd "$tmp" && CDPATH=. DEPLOYS_LIB=1 bash -c ". '$here/deploys' 2>/dev/null; x_preflight_main proj --yes" 2>&1)"
has "preflight with CDPATH set" "$out" "fakebuild-ran"
out="$(run x_provider_status_main --all --json 2>/dev/null)"
expect "--all names link-only hosts" "$(jq -r '[.providers[].provider] | index("heroku") != null' <<<"$out")" true
run x_provider_status_main add pages https://x.example.com >/dev/null 2>&1; expect "a command name is no page name" "$?" 2
run x_provider_status_main add keep1 https://a.example.com >/dev/null 2>&1; run x_provider_status_main add keep2 https://b.example.com >/dev/null 2>&1
run x_provider_status_main remove '.*' >/dev/null 2>&1; expect "remove takes no pattern" "$(wc -l < "$DEPLOYS_CONFIG/status-pages.txt" | tr -d ' ')" 2
sb() { sbash "$1" "$2"; sres "$1"; }
{ sb p1 "git push origin main
git stash push -m saved"; sb p2 "git -C stash push origin main"; sb p3 "git stash push -m x"; sb p4 "deploys deploy; echo done"; sb p5 "git -c user.name=x push --force origin x"; } > "$sa/p/s1.jsonl"
out="$(run x_session_actions_main --json 2>/dev/null)"
expect "push next to a stash, -C stash dir, separators, -c option" "$(jq -c '.actions | map(.kind) | sort' <<<"$out")" '["deploy","force","push","push"]'
cfg e; printf 'acme/team' > "$DEPLOYS_CONFIG/team-repos"
printf '{"deployCenterSettings":1,"files":{},"text":{"team-repos":"acme/docs\\n"}}' > "$st/nl.json"; run settings_import "$st/nl.json" 1 >/dev/null
expect "no trailing newline: repos stay apart" "$(tr '\n' ' ' < "$DEPLOYS_CONFIG/team-repos")" "acme/team acme/docs "
printf '{"deployCenterSettings":1,"files":{},"text":{"team-repos":"acme/ghp_abcdefgh12345678\\n"}}' > "$st/key.json"; run settings_import "$st/key.json" 1 >/dev/null 2>&1; expect "a key-like repo line is refused" "$?" 1
printf 'acme/ghp_abcdefgh12345678\nacme/ok\n' > "$DEPLOYS_CONFIG/team-repos"
expect "export leaves a key-like repo line out" "$(run settings_export_doc 2>/dev/null | jq -j '.text["team-repos"]' | tr '\n' ' ')" "acme/ok "
# a damaged file whose good copy is only in an older backup
cfg f; bd="$st/f/bk"; echo '{"rules":[1]}' > "$DEPLOYS_CONFIG/rules.json"; run settings_backup "$bd" 14 >/dev/null 2>&1; sleep 1
rm "$DEPLOYS_CONFIG/rules.json"; echo '{"budget":1}' > "$DEPLOYS_CONFIG/budget.json"; run settings_backup "$bd" 14 >/dev/null 2>&1; sleep 1
echo 'damaged {' > "$DEPLOYS_CONFIG/rules.json"; DEPLOYS_NOTIFY=0 run settings_backup "$bd" 14 >/dev/null 2>&1
expect "older backup used for the good copy" "$(jq -c '.files["rules.json"]' "$bd/$(ls "$bd" | sort | tail -n 1)")" '{"rules":[1]}'
exit "$fails"
