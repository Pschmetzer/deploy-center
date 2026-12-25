#!/bin/bash
# Integrations: the MCP rule file is guarded, fzf/rofi pin the commit, a stopped push is not counted. Stand-in CLI, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
H=integrations/claude-code/scripts
ask() { jq -r '.hookSpecificOutput.permissionDecision // "-"' 2>/dev/null; }
bash_hook() { jq -cn --arg c "$1" '{tool_input:{command:$c}}' | bash $H/before-deploy.sh | ask; }
edit_hook() { jq -cn --arg f "$1" '{tool_input:{file_path:$f,content:"x"}}' | bash $H/before-config-edit.sh | ask; }
expect "hook: writing mcp-policy.json asks" "$(bash_hook 'echo {} > ~/.config/deploys/mcp-policy.json')" ask
expect "hook: mcp-policy clear asks" "$(bash_hook 'deploys mcp-policy clear')" ask
expect "hook: mcp-policy set asks" "$(bash_hook 'deploys mcp-policy set writes on')" ask
expect "hook: mcp-policy show is read-only" "$(bash_hook 'deploys mcp-policy show')" ""
expect "hook: editing mcp-policy.json asks" "$(edit_hook "$HOME/.config/deploys/mcp-policy.json")" ask
expect "hook: own config folder, edit asks" "$(edit_hook "$DEPLOYS_CONFIG/rules.json")" ask
expect "hook: own config folder, command asks" "$(bash_hook "rm $DEPLOYS_CONFIG/window.json")" ask
expect "hook: other files are left alone" "$(edit_hook "$HOME/notes.json")" ""

# fzf/rofi: the waiting head is deployed (--sha) where the host can; the question names it.
mkdir -p "$tmp/bin"
cat > "$tmp/bin/deploys" <<'SH'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
case "$1" in
  providers) echo '[{"id":"vercel","caps":{"sha":true}},{"id":"netlify","caps":{"sha":false}}]' ;;
  changed) echo '[{"platform":"vercel","name":"a","pendingCommits":3,"headSha":"abc1234def"},{"platform":"netlify","name":"b","pendingCommits":1,"headSha":"fff1234def"}]' ;;
esac
SH
chmod +x "$tmp/bin/deploys"
export DEPLOYS="$tmp/bin/deploys" FAKE_LOG="$tmp/log"
expect "fzf: pin of a host that takes a commit" "$(bash integrations/fzf/deploys-fzf.sh --pin vercel:a)" "$(printf 'abc1234def\t3')"
expect "fzf: no pin where the host cannot" "$(bash integrations/fzf/deploys-fzf.sh --pin netlify:b)" ""
echo y > "$tmp/ans"; : > "$tmp/log"
o="$(DEPLOYS_FZF_TTY="$tmp/ans" bash integrations/fzf/deploys-fzf.sh --deploy vercel:a 2>&1)"
has "fzf: question names the commit" "$o" "abc1234"
has "fzf: deploy passes --sha" "$(cat "$tmp/log")" "vercel deploy a --yes --sha abc1234def"
echo y > "$tmp/ans"; : > "$tmp/log"
DEPLOYS_FZF_TTY="$tmp/ans" bash integrations/fzf/deploys-fzf.sh --deploy netlify:b >/dev/null 2>&1
has "fzf: no --sha without support" "$(grep deploy "$tmp/log")" "netlify deploy b"
case "$(grep deploy "$tmp/log")" in *--sha*) fail "fzf: no --sha without support" "has --sha" ;; esac
o="$(DEPLOYS_LANG=en ROFI_RETV=1 ROFI_INFO="action	vercel:a	deploy" bash integrations/rofi/deploys-rofi.sh 2>&1 | tr '\0\037' '  ')"
has "rofi: yes row carries the commit" "$o" "confirm	vercel:a	yes:abc1234def"

# notify watcher: a damaged state file is reported, not silently read as empty.
printf 'not json' > "$tmp/st.json"; : > "$tmp/j.jsonl"
o="$(bash integrations/notify/watch.sh --dry-run --journal "$tmp/j.jsonl" --state "$tmp/st.json" 2>&1 >/dev/null)"
case "$o" in *[Ss]tate*|*notify-watch*|*"$tmp/st.json"*|*damaged*|*beschädigt*) ok "watch: damaged state is reported" ;; *) fail "watch: damaged state is reported" "$o" ;; esac

# pre-push: a push the block setting stops is not counted.
r="$tmp/repo"; git init -q "$r"; cd "$r" || exit 1
git -c user.email=a@b.c -c user.name=t commit -q --allow-empty -m x
cat > "$tmp/bin/deploys" <<'SH'
#!/bin/bash
case "$1" in
  list) echo '[{"platform":"vercel","name":"p","auto":true,"repo":"o/r","ref":"main"}]' ;;
  providers) echo '[{"id":"vercel","caps":{"preview":true}}]' ;;
esac
SH
sha="$(git rev-parse HEAD)"
push() { printf 'refs/heads/claude/x %s refs/heads/claude/x 0000000000000000000000000000000000000000\n' "$sha" | DEPLOYS_AGENT_BUILDS_PER_DAY=1 bash "$OLDPWD/integrations/hooks/pre-push" origin git@github.com:o/r.git >/dev/null 2>&1; }
count() { jq -r '.builds // 0' "$DEPLOYS_CONFIG/agent-builds.json" 2>/dev/null || echo 0; }
push; expect "pre-push: a push is counted" "$(count)" 1
git config deploys.prepush.block true; push; expect "pre-push: a blocked push is not counted" "$(count)" 1
git config deploys.prepush.block false; git config deploys.prepush.blockOverBudget true; push
expect "pre-push: over budget and blocked: not counted" "$(count)" 1
[ ! -d "$DEPLOYS_CONFIG/agent-builds.json.lock" ] && ok "pre-push: lock is gone" || fail "pre-push: lock is gone" "left"
cd - >/dev/null || exit 1
[ "$fails" -eq 0 ] && echo "All integration tests passed." || { echo "$fails failed"; exit 1; }
