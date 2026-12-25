# shellcheck shell=bash
# lib/diskjunk.sh — `deploys disk clear` ids for leftovers of installers, uninstalled apps, Mail, iOS devices and logs,
# and a list of local AI models. Each one shows its plan without --yes and changes nothing.
#
#   deploys disk clear installers [--yes] [--json]      .dmg .pkg .xip .ipsw in Downloads, Desktop and Documents (3 levels
#                                                       deep), older than 14 days and not mounted: to the Trash
#   deploys disk clear app-leftovers [--yes] [--json]   folders and settings in ~/Library of apps that are not installed
#                                                       any more, untouched for 30 days, not in use: to the Trash
#   deploys disk clear mail-downloads [--yes] [--json]  Mail's copies of opened attachments older than 30 days (the
#                                                       attachments stay in the mailbox)
#   deploys disk clear ios-leftovers [--yes] [--json]   Xcode's device support files other than the newest per platform
#                                                       (not while Xcode runs), downloaded iOS updates in ~/Library/iTunes
#   deploys disk clear xcode-archives [--yes] [--json]  Xcode archives older than 90 days: to the Trash
#   deploys disk clear ios-backups [--json]             iPhone and iPad backups with device and date; only one at a time
#                       [--yes --only <folder>]         goes, to the Trash
#   deploys disk clear logs [--yes] [--json]            files in ~/Library/Logs (DiagnosticReports too) older than 14 days
#   deploys disk clear ai-models [--json]               local AI models (Ollama, LM Studio, torch, Whisper, Hugging Face),
#                                                       shown only, each with the command of its own tool to remove one
#
# installers, mail-downloads and logs also run in the daily automatic run when autoAll is on (lib/disk.sh).
# The ids run through disk_clear_more (lib/diskextra.sh): disk_junk_list / disk_junk_run / disk_junk_what; ios-backups
# and ai-models have their own. Sourced by deploys.

DISK_JUNK_IDS="installers app-leftovers mail-downloads ios-leftovers xcode-archives logs"
# Steps of the daily automatic run (autoAll): only what is safe without a look.
export DISK_JUNK_AUTO="installers mail-downloads logs"   # read by lib/disk.sh

disk_junk_is() { case " $DISK_JUNK_IDS " in *" ${1:-} "*) [ -n "${1:-}" ] ;; *) return 1 ;; esac; }
# The ids that go to the Trash instead of being deleted: the space comes back when the Trash is emptied.
disk_junk_trashes() { case "${1:-}" in installers|app-leftovers|xcode-archives|ios-backups) return 0 ;; *) return 1 ;; esac; }

# A path that fits a tab-separated line (no tab, no newline); others are left alone.
disk_junk_ok() { case "$1" in *$'\n'*|*$'\t'*) return 1 ;; *) return 0 ;; esac; }
disk_junk_short() { case "$1" in "$HOME"/*) printf '~%s' "${1#"$HOME"}" ;; *) printf '%s' "$1" ;; esac; }
disk_junk_line() { printf '%s\t%s\t%s\n' "$1" "$(disk_kb "$1")" "${2:-$(disk_junk_short "$1")}"; }
# Whether nothing in a file or folder changed for <days> days. Not told in time: it counts as changed.
disk_junk_idle() { ! disk_recent "$2" "$1"; }

# Moves a file or folder into ~/.Trash under a name that is free there. The space comes back when the Trash is emptied.
disk_to_trash() {
  local p="$1" t="${DEPLOYS_TRASH_DIR:-$HOME/.Trash}" b n i=2
  [ -e "$p" ] || [ -L "$p" ] || return 0
  mkdir -p "$t" || return 1
  b="${p##*/}"; n="$b"
  while [ -e "$t/$n" ] || [ -L "$t/$n" ]; do n="$b $i"; i=$((i + 1)); done
  mv -- "$p" "$t/$n" || return 1
  disk_trash_note "$p" "$t/$n"
}
# Where something in the Trash came from, so `deploys disk putback` can bring it back.
disk_trash_note() {  # disk_trash_note <from> <in the Trash>
  [ -n "${DISK_DIR:-}" ] || return 0
  mkdir -p "$DISK_DIR" 2>/dev/null &&
    jq -nc --arg f "$1" --arg t "$2" --argjson at "$(date +%s)" '{from:$f, to:$t, time:$at}' >> "$DISK_DIR/trashed.jsonl" 2>/dev/null || true
}

