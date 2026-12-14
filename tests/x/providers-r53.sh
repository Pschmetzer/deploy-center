#!/bin/bash
# Round 53 (docs/IDEEN-53.md): Cloudflare preview vs production, Deno past 20 previews, GitHub Pages
# without a recent success, headers-check status line. Stand-in calls only, no network.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set +e

# Cloudflare: a newer failed preview must not become the row's phase or latest deploy.
out="$(bash -c 'set -euo pipefail; . providers/cloudflare.sh
  cloudflare_account() { echo acc1; }; cf_selftests() { echo "{}"; }
  cf_projects() { echo "[{\"name\":\"site\",\"id\":\"u1\",\"source\":{\"type\":\"github\",\"config\":{\"owner\":\"acme\",\"repo_name\":\"site\",\"production_branch\":\"main\"}},
    \"canonical_deployment\":{\"id\":\"d-live\",\"environment\":\"production\",\"created_on\":\"2026-01-01T00:00:00Z\",\"latest_stage\":{\"name\":\"deploy\",\"status\":\"success\"},\"deployment_trigger\":{\"metadata\":{\"commit_hash\":\"aaa\"}}},
    \"latest_deployment\":{\"id\":\"d-prev\",\"environment\":\"preview\",\"created_on\":\"2026-01-02T00:00:00Z\",\"latest_stage\":{\"name\":\"build\",\"status\":\"failure\"},\"deployment_trigger\":{\"metadata\":{\"commit_hash\":\"bbb\"}}}}]"; }
  cloudflare_json' 2>&1)"
expect "cloudflare: a preview is not the production state" "$(jq -c '.[0] | [.phase, .latestId, .latestSha, .lastSha]' <<<"$out")" '["ready","d-live","aaa","aaa"]'

# Deno: 20 preview deployments in a row; the production one is found in the larger page.
out="$(bash -c 'set -euo pipefail; . providers/deno.sh
  deno_branches() { echo "{}"; }
  deno_deployments() { echo "n=${2:-20}" >&2
    jq -nc --argjson n "${2:-20}" "[range(\$n) as \$i | {id:\"d\(\$i)\", createdAt:\"2026-01-01T00:00:00Z\", status:(if \$i == 25 then \"success\" else \"failed\" end), relatedCommit:{branch:(if \$i == 25 then \"main\" else \"feat\" end), hash:\"h\(\$i)\"}}]"; }
  deno_deployments_prod alpha | jq -c --argjson br "{}" "$DENO_JQ prod(\$br.alpha) | map(.id)"' 2>&1)"
expect "deno: past 20 previews" "$out" "$(printf 'n=20\nn=100\n["d25"]')"

# headers-check: a header value with 405 in it is no refused HEAD.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'C'
#!/bin/bash
for a; do case "$a" in -sSIL) echo HEAD >> "$CURL_LOG" ;; -D) echo GET >> "$CURL_LOG" ;; esac; done
printf 'HTTP/2 200\r\ncontent-length: 4051\r\nx-content-type-options: nosniff\r\n\r\n'
C
chmod +x "$tmp/bin/curl"; export CURL_LOG="$tmp/curl.log"
PATH="$tmp/bin:$PATH" bash -c '. lib/x-headers-check.sh 2>/dev/null; hdrc_fetch https://shop.example.com' >/dev/null
expect "headers-check: only the status line decides" "$(tr '\n' ' ' < "$CURL_LOG")" "HEAD "

[ "$fails" -eq 0 ] && echo "All round 53 provider tests passed." || { echo "$fails failed"; exit 1; }
