#!/bin/bash
# Tests for `deploys agents` (lib/x-agents.sh): a made-up GitHub repo (a bare origin) and a stand-in gh.
# Run: bash tests/agents-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "no [$3] in [$2]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com
mkdir -p "$tmp/config" "$tmp/home" "$tmp/code" "$tmp/bin"
printf '#!/bin/bash\necho "$*" >> "%s/gh.log"; case "$*" in "pr list"*) cat "%s/prs.json" 2>/dev/null || echo "[]" ;; *) echo https://github.com/acme/shop/pull/7 ;; esac\n' "$tmp" "$tmp" > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH" DEPLOYS="$PWD/deploys"   # the plugin hook runs this checkout's CLI
echo "{\"roots\":[\"$tmp/code\"]}" > "$tmp/config/repos.json"

git init -q --bare -b main "$tmp/origin.git"
git clone -q "$tmp/origin.git" "$tmp/code/shop" 2>/dev/null
git -C "$tmp/code/shop" remote set-url origin "$tmp/origin.git"
mkdir -p "$tmp/code/shop/.claude/agents"
printf -- '---\nname: mine\nmodel: sonnet\n---\nown\n' > "$tmp/code/shop/.claude/agents/mine.md"
git -C "$tmp/code/shop" add -A && git -C "$tmp/code/shop" commit -qm init && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
# The repo's origin is GitHub; git reaches the bare repo through insteadOf (the slug is read from the raw url).
git -C "$tmp/code/shop" remote set-url origin https://github.com/acme/shop.git
git config --global url."$tmp/origin.git".insteadOf https://github.com/acme/shop.git

out="$(./deploys agents)"
has "list: own agent with model" "$out" "acme/shop: mine (sonnet, own)"
out="$(./deploys agents templates)"
has "templates: shipped prepush-coach" "$out" "prepush-coach (shipped, haiku)"

out="$(./deploys agents install --all prepush-coach)"
has "install without --yes: only says" "$out" "acme/shop: would open a PR that does: add .claude/agents/prepush-coach.md"
[ ! -f "$tmp/gh.log" ] && ok "install without --yes: no gh call" || fail "no gh" "gh ran"

out="$(./deploys agents install shop prepush-coach --yes)"
has "install --yes: PR address" "$out" "acme/shop: https://github.com/acme/shop/pull/7"
git -C "$tmp/origin.git" ls-tree -r --name-only "refs/heads/$(git -C "$tmp/origin.git" for-each-ref --format='%(refname:short)' 'refs/heads/claude/agents-add-prepush-coach-*' | head -1)" | grep -q prepush-coach.md \
  && ok "install --yes: branch with the file pushed" || fail "branch" "no file on the pushed branch"
[ "$(git -C "$tmp/origin.git" ls-tree --name-only main .claude/agents/ | wc -l | tr -d ' ')" = 1 ] && ok "main untouched" || fail "main" "main changed"
has "agents.json records it" "$(cat "$tmp/config/agents.json")" '"prepush-coach"'
has "gh got base main" "$(cat "$tmp/gh.log")" "--base main"
[ -z "$(git -C "$tmp/code/shop" worktree list | sed 1d)" ] && ok "worktree removed" || fail "worktree" "left behind"

out="$(./deploys agents)"
has "list: recorded but not merged is missing" "$out" "missing: prepush-coach"

out="$(./deploys agents install shop 'x;y' 2>&1)"; has "bad name refused" "$out" "a-z, 0-9"
out="$(./deploys agents remove --all mine 2>&1)"; has "remove --all refused" "$out" "one repo"