# deploys disk putback [<name>]: what Deploy Center moved to the Trash and is still there; with a name, back it goes.
disk_putback_main() {
  local name="" a f="$DISK_DIR/trashed.jsonl" from to found="" rows
  for a in "$@"; do case "$a" in --json) ;; -*) die "Usage: deploys disk putback [<name>] [--json]" ;; *) name="$a" ;; esac; done
  rows="$({ cat "$f" 2>/dev/null || true; } | jq -r 'select(type == "object") | [.from, .to] | @tsv' 2>/dev/null |
    while IFS=$'\t' read -r from to; do [ ! -e "$to" ] || printf '%s\t%s\n' "$from" "$to"; done)"
  if [ -z "$name" ]; then
    if [ "${json:-0}" = 1 ]; then jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {from:.[0], to:.[1]})' <<<"$rows"; return 0; fi
    [ -n "$rows" ] || { echo "Nothing that Deploy Center moved to the Trash is still there."; return 0; }
    printf '%s\n' "$rows" | awk -F'\t' '{ printf "  %s  (in the Trash as %s)\n", $1, $2 }'
    echo "Bring one back: deploys disk putback <name or path>"; return 0
  fi
  # The newest entry that matches the path or its last part.
  while IFS=$'\t' read -r from to; do
    if [ "$from" = "$name" ] || [ "${from##*/}" = "$name" ]; then found="$from"$'\t'"$to"; fi
  done <<<"$rows"
  [ -n "$found" ] || die "Nothing called $name in the Trash that Deploy Center put there (deploys disk putback)."
  from="${found%%$'\t'*}"; to="${found#*$'\t'}"
  [ ! -e "$from" ] && [ ! -L "$from" ] || die "$from is there already: move it away first."
  mkdir -p "${from%/*}" && mv -- "$to" "$from" || die "Could not move $to back."
  if [ "${json:-0}" = 1 ]; then jq -nc --arg f "$from" '{restored:true, path:$f}'; else echo "Back: $from"; fi
}

# A value of a plist: plutil where there is one, else read from XML (<string> or <date>).
disk_junk_plist() {  # disk_junk_plist <plist> <key>
  local v
  if command -v plutil >/dev/null 2>&1 && v="$(plutil -extract "$2" raw -o - "$1" 2>/dev/null)"; then printf '%s\n' "$v"; return 0; fi
  awk -v k="<key>$2</key>" '
    function val(s) { if (match(s, /<(string|date)>[^<]*</)) { s = substr(s, RSTART, RLENGTH - 1); sub(/^<(string|date)>/, "", s); print s; return 1 } return 0 }
    f { val($0); exit }
    index($0, k) { f = 1; if (val(substr($0, index($0, k) + length(k)))) exit }' "$1" 2>/dev/null |
    sed -e 's/&lt;/</g' -e 's/&gt;/>/g' -e "s/&apos;/'/g" -e 's/&quot;/"/g' -e 's/&amp;/\&/g'
}

# The paths every process of this user has open, one per line (lsof). Fails when lsof fails.
disk_junk_open_files() { local l; l="$(disk_lsof -nP -u "$(id -u)" -Fn)" || return 1; printf '%s\n' "$l" | sed -n 's/^n//p'; }
# Whether a path or anything in it is in the list on stdin.
disk_junk_in_use() { DISK_P="$1" awk 'BEGIN { p = ENVIRON["DISK_P"] } $0 == p || index($0, p "/") == 1 { f = 1; exit } END { exit !f }'; }

# Whether a file came into its folder more than <days> days ago (Spotlight's "date added"): a download keeps the
# server's old time. Without that date its status change (ctime) counts, which no download can carry over from a server.
disk_junk_added_old() {  # disk_junk_added_old <path> <days>
  local a cut
  a="$(mdls -raw -name kMDItemDateAdded "$1" 2>/dev/null || true)"
  [[ "$a" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}\ [0-9:]{8} ]] || { ! disk_found "$1" -maxdepth 0 -ctime "-$2"; return; }
  cut="$(date -u -v-"$2"d '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date -u -d "$2 days ago" '+%Y-%m-%d %H:%M:%S')"
  [[ "${a:0:19}" < "$cut" ]]
}
# Whether <path> lies in a git work tree below <top>: a build result of one's own, not a download.
disk_junk_in_repo() {  # disk_junk_in_repo <path> <top>
  local d="${1%/*}"
  while [ "${#d}" -ge "${#2}" ]; do
    [ ! -e "$d/.git" ] || return 0
    d="${d%/*}"
  done
  return 1
}

