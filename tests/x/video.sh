#!/bin/bash
# deploys video (lib/x-video.sh): list, show, open and check of made-up cuts, with a stand-in `open`.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin" "$tmp/films/my clip/media" "$tmp/films/node_modules/x" "$tmp/films/bad"
printf '#!/bin/bash\nprintf "%%s\\n" "$@" >> "%s/open.log"\n' "$tmp" > "$tmp/bin/open"; chmod +x "$tmp/bin/open"
f="$tmp/films/my clip/edit_decisions.json"
touch "$tmp/films/my clip/media/a.mp4" "$tmp/films/b.mp4"
echo '{"assets":[{"id":"asset-b","path":"b.mp4"}]}' > "$tmp/films/asset_manifest.json"
cat > "$f" <<'J'
{"metadata":{"resolution":"1080x1920"},"cuts":[
 {"id":"one","source":"media/a.mp4","in_seconds":1,"out_seconds":5,"speed":2},
 {"id":"two","source":"asset-b","in_seconds":0,"out_seconds":3,"speed":0},
 {"id":"top","source":"asset-b","in_seconds":0,"out_seconds":9,"layer":"overlay"}]}
J
cp "$f" "$tmp/films/node_modules/x/edit_decisions.json"
echo 'not json' > "$tmp/films/bad/edit_decisions.json"
vd() { PATH="$tmp/bin:$PATH" ./deploys video "$@"; }

j="$(vd list --dir "$tmp/films" --dir "$tmp/films/my clip" --json 2>/dev/null)"
expect "list: once, without node_modules and what is no cut" "$(jq -c 'map([.cuts, .seconds, .format])' <<<"$j")" '[[3,5,"1080x1920"]]'
expect "list: the path" "$(jq -r '.[0].path' <<<"$j")" "$f"
expect "show: lengths, speed 0 is 1, overlay" "$(vd show "$f" --json | jq -c '.cuts | map([.speed, .length, .overlay])')" '[[2,2,false],[1,3,false],[1,9,true]]'
expect "show: text" "$(vd show "$f" | tail -1)" "3 cuts, 5 s, 1080x1920"
expect "check: manifest one folder up" "$(vd check "$f" >/dev/null; echo $?)" 0
vd open "$f" >/dev/null
expect "open: the encoded path" "$(cat "$tmp/open.log")" "deploycenter://video?path=$(jq -rn --arg p "$f" '$p|@uri')"
expect "open: spaces and slashes are encoded" "$(grep -c 'my%20clip%2Fedit_decisions.json' "$tmp/open.log")" 1

echo '{"cuts":[{"id":"x","source":"gone.mp4","in_seconds":2,"out_seconds":2,"speed":-1},{}]}' > "$tmp/films/bad/edit_decisions.json"
o="$(vd check "$tmp/films/bad/edit_decisions.json" --json)"; rc=$?
expect "check: exit 1" "$rc" 1
expect "check: what is wrong" "$(jq -c .problems <<<"$o")" '["cut 1 (x): source not found: gone.mp4","cut 1 (x): out is not after in","cut 1 (x): speed is negative","cut 2: no source","cut 2: out is not after in"]'
expect "check: --exit-zero" "$(vd check "$tmp/films/bad/edit_decisions.json" --exit-zero >/dev/null; echo $?)" 0
echo '{"a":1}' > "$tmp/films/bad/edit_decisions.json"
expect "check: no cuts" "$(vd check "$tmp/films/bad/edit_decisions.json" >/dev/null; echo $?)" 1
expect "show: no cuts" "$(vd show "$tmp/films/bad/edit_decisions.json" >/dev/null 2>&1; echo $?)" 1
c="$(./deploys completion bash)"
expect "completion: the verbs after video" "$(COMP_WORDS=(deploys video ''); COMP_CWORD=2; eval "$c" 2>/dev/null; _deploys; printf '%s ' "${COMPREPLY[@]}")" "list show open check "
exit "$fails"