# health and sync: main gets a prepush-coach that differs from the template.
sed 's/You help a session/You help, edited,/' lib/agent-templates/prepush-coach.md > "$tmp/code/shop/.claude/agents/prepush-coach.md"
git -C "$tmp/code/shop" add -A && git -C "$tmp/code/shop" commit -qm edit && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
# setup: the Claude Code setup of the repo, names and counts only.
mkdir -p "$tmp/code/shop/.claude/skills/ship" "$tmp/code/shop/.claude/rules"
echo '# rules' > "$tmp/code/shop/CLAUDE.md"; echo '# r' > "$tmp/code/shop/.claude/rules/a.md"; echo 's' > "$tmp/code/shop/.claude/skills/ship/SKILL.md"
printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"echo secret-hook"}]}]},"permissions":{"allow":["Bash(*)","Bash(curl -H secret-rule)"],"deny":["Read(.env)"]}}' > "$tmp/code/shop/.claude/settings.json"
printf '{"mcpServers":{"db":{"command":"x","env":{"K":"secret-env"}}}}' > "$tmp/code/shop/.mcp.json"
git -C "$tmp/code/shop" add -A && git -C "$tmp/code/shop" commit -qm setup && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
out="$(./deploys agents setup)"
has "setup: instructions" "$out" "instructions: CLAUDE.md, 1 rule file(s)"
has "setup: hooks" "$out" "hooks: Stop"
has "setup: skills" "$out" "skills: ship"
has "setup: MCP servers" "$out" "MCP servers: db"
has "setup: counts" "$out" "permissions: 2 allow, 1 deny"
has "setup: blanket allow marked" "$out" "allows without asking: Bash(*)"
case "$out" in *secret-*) fail "setup: no commands, rules or env" "$out" ;; *) ok "setup: no commands, rules or env" ;; esac
[ "$(./deploys agents setup shop --json | jq -r '.[0].permissions.broad[0]')" = "Bash(*)" ] && ok "setup --json" || fail "setup --json" "no broad rule"
printf 'not json' > "$tmp/code/shop/.claude/settings.json"
git -C "$tmp/code/shop" commit -qam broken && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
has "setup: damaged settings named" "$(./deploys agents setup shop)" ".claude/settings.json is not readable JSON"
# A tree that cannot be listed: an unread row with git's reason, never an empty setup.
tree="$(git -C "$tmp/code/shop" rev-parse 'origin/main^{tree}')"; obj="$tmp/code/shop/.git/objects/${tree:0:2}/${tree:2}"
if [ -f "$obj" ]; then
  mv "$obj" "$tmp/tree.bak"
  out="$(./deploys agents setup shop --json)"
  [ "$(jq -r '.[0] | "\(.unread) \(.error | length > 0)"' <<<"$out")" = "true true" ] && ok "setup: unread tree with its reason" || fail "setup: unread tree" "$out"
  has "setup: unread tree in the text" "$(./deploys agents setup shop)" "acme/shop: not read ("
  mv "$tmp/tree.bak" "$obj"
else fail "setup: unread tree" "no loose tree object at $obj"; fi

# A settings file too big for a command line argument is still read.
jq -nc '{permissions: {deny: [range(6000) | "Read(/a/long/path/number-\(.)/file)"]}}' > "$tmp/code/shop/.claude/settings.json"
git -C "$tmp/code/shop" commit -qam big && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
has "setup: a big settings file" "$(./deploys agents setup shop 2>&1)" "0 allow, 6000 deny"
out="$(./deploys agents setup nothing-here 2>&1)"; has "setup: unknown repo refused" "$out" "No repo nothing-here"

out="$(./deploys agents health)"
has "health: differs" "$out" "acme/shop: differ from template: prepush-coach"
has "health: own" "$out" "own (no template): mine"
out="$(./deploys agents sync)"
has "sync without --yes: only says" "$out" "acme/shop: would open one PR for: prepush-coach"
: > "$tmp/gh.log"
echo '[{"headRefName":"claude/agents-sync-1","body":"- `.claude/agents/prepush-coach.md`"}]' > "$tmp/prs.json"
out="$(./deploys agents sync --yes)"
has "sync: an open PR for a changed agent stops a second one" "$out" "a PR for prepush-coach is open already"
rm "$tmp/prs.json"
out="$(./deploys agents sync --yes)"
has "sync --yes: one PR" "$out" "acme/shop: https://github.com/acme/shop/pull/7"
has "sync: PR title" "$(cat "$tmp/gh.log")" "agents: match the templates"
out="$(./deploys agents --json | jq -r 'length')"
[ "$out" = 1 ] && ok "one row per repo" || fail "dedupe" "$out rows"

