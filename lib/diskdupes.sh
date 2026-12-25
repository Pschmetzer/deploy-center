# shellcheck shell=bash
# lib/diskdupes.sh — `deploys disk dupes [--min-mb 500] [--refresh] [--json]`: big files that are there more than once.
#
# Files of at least --min-mb MB under the home folder (not ~/Library, ~/.Trash, .git or node_modules, not inside apps,
# media libraries or virtual machines, no mounted volumes: find -xdev), grouped by size, then by a hash of their first and last MB, then, on a tie, by a full
# `shasum -a 256`. Hard links (the same file twice) count once. Nothing is deleted here: the app moves an extra copy
# to the Trash on a click. APFS clones share their blocks, so the space a deletion frees can be smaller.
# Cached in <config>/disk/dupes.json for 6 hours; a file that is gone since drops out when the cache is read.
# Sourced by deploys; uses die, DISK_DIR, disk_now (lib/disk.sh).

disk_dupes_stat() {  # "<bytes> <dev:inode>" of a file: GNU stat, else BSD stat (macOS)
  stat -c '%s %d:%i' -- "$1" 2>/dev/null || stat -f '%z %d:%i' -- "$1" 2>/dev/null
}

disk_dupes_sha() { nice -n 19 shasum -a 256 | cut -d' ' -f1; }

# The full hash of a file, kept by inode, size and time: an unchanged file is read once.
disk_dupes_full() {  # disk_dupes_full <file>
  local c="$DISK_DIR/dupes-hash.tsv" k h
  k="$(disk_file_sig "$1" 2>/dev/null || true)"; k="${k:+$(disk_dupes_stat "$1" | cut -d' ' -f2) $k}"
  if [ -n "$k" ] && [ -f "$c" ]; then h="$(DISK_K="$k" awk -F'\t' '$1 == ENVIRON["DISK_K"] { print $2; exit }' "$c")"; [ -z "$h" ] || { echo "$h"; return 0; }; fi
  h="$(disk_dupes_sha < "$1")"
  [ -z "$k" ] || [ -z "$h" ] || printf '%s\t%s\n' "$k" "$h" >> "$c" 2>/dev/null || true
  echo "$h"
}

# The candidates: "<bytes>\t<dev:inode>\t<path>", one per inode, only sizes that occur more than once.
disk_dupes_candidates() {  # disk_dupes_candidates <min bytes>
  local min="$1" t="${DEPLOYS_DISK_DUPES_TIMEOUT:-1800}" f s
  { perl -e 'alarm shift; exec @ARGV' "$t" nice -n 19 find "$HOME" -xdev \
      \( -path "$HOME/Library" -o -path "$HOME/.Trash" -o -name .git -o -name node_modules -o -name '*.app' \
         -o -name '*.photoslibrary' -o -name '*.aplibrary' -o -name '*.musiclibrary' -o -name '*.tvlibrary' \
         -o -name '*.fcpbundle' -o -name '*.imovielibrary' -o -name '*.pvm' -o -name '*.utm' -o -name '*.vmwarevm' \) -prune -o \
      -type f -size +"$(( min / 1024 - 1 ))"k -print 2>/dev/null || [ $? != 142 ] || : > "$DISK_DIR/dupes.late"; } |
    while IFS= read -r f; do
      s="$(disk_dupes_stat "$f")" || continue
      [ "${s%% *}" -ge "$min" ] 2>/dev/null || continue
      printf '%s\t%s\t%s\n' "${s%% *}" "${s#* }" "$f"
    done | sort -t "$(printf '\t')" -k2,2 -u | sort -t "$(printf '\t')" -k1,1n |
    awk -F'\t' '{ n[$1]++; line[NR] = $0; size[NR] = $1 } END { for (i = 1; i <= NR; i++) if (n[size[i]] > 1) print line[i] }'
}

# "<bytes>\t<key>\t<path>" with <key> the hash: first a quick one (first and last MB), then the full one for every file
# whose quick key another file shares.
disk_dupes_hash() {
  local b f quick lines
  lines="$(while IFS=$'\t' read -r b _ f; do
    [ -f "$f" ] || continue
    quick="$( { head -c 1048576 -- "$f" 2>/dev/null | disk_dupes_sha; tail -c 1048576 -- "$f" 2>/dev/null | disk_dupes_sha; } | tr -d '\n')"
    printf '%s\t%s\t%s\n' "$b" "$quick" "$f"
  done)"
  [ -n "$lines" ] || return 0
  printf '%s\n' "$lines" | awk -F'\t' '{ k = $1 "\t" $2; n[k]++; line[NR] = $0; key[NR] = k } END { for (i = 1; i <= NR; i++) if (n[key[i]] > 1) print line[i] }' |
    while IFS=$'\t' read -r b quick f; do
      printf '%s\t%s\t%s\n' "$b" "$(disk_dupes_full "$f")" "$f"
    done
}

