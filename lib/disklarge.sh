# shellcheck shell=bash
# lib/disklarge.sh — the overview "Large files & apps": what is big, so you can decide yourself what goes.
#
#   deploys disk large [--min-mb 200] [--limit 100] [--refresh] [--json]
#       The biggest single files under the home folder: path, KB, kind (from the extension and the place), when last
#       opened and modified, and the folder group (Downloads, Movies, Documents, Desktop, other). Left out: the Trash,
#       .git, node_modules, app bundles (*.app), photo and media libraries, Apple's own containers (Mail, Messages,
#       Containers/com.apple.*), simulators, and the virtual disks of Docker, OrbStack, Colima and Lima.
#   deploys disk apps [--refresh] [--json]
#       Every app in /Applications and ~/Applications (and one vendor folder deep): size, last used (Spotlight's
#       kMDItemLastUsedDate), unused for 90 days or more, installed twice (the same bundle id more than once), and the
#       extras outside the bundle that can go without harm: its cache in ~/Library/Caches and old updater downloads.
#
#   deploys disk large trash <path>... [--yes] | disk apps trash <app>... [--with-data] [--yes]
#       What the list shows goes to the Trash, unless a program has it open; `disk putback` brings it back.
#       --with-data (to uninstall): the app's settings and data in ~/Library go along, only those named by exactly its
#       bundle id (and Application Support/<app name>). Group containers, the keychain and /Library stay.
#
# Nothing is deleted here, and an .app bundle is never changed (that breaks its signature): the app moves a file, an
# app or its extras to the Trash on a click and after a question. Both results are cached in <config>/disk/large.json
# and apps.json; the perf agent refreshes them once a day at the lowest priority (disk_large_tick, from disk_tick).
# Sourced by deploys; uses die, DISK_DIR, disk_now (lib/disk.sh).

DISK_LARGE_UNUSED_DAYS="${DEPLOYS_DISK_UNUSED_DAYS:-90}"

disk_large_stat() {  # "<bytes>\t<mtime>\t<atime>": GNU stat, else BSD stat (macOS)
  stat -c '%s	%Y	%X' -- "$1" 2>/dev/null || stat -f '%z	%m	%a' -- "$1" 2>/dev/null
}

# Spotlight's last-used date of a file or an app as "YYYY-MM-DD HH:MM:SS" (UTC), or nothing (no mdls, never opened).
disk_large_used() {
  local d
  command -v mdls >/dev/null 2>&1 || return 0
  d="$(mdls -raw -name kMDItemLastUsedDate -- "$1" 2>/dev/null | tr -d '\0')"
  case "$d" in [12][0-9][0-9][0-9]-*) printf '%s' "${d:0:19}" ;; esac
}

# "<bytes>\t<mtime>\t<atime>\t<path>" for every file of at least <min bytes>, without what may not be touched.
# Fails when the time limit stopped the search: a part of the home folder is no list of its biggest files.
disk_large_find() {  # disk_large_find <min bytes>
  local min="$1" t="${DEPLOYS_DISK_LARGE_TIMEOUT:-1800}" f s L="$HOME/Library" found rc
  found="$(mktemp "${TMPDIR:-/tmp}/deploys-large.XXXXXX")" || return 1
  perl -e 'alarm shift; exec @ARGV' "$t" nice -n 19 find "$HOME" -xdev \
      \( -path "$HOME/.Trash" -o -name .git -o -name node_modules -o -name '*.app' \
         -o -name '*.photoslibrary' -o -name '*.musiclibrary' -o -name '*.fcpbundle' -o -name '*.tvlibrary' \
         -o -path "$L/Containers/com.apple.*" -o -path "$L/Group Containers/group.com.apple.*" \
         -o -path "$L/Group Containers/*.com.apple.*" -o -path "$L/Mail" -o -path "$L/Messages" \
         -o -path "$L/Developer/CoreSimulator" -o -path "$L/Containers/com.docker.docker" \
         -o -path "$L/Group Containers/*docker*" -o -path "$L/Group Containers/*orbstack*" \
         -o -path "$HOME/.orbstack" -o -path "$HOME/OrbStack" -o -path "$HOME/.docker" -o -path "$HOME/.colima" \
         -o -path "$HOME/.lima" -o -path "${DISK_DIR:-$HOME/.config/deploys/disk}" \) -prune -o \
      -type f -size +"$(( min / 1024 - 1 ))"k -print > "$found" 2>/dev/null
  rc=$?  # 1: folders it may not read (normal); 128 and more: stopped by the time limit
  if [ "$rc" -ge 128 ]; then
    rm -f "$found"; echo "The search for large files was stopped after ${t} seconds (DEPLOYS_DISK_LARGE_TIMEOUT)." >&2; return 1
  fi
  while IFS= read -r f; do
    case "${f##*/}" in Docker.raw|*.orbstack) continue ;; esac
    s="$(disk_large_stat "$f")" || continue
    [ "${s%%	*}" -ge "$min" ] 2>/dev/null || continue
    printf '%s\t%s\n' "$s" "$f"
  done < "$found"
  rm -f "$found"
}

