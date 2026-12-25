#!/bin/bash
# deploys runtimes (lib/x-runtimes.sh): pinned Node and Python versions and their end of support, with a stand-in gh
# and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1796000000   # 2026-11-30
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
for a; do u="$a"; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop/contents/.nvmrc) printf 'v20.11.1\n' ;;
  repos/acme/shop/contents/package.json) echo '{"engines":{"node":">=22"}}' ;;
  repos/acme/docs/contents/package.json) echo '{"name":"docs","engines":{"node":"^24.1 || ^26"}}' ;;
  repos/acme/api/contents/.python-version) printf '3.10.14\n' ;;
  repos/acme/api/contents/.tool-versions) printf 'nodejs 22.3.0\npython 3.12.1\n' ;;
  repos/acme/old/contents/.node-version) printf 'lts/gallium\n' ;;
  repos/acme/odd/contents/.nvmrc) printf 'node\n' ;;
  repos/acme/ml/contents/runtime.txt) printf 'python-3.13.0\n' ;;
  *) echo '{"message":"Not Found"}'; echo 'gh: Not Found (HTTP 404)' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    vercel_call() { echo "$1" >> "$GH_LOG.vercel"; case "$1" in
      /v9/projects/shop) echo "{\"nodeVersion\":\"22.x\"}" ;;
      /v9/projects/shop-staging) echo "{\"nodeVersion\":\"20.x\"}" ;;
      /v9/projects/old) echo "{}" ;;
      *) return 1 ;; esac; }
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},
      {\"platform\":\"vercel\",\"name\":\"shop-staging\",\"repo\":\"acme/shop\"},
      {\"platform\":\"netlify\",\"name\":\"docs\",\"repo\":\"acme/docs\"},
      {\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"vercel\",\"name\":\"old\",\"repo\":\"acme/old\"},
      {\"platform\":\"vercel\",\"name\":\"odd\",\"repo\":\"acme/odd\"},
      {\"platform\":\"render\",\"name\":\"ml\",\"repo\":\"acme/ml\"},
      {\"platform\":\"vercel\",\"name\":\"bare\",\"repo\":\"acme/bare\"},
      {\"platform\":\"vercel\",\"name\":\"loose\",\"repo\":null}]"; }
    json="$1"; shift; x_runtimes_main "$@"' _ "$@"
}
pins() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; rt_pins "$1" "$2"' _ "$1" "$2"; }
expect "pins: .nvmrc with a comment" "$(pins .nvmrc $'\n  18.19.0 # lts\n')" $'node\t18.19.0'
expect "pins: engines" "$(pins package.json '{"engines":{"node":">=20 <23"}}')" $'node\t>=20 <23'
expect "pins: no engines" "$(pins package.json '{"name":"x"}')" ""
expect "pins: .tool-versions" "$(pins .tool-versions $'ruby 3.3.0\nnodejs 22.1.0\npython 3.11.9')" $'node\t22.1.0\npython\t3.11.9'
expect "pins: runtime.txt" "$(pins runtime.txt 'python-3.9.18')" $'python\t3.9.18'
j="$(run 1)"; rc=$?
expect "ended first, then soon, ok, unknown" "$(jq -c '.projects | map([.name, .runtime, .version, .state])' <<<"$j")" \
  '[["old","node","16","ended"],["shop","node","20","ended"],["shop-staging","node","20","ended"],["api","node","22","ok"],["api","python","3.12","ok"],["docs","node","26","ok"],["ml","python","3.13","ok"],["bare",null,null,"unknown"],["odd","node",null,"unknown"]]'
expect "the first file wins: .nvmrc over engines" "$(jq -r '.projects[] | select(.name == "shop") | .source' <<<"$j")" ".nvmrc"
expect "ended: days ago" "$(jq -c '.projects[1] | [.eol, .daysLeft]' <<<"$j")" '["2026-04-30",-214]'
expect "the project without a repo is counted" "$(jq .noRepo <<<"$j")" "1"
expect "problems" "$(jq .problems <<<"$j")" "3"
expect "exit 1 with a problem" "$rc" "1"
expect "one repo is read once" "$(grep -c 'repos/acme/shop/contents/.nvmrc' "$GH_LOG")" "1"
: > "$GH_LOG"; run 1 >/dev/null
expect "answers are kept for a day" "$(wc -l < "$GH_LOG" | tr -d ' ')" "0"
run 1 --refresh >/dev/null
expect "--refresh asks again" "$(grep -c 'acme/shop/contents/.nvmrc' "$GH_LOG")" "1"
expect "--warn 200: Node 22 (April 2027) warns" "$(run 1 --warn 200 | jq -c '[.projects[] | select(.state == "warn") | [.name, .runtime]]')" '[["api","node"]]'
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
o="$(run 0)"
has "text: ended" "$o" "vercel:shop  Node 20 (.nvmrc: v20.11.1)  SUPPORT ENDED 2026-04-30, 214 days ago"
has "text: lts name" "$o" "vercel:old  Node 16 (.node-version: lts/gallium)"
has "text: nothing pinned" "$o" "vercel:bare  no version pinned in acme/bare"
has "text: unread" "$o" 'vercel:odd  node "node" (.nvmrc): version not read'
has "text: changes nothing" "$o" "nothing was changed here"
run 1 --warn 0 >/dev/null 2>&1; expect "--warn 0 is refused" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
# The Node.js setting at Vercel against the repo's pin (shop: .nvmrc 20, engines ">=22" is open, so not compared).
rm -f "$DEPLOYS_CONFIG/runtimes-cache.json"
j="$(run 1)"
expect "vercel: the setting is on the Node row, an open engines range is not compared" \
  "$(jq -c '[.projects[] | select(.name | startswith("shop")) | [.setting, .differs]]' <<<"$j")" '[["22",null],["20",null]]'
expect "vercel: a setting that is not read is named" "$(jq -c .settingUnread <<<"$j")" '["bare","odd","old"]'
expect "vercel: other hosts are not asked" "$(grep -c 'projects/api\|projects/docs' "$GH_LOG.vercel")" "0"
: > "$GH_LOG.vercel"; run 1 >/dev/null
expect "vercel: a setting is kept for a day" "$(grep -c 'projects/shop' "$GH_LOG.vercel")" "0"
vs() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; rt_from "$1" 1796000000 90' _ "[{\"platform\":\"vercel\",\"name\":\"a\",\"repo\":\"acme/a\",\"python\":null,$1}]"; }
d="$(vs '"setting":"22","engines":null,"node":{"spec":"24.1.0","source":".nvmrc"}')"
expect "differs: the setting decides, not .nvmrc" "$(jq -c '[.differences, .projects[0].differs]' <<<"$d")" '[1,{"builds":"22","from":"setting"}]'
expect "differs: engines overrides the setting" \
  "$(vs '"setting":"22","engines":"24.x","node":{"spec":"22","source":".nvmrc"}' | jq -c .projects[0].differs)" '{"builds":"24","from":"engines"}'
expect "same major: no difference" "$(vs '"setting":"22","engines":null,"node":{"spec":"22.3.0","source":".nvmrc"}' | jq .differences)" "0"
expect "engines alone: nothing to differ from" "$(vs '"setting":"22","engines":"24.x","node":{"spec":"24.x","source":"package.json"}' | jq .differences)" "0"
o="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; rt_print "$1"' _ "$d")"
has "text: differs" "$o" "DIFFERS: Vercel builds with Node 22 (the project setting; it does not read .nvmrc)"
# without gh
# Part days: half a day before the end is "in 1 day", half a day after it is "ended today" (round 61).
expect "half a day before the end: 1 day, warn" "$(rm -f "$DEPLOYS_CONFIG/runtimes-cache.json"; DEPLOYS_NOW=1777464000 run 1 --exit-zero | jq -c '[.projects[] | select(.name == "shop") | .daysLeft, .state]')" '[1,"warn"]'
o="$(rm -f "$DEPLOYS_CONFIG/runtimes-cache.json"; DEPLOYS_NOW=1777550000 run 0 --exit-zero)"
has "half a day after: ended today" "$o" "SUPPORT ENDED 2026-04-30, today"
rm -f "$DEPLOYS_CONFIG/runtimes-cache.json"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
exit 4
G
rm -f "$DEPLOYS_CONFIG/runtimes-cache.json"
j="$(run 1)"; rc=$?
expect "a gh that fails: named as not readable, not as unpinned" "$(jq -c '[(.projects | length), (.unreadable | length > 0)]' <<<"$j")" '[0,true]'
expect "a gh that fails: exit 1" "$rc" "1"
expect "a gh that fails: nothing is kept" "$(cat "$DEPLOYS_CONFIG/runtimes-cache.json")" "{}"
# engines ranges: the newest major allowed counts, an open range is not ended.
r() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; . lib/x-runtimes.sh; rt_from "$1" 1796000000 90 | jq -c "[.projects[] | [.version, .state]]"' _ "[{\"platform\":\"v\",\"name\":\"a\",\"repo\":\"o/r\",\"node\":{\"spec\":\"$1\",\"source\":\"package.json\"},\"python\":null}]"; }
expect ">=18 is open, not ended" "$(r '>=18')" '[["18+","ok"]]'
expect "^16 || ^24: the newest" "$(r '^16 || ^24')" '[["24","ok"]]'
expect ">=18 <23: below the bound" "$(r '>=18 <23')" '[["22","ok"]]'
exit "$fails"
