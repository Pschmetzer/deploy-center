#!/bin/bash
# deploys disk backups, disk large trash, disk apps trash: temp folders only.
. "$(dirname "$0")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fails=$((fails+1)) ;; esac; }
yes_() { if eval "$2"; then echo "ok   $1"; else echo "FAIL $1"; fails=$((fails+1)); fi; }
tmp="$(cd "$(mktemp -d)" && pwd -P)"; trap 'rm -rf "$tmp"' EXIT
export HOME="$tmp/home" DEPLOYS_CONFIG="$tmp/config" DEPLOYS_TRASH_DIR="$tmp/trash" NO_COLOR=1 DEPLOYS_TESTING=1
d="$DEPLOYS_CONFIG/disk"; mkdir -p "$HOME/Movies" "$d/backup/old-wt" "$tmp/Applications/Fake.app/Contents"
printf '{"enabled":[]}' > "$DEPLOYS_CONFIG/providers.json"
echo SECRET=1 > "$d/backup/old-wt/.env"; : > "$HOME/Movies/big.mov"; : > "$HOME/Movies/other.mov"
jq -nc --arg p "$HOME/Movies/big.mov" '{files:[{path:$p, kb:1}]}' > "$d/large.json"
jq -nc --arg p "$tmp/Applications/Fake.app" '{apps:[{path:$p, kb:1}]}' > "$d/apps.json"
c() { bash ./deploys "$@" 2>&1; }

has "backups listed" "$(c disk backups)" "old-wt"
has "plan only without --yes" "$(c disk backups trash old-wt)" "would go to the Trash"
yes_ "still there" '[ -f "$d/backup/old-wt/.env" ]'
c disk backups trash ../x --yes >/dev/null; yes_ "a path is refused" '[ $? -ne 0 ]'
c disk backups trash old-wt --yes >/dev/null
yes_ "backup in the Trash" '[ -f "$tmp/trash/old-wt/.env" ] && [ ! -e "$d/backup/old-wt" ]'
has "a file the list does not show is refused" "$(c disk large trash "$HOME/Movies/other.mov" --yes)" "not in the list"
yes_ "it stays" '[ -e "$HOME/Movies/other.mov" ]'
c disk large trash "$HOME/Movies/big.mov" --yes >/dev/null
yes_ "listed file in the Trash" '[ -e "$tmp/trash/big.mov" ] && [ ! -e "$HOME/Movies/big.mov" ]'
c disk apps trash "$tmp/Applications/Fake.app" --yes >/dev/null
yes_ "listed app in the Trash" '[ -d "$tmp/trash/Fake.app" ]'
# --with-data: the app's own folders go with it; another app's and a second copy's data stay.
mk() { mkdir -p "$1/Contents"; printf '<?xml version="1.0"?>\n<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string></dict></plist>\n' "$2" > "$1/Contents/Info.plist"; }
export DEPLOYS_DISK_APPS="$tmp/Applications" DEPLOYS_LAUNCHCTL=true
mk "$tmp/Applications/Gone Editor.app" com.example.editor; mk "$tmp/Applications/Twin.app" com.example.twin; mk "$tmp/Applications/Twin copy.app" com.example.twin
L="$HOME/Library"; mkdir -p "$L/Caches/com.example.editor" "$L/Caches/com.example.editorpro" "$L/Application Support/Gone Editor" "$L/Preferences" "$L/Caches/com.example.twin"
: > "$L/Preferences/com.example.editor.plist"
jq -nc --arg a "$tmp/Applications/Gone Editor.app" --arg b "$tmp/Applications/Twin.app" '{apps:[{path:$a},{path:$b}]}' > "$d/apps.json"
has "with data: plan names the settings" "$(c disk apps trash "$tmp/Applications/Gone Editor.app" --with-data)" "com.example.editor.plist"
yes_ "plan moves nothing" '[ -f "$L/Preferences/com.example.editor.plist" ]'
c disk apps trash "$tmp/Applications/Gone Editor.app" "$tmp/Applications/Twin.app" --with-data --yes >/dev/null
yes_ "app and its data gone" '[ ! -e "$tmp/Applications/Gone Editor.app" ] && [ ! -e "$L/Preferences/com.example.editor.plist" ] && [ ! -e "$L/Caches/com.example.editor" ] && [ ! -e "$L/Application Support/Gone Editor" ]'
yes_ "a similar id stays" '[ -d "$L/Caches/com.example.editorpro" ]'
yes_ "second copy installed: its data stays" '[ -d "$L/Caches/com.example.twin" ]'

has "putback knows them" "$(c disk putback)" "big.mov"
exit "$fails"
