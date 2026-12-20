#!/bin/bash
# The size and secret checks before a push see only what the branch itself brings in, not files that came with the base.
. "$(dirname "$0")/lib.sh"
set +e
export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com GIT_CONFIG_NOSYSTEM=1
r="$tmp/r"; git init -q -b main "$r"
echo a > "$r/a"; git -C "$r" add -A; git -C "$r" commit -qm a
git -C "$r" switch -q -c feat; echo mine > "$r/mine"; echo b > "$r/a"; git -C "$r" add -A; git -C "$r" commit -qm mine
git -C "$r" switch -q main; echo big > "$r/big.json"; git -C "$r" add -A; git -C "$r" commit -qm big
git -C "$r" switch -q feat; git -C "$r" merge -q --no-edit main
o="$(. ./lib/prsfix.sh; prs_own_files "$r" main "$(printf 'big.json\nmine\na\n')")"
expect "own files: the base's big file is left out, the branch's own stay" "$o" $'mine\na'
[ "$fails" -eq 0 ] && echo "All own-files tests passed." || { echo "$fails failed"; exit 1; }
