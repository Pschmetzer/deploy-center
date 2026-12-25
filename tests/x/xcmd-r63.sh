#!/bin/bash
# Round 63 (docs/IDEEN-63.md): deps-drift, cookie-check, stale-previews, tips, mixed-content (pr-lead: tests/x/pr-lead.sh).
# Stand-ins only; no network, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }

# deps-drift: a cache entry of the wrong shape is asked again, not a jq error.
mkdir -p "$tmp/bin"
printf '#!/bin/bash\ncase "$*" in *package.json*) echo %s ;; *) exit 1 ;; esac\n' "'{\"dependencies\":{\"react\":\"^18.2.0\"}}'" > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
for c in '{"acme/a":{"at":"yesterday","deps":null}}' '{"acme/a":5}' '{"acme/a":{"at":1,"deps":"x"}}'; do
  printf '%s' "$c" > "$DEPLOYS_CONFIG/deps-cache.json"
  o="$(PATH="$tmp/bin:$PATH" strict 'all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"a\",\"repo\":\"acme/a\"}]"; }; x_deps_drift_main' 2>&1)"; rc=$?
  expect "deps-drift: cache $c: no jq error" "$(grep -c 'jq: error' <<<"$o"):$rc" "0:0"
done
expect "deps-drift --package on one major: no drift header" "$(strict 'ddrift_print "$1"' '{"packages":[{"package":"react","newest":"18","majors":[{"major":"18","repos":["acme/a"],"specs":["^18"]}]}]}' | head -1)" "Major versions across the repos:"

# cookie-check: CSRF cookies are readable by scripts on purpose.
r='[{"platform":"vercel","name":"web","url":"https://w","reached":true,"cookies":[{"name":"XSRF-TOKEN","secure":true,"httpOnly":false,"sameSite":"Lax"},{"name":"csrftoken","secure":true,"httpOnly":false,"sameSite":"Lax"},{"name":"session","secure":true,"httpOnly":false,"sameSite":"Lax"}]}]'
o="$(strict 'ck_from "$1"' "$r" 2>&1)"
expect "cookie-check: only the session cookie is weak" "$(jq -c '[.sites[0].cookies[] | select((.problems | length) > 0) | .name]' <<<"$o" 2>/dev/null)" '["session"]'

# stale-previews: one day.
has "stale-previews: 1 day" "$(strict 'stale_print "[]" 0 1')" "newer than 1 day."
has "stale-previews: a pull request gh could not read is unknown, not old" \
  "$(strict 'stale_from "[{\"platform\":\"Vercel\",\"name\":\"shop\",\"previews\":[{\"pr\":7,\"prState\":null,\"at\":0}]}]" 9999999 14 | jq -r ".[0].why"')" "unknown"

# tips: a saved health path or a failed check counts as using verify.
printf '{"vercel:web":"/health"}' > "$DEPLOYS_CONFIG/health-paths.json"
expect "tips: verify counts as used" "$(strict 'tips_used "file:health-paths.json+journal:Check failed" && echo used || echo open')" "used"

# mixed-content: http:// in alt or placeholder text is no resource.
expect "mixed-content: only what loads" "$(strict 'mc_find "$1"' '<img alt="see http://old.example.com" src="https://ok.example/a.png"><input placeholder="http://example.com"><img src="http://cdn.example/x.png">' | cut -f2)" "http://cdn.example/x.png"

[ "$fails" -eq 0 ] && echo "All round 63 tests passed." || { echo "$fails failed"; exit 1; }
