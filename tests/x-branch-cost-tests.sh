#!/bin/bash
# deploys branch-cost: a fake vercel CLI with made-up deployments; no network, no account.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_VERCEL_REST=0 DEPLOYS_VERCEL_TEAM=team_demo
export FX="$tmp/fx" CALLS="$tmp/calls" DEPLOYS_NOW=1793872800
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$FX" "$tmp/bin"; : > "$CALLS"
cat > "$tmp/bin/vercel" <<'EOS'
#!/bin/bash
[ "${1:-}" = api ] || exit 1
echo "$2" >> "$CALLS"
n=first; case "$2" in *until=*) u="${2##*until=}"; n="${u%%&*}" ;; esac
[ -f "$FX/$n" ] || { echo "Error: nope" >&2; exit 1; }
cat "$FX/$n"
EOS
chmod +x "$tmp/bin/vercel"; export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
run() { local rc=0 o; o="$(lib x_branch_cost_main "$@" 2>&1)" || rc=$?; printf '%s\n' "$o"; echo "rc=$rc"; }
# d <uid> <target> <branch> <seconds>
d() { jq -nc --arg u "$1" --arg t "$2" --arg b "$3" --argjson s "$4" '{uid:$u, name:"demo-web", target:(if $t == "" then null else $t end),
  meta:(if $b == "" then {} else {githubCommitRef:$b} end), buildingAt:1000000, ready:(if $s == 0 then null else 1000000 + $s * 1000 end)}'; }
{ d a production main 120; d b "" feature/x 300; } | jq -s '{deployments:., pagination:{next:555}}' > "$FX/first"
{ d c "" feature/x 60; d e "" "" 0; } | jq -s '{deployments:., pagination:{next:null}}' > "$FX/555"

r="$(run --json)"; j="$(sed -n 1p <<<"$r")"
expect "branch-cost: rows over two pages" "$(jq -c '[.list[] | [.branch,.target,.builds,.minutes]]' <<<"$j")" '[["feature/x","preview",2,6],["main","production",1,2],[null,"preview",1,0]]'
expect "branch-cost: totals" "$(jq -c '[.production.minutes,.preview.minutes,.untimed,.complete,.preview.usd]' <<<"$j")" '[2,6,1,true,null]'
expect "branch-cost: ends well" "$(sed -n 2p <<<"$r")" rc=0
has "branch-cost: the period is asked for" "$(cat "$CALLS")" "since=$(( (DEPLOYS_NOW - 30 * 86400) * 1000 ))"
echo '{"vercelUsdPerMinute":0.01}' > "$DEPLOYS_CONFIG/prices.json"
r="$(run --top 1 --project demo-web)"
has "branch-cost: priced" "$r" "demo-web  feature/x  preview  6 min · \$0.06  2 build(s)"
has "branch-cost: the rest is counted" "$r" "and 2 more"
has "branch-cost: one project" "$(tail -n 1 "$CALLS")" "projectId=demo-web"
rm "$FX/555"
r="$(run)"
has "branch-cost: a lost page is said" "$r" "Not all deployments could be read"
has "branch-cost: and exit 2" "$r" rc=2
rm "$FX/first"
r="$(run)"
has "branch-cost: nothing readable is an error" "$r" "Could not read the Vercel deployments"
r="$(run --days x)"
has "branch-cost: a bad number is a usage error" "$r" "--days takes"
exit "$fails"
