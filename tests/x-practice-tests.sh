#!/bin/bash
# deploys practice: fake gh and vercel, a temporary folder, no network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
export DEPLOYS_VERCEL_NO_KEYCHAIN=1 VERCEL_TOKEN=fake
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"
export CALLS="$tmp/calls"; : > "$CALLS"
cat > "$tmp/bin/gh" <<'GH'
#!/bin/bash
echo "gh $*" >> "$CALLS"
case "$*" in
  "api user --jq .login") echo ann ;;
  "api repos/ann/taken") echo '{}' ;;
  "api repos/"*) exit 1 ;;
  "repo create "*) ;;
  *) exit 1 ;;
esac
GH
cat > "$tmp/bin/vercel" <<'VC'
#!/bin/bash
echo "vercel $*" >> "$CALLS"
case "$2" in
  /v2/teams*) echo '{"teams":[]}' ;;
  /v11/projects*) prev=""; for a in "$@"; do [ "$prev" = --input ] && cat "$a" >> "$CALLS"; prev="$a"; done
    [ -z "${VERCEL_FAILS:-}" ] || { echo "Error: repository not found" >&2; exit 1; }; echo '{"id":"prj_1"}' ;;
  *) echo '{}' ;;
esac
VC
chmod +x "$tmp/bin/gh" "$tmp/bin/vercel"
export PATH="$tmp/bin:$PATH"
D=(bash ./deploys)

out="$("${D[@]}" practice)"
expect "plan: says how to create" "$(grep -c -- '--yes' <<<"$out")" 1
expect "plan: nothing was asked or made" "$(wc -l < "$CALLS" | tr -d ' ') $([ -e "$HOME/deploy-practice" ] && echo there || echo none)" "0 none"
expect "plan --json" "$("${D[@]}" practice toy --json | jq -c '[.name, .created]')" '["toy",false]'
rc=0; "${D[@]}" practice Bad_Name >/dev/null 2>&1 || rc=$?
expect "a name neither host takes" "$rc" 2

mkdir -p "$tmp/full"; echo mine > "$tmp/full/keep"
rc=0; "${D[@]}" practice toy --dir "$tmp/full" --yes >/dev/null 2>&1 || rc=$?
expect "a folder with something in it is left alone" "$([ "$rc" != 0 ] && cat "$tmp/full/keep"; ls "$tmp/full")" "$(printf 'mine\nkeep')"
rc=0; "${D[@]}" practice taken --yes >/dev/null 2>&1 || rc=$?
expect "a repository that is there is not taken" "$([ "$rc" != 0 ] && echo refused) $(grep -c 'repo create' "$CALLS") $([ -e "$HOME/taken" ] && echo there || echo none)" "refused 0 none"
: > "$DEPLOYS_CONFIG/readonly"
rc=0; "${D[@]}" practice toy --yes >/dev/null 2>&1 || rc=$?
expect "observer mode refuses" "$([ "$rc" != 0 ] && echo refused) $([ -e "$HOME/toy" ] && echo there || echo none)" "refused none"
rm "$DEPLOYS_CONFIG/readonly"

: > "$CALLS"
r="$("${D[@]}" practice toy --yes --json)"
expect "created" "$(jq -c '[.repo, .created]' <<<"$r")" '["ann/toy",true]'
expect "the repository is private and pushed" "$(grep -c 'gh repo create ann/toy --private --source .* --push' "$CALLS")" 1
expect "the Vercel project is linked" "$(grep -c '"gitRepository":{"type":"github","repo":"ann/toy"}' "$CALLS")" 1
expect "nothing is deployed" "$(grep -cE 'deployments| deploy( |$)' "$CALLS")" 0
expect "one commit on main" "$(git -C "$HOME/toy" log --oneline main | wc -l | tr -d ' ')" 1
if command -v node >/dev/null 2>&1; then
  expect "the site builds" "$(cd "$HOME/toy" && node build.js && grep -c '<h1>Version 1</h1>' public/index.html)" 1
  rc=0; (cd "$HOME/toy" && grep -v '<h1>' index.html > x && mv x index.html && node build.js) >/dev/null 2>&1 || rc=$?
  expect "without a heading the build fails" "$rc" 1
fi

rc=0; out="$(VERCEL_FAILS=1 "${D[@]}" practice other --yes 2>&1)" || rc=$?
expect "Vercel says no: what is left is named" "$([ "$rc" != 0 ] && grep -c 'Already there: .*ann/other' <<<"$out")" 1
exit "$fails"
