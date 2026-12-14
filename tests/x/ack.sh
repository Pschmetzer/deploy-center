#!/bin/bash
# deploys ack (lib/x-ack.sh) and how failing and handover show it: made-up journal.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","detail":"%s"}\n' "$(at "$1")" "$2" "$3" "$4" "${5:-x}"; }
j="$(
  ln $((now - 9*h)) vercel web failed "first"; ln $((now - 8*h)) cli web ack "an old ack"
  ln $((now - 7*h)) vercel web live; ln $((now - 6*h)) vercel web failed "build error"     # a new failure: the old ack is over
  ln $((now - 5*h)) render api failed "oops"; ln $((now - 4*h)) cli api ack "on it, cache"
)"
o="$(failing_from "$now" <<<"$j")"
expect "api is acknowledged, web is not (its ack was for an older failure)" "$(jq -c '[.projects[] | [.name, (.ack.text // null)]]' <<<"$o")" '[["api","on it, cache"],["web",null]]'
expect "the counts" "$(jq -c '[.failing, .acknowledged]' <<<"$o")" "[2,1]"
expect "--unacked leaves api out" "$(failing_from "$now" unacked <<<"$j" | jq -c '[.projects[].name]')" '["web"]'
has "failing text" "$(failing_print <<<"$o")" "render/api  for 5 h  (oops)  acknowledged: on it, cache"
has "handover text" "$(handover_from "$now" 24 '{}' <<<"$j" | handover_print)" "render/api  since $(at $((now - 5*h)))  (oops)  acknowledged: on it, cache"
# the command, on the real clock
echo "$j" > "$DEPLOYS_JOURNAL"
cli ack web >/dev/null 2>&1; expect "cli: no text, usage" "$?" "2"
cli ack blog "why" >/dev/null 2>&1; expect "cli: a project that does not fail is refused" "$?" "1"
cli ack 'we b' "why" >/dev/null 2>&1; expect "cli: a bad name is refused" "$?" "1"
cli ack web "token sk-ant-api03-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" >/dev/null 2>&1; expect "cli: a secret is refused" "$?" "1"
has "cli: ack web" "$(cli ack web "looking at the lockfile")" "Acknowledged for web: looking at the lockfile"
expect "cli: the journal line" "$(tail -n 1 "$DEPLOYS_JOURNAL" | jq -c '[.platform, .name, .result, .detail]')" '["Vercel","web","ack","looking at the lockfile"]'
expect "cli: failing shows both acknowledged" "$(cli failing --json | jq -c '[.failing, .acknowledged]')" "[2,2]"
cli failing --unacked >/dev/null 2>&1; expect "cli: --unacked with every failure acknowledged exits 0" "$?" "0"
cli failing >/dev/null 2>&1; expect "cli: failing still exits 1" "$?" "1"
t=$(date +%s); { ln $((t - 120)) cli web ack "older"; ln $((t - 60)) vercel web failed "again"; } > "$tmp/j2"; cat "$tmp/j2" > "$DEPLOYS_JOURNAL"
expect "cli: a new failure needs a new ack" "$(cli failing --unacked --json | jq -c '[.projects[].name]')" '["web"]'
ln $((t - 30)) netlify web failed x >> "$DEPLOYS_JOURNAL"
cli ack web "which one" >/dev/null 2>&1; expect "cli: the same name failing on two platforms is refused" "$?" "1"
has "cli: and names both" "$(cli ack web "which one" 2>&1)" "netlify/web"
has "cli: one of them by platform" "$(cli ack netlify/web "the netlify one")" "Acknowledged for web"
expect "cli: only that platform is acknowledged" "$(cli failing --unacked --json | jq -c '[.projects[].project]')" '["vercel/web"]'
has "more lists it" "$(cli more)" "ack"
exit "$fails"
