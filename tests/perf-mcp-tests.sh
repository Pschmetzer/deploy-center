#!/bin/bash
# Tests for the MCP server report (lib/perfmcp.sh): made-up processes (tests/fixtures/perf-mcp/mcpps), made-up
# transcripts and a made-up ~/.claude.json. Nothing real is read; nothing is changed. Run: bash tests/perf-mcp-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
export DEPLOYS_PERF_FIXTURE="$PWD/tests/fixtures/perf-mcp" DEPLOYS_CLAUDE_PROJECTS="$tmp/projects"
mkdir -p "$tmp/projects/-work-shop" "$tmp/projects/-work-blog" "$tmp/projects/-work-shop--claude-worktrees-x"
tu() { printf '{"cwd":"%s","message":{"content":[{"type":"tool_use","id":"t%s","name":"mcp__%s__run","input":{}}]}}\n' "$1" "$RANDOM" "$2"; }
{ tu /work/shop seo-tool; tu /work/shop seo-tool; tu /work/shop example-hub; } > "$tmp/projects/-work-shop/a.jsonl"
{ tu /work/shop/.claude/worktrees/x example-hub; tu /work/shop/.claude/worktrees/x ccd_session_mgmt; } > "$tmp/projects/-work-shop--claude-worktrees-x/b.jsonl"
{ printf '{"cwd":"/work/blog","type":"user"}\n'; tu /work/blog example-hub; } > "$tmp/projects/-work-blog/c.jsonl"
printf '{"cwd":"/work/blog"}\n{"type":"tool_use","id":"old","name":"mcp__geo__x"}\n' > "$tmp/projects/-work-blog/old.jsonl"
touch -t 202001010000 "$tmp/projects/-work-blog/old.jsonl"
echo '{"mcpServers":{"example-hub":{"command":"node","args":["secret-should-not-be-read"],"env":{"K":"secret-env"}}},"projects":{"/work/shop":{"mcpServers":{"seo-tool":{},"geo":{}}},"/work/blog":{"mcpServers":{"seo-tool":{},"geo":{}}}}}' > "$HOME/.claude.json"
. lib/perf.sh; . lib/perfmcp.sh

p="$(perf_mcp_procs)"
expect "grouped by name: the app bundle, the package, the script" "$(cut -f1 <<<"$p" | sort | tr '\n' ' ')" "Example Hub geo-mcp seo-tool-mcp-server "
expect "npm exec with its node child, in one session" "$(awk -F'\t' '$1 == "seo-tool-mcp-server" {print $2, $3, $4}' <<<"$p")" "2 341 1"
expect "one server in two sessions" "$(awk -F'\t' '$1 == "Example Hub" {print $2, $4}' <<<"$p")" "2 2"
expect "the Bash tool's shell, a vitest run and a process without Claude are no MCP servers" "$(grep -cE 'zsh|vitest|server\.js' <<<"$p")" "0"