# --- installers -----------------------------------------------------------------------------------------------------

disk_installers_list() {
  local mounted d f
  mounted="$(hdiutil info 2>/dev/null | sed -n 's/^image-path[[:space:]]*:[[:space:]]*//p')"
  for d in "$HOME/Downloads" "$HOME/Desktop" "$HOME/Documents"; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    while IFS= read -r -d '' f; do
      disk_junk_ok "$f" || continue
      ! disk_junk_in_repo "$f" "$d" && disk_junk_added_old "$f" 14 || continue
      if [ -n "$mounted" ] && grep -qxF "$f" <<<"$mounted"; then continue; fi
      disk_junk_line "$f"
    done < <(disk_find "$d" -mindepth 1 -maxdepth 3 -type f \( -iname '*.dmg' -o -iname '*.pkg' -o -iname '*.xip' -o -iname '*.ipsw' \) -mtime +14 -print0)
  done
  return 0
}

# --- app-leftovers --------------------------------------------------------------------------------------------------

# Bundle ids of the installed apps (lowercase): .app bundles 3 levels deep in the app folders (DEPLOYS_APP_ROOTS,
# ":"-separated) and the apps that run now.
# Fails when a search ran out of time: an app it did not get to would look removed, and its data would be offered.
disk_app_ids() {  # disk_app_ids <folder>...: the bundle id of every app in them
  local r a
  for r in "$@"; do
    [ -d "$r" ] || continue
    while IFS= read -r -d '' a; do
      [ "$a" != timeout ] || return 1
      [ -f "$a/Contents/Info.plist" ] && disk_junk_plist "$a/Contents/Info.plist" CFBundleIdentifier
    done < <(disk_find "$r" -maxdepth 3 -type d -name '*.app' -prune -print0 || { [ $? != 124 ] || printf 'timeout\0'; })
  done
  return 0
}
disk_installed_ids() {
  local roots=() found vol
  IFS=: read -r -a roots <<<"${DEPLOYS_APP_ROOTS:-/Applications:$HOME/Applications:/System/Applications:/System/Applications/Utilities}"
  if ! found="$(disk_app_ids "${roots[@]}")" || ! vol="$(disk_app_ids /Volumes/*/Applications)"; then
    echo "The installed apps could not be listed in time: app leftovers left alone." >&2; return 0
  fi
  # Nothing here means the app folders cannot be read; the few running apps or those of a mounted disk alone would
  # make everything else look like a removed app's data.
  [ -n "$found" ] || return 0
  { printf '%s\n%s\n' "$found" "$vol"
    lsappinfo list 2>/dev/null | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p'
  } | tr '[:upper:]' '[:lower:]' | grep -v '^$' | sort -u
}

# The places apps keep their data, and the bundle id an entry there stands for: "<path>\t<id>".
disk_leftover_candidates() {
  local L="$HOME/Library" e n dir re='^[A-Za-z0-9-]+\.[A-Za-z0-9-]+\.[A-Za-z0-9._-]+$' team='^[A-Z0-9]{10}\.(.+)$'
  for e in "$L/Application Support"/* "$L/Caches"/* "$L/Containers"/* "$L/Group Containers"/* "$L/Preferences"/*.plist \
           "$L/Saved Application State"/*.savedState "$L/HTTPStorages"/* "$L/WebKit"/*; do
    [ -e "$e" ] && [ ! -L "$e" ] || continue
    disk_junk_ok "$e" || continue
    n="${e##*/}"; dir="${e%/*}"; dir="${dir##*/}"
    n="${n%.plist}"; n="${n%.savedState}"; n="${n%.binarycookies}"
    if [ "$dir" = "Group Containers" ]; then
      case "$n" in systemgroup.*) continue ;; esac
      n="${n#group.}"
      if [[ "$n" =~ $team ]]; then n="${BASH_REMATCH[1]}"; fi
    fi
    [[ "$n" =~ $re ]] || continue
    printf '%s\t%s\n' "$e" "$n"
  done
}

