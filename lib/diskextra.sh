# shellcheck shell=bash
# lib/diskextra.sh — `deploys disk clear` ids that live outside lib/disk.sh (near its line ceiling), and the
# simulator parts of `disk free`.
#
#   deploys disk clear sim-runtimes [--yes] [--json]   simulator runtimes that are not the newest of their platform
#   deploys disk clear docker-volumes [--yes] [--json] docker volume prune -f: volumes no container uses (their data
#                                                      is lost); never automatic
#   deploys disk clear tm-snapshots [--yes] [--json]   local Time Machine snapshots (com.apple.TimeMachine.*) one by
#                                                      one with tmutil deletelocalsnapshots <date>; the snapshots of
#                                                      macOS updates and anything else stay
#
# Sourced by deploys; uses die, journal_add, DISK_DIR, disk_free_kb, disk_gb (lib/disk.sh).

DISK_CLEAR_MORE="sim-runtimes docker-volumes tm-snapshots"

# Whether Xcode, xcodebuild or swift build runs: then simulators, their runtimes and DerivedData are left alone.
# Read whole before grep: under pipefail `ps | grep -q` fails with SIGPIPE when grep stops at an early match while ps
# still writes, and a running Xcode would read as not running.
disk_xcode_busy() { local p; p="$(ps -axwwo args= 2>/dev/null)" || true; grep -Eq '(^|/)(xcodebuild|swift-build)( |$)|/Xcode\.app/Contents/MacOS/Xcode( |$)' <<<"$p"; }

# DerivedData folders in which nothing changed for 7 days. The folder's own time is not enough: a build writes deep
# inside it and leaves it as it is.
disk_xcode_old() {
  local dd="$HOME/Library/Developer/Xcode/DerivedData" d
  [ -d "$dd" ] || return 0
  { disk_find "$dd" -mindepth 1 -maxdepth 1 -type d -mtime +7 ! -name $'*\n*' || true; } | while IFS= read -r d; do
    disk_recent 7 "$d" || printf '%s\n' "$d"
  done
  return 0
}
disk_xcode_old_kb() {
  local l; l="$(disk_xcode_old)"
  [ -n "$l" ] || { echo 0; return 0; }
  # With the category's time limit: a hanging du here held up the whole report.
  local paths=() p r
  while IFS= read -r p; do [ -n "$p" ] && paths+=("$p"); done <<<"$l"
  r="$(disk_du "${DEPLOYS_DISK_TIMEOUT:-120}" "${paths[@]}")"; echo "${r% *}"
}

