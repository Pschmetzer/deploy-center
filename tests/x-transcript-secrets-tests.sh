#!/bin/bash
# deploys transcript-secrets: made-up transcripts; nothing online.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/projects/p"
run() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
line() { jq -nc --arg t "$now" "$@"; }
user() { line --arg x "$1" '{type:"user", timestamp:$t, cwd:"/made/up/shop", gitBranch:"feature", message:{role:"user", content:$x}}'; }
say() { line --arg x "$1" --arg i "m$RANDOM$RANDOM" '{type:"assistant", timestamp:$t, cwd:"/made/up/shop", message:{id:$i, usage:{input_tokens:100, output_tokens:20}, content:[{type:"text", text:$x}]}}'; }
tool() { line --arg i "$1" --arg n "$2" --argjson in "$3" '{type:"assistant", timestamp:$t, cwd:"/made/up/shop", message:{id:$i, content:[{type:"tool_use", id:$i, name:$n, input:$in}]}}'; }
bashc() { tool "$1" Bash "$(jq -nc --arg c "$2" '{command:$c}')"; }
result() { line --arg i "$1" --arg x "$2" --argjson e "${3:-false}" '{type:"user", timestamp:$t, message:{role:"user", content:[{type:"tool_result", tool_use_id:$i, content:$x, is_error:$e}]}}'; }
k="ghp_$(printf 'a%.0s' $(seq 36))"
{ user "Task"; bashc t1 "env"; result t1 "GH=$k
again $k"; } > "$tmp/projects/p/aaa.jsonl"
{ user "Task"; say "no keys"; } > "$tmp/projects/p/bbb.jsonl"
rc=0; out="$(run x_transcript_secrets_main --json)" || rc=$?
expect "found once" "$(jq -c '.sessions | map([.session, .found])' <<<"$out")" '[["aaa",[{"kind":"GitHub token","count":1}]]]'
expect "exit 1" "$rc" 1
expect "never the value" "$(case "$(run x_transcript_secrets_main)" in (*"$k"*) echo shown ;; (*) echo hidden ;; esac)" hidden

# --- env-reach: live keys in the .env files of the folders the sessions worked in; never a value ---
w="$tmp/work/shop"; mkdir -p "$w/apps/web" "$w/node_modules/x" "$tmp/projects/q"
fill() { printf "$1%.0s" $(seq "$2"); }
live="sk_live_$(fill b 24)"
printf 'STRIPE=%s\nDATABASE_URL="postgres://app:%s@db.acme.io:5432/shop"\n' "$live" "$(fill p 12)" > "$w/.env"
printf 'STRIPE=sk_test_%s\nDATABASE_URL=postgres://app:%s@localhost:5432/shop\nCACHE=redis://:%s@cache.internal:6379\nOPENAI=sk-proj-%s\nVERCEL_TOKEN=your-token-goes-here\n' \
  "$(fill c 24)" "$(fill p 12)" "$(fill p 12)" "$(fill d 24)" > "$w/.env.local"
printf "export VERCEL_TOKEN='%s'\n" "$(fill 'e1' 12)" > "$w/apps/web/.env.production"
printf 'GH=%s\n' "$k" > "$w/node_modules/x/.env"
jq -nc --arg t "$now" --arg c "$w" '{type:"user", timestamp:$t, cwd:$c, message:{role:"user", content:"hi"}}' > "$tmp/projects/q/ccc.jsonl"
rc=0; out="$(run x_env_reach_main --json)" || rc=$?
expect "env-reach: folder, file and kind of the live keys only" "$(jq -c --arg w "$w" '[.files[] | [(.folder | ltrimstr($w)), .file, .found]]' <<<"$out")" \
  '[["",".env",["Stripe live key","database password"]],["/apps/web",".env.production",["hosting token"]]]'
expect "env-reach: exit 1" "$rc" 1
text="$(run x_env_reach_main)" || true
expect "env-reach: never the value" "$(case "$out$text" in (*"$live"*|*pppp*|*e1e1*) echo shown ;; (*) echo hidden ;; esac)" hidden
rm "$w/.env" "$w/apps/web/.env.production"
rc=0; run x_env_reach_main >/dev/null || rc=$?; expect "env-reach: test keys only: exit 0" "$rc" 0
mkdir -p "$tmp/none/p"; echo '{"type":"user"}' > "$tmp/none/p/x.jsonl"
rc=0; out="$(DEPLOYS_CLAUDE_PROJECTS="$tmp/none" ./deploys env-reach --json)" || rc=$?
expect "env-reach: the command itself, no working folder named" "$rc $out" '0 {"folders":0,"files":[]}'
exit "$fails"
