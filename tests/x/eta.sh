#!/bin/bash
# deploys eta (lib/x-eta.sh): the time of the waiting deploys from the median build times of a made-up journal.
. "$(dirname "$0")/lib.sh"
set +e
now=$(date +%s)
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"%s","name":"%s","result":"%s","seconds":%s}\n' "$(at "$1")" "$2" "$3" "$4" "$5"; }
{ ln $((now - 9000)) Vercel web live 60; ln $((now - 8000)) Vercel web live 100; ln $((now - 7000)) Vercel web live 80
  ln $((now - 6000)) Render api live 300; ln $((now - 5000)) Render api failed 999; ln $((now - 4000)) Vercel docs live 30; } > "$DEPLOYS_JOURNAL"
j="$(cli eta web api --json)"
expect "medians per project" "$(jq -c '[.projects[] | [.name, .seconds, .builds, .known]]' <<<"$j")" '[["web",80,3,true],["api",300,1,true]]'
expect "one after the other, all at once" "$(jq -c '[.sequential, .parallel]' <<<"$j")" "[380,300]"
j="$(cli eta web blog --json)"
expect "a project without timed builds takes the median of the others" "$(jq -c '.projects[1] | [.seconds, .known]' <<<"$j")" "[80,false]"
expect "and is counted as unknown" "$(jq .unknown <<<"$j")" "1"
expect "platform:name picks that platform" "$(cli eta render:api --json | jq -c '.projects[0] | [.platform, .seconds]')" '["render",300]'
expect "another platform's builds do not count" "$(cli eta render:web --json | jq -c '.projects[0].known')" "false"
o="$(cli eta web api)"
has "text: a line per project" "$o" "web  ≈ 80 s  (median of 3 builds)"
has "text: the totals" "$o" "One after the other ≈ 6.3 min; all at once ≈ 5 min"
: > "$DEPLOYS_JOURNAL"
has "an empty journal says why" "$(cli eta web)" "no timed builds yet"
expect "an empty journal: unknown totals" "$(cli eta web --json | jq -c '[.sequential, .parallel]')" "[null,null]"
cli eta web --days x >/dev/null 2>&1; expect "--days must be a number" "$?" "2"
cli eta 'we b' >/dev/null 2>&1; expect "a bad name is refused" "$?" "1"
# without names: what changed lists (a stand-in deploys)
printf '#!/bin/bash\n[ "$1" = changed ] && echo '"'"'[{"platform":"vercel","name":"web"}]'"'"'\n' > "$tmp/self"; chmod +x "$tmp/self"
ln $((now - 100)) Vercel web live 42 > "$DEPLOYS_JOURNAL"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=1; x_eta_main' _ "$tmp/self" 2>&1)"
expect "without names: what changed lists" "$(jq -c '[.count, .parallel]' <<<"$out")" "[1,42]"
printf '#!/bin/bash\n[ "$1" = changed ] && echo "[]"\n' > "$tmp/self"
out="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; SELF="$1"; json=0; x_eta_main' _ "$tmp/self" 2>&1)"
has "nothing waits" "$out" "Nothing waits"
has "more lists it" "$(cli more)" "eta"
exit "$fails"