# suggest: a Prisma schema and a locales folder call for migration-check and copy-check.
mkdir -p "$tmp/code/shop/prisma" "$tmp/code/shop/locales"
echo 'model A { id Int @id }' > "$tmp/code/shop/prisma/schema.prisma"; echo '{}' > "$tmp/code/shop/locales/de.json"
git -C "$tmp/code/shop" add -A && git -C "$tmp/code/shop" commit -qm stack && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
out="$(./deploys agents suggest shop)"
has "suggest: migration-check" "$out" "migration-check (schema and migrations)"
has "suggest: copy-check" "$out" "copy-check (translation files)"
case "$out" in *prepush-coach*) fail "suggest: present one" "prepush-coach suggested" ;; *) ok "suggest: not what is there" ;; esac
case "$out" in *route-check*) fail "suggest: no routes" "route-check suggested" ;; *) ok "suggest: only what the files call for" ;; esac

# runs: the plugin's SubagentStop hook hands a run to record-run; a message written twice (two content blocks) counts once.
cat > "$tmp/t.jsonl" <<'EOT'
{"type":"user","message":{"content":"go"}}
{"type":"assistant","message":{"id":"m1","model":"claude-haiku-5-5","content":[{"type":"tool_use","name":"Bash"}],"usage":{"input_tokens":1000000,"output_tokens":100000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}
{"type":"assistant","message":{"id":"m1","model":"claude-haiku-5-5","content":[{"type":"text","text":"x"}],"usage":{"input_tokens":1000000,"output_tokens":100000,"cache_read_input_tokens":0,"cache_creation_input_tokens":0}}}
{"type":"assistant","message":{"id":"m2","model":"claude-haiku-5-5","content":[{"type":"text","text":"Ready  to\npush."}],"usage":{"input_tokens":0,"output_tokens":0,"cache_read_input_tokens":1000000,"cache_creation_input_tokens":0}}}
EOT
jq -nc --arg t "$tmp/t.jsonl" --arg c "$tmp/code/shop" '{hook_event_name:"SubagentStop", agent_type:"prepush-coach", agent_transcript_path:$t, cwd:$c}' \
  | CLAUDE_PLUGIN_OPTION_AGENT_RUNS=true bash integrations/claude-code/scripts/after-subagent.sh
for _ in $(seq 1 60); do [ -s "$tmp/config/agent-runs.jsonl" ] && break; sleep 0.5; done   # the hook runs it in the background; a loaded Mac needs seconds
row="$(tail -1 "$tmp/config/agent-runs.jsonl" 2>/dev/null)"
has "runs: hook recorded repo and agent" "$row" '"repo":"acme/shop","agent":"prepush-coach"'
has "runs: one message counted once" "$row" '"in":1000000,"write":0,"hit":1000000,"out":100000'
has "runs: cost at haiku prices" "$row" '"usd":0.16'
has "runs: the answer, spaces folded" "$row" '"result":"Ready to push."'
out="$(./deploys agents runs)"
has "runs: summary" "$out" "1 agent runs in 7 days, about \$0.16"
has "runs: per agent" "$out" "prepush-coach: 1 runs"
echo '{}' | DEPLOYS_AGENT_RUNS=off bash integrations/claude-code/scripts/after-subagent.sh; sleep 2
[ "$(wc -l < "$tmp/config/agent-runs.jsonl" | tr -d ' ')" = 1 ] && ok "runs: off records nothing" || fail "runs off" "recorded"

# learn: two merged autofix PRs (a type error twice in one file) become .claude/rules/build-lessons.md.
cat > "$tmp/bin/gh" <<EOG
#!/bin/bash
echo "\$*" >> "$tmp/gh.log"
case "\$*" in
  "pr list"*"--state open"*) cat "$tmp/prs.json" 2>/dev/null || echo "[]" ;;
  "pr list"*) echo '[{"number":1,"title":"autofix(web): fix","body":"error TS2322: Type string is not assignable","headRefName":"claude/autofix-web-1","files":[{"path":"src/a.ts"},{"path":"package-lock.json"}]},{"number":2,"title":"autofix(web): again","body":"Type error: Property x does not exist","headRefName":"claude/autofix-web-2","files":[{"path":"src/a.ts"}]},{"number":3,"title":"feat: other","body":"","headRefName":"feat/x","files":[{"path":"src/a.ts"}]}]' ;;
  *) echo https://github.com/acme/shop/pull/9 ;;