r="$(perf_mcp_report 7)"
expect "calls per server, a worktree counts as its repo, an old file does not count" "$(jq -c '[.servers[] | [.name, .calls, .projects]] | sort' <<<"$r")" '[["Example Hub",3,2],["geo-mcp",0,0],["seo-tool-mcp-server",2,1]]'
expect "unused: off where configured" "$(jq -r '.servers[] | select(.name == "geo-mcp") | [.suggestKind, (.configuredIn | join(","))] | join(" ")' <<<"$r")" "unused blog,shop"
expect "used in one project: off in the other" "$(jq -r '.servers[] | select(.name == "seo-tool-mcp-server") | [.suggestKind, (.offIn | join(","))] | join(" ")' <<<"$r")" "offIn blog"
expect "used where it is on everywhere: no suggestion" "$(jq -r '.servers[] | select(.name == "Example Hub") | .suggestKind' <<<"$r")" "null"
expect "the Claude app's own tools are not listed as idle servers" "$(jq -r '[.idleTools[].server] | map(select(startswith("ccd_"))) | length' <<<"$r")" "0"
expect "no command or env of ~/.claude.json in the report" "$(grep -c secret <<<"$r")" "0"
expect "a second run reads only changed files (cache)" "$(perf_mcp_usage 7 >/dev/null; wc -l < "$DEPLOYS_CONFIG/perf/mcp-usage.tsv" | tr -d ' ')" "5"
# a transcript that grew is read from where the last run stopped: only the new calls are added
cache="$DEPLOYS_CONFIG/perf/mcp-usage.tsv"
tu /work/shop seo-tool >> "$tmp/projects/-work-shop/a.jsonl"; touch -t 203001010000 "$tmp/projects/-work-shop/a.jsonl"
u="$(perf_mcp_usage 7)"
expect "grown transcript: the new call is added to the ones kept" "$(awk -F'\t' '$1 == "seo-tool" && $2 == "shop" {print $3}' <<<"$u")" "3"
expect "grown transcript: the other server keeps its count" "$(awk -F'\t' '$1 == "example-hub" {s += $3} END {print s}' <<<"$u")" "3"
expect "grown transcript: its size is the new one" "$(awk -F'\t' -v f="$tmp/projects/-work-shop/a.jsonl" '$1 == f {print $3; exit}' "$cache")" "$(wc -c < "$tmp/projects/-work-shop/a.jsonl" | tr -d ' ')"
# a transcript that shrank (rewritten) is read whole again
{ tu /work/shop seo-tool; tu /work/shop seo-tool; tu /work/shop example-hub; } > "$tmp/projects/-work-shop/a.jsonl"; touch -t 203001020000 "$tmp/projects/-work-shop/a.jsonl"
u="$(perf_mcp_usage 7)"
expect "shrunk transcript: read whole, not added to the old counts" "$(awk -F'\t' '$2 == "shop" {print $1 "=" $3}' <<<"$u" | sort | paste -sd, -)" "ccd_session_mgmt=1,example-hub=2,seo-tool=2"
out="$(json=0 perf_mcp_main)"
expect "text: the suggestion and that nothing was changed" "$(grep -c 'suggestion: off in blog, shop\|Nothing was changed' <<<"$out")" "2"
expect "--json" "$(json=1 perf_mcp_main | jq -r .days)" "7"

# configured servers: program or host only, and whether an npx/uvx package has a fixed version
mkdir -p "$tmp/proj-a"
echo '{"mcpServers":{"proj":{"command":"npx","args":["-y","@scope/pkg"],"env":{"K":"secret-env"}}}}' > "$tmp/proj-a/.mcp.json"
echo '{"mcpServers":{"a":{"command":"npx","args":["-y","@scope/pkg@1.2.3"]},"b":{"command":"/usr/bin/uvx","args":["tool==2.0"]},"c":{"type":"http","url":"https://u:secret-tok@mcp.example.invalid/v1?x=secret-q","headers":{"Authorization":"Bearer secret-h"}},"d":{"command":"node","args":["secret-arg.js"]},"e":{"command":"uvx","args":["tool@latest"]},"f":{"command":"pnpm","args":["dlx","pkg"]}},"projects":{"'"$tmp/proj-a"'":{}}}' > "$HOME/.claude.json"
c="$(perf_mcp_config)"
expect "config: pinned is true, false or null by the start line" "$(jq -r 'sort_by(.name) | map("\(.name)=\(.launcher):\(.pinned)") | join(" ")' <<<"$c")" "a=npx:true b=uvx:true c=mcp.example.invalid:null d=node:null e=uvx:false f=pnpm:false proj=npx:false"
expect "config: a project's .mcp.json is read too" "$(jq -r '.[] | select(.name == "proj") | .where' <<<"$c")" "proj-a"
r="$(json=1 perf_mcp_main)"
expect "report: no argument, header, env value or address path in it" "$(grep -c secret <<<"$r")" "0"
expect "report: the configured servers are in the text, unpinned ones with a note" "$(json=0 perf_mcp_main | grep -c 'no fixed version')" "3"

[ "$fails" = 0 ] && echo "perf-mcp: all passed" || { echo "perf-mcp: $fails failed"; exit 1; }
