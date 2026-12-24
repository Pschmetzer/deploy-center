# shellcheck shell=bash
# lib/diskmap.sh — `deploys disk map`: where the space is, folder by folder. Moved out of lib/disk.sh to keep it under
# its line ceiling (scripts/check-size.sh); sourced by deploys right after it.

# `deploys disk map [--refresh] [--json]`: where ALL the space goes, for the window "Where is the space?".
# One du pass (-x: no mounted volumes, three levels deep, lowest priority) over the home folder and the system
# folders, every folder of at least 0.5 GB with a kind that says what it is; the APFS Data volume next to what
# was measured, so the rest can be explained (snapshots, other users, swap); simulator runtimes and files of
# 2 GB and more. Cached for 6 hours. The map before stays (map.prev.json): deltaKB per node says what grew since.
# Roots: DEPLOYS_DISK_MAP_ROOTS (tests), else the home folder and the system.
disk_map_kind() {  # disk_map_kind <path>: a short kind for a folder, from generic path rules
  case "$1" in
    */.git|*/.git/objects|*/.git/objects/pack) echo git ;;
    */node_modules|*/.next|*/.turbo|*/.venv|*/venv|*/__pycache__|*/target|*/.build|*/dist) echo deps ;;
    */.claude/worktrees|*/.claude/worktrees/*) echo worktrees ;;
    */.claude/projects) echo transcripts ;;
    */Application\ Support/Claude/vm_bundles*) echo claude-vm ;;
    */Application\ Support/Claude/scratch-workspaces*) echo claude-sessions ;;
    */Application\ Support/Claude) echo claude-app ;;
    */Containers/com.docker.docker*) echo docker ;;
    */Library/Caches|*/Library/Caches/*|*/.npm|*/Library/pnpm) echo caches ;;
    */Containers/net.whatsapp*|*/Group\ Containers/*whatsapp*|*/Group\ Containers/*Telegram*) echo chat-media ;;
    *.fcpbundle|*.photoslibrary|*.lrcat*|*/Lightroom) echo media-library ;;
    */Developer/Xcode/*DeviceSupport*) echo ios-leftovers ;;
    */Application\ Support/MobileSync/Backup*) echo ios-backups ;;
    */Mail\ Downloads*) echo mail-downloads ;;
    */Library/Logs|*/Library/Logs/*) echo logs ;;
    */.ollama*|*/.lmstudio*|*/.cache/lm-studio*|*/.cache/torch*|*/.cache/whisper*) echo models ;;
    */.gradle/caches*|*/.cargo/registry*|*/go/pkg/mod*|*/Developer/Xcode/DocumentationCache*|*/Developer/Xcode/UserData/Previews*) echo dev-caches ;;
    */.android/avd*) echo android-avds ;;
    */Developer/CoreSimulator*|*/Developer/XCTestDevices|*/Developer/Xcode*) echo simulators ;;
    */.config/deploys/scan*) echo deploys-scan ;;
    */.cache/huggingface*|*/huggingface*|*/models|*/lora*|*/checkpoints) echo models ;;
    */.cache|*/.cache/*) echo tool-cache ;;
    /Applications|/Applications/*) echo apps ;;
    /private/var/run/com.apple.security.cryptexd*|/private/var/vm*|/private/var/db*|/System*|/Library/Apple*) echo system ;;
    /private/var/folders*) echo temp ;;
    /opt/homebrew*|/usr/local*) echo homebrew ;;
    /Library|/Library/*) echo system-library ;;
    # Only the standard folders in the home folder: ~/code/MusicPlayer is a project, not your files.
    "$HOME"/Movies|"$HOME"/Movies/*|"$HOME"/Desktop|"$HOME"/Desktop/*|"$HOME"/Downloads|"$HOME"/Downloads/*) echo your-files ;;
    "$HOME"/Pictures|"$HOME"/Pictures/*|"$HOME"/Music|"$HOME"/Music/*) echo your-files ;;
    *) echo "" ;;
  esac
}

disk_map_measure() {
  local roots=() r t="${DEPLOYS_DISK_MAP_TIMEOUT:-1800}" nodes
  if [ -n "${DEPLOYS_DISK_MAP_ROOTS:-}" ]; then IFS=: read -r -a roots <<<"$DEPLOYS_DISK_MAP_ROOTS"
  else
    roots=("$HOME" /Applications /Library /opt/homebrew /usr/local /private/var)
    # The other home folders next to this one (Shared aside).
    for r in "$(dirname "$HOME")"/*; do [ "$r" = "$HOME" ] || [ "${r##*/}" = Shared ] || [ ! -d "$r" ] || roots+=("$r"); done
  fi
  local late; late="$(mktemp "$(tmp_base)/dc-map.XXXXXX")" || return 1
  nodes="$(for r in "${roots[@]}"; do
      [ -d "$r" ] || continue
      { perl -e 'alarm shift; exec @ARGV' "$t" nice -n 19 du -x -k -d 3 "$r" 2>/dev/null || [ $? != 142 ] || echo "$r" >> "$late"; } |
        awk -F'\t' -v root="$r" '$1 >= 524288 || $2 == root { print $1 "\t" $2 }'
    done | while IFS=$'\t' read -r kb p; do printf '%s\t%s\t%s\n' "$kb" "$p" "$(disk_map_kind "$p")"; done)"
  local big runtimes snaps vols
  big="$({ disk_find_limited "$t" "$HOME" -xdev -type f -size +2G || { [ $? != 124 ] || echo big >> "$late"; }; } | while IFS= read -r f; do
      printf '%s\t%s\t%s\n' "$(du -k "$f" 2>/dev/null | cut -f1)" "$(stat -c %X "$f" 2>/dev/null || stat -f %a "$f" 2>/dev/null)" "$f"; done | sort -t "$(printf '\t')" -k1,1nr | awk 'NR <= 100')"
  runtimes="$(disk_limit 60 xcrun simctl runtime list -j 2>/dev/null | jq -c '[.[]? | {name:(.platformIdentifier // "" | split(".") | last) + " " + (.version // ""), kb:((.sizeBytes // 0) / 1024 | floor), id:.identifier}]' 2>/dev/null || echo '[]')"
  [ -n "$runtimes" ] || runtimes='[]'
  snaps="$(disk_limit 60 tmutil listlocalsnapshots / 2>/dev/null | grep -c '^com\.apple' || true)"
  vols="$(disk_limit 60 diskutil apfs list -plist 2>/dev/null | plutil -convert json -o - - 2>/dev/null | jq -c '
      [.Containers[]? | select(any(.Volumes[]?; (.Roles // []) | index("Data"))) | .Volumes[]? |
       {name:.Name, role:((.Roles // [])[0] // ""), kb:((.CapacityInUse // 0) / 1024 | floor)}]' 2>/dev/null || echo '[]')"
  [ -n "$vols" ] || vols='[]'
  local df_line; df_line="$(df -k "$HOME" 2>/dev/null | awk 'NR==2{print $2+0, $4+0}')"
  local timed=false; [ ! -s "$late" ] || timed=true; rm -f "$late"
  jq -n --argjson timedOut "$timed" --argjson time "$(disk_now)" --arg nodes "$nodes" --arg big "$big" --argjson rt "$runtimes" --argjson snaps "${snaps:-0}" \
     --argjson vols "$vols" --arg df "$df_line" --arg home "$HOME" --arg roots "$(printf '%s\n' "${roots[@]}")" '
    ($df | split(" ") | map(tonumber? // 0)) as $d |
    ($roots | split("\n") | map(select(length > 0))) as $rs |
    ($nodes | split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber), path:.[1], kind:(.[2] // "")})) as $n |
    {time:$time, diskKB:($d[0] // 0), freeKB:($d[1] // 0), volumes:$vols,
     dataKB:([$vols[] | select(.role == "Data") | .kb] | add // 0),
     snapshots:$snaps, runtimes:$rt,
     measuredKB:([$n[] | select(.path as $p | $rs | index($p)) | .kb] | add // 0),
     nodes:($n | sort_by(-.kb)),
     bigFiles:($big | split("\n") | map(select(length > 0) | split("\t") | {kb:(.[0] | tonumber? // 0), atime:(.[1] | tonumber? // 0), path:.[2]}) | sort_by(-.kb))}
    | .restKB = ([.dataKB - .measuredKB, 0] | max) | if $timedOut then .timedOut = true else . end'
}

disk_map_delta() {  # disk_map_delta <new map> <previous map>: the new map with prevTime and deltaKB per node
  local prev="$2"; [ -s "$prev" ] && jq -e . "$prev" >/dev/null 2>&1 || prev=/dev/null
  jq -c --slurpfile p "$prev" '
    (($p[0].nodes // []) | map({key:.path, value:.kb}) | from_entries) as $m |
    .prevTime = ($p[0].time // null) |
    .nodes |= map(. + {deltaKB:(if $m[.path] != null then .kb - $m[.path] else null end)})' "$1"
}

disk_map() {  # disk_map [refresh 0|1]
  local f="$DISK_DIR/map.json" age
  mkdir -p "$DISK_DIR"
  if [ "${1:-0}" != 1 ] && [ -f "$f" ]; then
    age=$(( $(disk_now) - $(jq -r '.time // 0' "$f" 2>/dev/null || echo 0) ))
    if [ "$age" -lt 21600 ]; then jq -c --argjson a "$age" --argjson f "$(disk_free_kb)" '. + {cached:true, ageSec:$a, freeKB:$f}' "$f"; return 0; fi
  fi
  echo "$$" > "$DISK_DIR/map.pid"
  if disk_map_measure > "$f.$$"; then
    # The map before stays as map.prev.json: each node gets deltaKB against it (null: not in the previous scan).
    [ ! -f "$f" ] || mv -f "$f" "$DISK_DIR/map.prev.json"
    disk_map_delta "$f.$$" "$DISK_DIR/map.prev.json" > "$f.d.$$" && mv -f "$f.d.$$" "$f" || mv -f "$f.$$" "$f"
  fi
  rm -f "$DISK_DIR/map.pid" "$f.$$" "$f.d.$$"
  [ -f "$f" ] || die "The disk map could not be measured; try again with deploys disk map --refresh."
  jq -c '. + {cached:false, ageSec:0}' "$f"
}

disk_map_print() {
  jq -r --arg home "$HOME" '
    def gb: . / 1048576 * 10 | round / 10 | tostring + " GB";
    (if .timedOut then "Time ran out while measuring: the sizes are lower bounds." else empty end),
    "Data volume: \(.dataKB | gb) used, measured \(.measuredKB | gb), rest \(.restKB | gb) (system data, \(.snapshots) local snapshots, other users, swap)",
    (.nodes[] | "  \(.kb | gb | (" " * (9 - length)) + .)  \(.path | sub("^" + $home; "~"))\(if .kind != "" then "  [" + .kind + "]" else "" end)\(if (.deltaKB // 0) >= 104858 then "  +" + (.deltaKB | gb) else "" end)"),
    (if .prevTime != null then
       ([.nodes[] | select((.deltaKB // 0) >= 104858)] | sort_by(-.deltaKB) | .[:10]) as $g |
       if ($g | length) > 0 then "Grew since the last scan:", ($g[] | "  +\(.deltaKB | gb)  \(.path | sub("^" + $home; "~"))") else empty end
     else empty end),
    (if (.runtimes | length) > 0 then "Simulator runtimes:", (.runtimes[] | "  \(.kb | gb)  \(.name)") else empty end),
    (if (.bigFiles | length) > 0 then "Files of 2 GB and more:", (.bigFiles[] | "  \(.kb | gb)  \(.path | sub("^" + $home; "~"))") else empty end)'
}
