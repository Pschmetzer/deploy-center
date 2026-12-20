#!/bin/bash
# deploys ports: made-up transcripts; nothing online.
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
mkdir -p "$tmp/bin" "$tmp/a/.claude" "$tmp/b/.claude"
cat > "$tmp/bin/lsof" <<EOF
#!/bin/sh
case "\$*" in *sTCP:LISTEN*) printf 'p101\ncnode\nn*:3000\nn[::1]:3000\np102\ncrapportd\nn*:5000\n' ;; *101*) echo "n$tmp/a" ;; *) echo n/ ;; esac
EOF
chmod +x "$tmp/bin/lsof"; export PATH="$tmp/bin:$PATH"
echo '{"configurations":[{"name":"web","port":3000}]}' > "$tmp/b/.claude/launch.json"
fix="$(jq -nc --arg a "$tmp/a" --arg b "$tmp/b" '{accounts:[{sessions:[{title:"Shop",cwd:$a,state:"open"},{title:"Blog",cwd:$b,state:"open"}]}]}')"
out="$( DEPLOYS_LIB=1 . ./deploys; dsess_snapshot() { echo "$fix"; }; x_ports_main --json )"
expect "listening with its session" "$(jq -c '.listening|map([.port,.process,.session])' <<<"$out")" '[[3000,"node","Shop"]]'
expect "conflict and a free port" "$(jq -c '.conflicts|map([.port,(.heldBy|length),.free])' <<<"$out")" '[[3000,1,3001]]'
exit "$fails"
