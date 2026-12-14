#!/bin/bash
# Tests for `deploys cloud-fit` (lib/x-cloud-fit.sh) and its hint in perf status and the morning report: made-up repos,
# session files and a ps output in a temporary folder. Nothing real is read. Run: bash tests/cloudfit-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_LOCAL_SESSIONS_NOW=1800000000
export DEPLOYS_LOCAL_SESSIONS_FIXTURE="$tmp/fx" DEPLOYS_LOCAL_SESSIONS_DIR="$tmp/sessions" DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/fx" "$tmp/sessions" "$tmp/projects"
cli() { bash ./deploys "$@"; }

repo() {  # repo <name> <remote>
  git init -q "$tmp/w/$1"; git -C "$tmp/w/$1" remote add origin "$2"
}
repo web https://github.com/acme/web.git
repo site git@github.com:acme/site.git
repo ios https://github.com/acme/ios.git; mkdir -p "$tmp/w/ios/App/App.xcodeproj"
repo api https://github.com/acme/api.git; printf 'services:\n  db:\n    image: "postgres:16"\n' > "$tmp/w/api/compose.yaml"
repo shop https://github.com/acme/shop.git; printf 'NEXT_PUBLIC_X=1\nDATABASE_URL=postgres://u:p@localhost:5432/shop\n' > "$tmp/w/shop/.env.local"
repo intra https://git.example.com/acme/intra.git
repo cache https://github.com/acme/cache.git; printf 'services:\n  web:\n    image: node:22\n' > "$tmp/w/cache/docker-compose.yml"
i=100
for r in web site ios api shop intra cache; do
  i=$((i + 1))
  jq -n --argjson p "$i" --arg c "$tmp/w/$r" --arg n "Task in $r" '{pid:$p, sessionId:"s-\($p)", cwd:$c, name:$n, startedAt:0, status:"busy"}' > "$tmp/sessions/$i.json"
  printf '  %s     1   1.0  %s    01:00:00 /opt/claude/bin/claude\n' "$i" "$((i * 1024))" >> "$tmp/fx/ps"
done
# under the session in site: a simulator run
printf '  301   102   5.0   1000       10:00 xcrun simctl boot Phone\n' >> "$tmp/fx/ps"

j="$(cli cloud-fit --json)"
expect "cloud-fit: 7 sessions, web and cache fit" "$(jq -c '[.count, .fit, ([.sessions[] | select(.fit) | .folder] | sort)]' <<<"$j")" '[7,2,["cache","web"]]'
expect "cloud-fit: Xcode project" "$(jq -r '.sessions[] | select(.folder == "ios") | .needs | join(",")' <<<"$j")" "Xcode project"
expect "cloud-fit: compose database" "$(jq -r '.sessions[] | select(.folder == "api") | .needs | join(",")' <<<"$j")" "local database (compose)"
expect "cloud-fit: .env to localhost, value not shown" "$(jq -r '.sessions[] | select(.folder == "shop") | .needs | join(",")' <<<"$j") $(grep -c 'postgres://' <<<"$j")" "local database (.env.local) 0"
expect "cloud-fit: no GitHub remote" "$(jq -r '.sessions[] | select(.folder == "intra") | .needs | join(",")' <<<"$j")" "no GitHub remote"
expect "cloud-fit: simulator under the session" "$(jq -r '.sessions[] | select(.folder == "site") | .needs | join(",")' <<<"$j")" "simulator or Xcode build running"
expect "cloud-fit: MB of those that fit" "$(jq -r .mb <<<"$j")" "$(( (101 * 1024 + 107 * 1024) / 1024 ))"
expect "cloud-fit: text" "$(cli cloud-fit | head -n 1)" "Claude Code sessions on this Mac that need nothing of it: 2 of 7 (208 MB)"

# morning: the hint line
m="$(cli morning --offline --no-notify --no-file)"
expect "morning: cloud hint" "$(grep -c 'Could run in the cloud: 2 of 7 local Claude sessions' <<<"$m")" 1
mj="$(json=1 cli morning --offline --no-notify --no-file --json)"
expect "morning json: cloudFit" "$(jq -c '.cloudFit | [.fit, .count]' <<<"$mj")" "[2,7]"

# perf status: the hint line (sysctl and vm_stat from the perf guard's fixtures)
pf="$tmp/pf"; cp -R tests/fixtures/perf-guard "$pf"
expect "perf status: cloud hint" "$(DEPLOYS_PERF_FIXTURE="$pf" DEPLOYS_PERF_NORECORD=1 cli perf status | grep -c '2 of 7 local sessions need nothing of this Mac')" 1

[ "$fails" = 0 ] && echo "cloudfit: all passed" || { echo "cloudfit: $fails failed"; exit 1; }