# DerivedData by project: info.plist names the workspace a folder was made from. Without --yes they are listed; --yes
# takes those whose project is gone, --yes --only <folder> one of them. Never while Xcode or a build runs.
disk_dd_dir() { printf '%s' "$HOME/Library/Developer/Xcode/DerivedData"; }
disk_dd_list() {  # "<folder>\t<kb>\t<project>\t<gone 0|1>\t<project path>"
  local d p n gone vol
  for d in "$(disk_dd_dir)"/*; do
    [ -d "$d" ] && [ ! -L "$d" ] && [ -f "$d/info.plist" ] || continue
    p="$(disk_junk_plist "$d/info.plist" WorkspacePath)" || continue
    case "$p" in /*) ;; *) continue ;; esac
    { disk_junk_ok "$d" && disk_junk_ok "$p"; } || continue
    gone=0; [ -e "$p" ] || gone=1
    # A project on a drive that is not plugged in is not gone.
    case "$p" in /Volumes/*) vol="${p#/Volumes/}"; [ -d "/Volumes/${vol%%/*}" ] || gone=0 ;; esac
    n="${p##*/}"; n="${n%.xcodeproj}"; n="${n%.xcworkspace}"
    printf '%s\t%s\t%s\t%s\t%s\n' "${d##*/}" "$(disk_kb "$d")" "$n" "$gone" "$p"
  done
}
disk_dd_main() {
  local yes=0 only="" l n kb p todo dd before after freed ok=true use="Usage: deploys disk clear derived-data [--json] | --yes [--only <folder>]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;; --json|derived-data) ;;
      --only) [ -n "${2:-}" ] || die "$use"; only="$2"; shift ;;
      *) die "$use" ;;
    esac; shift
  done
  l="$(disk_dd_list)"
  if [ "$yes" != 1 ]; then
    n="$(printf '%s' "$l" | grep -c . || true)"; kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$2} END{print s+0}')"
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg l "$l" --arg w "Xcode DerivedData, one folder per project; Xcode builds it again" \
        "$DISK_KB_JQ"'{deleted:false, id:"derived-data", kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") | {id:.[0]} + (.[1] | kbof) + {name:.[2], gone:(.[3] == "1"), path:.[4]}))}'
    else
      echo "Xcode DerivedData by project: $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 2). Nothing was deleted; --yes removes those of projects that are gone, --yes --only <folder> one of them."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s  %s%s  (%s)\n", gb($2), $3, $5, ($4 == "1" ? "  [project is gone]" : ""), $1}'
    fi
    return 0
  fi
  if [ -n "$only" ]; then
    grep -qxF "$only" <<<"$(cut -f1 <<<"$l")" || die "No such DerivedData folder: $only"
    todo="$(DD="$only" awk -F'\t' '$1 == ENVIRON["DD"]' <<<"$l")"
  else todo="$(awk -F'\t' '$4 == "1"' <<<"$l")"; fi
  if disk_xcode_busy || { declare -F perf_xcode_up >/dev/null && perf_xcode_up; }; then die "Xcode or a build runs: DerivedData left alone. Quit Xcode and try again."; fi
  n="$(printf '%s' "$todo" | grep -c . || true)"; dd="$(disk_dd_dir)"
  mkdir -p "$DISK_DIR"; before="$(disk_free_kb)"
  [ -z "$todo" ] || cut -f1 <<<"$todo" | while IFS= read -r p; do printf '%s\n' "$dd/$p"; done | disk_rm_list "$dd" >> "$DISK_DIR/free.log" 2>&1 || ok=false
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared DerivedData of $n projects: $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson ok "$ok" --argjson f "$freed" --argjson a "${after:-0}" --argjson n "${n:-0}" '{deleted:true, id:"derived-data", ok:$ok, freedKB:$f, freeKB:$a, count:$n, failed:(if $ok then 0 else 1 end), steps:[]}'
  elif [ "$ok" = true ]; then echo "DerivedData folders deleted: $n, $(disk_gb "$freed") GB freed."
  else echo "Not every folder could be deleted (log: $DISK_DIR/free.log)."; fi
  [ "$ok" = true ]
}

disk_docker_up() { local d="${DEPLOYS_DOCKER_BIN:-docker}"; command -v "$d" >/dev/null 2>&1 && disk_limit 15 "$d" info >/dev/null 2>&1; }

disk_sim_test_dir() { printf '%s' "$HOME/Library/Developer/XCTestDevices"; }
disk_sim_test_kb() { local d; d="$(disk_sim_test_dir)"; if [ -d "$d" ]; then disk_kb "$d"; else echo 0; fi; }

# The `simulators` step of `disk free`: devices of runtimes that are gone, and the test devices Xcode's tests leave
# in ~/Library/Developer/XCTestDevices (made again on the next test run), unless Xcode or xcodebuild runs.
disk_sim_free() {
  local rc=0
  xcrun simctl delete unavailable || rc=1
  if [ -d "$(disk_sim_test_dir)" ]; then
    if disk_xcode_busy; then echo "Xcode or xcodebuild runs: test devices left alone."
    else xcrun simctl --set testing delete all || rc=1; fi
  fi
  return "$rc"
}

