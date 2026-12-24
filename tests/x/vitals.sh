#!/bin/bash
# deploys vitals (lib/x-vitals.sh): kept figures against new ones, with a stand-in lighthouse.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin"
# Each run takes the next line of $LH: score lcp cls tbt fcp.
cat > "$tmp/bin/lighthouse" <<'L'
#!/bin/bash
echo "$*" >> "$LH.args"
line="$(head -n 1 "$LH")"; tail -n +2 "$LH" > "$LH.rest"; mv "$LH.rest" "$LH"
[ -n "$line" ] || { echo "Unable to connect to Chrome" >&2; exit 1; }
read -r s l c t f <<<"$line"
printf '{"categories":{"performance":{"score":%s}},"audits":{"largest-contentful-paint":{"numericValue":%s},"cumulative-layout-shift":{"numericValue":%s},"total-blocking-time":{"numericValue":%s},"first-contentful-paint":{"numericValue":%s}}}' "$s" "$l" "$c" "$t" "$f"
L
chmod +x "$tmp/bin/lighthouse"
export PATH="$tmp/bin:$PATH" LH="$tmp/lh"

out="$(cli vitals https://shop.example 2>&1)"; rc=$?
expect "nothing kept: exit 3" "$rc" 3; has "and says how" "$out" "--save"

printf '0.9 1000 0.01 50 800\n0.92 1100 0.01 60 800\n0.5 9000 0.5 900 4000\n' > "$LH"
has "save" "$(cli vitals https://shop.example/ --save 2>&1)" "Kept for https://shop.example: score 90."
expect "three runs, the median" "$(jq -r '.["https://shop.example"].lcp' "$DEPLOYS_CONFIG/vitals.json")" 1100

printf '0.91 1150 0.02 70 820\n' > "$LH"
out="$(cli vitals https://shop.example --runs 1 2>&1)"; expect "small moves are not worse" "$?" 0
has "says so" "$out" "Nothing got worse."

printf '0.7 2400 0.2 400 900\n' > "$LH"
out="$(cli vitals https://shop.example --runs 1 --json)"; expect "worse: exit 1" "$?" 1
expect "names what got worse" "$(jq -c .worse <<<"$out")" '["score","lcp","cls","tbt"]'
expect "the baseline stays" "$(jq -r '.["https://shop.example"].score' "$DEPLOYS_CONFIG/vitals.json")" 90

printf '0.9 1000 0 0 500\n0.9 2000 0 0 500\n' > "$LH"
out="$(cli vitals --before https://old.example --after https://shop.example --runs 1)"; expect "two addresses" "$?" 1
has "names it" "$out" "Worse: largest contentful paint"

: > "$LH"
out="$(cli vitals https://shop.example --runs 1 2>&1)"; expect "lighthouse failed: exit 3" "$?" 3
has "with its reason" "$out" "Unable to connect to Chrome"
cli vitals 2>/dev/null; expect "no target is usage" "$?" 2
cli vitals --before https://a.example >/dev/null 2>&1; expect "--before alone is usage" "$?" 2

# A PATH without any lighthouse.
mkdir -p "$tmp/plain"; for c in bash jq dirname sed grep cat date mktemp rm mkdir head tail cut tr uname id ls awk sort wc env readlink basename; do p="$(command -v "$c")" && ln -s "$p" "$tmp/plain/$c"; done
out="$(PATH="$tmp/plain:/usr/bin:/bin" cli vitals https://shop.example 2>&1)"
if PATH="$tmp/plain:/usr/bin:/bin" command -v lighthouse >/dev/null 2>&1; then ok "skipped: lighthouse is in /usr/bin"
else has "a missing tool is said" "$out" "lighthouse is not installed: npm i -g lighthouse"; fi
[ "$fails" = 0 ]
