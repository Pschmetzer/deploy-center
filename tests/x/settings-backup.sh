#!/bin/bash
# deploys settings backup / backups (lib/x-settings.sh): dated exports in a folder, the oldest go.
. "$(dirname "$0")/lib.sh"
mkdir -p "$tmp/lc"; printf '#!/bin/bash\nexit 0\n' > "$tmp/lc/launchctl"; chmod +x "$tmp/lc/launchctl"; export PATH="$tmp/lc:$PATH"
echo '{"budget":25}' > "$DEPLOYS_CONFIG/budget.json"
echo '{"token":"ghp_abcdefgh12345678"}' > "$DEPLOYS_CONFIG/prices.json"
has "a first backup" "$(cli settings backup 2>/dev/null)" "Backed up 3 file(s)"
dir="$DEPLOYS_CONFIG/backups"
expect "one file" "$(ls "$dir" | awk '/^settings-/{n++} END{print n+0}')" "1"
expect "the folder is 0700" "$(stat -c %a "$dir" 2>/dev/null || stat -f %Lp "$dir")" "700"
expect "the file is 0600" "$(stat -c %a "$dir"/settings-* 2>/dev/null || stat -f %Lp "$dir"/settings-*)" "600"
case "$(cat "$dir"/settings-*)" in *ghp_*) fail "no key in a backup" "found" ;; *) ok "no key in a backup" ;; esac
has "nothing changed: nothing written" "$(cli settings backup 2>/dev/null)" "Nothing changed"
expect "still one file" "$(ls "$dir" | awk '/^settings-/{n++} END{print n+0}')" "1"
for v in 1 2 3; do echo "{\"budget\":$v}" > "$DEPLOYS_CONFIG/budget.json"; cli settings backup --keep 2 >/dev/null 2>&1; done
expect "--keep 2 keeps two" "$(ls "$dir" | awk '/^settings-/{n++} END{print n+0}')" "2"
expect "the newest holds the last change" "$(jq -c '.files["budget.json"]' "$dir/$(ls "$dir" | sort -r | head -n 1)")" '{"budget":3}'
# Many backups in one second (a fast machine): the newest always gets the highest number, also after one was removed.
mkdir -p "$tmp/clock" "$tmp/same"
real_date="$(command -v date)"
printf '#!/bin/bash\nif [ "$1" = "+%%Y-%%m-%%d-%%H%%M%%S" ]; then echo 2026-01-02-030405; else exec %s "$@"; fi\n' "$real_date" > "$tmp/clock/date"
chmod +x "$tmp/clock/date"
for v in 4 5 6 7; do echo "{\"budget\":$v}" > "$DEPLOYS_CONFIG/budget.json"; PATH="$tmp/clock:$PATH" cli settings backup --keep 2 --dir "$tmp/same" >/dev/null 2>&1; done
expect "one second: --keep 2 keeps two" "$(ls "$tmp/same" | awk '/^settings-/{n++} END{print n+0}')" "2"
expect "one second: the newest holds the last change" "$(jq -c '.files["budget.json"]' "$tmp/same/$(ls "$tmp/same" | sort -r | head -n 1)")" '{"budget":7}'
expect "one second: the numbers go on" "$(ls "$tmp/same" | sort | tr '\n' ' ')" "settings-2026-01-02-030405-03.json settings-2026-01-02-030405-04.json "
has "backups lists them" "$(cli settings backups)" "file(s)"
expect "backups --json, newest first" "$(cli settings backups --json | jq -c '[.[0].files, length]')" '[["budget.json","providers.json","vercel-repos.json"],2]'
# back from a backup: settings import
echo '{"budget":99}' > "$DEPLOYS_CONFIG/budget.json"
cli settings import "$dir/$(ls "$dir" | sort -r | head -n 1)" --yes >/dev/null
expect "import of a backup" "$(jq -c . "$DEPLOYS_CONFIG/budget.json")" '{"budget":3}'
cli settings backup --dir "$tmp/elsewhere" >/dev/null 2>&1
expect "--dir" "$(ls "$tmp/elsewhere" | awk '/^settings-/{n++} END{print n+0}')" "1"
has "the schedule" "$(cli settings backup schedule on 02:15 2>&1)" "every day at 02:15"
out="$(DEPLOYS_LAUNCH_DIR="$tmp/la" cli settings backup schedule on --dir "$tmp/cloud drive" --keep 30 2>&1)"
has "schedule --dir: said" "$out" "every day at 03:30 to $tmp/cloud drive"
plist="$(cat "$tmp/la/app.deploycenter.settings-backup.plist")"
has "schedule --dir: the job gets the folder and --keep" "$plist" "<string>backup</string><string>--dir</string><string>$tmp/cloud drive</string><string>--keep</string><string>30</string>"
root="$PWD"; ( cd "$tmp" && DEPLOYS_LAUNCH_DIR="$tmp/la" bash "$root/deploys" settings backup schedule on 04:00 --dir rel >/dev/null 2>&1 )
has "schedule --dir: a relative folder is made absolute" "$(cat "$tmp/la/app.deploycenter.settings-backup.plist")" "/rel</string>"
cli settings backup schedule on --keep 0 >/dev/null 2>&1; expect "schedule --keep 0: exit 2" "$?" "2"
cli settings backup schedule on 02:00 03:00 >/dev/null 2>&1; expect "two times: exit 2" "$?" "2"
cli settings backup --keep 0 >/dev/null 2>&1; expect "--keep 0: exit 2" "$?" "2"
cli settings backup schedule on 25:00 >/dev/null 2>&1; expect "a bad time: exit 2" "$?" "2"
exit "$fails"