# Simulator runtimes that are not the newest of their platform and can be deleted: "<identifier>\t<kb>\t<name>".
# The newest counts also when it comes with Xcode (not deletable): the older ones still go.
disk_sim_old_runtimes() {
  command -v xcrun >/dev/null 2>&1 || return 0
  xcrun simctl runtime list -j 2>/dev/null | jq -r '
    [(if type == "array" then .[] else .[]? end) | select(type == "object" and (.identifier // "") != "") |
      {id:.identifier, p:(.platformIdentifier // ""), v:(.version // "0"), del:(.deletable != false), kb:((.sizeBytes // 0) / 1024 | floor)}] |
    group_by(.p)[] | sort_by(.v | split(".") | map(tonumber? // 0)) | .[:-1][] | select(.del) |
    "\(.id)\t\(.kb)\t\(.p | split(".") | last) \(.v)"' 2>/dev/null || true
}

# Local Time Machine snapshot dates, one per line: only com.apple.TimeMachine.<date>.local (the date as tmutil takes it).
# Update snapshots (com.apple.os.update-...) and everything else never match.
disk_tm_snapshots() {
  command -v tmutil >/dev/null 2>&1 || return 0
  disk_limit 20 tmutil listlocalsnapshots / 2>/dev/null | sed -n 's/^com\.apple\.TimeMachine\.\([0-9]\{4\}-[0-9]\{2\}-[0-9]\{2\}-[0-9]\{6\}\)\.local$/\1/p' || true
}

disk_clear_more_what() {
  case "$1" in
    tm-snapshots) echo "local Time Machine snapshots (tmutil deletelocalsnapshots <date>), one by one; Time Machine makes new ones, backups on the disk are not touched, and the snapshots of macOS updates stay. Their size is not known (macOS does not say), and deleting may need an administrator: then the command is shown, nothing is run with sudo" ;;
    sim-runtimes) echo "simulator runtimes that are not the newest of their platform (xcrun simctl runtime delete); Xcode downloads one again when you need it" ;;
    docker-volumes) echo "docker volume prune -f: anonymous Docker volumes that no container uses, with the data in them (databases too); this cannot be undone. Volumes of containers, also stopped ones, and named volumes stay (Docker 23 and later)" ;;
    *) if declare -F disk_junk_is >/dev/null && disk_junk_is "$1"; then disk_junk_what "$1"; elif declare -F disk_apps_what >/dev/null; then disk_apps_what "$1"; fi ;;
  esac
}
disk_clear_more_list() {
  case "$1" in
    tm-snapshots) disk_tm_snapshots | while IFS= read -r v; do [ -n "$v" ] && printf '%s\t?\t%s\n' "$v" "$v"; done || true ;;
    sim-runtimes) disk_sim_old_runtimes ;;
    docker-volumes) disk_docker_up || return 0
      # What `volume prune -f` removes (Docker 23 and later): unused anonymous volumes, named ones stay. Each with its
      # size from `system df -v` (0 when Docker does not say); the reclaimable total there counts named ones too.
      local d="${DEPLOYS_DOCKER_BIN:-docker}" sizes v s
      sizes="$(disk_limit 60 "$d" system df -v --format '{{json .}}' 2>/dev/null | jq -r '.Volumes[]? | "\(.Name)\t\(.Size // "0B")"' 2>/dev/null || true)"
      disk_limit 60 "$d" volume ls -q --filter dangling=true --filter label=com.docker.volume.anonymous 2>/dev/null \
        | while IFS= read -r v; do
            [ -n "$v" ] || continue
            s="$(printf '%s\n' "$sizes" | awk -F'\t' -v n="$v" '$1 == n { print $2; exit }')"
            printf '%s\t%s\t%s\n' "$v" "$(disk_unit_kb "${s:-0B}")" "$v"
          done ;;
    *) if declare -F disk_junk_is >/dev/null && disk_junk_is "$1"; then disk_junk_list "$1"; elif declare -F disk_apps_list >/dev/null; then disk_apps_list "$1"; fi ;;
  esac
}
disk_clear_more_run() {
  local l rid rc=0
  case "$1" in
    tm-snapshots)
      # Only dates the list above names (a fixed shape), never sudo: without the right, the command is said and it fails.
      l="$(disk_tm_snapshots)"
      if [ -n "$l" ]; then while IFS= read -r rid; do
        [ -n "$rid" ] || continue
        if ! tmutil deletelocalsnapshots "$rid"; then echo "Could not delete the snapshot $rid: this may need an administrator (sudo tmutil deletelocalsnapshots $rid)." >&2; rc=1; fi
      done <<<"$l"; fi
      return "$rc" ;;
    sim-runtimes)
      if disk_xcode_busy; then echo "Xcode or xcodebuild runs: simulator runtimes left alone. Quit Xcode and try again." >&2; return 1; fi
      l="$(disk_sim_old_runtimes)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r rid _ _; do
        [ -n "$rid" ] || continue
        xcrun simctl runtime delete "$rid" || rc=1
      done <<<"$l"; fi
      return "$rc" ;;
    docker-volumes)
      disk_docker_up || { echo "Docker does not run: start Docker (Docker Desktop, OrbStack, Colima) first." >&2; return 1; }
      # Only what the plan lists: anonymous volumes. An older API (DOCKER_API_VERSION) prunes named ones too otherwise.
      "${DEPLOYS_DOCKER_BIN:-docker}" volume prune -f --filter label=com.docker.volume.anonymous ;;
    *) if declare -F disk_junk_is >/dev/null && disk_junk_is "$1"; then disk_junk_run "$1"; else declare -F disk_apps_run >/dev/null && disk_apps_run "$1"; fi ;;
  esac
}

