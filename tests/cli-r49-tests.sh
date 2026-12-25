#!/bin/bash
# CLI hardening, part 6 (IDEEN-NEU-2026-12-17 CLI): self-update remembers the last answer, completion cache. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$2] lacks [$3]" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"

# self-update --check: a release folder as the "download page" (file://), then gone: the last answer is still shown.
rel="$tmp/rel/latest/download"; mkdir -p "$rel"
printf '%s  deploys-cli-9.9.9.tar.gz\n' "$(printf 'x' | sha256sum 2>/dev/null | cut -d' ' -f1 || printf 'x' | shasum -a 256 | cut -d' ' -f1)" > "$rel/checksums.txt"
export DEPLOYS_UPDATE_BASE="file://$tmp/rel"
out="$(bash deploys self-update --check 2>&1)"; rc=$?
expect "self-update --check: an update is found" "$rc" 10
expect "self-update --check: the answer is remembered" "$(jq -r .latest "$DEPLOYS_CONFIG/latest.json")" 9.9.9
rm -rf "$tmp/rel"
out="$(bash deploys self-update --check 2>&1)"; rc=$?
expect "self-update --check offline: exit 1" "$rc" 1
has "self-update --check offline: says when it last knew" "$out" "Last checked 0 day(s) ago: the latest release was 9.9.9."
has "self-update --check offline --json: lastKnown" "$(bash deploys self-update --check --json 2>&1)" '"lastKnown":{"latest":"9.9.9","daysAgo":0}'

# self-update --install: a copy as install.sh lays it out (<prefix>/lib/deploys) and a made-up release 99.0.0.
pre="$tmp/pre"; mkdir -p "$pre/lib/deploys"
cp -R deploys lib providers VERSION "$pre/lib/deploys/"
mkdir -p "$tmp/stage/deploys-cli-99.0.0"; cp -R "$pre/lib/deploys/." "$tmp/stage/deploys-cli-99.0.0/"
echo 99.0.0 > "$tmp/stage/deploys-cli-99.0.0/VERSION"
mk_release() {  # mk_release [wrong]: the folder of release 99.0.0, with a wrong checksum when asked
  local r="$tmp/rel2" h
  rm -rf "$r"; mkdir -p "$r/latest/download" "$r/download/v99.0.0"
  tar -czf "$r/download/v99.0.0/deploys-cli-99.0.0.tar.gz" -C "$tmp/stage" deploys-cli-99.0.0
  h="$({ sha256sum "$r/download/v99.0.0/deploys-cli-99.0.0.tar.gz" 2>/dev/null || shasum -a 256 "$r/download/v99.0.0/deploys-cli-99.0.0.tar.gz"; } | cut -d' ' -f1)"
  [ "${1:-}" != wrong ] || h="$(printf '%064d' 0)"
  printf '%s  deploys-cli-99.0.0.tar.gz\n' "$h" > "$r/latest/download/checksums.txt"
}
export DEPLOYS_UPDATE_BASE="file://$tmp/rel2"
mk_release wrong
out="$(bash "$pre/lib/deploys/deploys" self-update --install 2>&1)"; rc=$?
expect "install: a wrong checksum exits 1" "$rc" 1
has "install: a wrong checksum is named" "$out" "SHA-256 mismatch"
expect "install: nothing changed" "$(cat "$pre/lib/deploys/VERSION")" "$(cat VERSION)"
mk_release
out="$(bash deploys self-update --install 2>&1)"; rc=$?
expect "install: a git checkout is not replaced (exit 1)" "$rc" 1
has "install: says how that copy is updated" "$out" "Nothing was changed."
out="$(bash "$pre/lib/deploys/deploys" self-update --install 2>&1)"; rc=$?
expect "install: exit 0" "$rc" 0
expect "install: the new version is there" "$(cat "$pre/lib/deploys/VERSION")" 99.0.0
expect "install: no work folder is left" "$(ls -A "$pre/lib")" deploys
has "install again: up to date" "$(bash "$pre/lib/deploys/deploys" self-update --install 2>&1)" "up to date"
bash deploys self-update --install --check >/dev/null 2>&1; expect "install and check together: usage" "$?" 2

# Completion: the list of commands is read from the real script (the built-in list is only a safety net).
words="$(bash deploys completion bash 2>/dev/null | tr ' ' '\n' | sort -u | wc -l | tr -d ' ')"
[ "$words" -ge 100 ] && ok "completion: well over a hundred words (the case labels are read: $words)" || fail "completion: the list shrank to the safety net" "$words"

# The copy is kept per key; a second run at once keeps the file of the first.
bash deploys completion bash >/dev/null 2>&1; a="$(find "$DEPLOYS_CONFIG/completions" -name 'bash.*' | wc -l | tr -d ' ')"
expect "completion: one copy" "$a" 1
touch "$DEPLOYS_CONFIG/completions/bash.1"
for f in "$DEPLOYS_CONFIG/completions"/bash.*; do case "$f" in */bash.1) ;; *) rm -f "$f" ;; esac; done
bash deploys completion bash >/dev/null 2>&1
expect "completion: a copy of another key is removed, the new one is kept" "$(find "$DEPLOYS_CONFIG/completions" -name 'bash.*' | wc -l | tr -d ' ')" 1

echo; [ "$fails" = 0 ] && echo "cli r49 tests: all ok" || { echo "cli r49 tests: $fails failed"; exit 1; }