disk_dupes_measure() {  # disk_dupes_measure <min MB>
  local mb="$1" found
  mkdir -p "$DISK_DIR"; rm -f "$DISK_DIR/dupes.late"
  found="$(disk_dupes_candidates $(( mb * 1048576 )) | disk_dupes_hash)"
  local late=false; [ ! -f "$DISK_DIR/dupes.late" ] || late=true; rm -f "$DISK_DIR/dupes.late"
  printf '%s\n' "$found" | jq -Rsc --argjson time "$(disk_now)" --argjson mb "$mb" --argjson late "$late" '
    split("\n") | map(select(length > 0) | split("\t") | {bytes:(.[0] | tonumber), hash:.[1], path:.[2]}) |
    group_by(.hash) | map(select(length > 1) | {hash:.[0].hash, kb:(.[0].bytes / 1024 | floor), paths:(map(.path) | sort)}) |
    {time:$time, minMB:$mb, v:2, groups:.} + (if $late then {timedOut:true} else {} end)'
}

# The cache, with files that are gone since dropped, and the wasted space of each group (every copy but one).
disk_dupes() {  # disk_dupes <min MB> <refresh 0|1>
  local mb="$1" f="$DISK_DIR/dupes.json" age=999999 p alive cached=true
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
  # "v": a cache of a search that still went into libraries and apps is not used.
  if [ "$2" = 1 ] || [ "$age" -ge 21600 ] || [ "$(jq -r 'select(.v == 2) | .minMB // 0' "$f" 2>/dev/null)" != "$mb" ]; then
    disk_dupes_measure "$mb" > "$f.$$" && mv -f "$f.$$" "$f"; age=0; cached=false
  fi
  alive="$(jq -r '.groups[].paths[]' "$f" | while IFS= read -r p; do if [ -f "$p" ]; then printf '%s\n' "$p"; fi; done)"
  jq -c --arg alive "$alive" --argjson a "$age" --argjson c "$cached" '
    ($alive | split("\n") | map(select(length > 0)) | map({key:., value:true}) | from_entries) as $ok |
    .groups |= (map(.paths |= map(select($ok[.]))) | map(select((.paths | length) > 1) | .wastedKB = .kb * ((.paths | length) - 1)) | sort_by(-.wastedKB)) |
    . + {cached:$c, ageSec:$a, wastedKB:([.groups[].wastedKB] | add // 0)}' "$f"
}

# `disk dupes --clone`: every extra copy becomes an APFS clone of the first one (lib/diskdedupe.sh: compared byte by
# byte, mode and time kept). Every path stays; nothing is deleted.
disk_dupes_clone() {  # disk_dupes_clone <report json> <yes>
  local keeper f mode n=0 done_=0 rc=0
  if ! declare -F disk_dedupe_one >/dev/null || [ "$(disk_dedupe_os)" != Darwin ]; then echo "Sharing identical files needs APFS clones (macOS)."; return 0; fi
  while IFS=$'\t' read -r keeper f <&3; do
    [ -n "$f" ] || continue
    n=$(( n + 1 ))
    [ "$2" = 1 ] || { echo "would clone  $f  from  $keeper"; continue; }
    mode="$(perl -e 'my @s = lstat($ARGV[0]) or exit 1; printf "%o", $s[2] & 07777' "$f" 2>/dev/null)" || { rc=1; continue; }
    if disk_dedupe_one "$keeper" "$f" "$mode"; then done_=$(( done_ + 1 )); else rc=1; fi
  done 3< <(jq -r '.groups[] | .paths[0] as $k | .paths[1:][] | [$k, .] | @tsv' <<<"$1")
  if [ "$2" = 1 ]; then echo "$done_ of $n extra copies are APFS clones now; every file is still there."
  else echo "$n extra copies could share their blocks. Nothing was changed; add --yes."; fi
  return "$rc"
}

disk_dupes_main() {
  local mb=500 rf=0 clone=0 yes=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --min-mb) [[ "${2:-}" =~ ^[0-9]+$ ]] && [ "$2" -ge 1 ] || die_usage "--min-mb needs a number of MB (1 or more)"; mb="$2"; shift 2 ;;
      --refresh) rf=1; shift ;;
      --clone) clone=1; shift ;;
      --yes) yes=1; shift ;;
      --json) shift ;;
      *) die "Usage: deploys disk dupes [--min-mb 500] [--refresh] [--clone [--yes]] [--json]" ;;
    esac
  done
  if [ "$clone" = 1 ]; then disk_dupes_clone "$(disk_dupes "$mb" "$rf")" "$yes"; return; fi
  if [ "${json:-0}" = 1 ]; then disk_dupes "$mb" "$rf"; return 0; fi
  disk_dupes "$mb" "$rf" | jq -r --arg home "$HOME" '
    def gb: . / 1048576 * 10 | round / 10 | tostring + " GB";
    if (.groups | length) == 0 then "No duplicate files of \(.minMB) MB and more under the home folder."
    else
      "Duplicate files of \(.minMB) MB and more: \(.groups | length) groups, \(.wastedKB | gb) in extra copies.",
      (.groups[] | "", "  \(.paths | length) copies of \(.kb | gb), \(.wastedKB | gb) extra:", (.paths[] | "    " + sub("^" + $home; "~"))),
      "",
      "APFS clones share their blocks: deleting a copy can free less than shown. Nothing was deleted; check each file first."
    end,
    (if .timedOut then "The search ran out of time: there may be more." else empty end),
    (if .cached then "(searched \(.ageSec / 60 | floor) min ago; --refresh searches again)" else empty end)'
}
