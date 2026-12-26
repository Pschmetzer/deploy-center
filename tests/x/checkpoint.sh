#!/bin/bash
# deploys checkpoint (lib/x-checkpoint.sh): a private git ref per order; the index, the branch and the files stay untouched.
. "$(dirname "$0")/lib.sh"
export GIT_CONFIG_GLOBAL=/dev/null GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
r="$tmp/repo"; mkdir -p "$r"; git -C "$r" init -q -b main; printf 'one\n' > "$r/a.txt"; git -C "$r" add a.txt; git -C "$r" commit -qm init
has "off by default" "$(cli checkpoint status)" "off"
printf '{"cwd":"%s","prompt":"fix it"}' "$r" | cli checkpoint hook; expect "the hook does nothing while off" "$(git -C "$r" for-each-ref refs/deploys | wc -l | tr -d ' ')" "0"
has "on" "$(cli checkpoint on)" "on"
printf 'two\n' >> "$r/a.txt"; printf 'new\n' > "$r/b.txt"; printf 'ignored\n' > "$r/.gitignore"; git -C "$r" add .gitignore; git -C "$r" commit -qm ig
before="$(git -C "$r" status --porcelain; git -C "$r" rev-parse HEAD)"
printf '{"cwd":"%s","prompt":"first order"}' "$r" | cli checkpoint hook; expect "hook exit 0" "$?" "0"
expect "one checkpoint" "$(git -C "$r" for-each-ref refs/deploys/checkpoints | wc -l | tr -d ' ')" "1"
expect "the index, the branch and the files are untouched" "$(git -C "$r" status --porcelain; git -C "$r" rev-parse HEAD)" "$before"
has "unchanged is not saved twice" "$(cli checkpoint save "$r")" "Nothing changed"
id="$(cli checkpoint list "$r" --json | jq -r '.[0].id')"
expect "the label is the prompt" "$(cli checkpoint list "$r" --json | jq -r '.[0].label')" "first order"
printf 'three\n' >> "$r/a.txt"; rm "$r/b.txt"
has "the second save" "$(cli checkpoint save "$r" --label second)" "Saved checkpoint"
has "diff: what the first order changed" "$(cli checkpoint diff "$id" "$r")" "+three"
has "diff: a removed file" "$(cli checkpoint diff "$id" "$r")" "b.txt"
printf 'four\n' >> "$r/a.txt"
has "diff of the last one reads the folder now" "$(cli checkpoint diff "$(cli checkpoint list "$r" --json | jq -r '.[1].id')" "$r")" "+four"
has "restore into a new folder" "$(cli checkpoint restore "$id" --to "$tmp/out" "$r")" "Nothing in"
expect "the restored file is the old state" "$(cat "$tmp/out/b.txt")" "new"
cli checkpoint restore "$id" --to "$tmp/out" "$r" >/dev/null 2>&1; expect "a folder that is not empty is refused" "$?" "1"
cli checkpoint restore "$id" --to "$r" >/dev/null 2>&1; expect "the working folder is refused" "$?" "1"
cli checkpoint diff "../x" "$r" >/dev/null 2>&1; expect "a bad id" "$?" "1"
cli checkpoint save "$tmp" >/dev/null 2>&1; expect "outside git" "$?" "1"
printf 'secret\n' > "$r/hidden"; printf 'hidden export-ignore\n' > "$r/.gitattributes"
cli checkpoint save "$r" >/dev/null; hid="$(cli checkpoint list "$r" --json | jq -r '.[-1].id')"
cli checkpoint restore "$hid" --to "$tmp/out2" "$r" >/dev/null
expect "restore keeps an export-ignore file" "$(cat "$tmp/out2/hidden" 2>&1)" "secret"
cli checkpoint restore "$hid" --to "$r/inside" "$r" >/dev/null 2>&1; expect "a folder inside the working tree is refused" "$?" "1"
for i in 1 2 3 4 5 6 7 8 9 10 11; do printf '%s\n' "$i" > "$r/n.txt"; cli checkpoint save "$r" >/dev/null; done
expect "ids sort in order past 9 saves in one second" "$(cli checkpoint list "$r" --json | jq -c '[.[].id] == ([.[].id] | sort)')" "true"
expect "no parent link: pruning can release old ones" "$(git -C "$r" rev-list --count "$(git -C "$r" for-each-ref --sort=-refname --count=1 --format='%(refname)' refs/deploys/checkpoints/)")" "1"
# Secret files that .gitignore does not cover never reach the git objects, and are named.
printf 'FAKE=1\n' > "$r/.env"; mkdir -p "$r/sub"; printf 'FAKE=2\n' > "$r/sub/.env.local"; printf 'k\n' > "$r/server.pem"; printf 'k\n' > "$r/a b.key"; printf 'FAKE=\n' > "$r/.env.example"
blob="$(git hash-object "$r/.env")"
out="$(cli checkpoint save "$r" 2>&1)"
has "save names what it left out" "$out" "Left out of the checkpoint"
for n in .env sub/.env.local server.pem "a b.key"; do has "names $n" "$out" "$n"; done
last="$(git -C "$r" for-each-ref --sort=-refname --count=1 --format='%(refname)' refs/deploys/checkpoints/)"
expect "only the template is saved" "$(git -C "$r" ls-tree -r --name-only "$last" | grep -E 'env|pem|key' | tr '\n' ' ')" ".env.example "
cli checkpoint diff "${last##*/}" "$r" >/dev/null 2>&1
git -C "$r" cat-file -e "$blob" 2>/dev/null; expect "save and diff write no object for it" "$?" "1"
printf 'five\n' >> "$r/a.txt"
has "the hook tells the person" "$(printf '{"cwd":"%s","prompt":"x"}' "$r" | cli checkpoint hook | jq -r .systemMessage)" "server.pem"
has "off" "$(cli checkpoint off)" "off"
echo "fails: $fails"; exit "$fails"
