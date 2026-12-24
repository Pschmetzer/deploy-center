#!/bin/bash
# deploys claude-perms (lib/x-claude-perms.sh): deny rules gone, blanket allows, bypass as default. A made-up HOME.
. "$(dirname "$0")/lib.sh"
proj="$tmp/acme"
mkdir -p "$proj/.claude" "$HOME/.claude"
jq -n --arg p "$proj" --arg gone "$tmp/gone" '{projects:{($p):{}, ($gone):{}}}' > "$HOME/.claude.json"
user="$HOME/.claude/settings.json"; local_="$proj/.claude/settings.local.json"
cat > "$user" <<'JSON'
{"env":{"SECRET_TOKEN":"env-value-never-shown"},
 "permissions":{"allow":["Bash(git status)","mcp__notes__search"],
  "deny":["Read(./.env)","Bash(curl -H 'Authorization: Bearer ghp_abcdefghijklmnopqrstuvwxyz0123456789':*)"]}}
JSON
printf '{"permissions":{"deny":["Bash(rm:*)"]}}' > "$local_"
run() { out="$(cli claude-perms "$@")"; rc=$?; }

run; expect "first run: nothing to report" "$rc" 0
has "and it says it remembers now" "$out" "First run"
expect "the snapshot is private" "$(ls -l "$DEPLOYS_CONFIG/claude-perms.json" | cut -c1-10)" "-rw-------"
expect "no key and no env value in it" "$(grep -cE 'ghp_abcdef|env-value' "$DEPLOYS_CONFIG/claude-perms.json")" 0
before="$(cat "$user")"

# a deny rule goes, blanket allows and bypass come
jq '.permissions.deny -= ["Read(./.env)"]' "$user" > "$tmp/u" && cp "$tmp/u" "$user"
printf '{"permissions":{"allow":["Bash(*)","mcp__shop","mcp__crm__*","Bash(npm test:*)"],"defaultMode":"bypassPermissions"}}' > "$local_"
run --json
expect "exit 1 with findings" "$rc" 1
expect "what got looser" "$(jq -r '[.findings[] | "\(.kind):\(.rule)"] | sort | join(" ")' <<<"$out")" \
  "broad-allow:Bash(*) broad-allow:mcp__crm__* broad-allow:mcp__shop bypass:bypassPermissions deny-removed:Bash(rm:*) deny-removed:Read(./.env)"
run; has "still there on the next run" "$out" "deny rule removed: Read(./.env)"
has "with the file, from the home folder" "$out" "~/.claude/settings.json: deny rule removed"

run --accept; expect "--accept: exit 0" "$rc" 0
run; expect "then quiet" "$rc" 0
rm "$local_"; printf '{"permissions":{"allow":["Bash(*)"]}}' > "$local_"
run; expect "an accepted rule that stayed is quiet" "$rc" 0
printf '{}' > "$local_"; cli claude-perms >/dev/null; printf '{"permissions":{"allow":["Bash(*)"],"deny":["Read(x)"]}}' > "$local_"
run; has "gone and back again is said anew" "$out" "allows without asking: Bash(*)"
rm "$local_"; run; has "a deleted settings file takes its deny rules with it" "$out" "deny rule removed: Read(x)"
rm -rf "$proj"; run; expect "a deleted project is forgotten" "$rc" 0

printf '{broken' > "$user"; run
expect "a file that cannot be read: exit 3" "$rc" 3
has "it is named" "$out" "Could not read ~/.claude/settings.json"
printf '%s' "$before" > "$user"; run; expect "readable again, nothing lost: exit 0" "$rc" 0
expect "Claude's file is not changed" "$(cat "$user")" "$before"
cli claude-perms --nope >/dev/null 2>&1; expect "an unknown option: exit 2" "$?" 2
exit "$fails"
