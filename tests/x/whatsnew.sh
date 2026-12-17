#!/bin/bash
# deploys whatsnew (lib/x-whatsnew.sh): a made-up changelog, read next to the script or from DEPLOYS_CHANGELOG_URL.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers "$inst/"
echo "2.1.0" > "$inst/VERSION"
cat > "$tmp/CHANGELOG.md" <<'C'
# Changelog

## Unreleased

- not out yet

## 2.1.0 - 2027-02-01

### Highlights

- a new thing

## 2.0.1 - 2027-01-15

- a fix

## 2.0.0 - 2027-01-01

- the big one
C
c() { bash "$inst/deploys" "$@" 2>&1; }
# no file next to the script: the URL is read (file:// here, the version's tag on GitHub by default)
export DEPLOYS_CHANGELOG_URL="file://$tmp/CHANGELOG.md"
out="$(c whatsnew)"
has "this version's section" "$out" "2.1.0 (2027-02-01)"
has "its text" "$out" "- a new thing"
case "$out" in *"not out yet"*|*"a fix"*) fail "only this section" "$out" ;; *) ok "only this section" ;; esac
has "another version" "$(c whatsnew 2.0.1)" "- a fix"
expect "--since: newer ones up to this one, newest first" "$(c whatsnew --since 2.0.0 --json | jq -c 'map(.version)')" '["2.1.0","2.0.1"]'
expect "--json: date and text" "$(c whatsnew --json | jq -c '.[0] | [.date, (.text | test("a new thing"))]')" '["2027-02-01",true]'
has "--since this version: nothing" "$(c whatsnew --since 2.1.0)" "Nothing between 2.1.0 and 2.1.0"
c whatsnew 9.9.9 >/dev/null; expect "a version without a section: exit 1" "$?" "1"
c whatsnew latest >/dev/null; expect "not a version: exit 2" "$?" "2"
c whatsnew --since x >/dev/null; expect "--since x: exit 2" "$?" "2"
DEPLOYS_CHANGELOG_URL="file://$tmp/none.md" c whatsnew >/dev/null; expect "no changelog anywhere: exit 1" "$?" "1"
# a CHANGELOG.md next to the script wins over the URL
sed 's/a new thing/the local file/' "$tmp/CHANGELOG.md" > "$inst/CHANGELOG.md"
has "the file next to the script is read first" "$(c whatsnew)" "the local file"
has "listed in more" "$(c more)" "whatsnew"
exit "$fails"