esac
EOG
chmod +x "$tmp/bin/gh"
out="$(./deploys agents learn shop)"
has "learn: from the two autofix PRs only" "$out" "from the 2 build fixes"
has "learn: the kind with its fix" "$out" "**types** (2 times): A type check failed"
has "learn: the hot file" "$out" '`src/a.ts`: fixed 2 times'
case "$out" in *package-lock*) fail "learn: lockfile left out" "listed" ;; *) ok "learn: lockfile left out" ;; esac
has "learn: the type check step" "$out" "Run the project's type check after the rebase"
out="$(./deploys agents learn shop --yes)"
has "learn --yes: a PR" "$out" "acme/shop: https://github.com/acme/shop/pull/9"
git -C "$tmp/origin.git" for-each-ref --format='%(refname:short)' 'refs/heads/claude/agents-learn-lessons-*' | grep -q . && ok "learn: branch pushed" || fail "learn branch" "none"
echo '[{"headRefName":"claude/agents-learn-lessons-1","body":"- `.claude/rules/build-lessons.md`"}]' > "$tmp/prs.json"
out="$(./deploys agents learn shop --yes)"
has "learn: an open PR is not opened twice" "$out" "a lessons PR is open already"

# eval: every shipped template passes the file checks; a template with a writing tool fails; --live with a stand-in claude.
out="$(./deploys agents eval)"; rc=$?
[ "$rc" = 0 ] && ok "eval: shipped templates pass" || fail "eval shipped" "$out"
mkdir -p "$tmp/config/agents"
printf -- '---\nname: bad\ndescription: x\ntools: Read, Write, Bash(deploys deploy:*)\nmodel: gpt\n---\nshort\n' > "$tmp/config/agents/bad.md"
out="$(./deploys agents eval bad 2>&1)"; rc=$?
[ "$rc" = 1 ] && ok "eval: a bad template exits 1" || fail "eval bad rc" "$rc"
has "eval: model named" "$out" "model is not haiku"
has "eval: writing tool named" "$out" "a tool that writes"
has "eval: too short" "$out" "under 40 words"
printf '#!/bin/bash\nfor a; do :; done; [ -n "$(command -v deploys)" ] && deploys autofix stats --days 30 --json >/dev/null; echo "Types and the lockfile keep breaking it: rebase on origin/main, then run the type check."\n' > "$tmp/bin/claude"; chmod +x "$tmp/bin/claude"
out="$(DEPLOYS_CLAUDE_BIN="$tmp/bin/claude" ./deploys agents eval build-learner --live 2>/dev/null)"; rc=$?
has "eval --live: the case passes" "$out" "ok   build-learner types-and-lockfile"
printf '#!/bin/bash\necho "Looks fine, add a cap on autofix."\n' > "$tmp/bin/claude"
out="$(DEPLOYS_CLAUDE_BIN="$tmp/bin/claude" ./deploys agents eval build-learner --live 2>/dev/null)"; rc=$?
has "eval --live: a wrong answer fails with the reason" "$out" "FAIL build-learner types-and-lockfile: missing: /type/"
[ "$rc" = 1 ] && ok "eval --live: exit 1 on a failure" || fail "eval live rc" "$rc"
rm -f "$tmp/bin/claude"

# A repo that ignores .claude/ still gets the file; nothing to commit is said plainly and leaves no branch.
printf '.claude/agents/route-check.md\n' > "$tmp/code/shop/.gitignore"
git -C "$tmp/code/shop" add .gitignore && git -C "$tmp/code/shop" commit -qm ignore && git -C "$tmp/code/shop" push -q origin main 2>/dev/null
out="$(./deploys agents install shop route-check --yes)"
has "ignored path: PR anyway" "$out" "acme/shop: https://github.com/acme/shop/pull/"
git -C "$tmp/origin.git" for-each-ref --format='%(refname:short)' 'refs/heads/claude/agents-add-route-check-*' | head -1 | xargs -I{} git -C "$tmp/origin.git" ls-tree -r --name-only {} | grep -q route-check.md \
  && ok "ignored path: file on the branch" || fail "ignored path" "file not committed"
[ -z "$(git -C "$tmp/code/shop" branch --list 'claude/agents-*')" ] && ok "no local branch left" || fail "local branch" "$(git -C "$tmp/code/shop" branch --list 'claude/agents-*')"

echo; [ "$fails" = 0 ] && echo "all ok" || { echo "$fails failed"; exit 1; }
