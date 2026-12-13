#!/bin/bash
# deploys tasks export / import (lib/taskshare.sh): share a task and its blocks as a file; no account, routine or token.
. "$(dirname "$0")/lib.sh"
set +e
export LANG=C LC_ALL= DEPLOYS_TASKS_LOGINS='{}'
f="$DEPLOYS_CONFIG/tasks.json"
cli tasks add acme/shop --blocks ideas,bugs --every weekly --at 04:30 --days 2 --model haiku --name "Shop weekly" --account 11111111-2222-3333-4444-555555555555 --on >/dev/null
expect "the task is there" "$(jq -r '.tasks[0].id' "$f")" "shop"
x="$(cli tasks export shop)"
expect "kind and version" "$(jq -c '[.kind, .version]' <<<"$x")" '["deploy-center-tasks",1]'
expect "only the task's blocks" "$(jq -c '[.blocks[].id]' <<<"$x")" '["ideas","bugs"]'
expect "the task: name, blocks, schedule, model" "$(jq -c '.task | [.name, .blocks, .schedule.kind, .schedule.at, .schedule.days, .model]' <<<"$x")" '["Shop weekly",["ideas","bugs"],"weekly","04:30",[2],"haiku"]'
expect "no repo, account or switch" "$(jq -c '.task | [has("repo"), has("account"), has("on"), has("id")]' <<<"$x")" '[false,false,false,false]'
expect "--with-repo adds the repo" "$(cli tasks export shop --with-repo | jq -r .task.repo)" "acme/shop"
cli tasks export nosuch >/dev/null 2>&1; expect "an unknown task" "$?" "1"
cli tasks export >/dev/null 2>&1; expect "no task: usage" "$?" "2"
cli tasks export shop --blocks >/dev/null 2>&1; expect "a task and --blocks together: usage" "$?" "2"
expect "--blocks: all blocks" "$(cli tasks export --blocks | jq -c '[(.blocks | length), has("task")]')" '[4,false]'
expect "--blocks with ids" "$(cli tasks export --blocks ui tests | jq -c '[.blocks[].id]')" '["ui","tests"]'
o="$(cli tasks export shop --out "$tmp/share.json")"
case "$o" in *"Written to"*"2 blocks"*"no account, routine or token, and no repo"*) ok "--out writes a file" ;; *) fail "--out" "$o" ;; esac
expect "the file is the export" "$(jq -c '[.blocks[].id]' "$tmp/share.json")" '["ideas","bugs"]'
# a block that looks like a secret is left out of an export
jq '.blocks += [{id:"leaky", name:"Leaky", text:"Use the token ghp_abcdefghijklmnopqrstuvwxyz0123456789AB to push."}]' "$f" | cli tasks save >/dev/null
e="$(cli tasks export --blocks leaky ideas 2>"$tmp/err")"
expect "a secret block is left out" "$(jq -c '[.blocks[].id]' <<<"$e")" '["ideas"]'
has "and it says so" "$(cat "$tmp/err")" "looks like it holds a secret"
case "$e$(cat "$tmp/err")" in *ghp_abc*) fail "the secret leaked" "printed" ;; *) ok "the secret is never printed" ;; esac
# import into a fresh config
mv "$f" "$tmp/mine.json"
cli tasks import "$tmp/share.json" >/dev/null 2>&1; expect "a task without a repo needs --repo" "$?" "1"
expect "nothing written" "$([ -f "$f" ] && echo yes || echo no)" "no"
o="$(cli tasks import "$tmp/share.json" --repo other/store --dry-run)"
case "$o" in *"Would add 0 block(s) and the task(s) store"*"Nothing was written"*) ok "--dry-run" ;; *) fail "--dry-run" "$o" ;; esac
expect "--dry-run wrote nothing" "$([ -f "$f" ] && echo yes || echo no)" "no"
o="$(cli tasks import "$tmp/share.json" --repo other/store)"
case "$o" in *"the task(s) store (off: deploys tasks enable store)"*) ok "import a task" ;; *) fail "import" "$o" ;; esac
expect "it comes in off, with the schedule" "$(jq -c '.tasks[0] | [.id, .repo, .on, .schedule.at, .model, .blocks, has("account")]' "$f")" '["store","other/store",false,"04:30","haiku",["ideas","bugs"],false]'
# the same id with another text comes in under a new id
jq '.blocks |= map(if .id == "bugs" then .text = "Something else entirely." else . end)' "$f" | cli tasks save >/dev/null
o="$(cli tasks import "$tmp/share.json" --repo other/store --on)"
case "$o" in *"Imported 1 block(s): bugs-2 (renamed: bugs → bugs-2)"*"the task(s) store-2 (on)"*) ok "a clash is renamed" ;; *) fail "rename" "$o" ;; esac
expect "the new task uses the renamed block" "$(jq -c '.tasks[1] | [.blocks, .on]' "$f")" '[["ideas","bugs-2"],true]'
expect "the own block is untouched" "$(jq -r '.blocks[] | select(.id == "bugs") | .text' "$f")" "Something else entirely."
# a repo from the file, and stdin
expect "the repo from a --with-repo file, from stdin" "$(cli tasks export store --with-repo | cli tasks import - >/dev/null; jq -r '.tasks[2].repo' "$f")" "other/store"
# blocks only
echo '{"kind":"deploy-center-tasks","version":1,"blocks":[{"id":"review","name":"Review","text":"Review the open PRs."}]}' > "$tmp/b.json"
o="$(cli tasks import "$tmp/b.json")"; case "$o" in *"Imported 1 block(s): review."*) ok "blocks only" ;; *) fail "blocks only" "$o" ;; esac
case "$(cli tasks import "$tmp/b.json")" in *"Imported 0 block(s)."*) ok "the same block twice is reused" ;; *) fail "twice" "no" ;; esac
# a whole tasks.json (the app's "Export tasks") imports too: every task, off, no account
jq '{version, blocks: (.blocks | map(select(.id != "leaky"))), tasks}' "$tmp/mine.json" > "$tmp/whole.json"
o="$(cli tasks import "$tmp/whole.json" --dry-run)"; case "$o" in *"the task(s) shop"*) ok "a whole tasks.json" ;; *) fail "whole" "$o" ;; esac
mv "$f" "$tmp/kept.json"; cli tasks import "$tmp/whole.json" >/dev/null
expect "its task comes in off, without the account" "$(jq -c '.tasks[0] | [.id, .repo, .on, has("account")]' "$f")" '["shop","acme/shop",false,false]'
mv "$tmp/kept.json" "$f"
# refusals
n="$(jq -c . "$f")"
echo '{"kind":"deploy-center-tasks","version":1,"blocks":[{"id":"x","name":"X","text":"token ghp_abcdefghijklmnopqrstuvwxyz0123456789AB"}]}' > "$tmp/s.json"
cli tasks import "$tmp/s.json" >/dev/null 2>&1; expect "a secret block refuses the import" "$?" "1"
echo '{"some":"thing"}' > "$tmp/o.json"
cli tasks import "$tmp/o.json" >/dev/null 2>&1; expect "another file is refused" "$?" "1"
echo 'not json' > "$tmp/o.json"
cli tasks import "$tmp/o.json" >/dev/null 2>&1; expect "not JSON is refused" "$?" "1"
cli tasks import "$tmp/nope.json" >/dev/null 2>&1; expect "a missing file" "$?" "1"
echo '{"kind":"deploy-center-tasks","version":1,"blocks":[{"id":"Bad Id","name":"X","text":"y"}]}' > "$tmp/o.json"
cli tasks import "$tmp/o.json" >/dev/null 2>&1; expect "a bad block id is refused by the check" "$?" "1"
cli tasks import "$tmp/share.json" --repo nope >/dev/null 2>&1; expect "a bad --repo" "$?" "1"
cli tasks import >/dev/null 2>&1; expect "no file: usage" "$?" "2"
DEPLOYS_READONLY=1 bash ./deploys tasks import "$tmp/b.json" >/dev/null 2>&1; expect "observer mode refuses import" "$?" "1"
expect "nothing changed by the refusals" "$(jq -c . "$f")" "$n"
exit "$fails"