# `deploys disk clear <id>` for the ids above: the plan without --yes, else the run, as disk_clear_main does.
disk_clear_more() {
  local id="" yes=0 a l n kb before after freed ok=true
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --json) ;; -*) die "Usage: deploys disk clear <id> [--yes] [--json]" ;; *) id="$a" ;; esac; done
  case " $DISK_CLEAR_MORE ${DISK_JUNK_IDS:-} $(! declare -F disk_apps_ids >/dev/null || disk_apps_ids) " in *" $id "*) [ -n "$id" ] ;; *) false ;; esac || die "Usage: deploys disk clear <id> [--yes] [--json]"
  l="$(disk_clear_more_list "$id")"
  n="$(printf '%s' "$l" | grep -c . || true)"
  kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$2} END{print s+0}')"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      # noAccess: macOS did not let this process look (Full Disk Access), so an empty list does not mean there is nothing.
      local na=false; [ "$id" != mail-downloads ] || ! disk_mail_noaccess || na=true
      jq -nc --arg i "$id" --argjson k "$kb" --argjson n "${n:-0}" --arg w "$(disk_clear_more_what "$id")" --arg l "$l" --argjson na "$na" \
        "$DISK_KB_JQ"'{deleted:false, id:$i, kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") | {id:.[0]} + (.[1] | kbof) + {name:.[2]}))} + (if $na then {noAccess:true} else {} end)'
    else
      echo "Would delete about $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 2): $(disk_clear_more_what "$id"). Nothing was deleted; add --yes."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s\n", gb($2), $3}'
    fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  before="$(disk_free_kb)"
  disk_clear_more_run "$id" </dev/null >> "$DISK_DIR/free.log" 2>&1 || ok=false
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared $id: $(disk_gb "$freed") GB" 2>/dev/null || true
  # Ids that move to the Trash (lib/diskjunk.sh) free the space only when it is emptied: trashedKB says how much went.
  local tk=0; if declare -F disk_junk_trashes >/dev/null && disk_junk_trashes "$id"; then tk="$kb"; fi
  if [ "${json:-0}" = 1 ]; then jq -nc --arg i "$id" --argjson ok "$ok" --argjson f "$freed" --argjson a "$after" --argjson t "$tk" '{deleted:true, id:$i, ok:$ok, freedKB:$f, freeKB:$a, failed:(if $ok then 0 else 1 end), steps:[]} + (if $t > 0 then {trashedKB:$t} else {} end)'
  else echo "$id: $([ "$ok" = true ] && echo "done" || echo "failed (log: $DISK_DIR/free.log)"), $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now."
    [ "$tk" = 0 ] || echo "About $(disk_gb "$tk") GB went to the Trash: empty it to get the space (deploys disk clear trash --yes)."; fi
  [ "$ok" = true ]
}