# The ids never offered: Apple's (also Shortcuts' is.workflow and systemgroup.*), Deploy Center's and Claude's, those
# of command line tools without an app (the Vercel CLI keeps its login there), and disk.json's "leftoverKeep" (an id or
# a prefix).
disk_leftover_keep() {
  printf '%s\n' com.apple apple systemgroup is.workflow app.deploycenter com.anthropic com.vercel org.swift org.nodejs
  disk_cfg '.leftoverKeep[]?' 2>/dev/null
}

# "<path>\t<kb>\t<where>/<name>" for data of apps that are not installed: no installed app shares the id's first two
# parts (the vendor), Spotlight knows no app of that vendor, nothing changed for 30 days, no process has a file open.
disk_leftovers_list() {
  local inst cand keep open v vendors e e2 id
  inst="$(disk_installed_ids)"
  # Without any app found something is wrong (no access, another layout): then nothing is offered.
  [ -n "$inst" ] || return 0
  open="$(disk_junk_open_files)" || { echo "lsof failed: app leftovers left alone." >&2; return 0; }
  keep="$(disk_leftover_keep | tr '[:upper:]' '[:lower:]' | grep -v '^$')"
  # Through the environment: the awk of macOS refuses a line break in -v ("newline in string") and found nothing.
  cand="$(disk_leftover_candidates | DISK_INST="$inst" DISK_KEEP="$keep" awk -F'\t' '
    function vendor(s,   p) { split(s, p, "."); return p[1] "." p[2] }
    BEGIN { n = split(ENVIRON["DISK_INST"], a, "\n"); for (i = 1; i <= n; i++) if (a[i] != "") v[vendor(a[i])] = 1
            m = split(ENVIRON["DISK_KEEP"], k, "\n") }
    { id = tolower($2)
      for (i = 1; i <= m; i++) if (k[i] != "" && (id == k[i] || index(id, k[i] ".") == 1)) next
      if (vendor(id) in v) next
      print $1 "\t" id "\t" vendor(id) }')"
  [ -n "$cand" ] || return 0
  # Apps outside the app folders: Spotlight, once per vendor.
  vendors=""
  if command -v mdfind >/dev/null 2>&1; then
    # With Spotlight off every app looks gone: nothing is offered then.
    if mdutil -s / 2>/dev/null | grep -qi 'disabled'; then echo "Spotlight is off: app leftovers left alone." >&2; return 0; fi
    local found
    for v in $(printf '%s\n' "$cand" | cut -f3 | sort -u); do
      # A search that failed or ran out of time counts as "installed".
      if found="$(perl -e 'alarm shift; exec @ARGV' 20 mdfind "kMDItemCFBundleIdentifier == \"$v.*\"c" 2>/dev/null)" && [ -z "$found" ]; then continue; fi
      vendors="$vendors$v
"
    done
  fi
  while IFS=$'\t' read -r e id v; do
    [ -n "$e" ] || continue
    [ -z "$vendors" ] || ! grep -qxF "$v" <<<"$vendors" || continue
    # A command line tool has no app: an id that names a program on the PATH (com.acme.cli, org.example.acme) stays.
    if type -P "${v#*.}" >/dev/null || type -P "${id##*.}" >/dev/null; then continue; fi
    disk_junk_idle "$e" 30 || continue
    ! disk_junk_in_use "$e" <<<"$open" || continue
    e2="${e#"$HOME/Library/"}"
    disk_junk_line "$e" "$e2"
  done <<<"$cand"
}

# --- mail-downloads, logs -------------------------------------------------------------------------------------------

disk_mail_dir() { printf '%s' "$HOME/Library/Containers/com.apple.mail/Data/Library/Mail Downloads"; }
# Why an id cannot be listed at all: an empty list would read as "nothing there". Fails when nothing stands in the way.
disk_junk_blocked() {  # disk_junk_blocked <id>
  local d; d="$(disk_mail_dir)"
  [ "$1" = mail-downloads ] && [ -d "$d" ] && [ ! -L "$d" ] && ! ls "$d" >/dev/null 2>&1 || return 1
  echo "Mail Downloads cannot be read: give Deploy Center or the terminal Full Disk Access (Privacy & Security)."
}
disk_mail_list() {
  local d e why; d="$(disk_mail_dir)"
  [ -d "$d" ] && [ ! -L "$d" ] || return 0
  if why="$(disk_junk_blocked mail-downloads)"; then echo "$why" >&2; return 0; fi
  while IFS= read -r -d '' e; do
    disk_junk_ok "$e" && disk_junk_idle "$e" 30 || continue
    disk_junk_line "$e" "Mail Downloads/${e##*/}"
  done < <(disk_find "$d" -mindepth 1 -maxdepth 1 -mtime +30 -print0)
}

