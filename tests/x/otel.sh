#!/bin/bash
# deploys otel (lib/x-otel.sh): spans from a made-up journal; curl is a stand-in, nothing is sent anywhere.
. "$(dirname "$0")/lib.sh"
set +e
at() { jq -rn --argjson b "$1" 'now - $b | floor | todate'; }
{ printf '{"at":"%s","platform":"Vercel","name":"shop","result":"live","seconds":90,"sha":"0123456789abcdef0123456789abcdef01234567","detail":"secret text"}\n' "$(at 3600)"
  printf '{"at":"%s","platform":"Render","name":"api","result":"failed","seconds":null}\n' "$(at 1800)"
  printf '{"at":"%s","platform":"Vercel","name":"shop","result":"other","detail":"Started by hand"}\n' "$(at 3700)"
  printf '{"at":"%s","platform":"cli","name":"disk","result":"live"}\n' "$(at 1000)"
  printf '{"at":"%s","platform":"Vercel","name":"old","result":"live"}\n' "$(at 200000)"
  echo 'not json'; } > "$DEPLOYS_JOURNAL"
o="$(cli otel)"; S='.resourceSpans[0].scopeSpans[0].spans'
expect "a span per finished deploy, no starts, upkeep or old lines" "$(jq -c "[$S[].name]" <<<"$o")" '["deploy shop","deploy api"]'
expect "the length is the build's" "$(jq "$S[0] | (.endTimeUnixNano[:-9] | tonumber) - (.startTimeUnixNano[:-9] | tonumber)" <<<"$o")" 90
expect "a failure is an error, a success ok" "$(jq -c "[$S[].status.code]" <<<"$o")" '[1,2]'
expect "ids have the right length" "$(jq -c "[$S[] | (.traceId | length), (.spanId | length)] | unique" <<<"$o")" '[16,32]'
expect "the same ids every time" "$(jq -c "[$S[].traceId]" <<<"$o")" "$(cli otel | jq -c "[$S[].traceId]")"
expect "details stay here" "$(grep -c 'secret text' <<<"$o")" 0
expect "--project" "$(cli otel --project api | jq -c "[$S[].name]")" '["deploy api"]'

mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
echo "$*" >> "$CURL_LOG"; cat >> "$CURL_LOG.stdin"
printf '%s\n%s' "${CURL_ANS:-{\}}" "${CURL_CODE:-200}"
SH
chmod +x "$tmp/bin/curl"; export PATH="$tmp/bin:$PATH" CURL_LOG="$tmp/curl"; : > "$CURL_LOG"
cli otel --send >/dev/null 2>&1; expect "no collector: exit 1" "$?" 1
export OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318/ OTEL_EXPORTER_OTLP_HEADERS="Authorization=Bearer%20tok-fixture"
expect "without --yes only what would go" "$(cli otel --send)" "Would send 2 deploy(s) to http://localhost:4318/v1/traces. Do it: add --yes"
expect "and nothing is sent" "$(wc -c < "$CURL_LOG" | tr -d ' ')" 0
DEPLOYS_READONLY=1 cli otel --send --yes >/dev/null 2>&1; expect "observer mode sends nothing" "$?:$(wc -c < "$CURL_LOG" | tr -d ' ')" 1:0
CURL_CODE=400 cli otel --send --yes >/dev/null 2>&1; expect "a refusal is an error and is not remembered" "$?:$([ -e "$DEPLOYS_CONFIG/otel-sent.json" ] && echo yes)" "1:"
expect "--yes sends" "$(cli otel --send --yes)" "Sent 2 deploy(s) to http://localhost:4318/v1/traces."
expect "the header is on stdin, not an argument" "$(grep -c 'Bearer tok-fixture' "$CURL_LOG.stdin" | sed 's/^[1-9].*/yes/'):$(grep -c tok-fixture "$CURL_LOG")" yes:0
expect "each deploy goes once" "$(cli otel --send --yes)" "No finished deploy to send."
last="$(tail -n 1 "$DEPLOYS_CONFIG/history.jsonl")"; jq -c '.name = "twin"' <<<"$last" >> "$DEPLOYS_CONFIG/history.jsonl"
expect "a second deploy of the same second still goes, alone" "$(cli otel --send --yes):$(cli otel --send --yes)" "Sent 1 deploy(s) to http://localhost:4318/v1/traces.:No finished deploy to send."
sed -i.bak '$d' "$DEPLOYS_CONFIG/history.jsonl"
has "rejected spans of a 2xx are an error" "$(CURL_ANS='{"partialSuccess":{"rejectedSpans":"1","errorMessage":"too old"}}' cli otel --send --again --yes 2>&1; echo "rc=$?")" "rejected 1 of 2 deploy(s): too old. They are not sent again without --again.
rc=1"
: > "$CURL_LOG"; DEPLOYS_COOLIFY_ALLOW_HTTP=1 OTEL_EXPORTER_OTLP_ENDPOINT=http://otel.example.test cli otel --send --yes >/dev/null 2>&1
expect "plain http allowed for Coolify is not allowed for the collector" "$(grep -c -- '--proto =https ' "$CURL_LOG"):$(grep -c -- '--proto =http,https' "$CURL_LOG")" 1:0
x="$(bash -x ./deploys otel --send --again --yes 2>&1)"
expect "bash -x: the trace has no credential and goes on afterwards" "$(grep -c 'tok-fixture' <<<"$x"):$(grep -c '^+* *echo .Sent 2' <<<"$x")" 0:1
has "--again" "$(cli otel --send --again --yes)" "Sent 2"
OTEL_EXPORTER_OTLP_HEADERS="a=1,b=2" cli otel --send --again --yes >/dev/null 2>&1; expect "two headers are refused" "$?" 1
OTEL_EXPORTER_OTLP_ENDPOINT='https://x.test/?a=b' cli otel --send >/dev/null 2>&1; expect "an address with a query is refused" "$?" 1
cli otel --days 0 >/dev/null 2>&1; expect "--days 0: exit 2" "$?" 2
cli otel --yes >/dev/null 2>&1; expect "--yes without --send: exit 2" "$?" 2
[ "$fails" = 0 ]
