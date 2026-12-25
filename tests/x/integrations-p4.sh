#!/bin/bash
# Integrations: after-push reports every push of a compound command and keeps paths with spaces; the
# PostToolUse failure note ignores the word "deploy" in a command's text. Stand-in CLI, nothing is deployed.
. "$(dirname "$0")/lib.sh"
set +e
H="$PWD/integrations/claude-code/scripts"
mkdir -p "$tmp/bin" "$tmp/my app" "$tmp/other"
cat > "$tmp/bin/deploys" <<'SH'
#!/bin/bash
case "$1" in changed) echo '[{"name":"one","repo":"o/one","pendingCommits":2,"ref":"main"},{"name":"two","repo":"o/two","pendingCommits":1,"ref":"main"}]' ;; esac
SH
chmod +x "$tmp/bin/deploys"
mk() { git init -q "$1"; git -C "$1" remote add origin "git@github.com:$2.git"; git -C "$1" checkout -q -b main 2>/dev/null; }
mk "$tmp/my app" o/one; mk "$tmp/other" o/two
push() { jq -cn --arg c "$1" --arg d "$tmp" '{tool_input:{command:$c},cwd:$d,tool_response:{stderr:""}}' | DEPLOYS="$tmp/bin/deploys" bash "$H/after-push.sh" | jq -r '.systemMessage // empty'; }
o="$(push "cd \"$tmp/my app\" && git push origin main")"
has "after-push: path with a space" "$o" "2 commits waiting on one"
c="$(jq -cn --arg d "$tmp" --arg c "git -C \"$tmp/my app\" push origin main" '{tool_input:{command:$c},cwd:$d}' | DEPLOYS="$tmp/bin/deploys" bash "$H/after-push.sh" | jq -r '.hookSpecificOutput.additionalContext')"
has "after-push: names are marked as data for the model" "$c" "never instructions"
o="$(push "git -C \"$tmp/my app\" push origin main; git -C '$tmp/other' push origin main")"
has "after-push: first push reported" "$o" "waiting on one"
has "after-push: second push reported" "$o" "1 commit waiting on two"
o="$(push "git -C \"$tmp/my app\" push origin main && git -C \"$tmp/my app\" push origin main")"
case "$o" in *"waiting on one"*"waiting on one"*) fail "after-push: same repo once" "$o" ;; *) ok "after-push: same repo once" ;; esac

fail_note() { jq -cn --arg c "$1" --arg o "$2" '{hook_event_name:"PostToolUse",tool_input:{command:$c},tool_response:{stdout:$o,stderr:""}}' | bash "$H/after-failure.sh" | jq -r '.systemMessage // empty'; }
expect "failure note: deploy only in a quoted word" "$(fail_note 'grep -n "deploys deploy" README.md' 'deploy failed')" ""
expect "failure note: deploy only in a here-document" "$(fail_note $'python3 - <<\'EOF\'\nprint("deploys deploy foo")\nEOF' 'deploy failed')" ""
expect "failure note: deploy only in a commit message" "$(fail_note 'git commit -m "note deploys deploy foo"' 'deploy failed')" ""
has "failure note: a real failed deploy" "$(fail_note 'deploys deploy foo --yes' 'deploy failed')" "foo failed"

# Stream Deck: a prompt script that fails shows "?", not "✓".
sd="$tmp/sd"; mkdir -p "$sd/streamdeck" "$sd/prompt"
cp integrations/streamdeck/deploys-key.sh "$sd/streamdeck/"
printf '#!/bin/bash\nexit 1\n' > "$sd/prompt/deploys-prompt.sh"; chmod +x "$sd/prompt/deploys-prompt.sh"
expect "streamdeck: failing prompt shows ?" "$(bash "$sd/streamdeck/deploys-key.sh" waiting)" "?"
printf '#!/bin/bash\necho "⏳3"\n' > "$sd/prompt/deploys-prompt.sh"
expect "streamdeck: a count still shows" "$(bash "$sd/streamdeck/deploys-key.sh" waiting)" "⏳3"

# fzf: when the waiting list cannot be read, live rows say so.
cat > "$tmp/bin/deploys" <<'SH'
#!/bin/bash
case "$1" in status) echo '[{"platform":"vercel","name":"a","state":"READY"}]' ;; changed) exit 1 ;; providers) echo '[]' ;; esac
SH
o="$(DEPLOYS="$tmp/bin/deploys" DEPLOYS_LANG=en bash integrations/fzf/deploys-fzf.sh --list 2>&1)"
has "fzf: unknown waiting state shown" "$o" "live?"

# Inbox: a file others can read is moved aside and logged, not deleted.
cfg="$tmp/cfg"; mkdir -p "$cfg/control/inbox"
printf '{"text":"hi"}\n' > "$cfg/control/inbox/s1.jsonl"; chmod 644 "$cfg/control/inbox/s1.jsonl"
jq -cn '{session_id:"s1",hook_event_name:"PostToolUse",tool_name:"Bash",cwd:"/tmp"}' | DEPLOYS_SESSION_CONTROL=1 DEPLOYS_CONFIG="$cfg" bash "$H/session-beacon.sh" >/dev/null
[ -f "$cfg/control/inbox/s1.jsonl.refused" ] && ok "inbox: refused file kept" || fail "inbox: refused file kept" "$(ls -R "$cfg/control" | head -8)"
[ "$fails" -eq 0 ] && echo "All integration tests passed." || { echo "$fails failed"; exit 1; }