disk_logs_dir() { printf '%s' "$HOME/Library/Logs"; }
# One line per entry of ~/Library/Logs that holds files older than 14 days: "<entry>\t<kb of those>\t<name> (<n> files)".
disk_logs_list() {
  local d e n kb; d="$(disk_logs_dir)"
  [ -d "$d" ] && [ ! -L "$d" ] || return 0
  for e in "$d"/* "$d"/.[!.]*; do
    [ -e "$e" ] && [ ! -L "$e" ] || continue
    disk_junk_ok "$e" || continue
    n="$({ disk_find "$e" -type f -mtime +14 || true; } | grep -c . || true)"
    [ "${n:-0}" -gt 0 ] || continue
    kb="$({ disk_find "$e" -type f -mtime +14 -print0 || true; } | disk_sum0_kb)"
    printf '%s\t%s\t%s\n' "$e" "$kb" "Logs/${e##*/}$([ -d "$e" ] && echo " ($n files)")"
  done
}

# --- ios-leftovers, xcode-archives ----------------------------------------------------------------------------------

# Device support folders of Xcode other than the newest (last used) of each platform.
disk_devsupport_old() {
  local base d new
  for base in "$HOME/Library/Developer/Xcode/"{iOS,watchOS,tvOS,visionOS}" DeviceSupport"; do
    [ -d "$base" ] || continue
    new=""
    for d in "$base"/*/; do d="${d%/}"; [ -d "$d" ] || continue; if [ -z "$new" ] || [ "$d" -nt "$new" ]; then new="$d"; fi; done
    for d in "$base"/*/; do
      d="${d%/}"; [ -d "$d" ] && [ ! -L "$d" ] && [ "$d" != "$new" ] || continue
      disk_junk_ok "$d" && disk_junk_line "$d" "${base##*/}/${d##*/}"
    done
  done
}
disk_ipsw_list() {
  local d="$HOME/Library/iTunes" f
  [ -d "$d" ] || return 0
  while IFS= read -r -d '' f; do disk_junk_ok "$f" && disk_junk_line "$f"; done < <(disk_find "$d" -type f -iname '*.ipsw' -print0)
}
disk_archives_list() {
  local d="$HOME/Library/Developer/Xcode/Archives" a
  [ -d "$d" ] || return 0
  while IFS= read -r -d '' a; do
    disk_junk_ok "$a" && disk_junk_idle "$a" 90 || continue
    disk_junk_line "$a" "$(basename "$(dirname "$a")")/${a##*/}"
  done < <(disk_find "$d" -mindepth 2 -maxdepth 2 -name '*.xcarchive' -mtime +90 -print0)
}

# --- through disk_clear_more ----------------------------------------------------------------------------------------

disk_junk_what() {
  case "$1" in
    installers) echo "installers (.dmg, .pkg, .xip, .ipsw) in Downloads, Desktop and Documents older than 14 days and not mounted; they go to the Trash" ;;
    app-leftovers) echo "data and settings in ~/Library of apps that are not installed any more, untouched for 30 days and not in use (Apple's never); they go to the Trash" ;;
    mail-downloads) echo "Mail's copies of attachments you opened, older than 30 days; the attachments stay in the mails" ;;
    ios-leftovers) echo "Xcode's device support files other than the newest of each platform (Xcode copies them again from a device) and downloaded iOS updates (.ipsw)" ;;
    xcode-archives) echo "Xcode archives older than 90 days, with the symbols for their crash reports; they go to the Trash" ;;
    logs) echo "log files and crash reports in ~/Library/Logs older than 14 days" ;;
  esac
}
disk_junk_list() {
  case "$1" in
    installers) disk_installers_list ;;
    app-leftovers) disk_leftovers_list ;;
    mail-downloads) disk_mail_list ;;
    ios-leftovers) disk_devsupport_old; disk_ipsw_list ;;
    xcode-archives) disk_archives_list ;;
    logs) disk_logs_list ;;
  esac
}
disk_junk_run() {
  local l p rc=0
  if [ "$1" = ios-leftovers ] && declare -F disk_xcode_busy >/dev/null && disk_xcode_busy; then
    echo "Xcode or xcodebuild runs: device support left alone."
    l="$(disk_ipsw_list)"
  else l="$(disk_junk_list "$1")"; fi
  [ -n "$l" ] || return 0
  while IFS=$'\t' read -r p _ _; do
    [ -n "$p" ] && { [ -e "$p" ] || [ -L "$p" ]; } || continue
    case "$p" in "$HOME"/?*) ;; *) echo "not in the home folder, left alone: $p"; rc=1; continue ;; esac
    # What is deleted (not moved to the Trash) passes the same guard as every other list step: no link, no ..,
    # and its folder, with links resolved, inside the home folder.
    case "$1" in installers|app-leftovers|xcode-archives) ;; *)
      disk_rm_guard "$p" "$HOME" || { echo "kept, not safe to delete: $p"; rc=1; continue; } ;; esac
    case "$1" in
      installers|app-leftovers|xcode-archives) disk_to_trash "$p" || { echo "could not move to the Trash: $p"; rc=1; } ;;
      logs) if [ -d "$p" ]; then disk_find_limited 600 "$p" -type f -mtime +14 -delete || rc=1
            else rm -f -- "$p" || rc=1; fi ;;
      *) rm -rf -- "$p" || rc=1 ;;
    esac
  done <<<"$l"
  return "$rc"
}

