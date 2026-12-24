#!/bin/bash
# The preview before a fix goes to production.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$DEPLOYS_CONFIG"
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 $2" in
  "history web") cat "$HIST" ;;
  "vercel deploy-json") echo '{"id":"dpl_1"}' ;;
  "vercel status") echo "{\"state\":\"$(cat "$STATE")\"}" ;;
esac
S
chmod +x "$tmp/self"; export HIST="$tmp/hist" STATE="$tmp/state"
echo '[{"state":"ERROR","commit":"bbbbbbb"}]' > "$HIST"; echo BUILDING > "$STATE"
gate() { SELF="$tmp/self" CONFIG_DIR="$DEPLOYS_CONFIG" bash -c 'atomic_write() { cat > "$1"; }; . lib/autofixmain.sh; af_fix_gate vercel web "$1"' _ "$1"; }
expect "a failed commit is red without a build" "$(gate bbbbbbb1111)" red
expect "a new fix waits for its preview" "$(gate aaaaaaa1111)" wait
expect "still building" "$(gate aaaaaaa1111)" wait
expect "another fix waits its turn" "$(gate ccccccc1111)" wait
echo READY > "$STATE"; expect "green goes out" "$(gate aaaaaaa1111)" deploy
echo ERROR > "$STATE"; gate ddddddd1111 >/dev/null; expect "red does not" "$(gate ddddddd1111)" red
echo BUILDING > "$STATE"; gate eeeeeee1111 >/dev/null; echo BLOCKED > "$STATE"
expect "a blocked preview is not waited for, and not red" "$(gate eeeeeee1111 2>/dev/null)" deploy
exit "$fails"