disk_large_measure() {  # disk_large_measure <min MB> <limit>
  local mb="$1" n="$2" m a f kb rows cand
  cand="$(disk_large_find $(( mb * 1048576 )))" || return 1
  # Every candidate is measured before the limit: a big sparse file holds less than it says.
  rows="$(printf '%s\n' "$cand" | sort -t "$(printf '\t')" -k1,1nr |
    while IFS=$'\t' read -r _ m a f; do
      # Allocated, not apparent size: a sparse file takes what it holds.
      [ -n "$f" ] || continue
      kb="$(du -k -- "$f" 2>/dev/null | cut -f1)"; [ -n "$kb" ] || continue
      [ "$kb" -ge $(( mb * 1024 )) ] || continue
      printf '%s\t%s\t%s\t%s\t%s\n' "$kb" "$m" "$a" "$(disk_large_used "$f")" "$f"
    done | sort -t "$(printf '\t')" -k1,1nr | head -n "$n")"
  printf '%s\n' "$rows" | jq -Rsc --argjson time "$(disk_now)" --argjson mb "$mb" --argjson n "$n" --arg home "$HOME" '
    def ext: (split("/") | last | ascii_downcase) as $b | if ($b | test("\\.")) then ($b | split(".") | last) else "" end;
    def kind($p):
      ($p | ext) as $e |
      ($p | ltrimstr($home + "/")) as $r |
      if ($e | IN("safetensors","gguf","ggml","ckpt","pt","pth","onnx","mlmodel","mlpackage","h5","tflite","pb","npz"))
         or ($e == "bin" and ($r | test("models|huggingface|ollama|lm-?studio"; "i"))) then "model"
      elif ($r | test("^(Library/(?!Mobile Documents/)|\\.)")) then "app-data"
      elif ($e | IN("mp4","mov","m4v","mkv","avi","wmv","flv","webm","mts","m2ts","mpg","mpeg","3gp","braw","r3d","mxf")) then "video"
      elif ($e | IN("jpg","jpeg","png","heic","heif","tif","tiff","raw","cr2","cr3","nef","arw","dng","psd","psb","gif","bmp","webp","exr")) then "image"
      elif ($e | IN("zip","tar","gz","tgz","bz2","xz","7z","rar","zst","lz4","tbz","tbz2")) then "archive"
      elif ($e | IN("dmg","iso","img","sparseimage","sparsebundle","vmdk","vdi","qcow2","vhd","vhdx","pkg","mpkg","xip","ipa")) then "disk-image"
      else "other" end;
    def group($p): ($p | ltrimstr($home + "/") | split("/")) as $s |
      if ($s | length) > 1 and ($s[0] | IN("Downloads","Movies","Documents","Desktop")) then ($s[0] | ascii_downcase) else "other" end;
    def utc: if . == "" or . == null then null else (strptime("%Y-%m-%d %H:%M:%S") | mktime) end;
    split("\n") | map(select(length > 0) | split("\t") |
      {path:.[4], name:(.[4] | split("/") | last), kb:(.[0] | tonumber), kind:kind(.[4]), group:group(.[4]),
       modified:(.[1] | tonumber? // null), opened:(((.[3] | utc) // (.[2] | tonumber? // null)))}) |
    {time:$time, minMB:$mb, limit:$n, totalKB:(map(.kb) | add // 0), files:.}'
}

# The cache when it is younger than a day and covers what was asked (same or a lower minimum, same or a higher
# limit), else a new scan; files that are gone since drop out.
disk_large() {  # disk_large <min MB> <limit> <refresh 0|1>
  local mb="$1" n="$2" f="$DISK_DIR/large.json" age=999999 cached=true
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
  if [ "$3" = 1 ] || [ "$age" -ge 86400 ] || ! jq -e --argjson m "$mb" --argjson n "$n" '.minMB <= $m and .limit >= $n' "$f" >/dev/null 2>&1; then
    if disk_large_measure "$mb" "$n" > "$f.$$" && mv -f "$f.$$" "$f"; then cached=false; age=0
    else
      rm -f "$f.$$"
      [ -f "$f" ] || die "The search for large files failed; nothing to show yet."
      echo "The search for large files failed; this is the previous result." >&2
    fi
  fi
  local alive; alive="$(jq -r '.files[].path' "$f" 2>/dev/null | while IFS= read -r p; do if [ -e "$p" ]; then printf '%s\n' "$p"; fi; done)"
  jq -c --arg alive "$alive" --argjson m "$mb" --argjson n "$n" --argjson c "$cached" --argjson a "$age" '
    ($alive | split("\n") | map(select(length > 0)) | map({key:., value:true}) | from_entries) as $ok |
    .files |= (map(select($ok[.path] and .kb >= $m * 1024)) | .[:$n]) | .minMB = $m | .limit = $n |
    .totalKB = (.files | map(.kb) | add // 0) | . + {cached:$c, ageSec:$a}' "$f"
}

disk_large_main() {
  local mb=200 n=100 rf=0 old=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --min-mb) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ $(( 10#$2 )) -ge 1 ] || die_usage "--min-mb needs a number of MB (1 or more)"; mb=$(( 10#$2 )); shift 2 ;;
      --limit) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ $(( 10#$2 )) -ge 1 ] && [ $(( 10#$2 )) -le 1000 ] || die_usage "--limit needs a number from 1 to 1000"; n=$(( 10#$2 )); shift 2 ;;
      --older-than) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ $(( 10#$2 )) -ge 1 ] || die_usage "--older-than needs a number of days"; old=$(( 10#$2 )); shift 2 ;;
      --refresh) rf=1; shift ;;
      --json) shift ;;
      *) die "Usage: deploys disk large [--min-mb 200] [--limit 100] [--older-than <days>] [--refresh] [--json]" ;;
    esac
  done
  # A filter on the list, no other search: kept are files neither opened nor changed for <days> days.
  local out; out="$(disk_large "$mb" "$n" "$rf")" || return 1
  [ "$old" = 0 ] || out="$(jq -c --argjson before $(( $(disk_now) - old * 86400 )) '
    .files |= map(select(([.opened, .modified] | map(select(. != null)) | max) as $t | $t != null and $t < $before)) |
    .totalKB = (.files | map(.kb) | add // 0)' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  printf '%s\n' "$out" | jq -r --arg home "$HOME" '
    def gb: if . >= 1048576 then . / 1048576 * 10 | round / 10 | tostring + " GB" else . / 1024 | round | tostring + " MB" end;
    if (.files | length) == 0 then "No files of \(.minMB) MB and more under the home folder."
    else
      "The \(.files | length) biggest files of \(.minMB) MB and more: \(.totalKB | gb) together.",
      (.files[] | "  \(.kb | gb | (" " * (9 - length)) + .)  \(.kind | (. + " " * (10 - length)))  \(.path | sub("^" + $home; "~"))"),
      "",
      "Nothing was deleted. To the Trash: deploys disk large trash <path> --yes (or Finder, or the app)."
    end,
    (if .cached then "(searched \(.ageSec / 60 | floor) min ago; --refresh searches again)" else empty end)'
}

# --- Apps ---------------------------------------------------------------------------------------------------------

disk_plist_get() {  # disk_plist_get <Info.plist> <key>: a string value; plutil on macOS, else the XML by hand
  local v
  if command -v plutil >/dev/null 2>&1 && v="$(plutil -extract "$2" raw -o - -- "$1" 2>/dev/null)"; then printf '%s' "$v"; return 0; fi
  awk -v k="<key>$2</key>" 'f { if (match($0, /<string>[^<]*<\/string>/)) { s = substr($0, RSTART + 8, RLENGTH - 17); print s; exit } }
                            index($0, k) { f = 1; r = substr($0, index($0, k) + length(k)); if (match(r, /<string>[^<]*<\/string>/)) { print substr(r, RSTART + 8, RLENGTH - 17); exit } }' "$1" 2>/dev/null
}

disk_apps_roots() { printf '%s\n' "${DEPLOYS_DISK_APPS:-/Applications}" "$HOME/Applications"; }

# Each app bundle in the roots and one vendor folder deep (not inside another app), symlinks left out.
disk_apps_bundles() {
  local r a s
  while IFS= read -r r; do
    [ -d "$r" ] || continue
    for a in "$r"/*.app "$r"/*/*.app; do
      [ -d "$a" ] && [ ! -L "$a" ] || continue
      s="${a#"$r"/}"; case "$s" in *.app/*) continue ;; esac
      printf '%s\t%s\n' "$r" "$a"
    done
  done < <(disk_apps_roots)
}

# Outside the bundle, safe to drop: the app's cache and old updater downloads (Squirrel's ShipIt, electron-updater).
disk_apps_extras() {  # disk_apps_extras <bundle id> <name>: one path per line
  local c="$HOME/Library/Caches" lc p
  [ -n "$1" ] || return 0
  case "$1" in */*|.*) return 0 ;; esac  # a bundle id that names no single folder in Caches
  lc="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]' | tr ' ' '-')"
  for p in "$c/$1" "$c/$1.ShipIt" "$c/$lc-updater"; do [ -d "$p" ] && [ ! -L "$p" ] && printf '%s\n' "$p"; done
  return 0
}

disk_apps_measure() {
  local root a pl id name ver kb used ex exj p rows
  rows="$(disk_apps_bundles | while IFS=$'\t' read -r root a; do
      pl="$a/Contents/Info.plist"; id=""; name=""; ver=""
      if [ -f "$pl" ]; then id="$(disk_plist_get "$pl" CFBundleIdentifier)"; ver="$(disk_plist_get "$pl" CFBundleShortVersionString)"; fi
      name="${a##*/}"; name="${name%.app}"
      kb="$(nice -n 19 du -sk -- "$a" 2>/dev/null | cut -f1)"
      used="$(disk_large_used "$a")"
      ex="$(disk_apps_extras "$id" "$name")"
      # The extras as a JSON array of {path, kb}: a path may hold any character a separator could.
      exj='[]'; [ -z "$ex" ] || exj="$(printf '%s\n' "$ex" | while IFS= read -r p; do printf '%s\t%s\n' "$(du -sk -- "$p" 2>/dev/null | cut -f1)" "$p"; done |
        jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber? // 0), path:(.[1:] | join("\t"))})')"
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$a" "$root" "$name" "$id" "$ver" "${kb:-0}" "$used" "$exj"
    done)"
  printf '%s\n' "$rows" | jq -Rsc --argjson time "$(disk_now)" --argjson days "$DISK_LARGE_UNUSED_DAYS" --arg home "$HOME" '
    def utc: if . == "" then null else (strptime("%Y-%m-%d %H:%M:%S") | mktime) end;
    split("\n") | map(select(length > 0) | split("\t") |
      {path:.[0], name:.[2], bundleId:.[3], version:.[4], kb:(.[5] | tonumber? // 0), lastUsed:(.[6] | utc),
       folder:(if .[1] == ($home + "/Applications") then "user" else "system" end),
       extras:(.[7] | fromjson? // [])} | . + {extrasKB:(.extras | map(.kb) | add // 0)}) |
    map(. + {unused:(.lastUsed != null and ($time - .lastUsed) >= $days * 86400)}) |
    sort_by(-.kb) | {time:$time, unusedDays:$days, apps:.}'
}

# From the apps still there: installed twice (the same bundle id more than once, with the other copies) and the
# totals; the caches two copies share count once.
DISK_APPS_TOTALS='
  (.apps | map(select(.bundleId != "")) | group_by(.bundleId) | map(select(length > 1) | {key:.[0].bundleId, value:map(.path)}) | from_entries) as $twice |
  .apps |= map(. + {duplicate:($twice[.bundleId] != null), duplicates:(($twice[.bundleId] // []) - [.path])}) |
  .totalKB = (.apps | map(.kb) | add // 0) |
  .extrasKB = ([.apps[].extras[]] | unique_by(.path) | map(.kb) | add // 0) |
  .unusedKB = (.apps | map(select(.unused) | .kb) | add // 0)'


disk_apps() {  # disk_apps <refresh 0|1>: cached for a day; apps that are gone since drop out
  local f="$DISK_DIR/apps.json" age=999999 cached=true
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
  if [ "$1" = 1 ] || [ "$age" -ge 86400 ] || ! jq -e '.apps' "$f" >/dev/null 2>&1; then
    if disk_apps_measure > "$f.$$" && mv -f "$f.$$" "$f"; then cached=false; age=0
    else
      rm -f "$f.$$"
      [ -f "$f" ] || die "Measuring the apps failed; nothing to show yet."
      echo "Measuring the apps failed; this is the previous result." >&2
    fi
  fi
  local alive; alive="$(jq -r '.apps[].path' "$f" 2>/dev/null | while IFS= read -r p; do if [ -d "$p" ]; then printf '%s\n' "$p"; fi; done)"
  jq -c --arg alive "$alive" --argjson c "$cached" --argjson a "$age" '
    ($alive | split("\n") | map(select(length > 0)) | map({key:., value:true}) | from_entries) as $ok |
    .apps |= map(select($ok[.path])) | '"$DISK_APPS_TOTALS"' | . + {cached:$c, ageSec:$a}' "$f"
}

disk_apps_main() {
  local rf=0 a
  for a in "$@"; do case "$a" in --refresh) rf=1 ;; --json) ;; *) die "Usage: deploys disk apps [--refresh] [--json]" ;; esac; done
  if [ "${json:-0}" = 1 ]; then disk_apps "$rf"; return 0; fi
  disk_apps "$rf" | jq -r --arg home "$HOME" '
    def gb: if . >= 1048576 then . / 1048576 * 10 | round / 10 | tostring + " GB" else . / 1024 | round | tostring + " MB" end;
    "\(.apps | length) apps, \(.totalKB | gb); unused for \(.unusedDays) days: \(.unusedKB | gb); caches and old updates outside the apps: \(.extrasKB | gb).",
    (.apps[] | "  \(.kb | gb | (" " * (9 - length)) + .)  \(.name)\(if .version != "" then " " + .version else "" end)" +
       (if .unused then "  [unused]" else "" end) + (if .duplicate then "  [installed twice]" else "" end) +
       (if .extrasKB > 0 then "  +\(.extrasKB | gb) extras" else "" end) +
       "  " + (.path | sub("^" + $home; "~"))),
    "",
    "Nothing was changed. To the Trash: deploys disk apps trash <path> --yes (or Finder, or the app). An app bundle is never edited.",
    (if .cached then "(looked \(.ageSec / 60 | floor) min ago; --refresh looks again)" else empty end)'
}

# `disk large trash <path>...` and `disk apps trash <app>...`: only what the list shows, never something in use, into the
# Trash (where `disk putback` finds it). Without --yes only the plan.
# What an app keeps in ~/Library, one path per line. Nothing for Apple's, Deploy Center's and Claude's apps, without a
# bundle id that names one folder, or while another copy of the same app is installed (it uses the same data).
disk_apps_data() {  # disk_apps_data <app path>
  local app="$1" id name L="$HOME/Library" k p root other
  id="$(disk_plist_get "$app/Contents/Info.plist" CFBundleIdentifier 2>/dev/null)"
  case "$id" in ''|.*|*[!A-Za-z0-9._-]*) return 0 ;; *.*) ;; *) return 0 ;; esac
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    case "$id" in "$k"|"$k".*) return 0 ;; esac
  done < <(disk_leftover_keep)
  name="${app##*/}"; name="${name%.app}"
  local samename=0
  while IFS=$'\t' read -r root other; do
    [ "$other" != "$app" ] || continue
    [ "$(disk_plist_get "$other/Contents/Info.plist" CFBundleIdentifier 2>/dev/null)" != "$id" ] || return 0
    [ "${other##*/}" != "$name.app" ] || samename=1
  done < <(disk_apps_bundles)
  for p in "$L/Application Support/$id" "$L/Caches/$id" "$L/Caches/$id.ShipIt" "$L/Preferences/$id.plist" "$L/Containers/$id" \
    "$L/Logs/$id" "$L/Saved Application State/$id.savedState" "$L/HTTPStorages/$id" "$L/HTTPStorages/$id.binarycookies" \
    "$L/WebKit/$id" "$L/LaunchAgents/$id.plist"; do
    [ -e "$p" ] && [ ! -L "$p" ] && [ ! -L "${p%/*}" ] && printf '%s\n' "$p"
  done
  # By name only when the name is the app's own: not short, not a word many programs use.
  case "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" in
    code|data|apps|user|logs|cache|caches|support|google|microsoft|adobe|apple|setapp) ;;
    *) p="$L/Application Support/$name"
       [ "${#name}" -ge 4 ] && [ "$samename" = 0 ] && [ -d "$p" ] && [ ! -L "$p" ] && printf '%s\n' "$p" ;;
  esac
  return 0
}

disk_apps_data_trash() {  # disk_apps_data_trash <yes 0|1> <paths, one per line>
  local yes="$1" p kb st rc=0
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    kb="$(du -sk -- "$p" 2>/dev/null | cut -f1)"
    if [ "$yes" != 1 ]; then st="would go to the Trash"
    else
      case "$p" in */Library/LaunchAgents/*) "${DEPLOYS_LAUNCHCTL:-launchctl}" bootout "gui/$(id -u)" "$p" >/dev/null 2>&1 || true ;; esac
      if disk_to_trash "$p"; then st="moved to the Trash"; else st="could not be moved (rights?)"; rc=1; fi
    fi
    echo "    $p (${kb:-0} KB): $st"
  done <<<"$2"
  return "$rc"
}

disk_listed_trash() {  # disk_listed_trash large|apps <args>...
  local kind="$1" yes=0 withdata=0 a p rc=0 st f key data
  shift
  local -a paths=()
  for a in "$@"; do
    case "$a" in --yes) yes=1 ;; --json) ;; --with-data) [ "$kind" = apps ] || die "--with-data belongs to disk apps trash"; withdata=1 ;; -*) die "Usage: deploys disk $kind trash <path>... [--yes]" ;; *) paths[${#paths[@]}]="$a" ;; esac
  done
  [ "${#paths[@]}" -gt 0 ] || die "Usage: deploys disk $kind trash <path>... [--yes]"
  f="$DISK_DIR/$kind.json"; key=files; [ "$kind" = large ] || key=apps
  for p in "${paths[@]}"; do
    jq -e --arg k "$key" --arg p "$p" 'any(.[$k][]?; .path == $p)' "$f" >/dev/null 2>&1 \
      || die "$p is not in the list of deploys disk $kind: only what it shows can be moved (give the full path, see --json)"
  done
  for p in "${paths[@]}"; do
    # Read before the move: the bundle id is in the app.
    data=""; [ "$withdata" != 1 ] || [ ! -e "$p" ] || data="$(disk_apps_data "$p")"
    if [ ! -e "$p" ]; then st="is gone already"
    elif disk_listed_busy "$kind" "$p"; then st="in use: left where it is"; rc=1
    elif [ "$yes" != 1 ]; then st="would go to the Trash"
    elif disk_to_trash "$p"; then st="moved to the Trash"
    else st="could not be moved (rights?)"; rc=1; fi
    echo "  $p: $st"
    # The data goes only with the app: not while it runs, and not when it stays.
    case "$st" in "moved to the Trash"|"would go to the Trash") [ -z "$data" ] || disk_apps_data_trash "$yes" "$data" || rc=1 ;; esac
  done
  [ "$yes" = 1 ] || echo "Nothing was changed. Add --yes to move."
  return "$rc"
}
disk_listed_busy() {  # disk_listed_busy large|apps <path>: a file a program has open, an app that runs
  # The list first, then the match: a `ps | grep` saw its own grep and called every app busy.
  if [ "$1" = apps ]; then local procs; procs="$(ps -axo args= 2>/dev/null)"; case "$procs" in *"$2/Contents/"*) return 0 ;; esac; return 1; fi
  command -v lsof >/dev/null 2>&1 && lsof -- "$2" >/dev/null 2>&1
}

# --- Once a day from the perf agent -------------------------------------------------------------------------------

# Due when either cache is older than a day, no scan of this kind or of the map runs, and the Mac is not red.
disk_large_due() {
  local pid lvl now
  for pid in "$(cat "$DISK_DIR/large.pid" 2>/dev/null)" "$(cat "$DISK_DIR/map.pid" 2>/dev/null)"; do
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && return 1
  done
  lvl="$(jq -r '.level // ""' "${PERF_DIR:-$DISK_DIR/../perf}/status.json" 2>/dev/null)"
  [ "$lvl" != red ] || return 1
  now="$(disk_now)"
  [ $(( now - $(jq -r '.time // 0' "$DISK_DIR/large.json" 2>/dev/null || echo 0) )) -ge 86400 ] ||
    [ $(( now - $(jq -r '.time // 0' "$DISK_DIR/apps.json" 2>/dev/null || echo 0) )) -ge 86400 ]
}
# Both scans in one background run, at the lowest priority (background QoS on macOS, else nice 19).
disk_large_bg() {
  local pre=(nice -n 19)
  command -v taskpolicy >/dev/null 2>&1 && pre=(taskpolicy -b)
  perl -MPOSIX -e 'POSIX::setsid(); exec @ARGV' "${pre[@]}" /bin/bash "${SELF:?}" disk large-scan </dev/null >> "$DISK_DIR/large.log" 2>&1 &
}
disk_large_scan() {  # `deploys disk large-scan`: what the perf agent starts
  mkdir -p "$DISK_DIR"; echo "$$" > "$DISK_DIR/large.pid"
  disk_large 200 100 1 >/dev/null || true
  disk_apps 1 >/dev/null || true
  rm -f "$DISK_DIR/large.pid"
}
disk_large_tick() { if disk_large_due; then disk_large_bg; fi; return 0; }