# --- ios-backups ----------------------------------------------------------------------------------------------------

disk_backup_dir() { printf '%s' "$HOME/Library/Application Support/MobileSync/Backup"; }
# "<folder>\t<kb>\t<device>\t<date>\t<model>" per backup (the folder name is the device's id).
disk_backups_list() {
  local b d i n t m; b="$(disk_backup_dir)"
  [ -d "$b" ] || return 0
  for d in "$b"/*/; do
    d="${d%/}"; [ -d "$d" ] && [ ! -L "$d" ] || continue
    disk_junk_ok "$d" || continue
    i="$d/Info.plist"; n=""; t=""; m=""
    if [ -f "$i" ]; then
      n="$(disk_junk_plist "$i" "Device Name" | head -n 1 | tr '\t' ' ')"
      t="$(disk_junk_plist "$i" "Last Backup Date" | head -n 1 | tr '\t' ' ')"
      m="$(disk_junk_plist "$i" "Product Name" | head -n 1 | tr '\t' ' ')"
    fi
    printf '%s\t%s\t%s\t%s\t%s\n' "${d##*/}" "$(disk_kb "$d")" "$n" "$t" "$m"
  done
}
disk_backups_busy() { local p; p="$(ps -axwwo args= 2>/dev/null)" || true; grep -Eq '(^|/)AppleMobileBackup( |$)' <<<"$p"; }

