#!/bin/bash
# deploys dora (lib/x-dora.sh): the four DORA metrics from a made-up journal, with a stand-in gh for merge times.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000   # 2026-09-21T14:13:20Z
cat > "$DEPLOYS_JOURNAL" <<'J'
{"at":"2026-09-10T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":41,"title":"Tax fix"},{"n":42,"title":"Cart"}]}
{"at":"2026-09-10T10:05:00Z","platform":"Vercel","name":"shop","result":"live","seconds":300}
{"at":"2026-09-12T10:00:00Z","platform":"Vercel","name":"shop","result":"live","seconds":200}
{"at":"2026-09-12T12:00:00Z","platform":"Vercel","name":"shop","result":"rollback"}
{"at":"2026-09-14T09:00:00Z","platform":"Render","name":"api","result":"failed"}
{"at":"2026-09-14T09:30:00Z","platform":"Render","name":"api","result":"live"}
{"at":"2026-09-15T08:00:00Z","platform":"Render","name":"api","result":"failed"}
{"at":"2026-09-15T10:00:00Z","platform":"Render","name":"api","result":"live"}
{"at":"2026-09-16T10:00:00Z","platform":"Vercel","name":"shop","result":"other","detail":"Started","repo":"acme/shop","prs":[{"n":43,"title":"Never live"}]}
{"at":"2026-09-16T10:04:00Z","platform":"Vercel","name":"shop","result":"failed"}
{"at":"2026-01-01T10:00:00Z","platform":"Vercel","name":"shop","result":"live"}
J
mkdir -p "$tmp/bin"
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
echo "$*" >> "$GH_LOG"
case "$*" in
  *acme/shop/pulls/41*) echo "2026-09-09T10:05:00Z" ;;
  *acme/shop/pulls/42*) echo "2026-09-10T09:05:00Z" ;;
  *acme/shop/pulls/43*) echo "2026-09-16T09:00:00Z" ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log"
run() { PATH="$tmp/bin:$PATH" bash ./deploys dora "$@"; }
j="$(run --json)"
expect "deploys and per day" "$(jq -c '[.deploys, .perDay]' <<<"$j")" "[4,0.13]"
expect "lead time: median of merge → live (24h and 1h)" "$(jq -c '[.leadTime, .leadSamples]' <<<"$j")" "[45000,2]"
expect "change failure rate: one of four rolled back" "$(jq -c '[.changeFailureRate, .rolledBack]' <<<"$j")" "[25,1]"
expect "time to restore: median of 30m and 2h" "$(jq -c '[.timeToRestore, .restores]' <<<"$j")" "[4500,2]"
expect "bands" "$(jq -c '.bands' <<<"$j")" '{"frequency":"medium","leadTime":"elite","changeFailureRate":"low","timeToRestore":"high"}'
expect "merge times are kept" "$(jq -c 'keys' "$DEPLOYS_CONFIG/dora-cache.json")" '["acme/shop#41","acme/shop#42","acme/shop#43"]'
: > "$GH_LOG"; run --json >/dev/null
expect "and not asked again" "$(wc -l < "$GH_LOG" | tr -d ' ')" "0"
rm -f "$DEPLOYS_CONFIG/dora-cache.json"
expect "--offline: lead time unknown, gh not asked" "$(run --offline --json | jq -c '[.leadTime, .bands.leadTime]'; wc -l < "$GH_LOG" | tr -d ' ')" "[null,null]
0"
expect "--project api" "$(run --project api --json | jq -c '[.deploys, .changeFailureRate, .timeToRestore]')" "[2,0,4500]"
o="$(run)"
has "text: heading" "$o" "DORA metrics, last 30 days:"
has "text: frequency" "$o" "deployment frequency: 4 live, 0.13 a day  [medium]"
has "text: lead time" "$o" "lead time for changes: 12.5h median, 2 pull requests  [elite]"
has "text: cfr" "$o" "change failure rate: 25% (1 rolled back)  [low]"
has "text: restore" "$o" "time to restore: 1.2h median, 2 failures  [high]"
has "markdown" "$(run --markdown)" "## DORA metrics, last 30 days"
has "an empty period" "$(run --days 1)" "change failure rate: unknown (nothing went live)"
bash ./deploys dora --days 0 >/dev/null 2>&1; expect "--days 0 is refused" "$?" "2"
bash ./deploys dora --bogus >/dev/null 2>&1; expect "unknown option" "$?" "2"
has "more lists it" "$(cli more)" "dora"
exit "$fails"