disk_ios_backups_main() {
  local yes=0 only="" a l kb n p
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;; --json|ios-backups) ;;
      --only) only="${2:-}"; shift ;;
      *) die "Usage: deploys disk clear ios-backups [--json] | --yes --only <folder>" ;;
    esac; shift
  done
  l="$(disk_backups_list)"
  if [ "$yes" != 1 ]; then
    n="$(printf '%s' "$l" | grep -c . || true)"; kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$2} END{print s+0}')"
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg l "$l" --arg w "iPhone and iPad backups in Finder's backup folder; only one at a time goes, to the Trash" \
        "$DISK_KB_JQ"'{deleted:false, id:"ios-backups", kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") |
          {id:.[0]} + (.[1] | kbof) + {device:(.[2] // ""), date:(.[3] // ""), model:(.[4] // ""),
           name:((if (.[2] // "") != "" then .[2] else "unknown device" end) + ", " + (if (.[3] // "") != "" then .[3] else "date unknown" end))}))}'
    else
      echo "iPhone and iPad backups: $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 2). Nothing was deleted; one goes with --yes --only <folder>."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s, %s  (%s)\n", gb($2), ($3 != "" ? $3 : "unknown device"), ($4 != "" ? $4 : "date unknown"), $1}'
    fi
    return 0
  fi
  [ -n "$only" ] || die "Backups go only one at a time: deploys disk clear ios-backups --yes --only <folder> (deploys disk clear ios-backups lists them)."
  case "$only" in */*|.*|*[[:cntrl:]]*) die "No such backup: $only" ;; esac
  grep -qxF "$only" <<<"$(cut -f1 <<<"$l")" || die "No such backup: $only"
  if disk_backups_busy; then die "A backup runs right now: try again when it is done."; fi
  p="$(disk_backup_dir)/$only"; kb="$(disk_kb "$p")"
  mkdir -p "$DISK_DIR"
  local ok=true; disk_to_trash "$p" >> "$DISK_DIR/free.log" 2>&1 || ok=false
  journal_add cli disk live "Moved an iOS backup to the Trash: $(disk_gb "$kb") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson ok "$ok" --argjson k "${kb/\?/0}" --argjson a "$(disk_free_kb)" '{deleted:true, id:"ios-backups", ok:$ok, freedKB:0, trashedKB:$k, freeKB:$a, failed:(if $ok then 0 else 1 end), steps:[]}'
  elif [ "$ok" = true ]; then echo "Moved the backup ($(disk_gb "$kb") GB) to the Trash. Empty the Trash to get the space."
  else echo "The backup could not be moved to the Trash (log: $DISK_DIR/free.log)."; fi
  [ "$ok" = true ]
}

# --- ai-models ------------------------------------------------------------------------------------------------------

# "<path>\t<kb>\t<tool>\t<name>\t<how to remove>" per model or cache folder.
disk_ai_models_list() {
  local m f rel name kb d hub
  m="${OLLAMA_MODELS:-$HOME/.ollama/models}"
  if [ -d "$m/manifests" ]; then
    while IFS= read -r -d '' f; do
      disk_junk_ok "$f" || continue
      rel="${f#"$m/manifests/"}"   # <registry>/<namespace>/<model>/<tag>
      name="${rel%/*}"; name="${name#registry.ollama.ai/}"; name="${name#library/}:${rel##*/}"
      kb="$(jq -r '([.layers[]?.size, .config.size?] | map(numbers) | add // 0) / 1024 | floor' "$f" 2>/dev/null || echo 0)"
      printf '%s\t%s\t%s\t%s\t%s\n' "$f" "${kb:-0}" Ollama "$name" "ollama rm $name"
    done < <(disk_find "$m/manifests" -type f -print0)
  fi
  for d in "$HOME/.lmstudio/models" "$HOME/.cache/lm-studio/models"; do
    [ -d "$d" ] || continue
    for f in "$d"/*/*/; do
      f="${f%/}"; [ -d "$f" ] && disk_junk_ok "$f" || continue
      printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(disk_kb "$f")" "LM Studio" "${f#"$d/"}" "LM Studio: My Models, the model's … menu, Delete"
    done
  done
  d="$HOME/.cache/torch"
  [ ! -d "$d" ] || printf '%s\t%s\t%s\t%s\t%s\n' "$d" "$(disk_kb "$d")" PyTorch "torch hub cache" "delete a file in ~/.cache/torch/hub/checkpoints you no longer use; torch downloads it again when needed"
  if [ -d "$HOME/.cache/whisper" ]; then
    for f in "$HOME/.cache/whisper"/*.pt; do
      [ -f "$f" ] && disk_junk_ok "$f" || continue
      printf '%s\t%s\t%s\t%s\t%s\n' "$f" "$(disk_kb "$f")" Whisper "${f##*/}" "rm '$(disk_junk_short "$f")'; whisper downloads it again when that model is used"
    done
  fi
  hub="$(declare -F disk_hf_hub >/dev/null && disk_hf_hub || printf '%s' "$HOME/.cache/huggingface/hub")"
  [ ! -d "$hub" ] || printf '%s\t%s\t%s\t%s\t%s\n' "$hub" "$(disk_kb "$hub")" "Hugging Face" "hub cache" "huggingface-cli delete-cache; old revisions only: deploys disk clear hf-old"
  return 0
}

disk_ai_models_main() {
  local a l kb n
  for a in "$@"; do case "$a" in ai-models|--json) ;; --yes) die "AI models are only shown: remove one with its own tool (deploys disk clear ai-models lists the commands)." ;; *) die "Usage: deploys disk clear ai-models [--json]" ;; esac; done
  l="$(disk_ai_models_list)"
  n="$(printf '%s' "$l" | grep -c . || true)"; kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$2} END{print s+0}')"
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg l "$l" \
      "$DISK_KB_JQ"'{deleted:false, id:"ai-models", kb:$k, count:$n, what:"local AI models, only shown: each tool removes its own", items:($l | split("\n") | map(select(length > 0) | split("\t") |
        {id:.[0]} + (.[1] | kbof) + {tool:.[2], name:(.[2] + " " + .[3]), remove:.[4]}))}'
  else
    echo "Local AI models: $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 2). Only shown; each tool removes its own:"
    [ -z "$l" ] || printf '%s\n' "$l" | sort -t$'\t' -k2,2nr | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s %s  – %s\n", gb($2), $3, $4, $5}'
  fi
}

# deploys disk backups [--json] | trash <name>... [--yes]: the folders Deploy Center copied before it removed something
# (they hold the .env files and databases of retired worktrees and archived projects). Listed with size and age; `trash`
# moves the named ones to the Trash, where `disk putback` still finds them.
disk_backups_main() {
  local yes=0 trash=0 a name d kb days dir="$DISK_DIR/backup" rows="" rc=0 st
  local -a names=()
  for a in "$@"; do
    case "$a" in
      --json) ;; --yes) yes=1 ;;
      trash) trash=1 ;;
      -*) die "Usage: deploys disk backups [--json] | trash <name>... [--yes]" ;;
      *) [ "$trash" = 1 ] || die "Usage: deploys disk backups [--json] | trash <name>... [--yes]"; names[${#names[@]}]="$a" ;;
    esac
  done
  if [ "$trash" = 0 ]; then
    for d in "$dir"/* "$dir"/.[!.]*; do
      [ -e "$d" ] || continue
      kb="$(disk_kb "$d")"
      days=$(( ($(date +%s) - $(stat -c %Y "$d" 2>/dev/null || stat -f %m "$d")) / 86400 ))
      rows="$rows$(jq -nc --arg n "${d##*/}" --arg k "$kb" --argjson a "$days" "$DISK_KB_JQ"'{name:$n} + ($k | kbof) + {days:$a}')"$'\n'
    done
    rows="$(printf '%s' "$rows" | jq -sc --arg d "$dir" '{folder:$d, totalKB:(map(.kb) | add // 0), backups:(sort_by(-.kb))}')"
    # Stashed changes of retired worktrees (a ref in the repo, often no folder here): listed from backups.tsv, only while the ref exists.
    local sl="" t r n ref br f
    if [ -f "$DISK_DIR/backups.tsv" ]; then
      while IFS=$'\t' read -r t r n ref br f; do
        [ "$ref" != "-" ] && [ -n "$ref" ] && git -C "$r" rev-parse -q --verify "$ref" >/dev/null 2>&1 || continue
        sl="$sl$(jq -nc --argjson t "${t:-0}" --arg r "$r" --arg n "$n" --arg ref "$ref" --arg b "${br:-}" '{time:$t, repo:$r, name:$n, ref:$ref, branch:$b, restore:("git -C " + ($r | @sh) + " stash apply " + $ref)}')"$'\n'
      done < "$DISK_DIR/backups.tsv"
    fi
    rows="$(jq -c --argjson s "$(printf '%s' "$sl" | jq -sc 'sort_by(-.time)')" '. + {stashes:$s}' <<<"$rows")"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$rows"; return 0; fi
    jq -r 'if (.backups | length) == 0 then "No backups in \(.folder)." else
        "Backups in \(.folder) (\(.totalKB / 1024 | round) MB):",
        (.backups[] | "  \(if .sizeUnknown then "?" else (.kb / 1024 | round) end) MB  \(.days) days old  \(.name)"),
        "They may hold the only copy of .env files and databases. To the Trash: deploys disk backups trash <name> --yes" end,
      (if (.stashes | length) > 0 then "", "Stashed changes of retired worktrees (a ref in the repository):",
        (.stashes[] | "  \(.name)  branch \(if .branch == "" then "?" else .branch end)  \(.time | strftime("%Y-%m-%d"))  \(.restore)") else empty end)' <<<"$rows"
    return 0
  fi
  [ "${#names[@]}" -gt 0 ] || die "Usage: deploys disk backups trash <name>... [--yes]"
  for name in "${names[@]}"; do
    case "$name" in */*|.|..|"") die "Name a backup as deploys disk backups lists it (no path)" ;; esac
    [ -e "$dir/$name" ] || die "No backup named $name (see: deploys disk backups)"
  done
  for name in "${names[@]}"; do
    if [ "$yes" != 1 ]; then st="would go to the Trash"
    elif disk_to_trash "$dir/$name"; then st="moved to the Trash"
    else st="could not be moved"; rc=1; fi
    echo "  $name: $st"
  done
  [ "$yes" = 1 ] || echo "Nothing was changed. Add --yes to move them."
  return "$rc"
}
