# shellcheck shell=bash
# lib/diskapps.sh — `deploys disk clear` ids for app data that comes back or is not used any more.
#
#   deploys disk clear hf-old [--yes] [--json]   Hugging Face hub cache: snapshot revisions and blobs that no ref in refs/
#                                                points to. The current revision of each model stays.
#   deploys disk clear media-caches [--yes] [--json]   render and preview caches the media apps make again: Render Files
#                                                and Transcoded Media/Proxy Media in Final Cut Pro libraries, Previews and
#                                                Smart Previews next to Lightroom catalogs. Only of libraries and catalogs
#                                                not changed for 30 days, never while the app runs.
#   deploys disk clear dev-caches [--yes] [--json]     Gradle, Cargo and Go module caches, Xcode's documentation cache
#                                                and SwiftUI preview simulators; a tool is skipped while it builds.
#   deploys disk clear android-avds [--json]     Android virtual devices; only one at a time goes, to the Trash
#                       [--yes --only <folder>]
#
# The ids run through disk_clear_more (lib/diskextra.sh): disk_apps_list / disk_apps_run / disk_apps_what.
# Sourced by deploys.

disk_apps_ids() { echo "hf-old media-caches dev-caches"; }  # the ids disk_clear_more (lib/diskextra.sh) takes from here

# Whether rm may take <path>: no newline or tab (a list line would split it), and its folder (literally, no pattern)
# is one of <dir>... or, with a leading "+", inside it.
disk_apps_rm_ok() {  # disk_apps_rm_ok <path> <dir>...
  local p="$1" d; shift
  case "$p" in *$'\n'*|*$'\t'*|*/../*|*/..) return 1 ;; esac
  for d in "$@"; do
    case "$d" in
      +*) d="${d#+}"; [ "${p#"$d"/}" != "$p" ] && return 0 ;;
      *) [ "${p%/*}" = "$d" ] && return 0 ;;
    esac
  done
  return 1
}

disk_hf_hub() { printf '%s' "${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}"; }

# The paths in one repo folder of the hub cache (models--org--name) that no ref needs, one per line: snapshot folders
# of other revisions and the blobs only they link to. Kept: every revision a file in refs/ names; without any ref the
# newest snapshot (it is the one in use). A repo with a download in progress (*.incomplete) is left alone.
disk_hf_old_paths() {
  local repo="$1" keep="" s r l b
  [ -d "$repo/snapshots" ] && [ ! -L "$repo" ] || return 0
  case "$repo" in *$'\n'*|*$'\t'*) return 0 ;; esac
  ! disk_found "$repo/blobs" -maxdepth 1 -name '*.incomplete' || return 0
  # A list of the refs or links that is not whole would take a revision or blob in use for an old one: nothing goes then.
  if [ -d "$repo/refs" ]; then
    l="$(disk_find "$repo/refs" -type f)" || return 0
    keep="$([ -z "$l" ] || printf '%s\n' "$l" | while IFS= read -r r; do tr -d ' \n\r' < "$r"; echo; done | grep -E '^[0-9a-f]{7,64}$' | sort -u)"
  fi
  if [ -z "$keep" ]; then
    for s in "$repo/snapshots"/*/; do
      s="${s%/}"; [ -d "$s" ] || continue
      if [ -z "$keep" ] || [ "$s" -nt "$repo/snapshots/$keep" ]; then keep="${s##*/}"; fi
    done
  fi
  [ -n "$keep" ] || return 0
  # The blobs the kept snapshots link to (snapshots/<rev>/<file> -> ../../blobs/<hash>).
  local used=""
  for s in $keep; do
    [ -d "$repo/snapshots/$s" ] || continue
    r="$(disk_find "$repo/snapshots/$s" -type l)" || return 0
    used="$used$([ -z "$r" ] || printf '%s\n' "$r" | while IFS= read -r l; do b="$(readlink "$l")"; printf '%s\n' "${b##*/}"; done)
"
  done
  for s in "$repo/snapshots"/*; do
    [ -d "$s" ] || continue
    grep -qxF "${s##*/}" <<<"$keep" && continue
    printf '%s\n' "$s"
  done
  [ -d "$repo/blobs" ] || return 0
  for b in "$repo/blobs"/*; do
    [ -f "$b" ] && [ ! -L "$b" ] || continue
    grep -qxF "${b##*/}" <<<"$used" && continue
    printf '%s\n' "$b"
  done
}

# "<repo folder>\t<kb>\t<org/name (type)>" for each repo with something to delete.
disk_hf_old_list() {
  local hub repo p kb n t
  hub="$(disk_hf_hub)"; [ -d "$hub" ] || return 0
  for repo in "$hub"/models--* "$hub"/datasets--* "$hub"/spaces--*; do
    [ -d "$repo" ] || continue
    p="$(disk_hf_old_paths "$repo")"; [ -n "$p" ] || continue
    kb="$(printf '%s\n' "$p" | disk_sum_kb)"
    n="${repo##*/}"; t="${n%%--*}"; n="${n#*--}"; n="${n//--//}"
    printf '%s\t%s\t%s (%s)\n' "${repo##*/}" "$kb" "$n" "${t%s}"
  done
}

# Whether a media app runs: fcp (Final Cut Pro) or lr (Lightroom Classic / Lightroom).
disk_media_app_runs() {
  case "$1" in
    fcp) pgrep -f 'Final Cut Pro\.app/' >/dev/null 2>&1 ;;
    lr) pgrep -f 'Lightroom[^/]*\.app/' >/dev/null 2>&1 ;;
    *) return 1 ;;
  esac
}

# The days a library or catalog must be unchanged: DEPLOYS_MEDIA_DAYS when it is a whole number of 1 or more, else 30
# (a bad value must not turn the age check off).
disk_media_days() {
  local d="${DEPLOYS_MEDIA_DAYS:-30}"
  case "$d" in [1-9]|[1-9]*[0-9]) ;; *) d=30 ;; esac  # no leading zero: -mtime -00 would match nothing
  case "$d" in *[!0-9]*) d=30 ;; esac
  printf '%s' "$d"
}

# The cache folders of one library or catalog, one per line, when it may be cleared: not changed for
# DEPLOYS_MEDIA_DAYS (30) days and its app does not run.
disk_media_paths() {  # disk_media_paths <library.fcpbundle | catalog.lrcat>
  local f="$1" days d r nl=$'\n'
  days="$(disk_media_days)"
  case "$f" in
    *.fcpbundle)
      [ -d "$f" ] && [ ! -L "$f" ] || return 0
      ! disk_media_app_runs fcp || return 0
      # A failed age check (an unreadable folder) leaves the library alone: only a clean "nothing recent" counts.
      r="$(disk_find_limited "${DEPLOYS_DISK_FIND_SECS:-20}" "$f" -mtime "-$days" -print -quit)" && [ -z "$r" ] || return 0
      disk_find "$f" -mindepth 1 -maxdepth 3 \( -path "*$nl*" -o -path "*	*" \) -prune -o -mindepth 2 -type d \
        \( -name 'Render Files' -o -path '*/Transcoded Media/Proxy Media' \) -prune -print || true ;;
    *.lrcat)
      [ -f "$f" ] || return 0
      ! disk_media_app_runs lr || return 0
      [ ! -e "$f.lock" ] && [ ! -e "$f-wal" ] || return 0
      r="$(disk_find_limited "${DEPLOYS_DISK_FIND_SECS:-20}" "$f" -mtime "-$days" -print -quit)" && [ -z "$r" ] || return 0
      for d in "${f%.lrcat} Previews.lrdata" "${f%.lrcat} Smart Previews.lrdata"; do
        [ -d "$d" ] && [ ! -L "$d" ] && printf '%s\n' "$d"
      done ;;
  esac
  return 0
}

# Final Cut Pro libraries and Lightroom catalogs under the home folder: one file system (-xdev), not ~/Library, not
# hidden folders, not node_modules, at most DEPLOYS_MEDIA_DEPTH (6) levels deep, within 120 seconds.
disk_media_find() {
  local nl=$'\n'
  perl -e 'alarm shift; exec @ARGV' "${DEPLOYS_MEDIA_TIMEOUT:-120}" find "$HOME" -xdev -maxdepth "${DEPLOYS_MEDIA_DEPTH:-6}" \
    \( -path "$HOME/Library" -o -name '.?*' -o -name node_modules -o -path "*$nl*" -o -path "*	*" \) -prune -o \
    \( -name '*.fcpbundle' -type d -prune -print \) -o \( -name '*.lrcat' -type f -print \) 2>/dev/null
  return 0
}

# "<library or catalog>\t<kb>\t<name (app)>" for each with caches that may go.
disk_media_list() {
  local f p kb app
  disk_media_find | while IFS= read -r f; do
    [ -n "$f" ] || continue
    p="$(disk_media_paths "$f")"; [ -n "$p" ] || continue
    kb="$(printf '%s\n' "$p" | disk_sum_kb)"
    case "$f" in *.fcpbundle) app="Final Cut Pro" ;; *) app="Lightroom" ;; esac
    printf '%s\t%s\t%s (%s)\n' "$f" "$kb" "${f##*/}" "$app"
  done
}

# The `wt-deps` step of `disk free` (macOS): Claude worktrees under the clean roots whose node_modules is a real copy
# while their lockfiles equal the main checkout's get the main checkout's node_modules as an APFS clone instead
# (lib/x-worktree-deps.sh). Not a worktree a process has as its folder. "<worktree>\t<main>\t<kb>" per worktree.
disk_wtdeps_list() {
  declare -F clean_cfg >/dev/null && declare -F wtdeps_main_of >/dev/null || return 0
  [ "$(wtdeps_os)" = Darwin ] || return 0
  local r repo wt main cwds sz
  cwds="$(disk_wt_cwds)" || return 0
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"; [ -d "$repo/.claude/worktrees" ] && [ -d "$repo/node_modules" ] && [ ! -L "$repo/node_modules" ] || continue
      for wt in "$repo"/.claude/worktrees/*/; do
        wt="${wt%/}"; [ -d "$wt/node_modules" ] && [ ! -L "$wt/node_modules" ] && [ ! -L "$wt" ] || continue
        main="$(wtdeps_main_of "$wt")"; [ -n "$main" ] && [ -d "$main/node_modules" ] || continue
        wtdeps_locks_match "$wt" "$main" >/dev/null || continue
        if grep -q "^$wt\(/\|$\)" <<<"$cwds"; then continue; fi
        # A real copy: its big files take their own blocks (APFS private size; unknown counts as own).
        sz="$({ disk_find "$wt/node_modules" -type f -size +64k || true; } | head -n 50 | disk_dedupe_stat 2>/dev/null |
          awk -F'\t' '{ s += $1 / 1024; p += ($4 < 0 ? $1 / 1024 : $4) } END { if (s > 0 && p >= s / 2) print "copy" }')"
        [ "$sz" = copy ] || continue
        printf '%s\t%s\t%s\n' "$wt" "$main" "$(disk_kb "$wt/node_modules")"
      done
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}
# A run that was stopped between moving node_modules aside and the clone leaves the worktree without it:
# "<moved aside>\t<worktree>" for each of those (not while the run that moved it still works).
disk_wtdeps_leftovers() {
  declare -F clean_cfg >/dev/null || return 0
  local r old wt
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for old in "$r"/*/.claude/worktrees/*/.node_modules.dc-old.* "$r"/*/*/.claude/worktrees/*/.node_modules.dc-old.*; do
      [ -d "$old" ] && [ ! -L "$old" ] || continue
      wt="${old%/*}"
      [ ! -e "$wt/node_modules" ] && [ ! -L "$wt/node_modules" ] || continue
      ! kill -0 "${old##*.}" 2>/dev/null || continue
      printf '%s\t%s\n' "$old" "$wt"
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}
disk_wtdeps_step() {
  local l; l="$(disk_wtdeps_list)"
  if [ -z "$l" ]; then
    [ -z "$(disk_wtdeps_leftovers)" ] || printf 'wt-deps\t0\t%s\n' "node_modules a stopped run had moved aside go back into their worktrees"
    return 0
  fi
  printf 'wt-deps\t%s\t%s\n' "$(printf '%s\n' "$l" | awk -F'\t' '{s+=$3} END{print s+0}')" "node_modules of Claude worktrees become APFS clones of the main checkout's (same lockfile; $(printf '%s\n' "$l" | wc -l | tr -d ' ') worktrees)"
}
disk_wtdeps_run() {
  local l wt main rc=0 old
  l="$(disk_wtdeps_leftovers)"
  if [ -n "$l" ]; then while IFS=$'\t' read -r old wt; do
    [ ! -e "$wt/node_modules" ] || continue
    if mv "$old" "$wt/node_modules"; then echo "put node_modules back into $wt"; else rc=1; fi
  done <<<"$l"; fi
  l="$(disk_wtdeps_list)"; [ -n "$l" ] || return "$rc"
  while IFS=$'\t' read -r wt main _; do
    [ -n "$wt" ] || continue
    # Looked at again right before: a session or a dev server may have started here since the list was made.
    if declare -F disk_busy >/dev/null && disk_busy "$wt"; then echo "kept node_modules in $wt: a process works in it"; continue; fi
    old="$wt/.node_modules.dc-old.$$"
    # The copy moves aside, the clone comes in; when the clone fails the copy goes back.
    mv "$wt/node_modules" "$old" || { rc=1; continue; }
    if wtdeps_clone "$main" "$wt"; then rm -rf -- "$old"; echo "cloned node_modules into $wt"
    else mv "$old" "$wt/node_modules"; echo "kept node_modules in $wt: the clone failed"; rc=1; fi
  done <<<"$l"
  return "$rc"
}

# "<tool>\t<folder>\t<name>" for the caches build tools download or make again.
disk_dev_dirs() {
  local go x="$HOME/Library/Developer/Xcode"
  printf 'gradle\t%s\t%s\n' "${GRADLE_USER_HOME:-$HOME/.gradle}/caches" "Gradle caches"
  printf 'cargo\t%s\t%s\n' "${CARGO_HOME:-$HOME/.cargo}/registry" "Cargo registry (Rust)"
  if command -v go >/dev/null 2>&1; then
    go="$(go env GOMODCACHE 2>/dev/null </dev/null)" || go=""
    [ -z "$go" ] || printf 'go\t%s\t%s\n' "$go" "Go module cache"
    go="$(go env GOCACHE 2>/dev/null </dev/null)" || go=""
    case "$go" in /?*) printf 'go-build\t%s\t%s\n' "$go" "Go build cache" ;; esac   # "off" is no folder
  fi
  printf 'xcode-docs\t%s\t%s\n' "$x/DocumentationCache" "Xcode documentation cache"
  printf 'swiftpm\t%s\t%s\n' "$HOME/Library/Caches/org.swift.swiftpm" "Swift package download cache"
  ! command -v xcrun >/dev/null 2>&1 || printf 'previews\t%s\t%s\n' "$x/UserData/Previews" "SwiftUI preview simulators"
}
# Whether the tool's build runs now (ps read whole first: see disk_xcode_busy).
disk_dev_busy() {  # disk_dev_busy <tool>
  local p re
  case "$1" in
    gradle) re='GradleDaemon|GradleWrapperMain|(^|/)gradlew?( |$)' ;;
    cargo) re='(^|/)(cargo|rustc)( |$)' ;;
    swiftpm) re='(^|/)(swift-(build|package|run|test)|xcodebuild)( |$)|/Xcode\.app/Contents/MacOS/Xcode( |$)' ;;
    go|go-build) re='(^|/)go (build|test|run|install|mod|get|generate|vet)( |$)|/pkg/tool/[^ ]+/(compile|link)( |$)' ;;
    *) disk_xcode_busy; return ;;
  esac
  p="$(ps -axwwo args= 2>/dev/null)" || true
  grep -Eq "$re" <<<"$p"
}
disk_dev_list() {
  local t d n kb
  disk_dev_dirs | while IFS=$'\t' read -r t d n; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    kb="$(disk_kb "$d")"
    [ "$kb" = 0 ] || printf '%s\t%s\t%s\n' "$t" "$kb" "$n"
  done
}
disk_dev_run() {
  local t d n rc=0
  while IFS=$'\t' read -r t d n; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    if disk_dev_busy "$t"; then echo "kept the $n: a build runs (idle Gradle daemons stop with: gradle --stop)"; rc=1; continue; fi
    case "$t" in
      go) go clean -modcache </dev/null || rc=1 ;;
      go-build) go clean -cache </dev/null || rc=1 ;;
      previews) xcrun simctl --set previews delete all </dev/null || rc=1 ;;
      *) rm -rf -- "$d" || rc=1 ;;
    esac
  done < <(disk_dev_dirs)
  return "$rc"
}

# Android virtual devices hold app data, so they go one at a time, like iOS backups (lib/diskjunk.sh).
disk_avd_dir() { printf '%s' "${ANDROID_AVD_HOME:-${ANDROID_USER_HOME:-$HOME/.android}/avd}"; }
disk_avds_list() {  # "<folder>\t<kb>\t<name>"
  local d n
  for d in "$(disk_avd_dir)"/*.avd; do
    [ -d "$d" ] && [ ! -L "$d" ] || continue
    disk_junk_ok "$d" || continue
    n="${d##*/}"
    printf '%s\t%s\t%s\n' "$n" "$(disk_kb "$d")" "${n%.avd}"
  done
}
disk_avds_main() {
  local yes=0 only="" l names n kb p ps_out ok=true
  while [ $# -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;; --json|android-avds) ;;
      --only) only="${2:-}"; shift ;;
      *) die "Usage: deploys disk clear android-avds [--json] | --yes --only <folder>" ;;
    esac; shift
  done
  l="$(disk_avds_list)"
  if [ "$yes" != 1 ]; then
    n="$(printf '%s' "$l" | grep -c . || true)"; kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$2} END{print s+0}')"
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg l "$l" --arg w "Android virtual devices with their app data; only one at a time goes, to the Trash" \
        "$DISK_KB_JQ"'{deleted:false, id:"android-avds", kb:$k, count:$n, what:$w, items:($l | split("\n") | map(select(length > 0) | split("\t") | {id:.[0]} + (.[1] | kbof) + {name:.[2]}))}'
    else
      echo "Android virtual devices: $(disk_gb "$kb") GB$(printf '%s\n' "$l" | disk_kb_note 2). Nothing was deleted; one goes with --yes --only <folder>."
      [ -z "$l" ] || printf '%s\n' "$l" | awk -F'\t' "$DISK_GB_AWK"'{printf "  %s  %s  (%s)\n", gb($2), $3, $1}'
    fi
    return 0
  fi
  [ -n "$only" ] || die "Virtual devices go only one at a time: deploys disk clear android-avds --yes --only <folder> (without --yes they are listed)."
  names="$(cut -f1 <<<"$l")"
  case "$only" in */*|.*|*[[:cntrl:]]*) die "No such virtual device: $only" ;; esac
  grep -qxF "$only" <<<"$names" || die "No such virtual device: $only"
  ps_out="$(ps -axwwo args= 2>/dev/null)" || true
  ! grep -Eq '^[^ ]*/emulator/qemu/|^([^ ]*/)?emulator( |$)' <<<"$ps_out" || die "An Android emulator runs: quit it first."
  p="$(disk_avd_dir)/$only"; kb="$(disk_kb "$p")"
  mkdir -p "$DISK_DIR"
  { disk_to_trash "$p" && disk_to_trash "${p%.avd}.ini"; } >> "$DISK_DIR/free.log" 2>&1 || ok=false
  journal_add cli disk live "Moved an Android virtual device to the Trash: $(disk_gb "$kb") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then jq -nc --argjson ok "$ok" --argjson k "${kb/\?/0}" --argjson a "$(disk_free_kb)" '{deleted:true, id:"android-avds", ok:$ok, freedKB:0, trashedKB:$k, freeKB:$a, failed:(if $ok then 0 else 1 end), steps:[]}'
  elif [ "$ok" = true ]; then echo "Moved the virtual device ($(disk_gb "$kb") GB) to the Trash. Empty the Trash to get the space."
  else echo "The virtual device could not be moved to the Trash (log: $DISK_DIR/free.log)."; fi
  [ "$ok" = true ]
}

disk_apps_what() {
  case "$1" in
    dev-caches) echo "Gradle caches, the Cargo registry, the Go module and build caches (go clean), the Swift package download cache, Xcode's documentation cache and the SwiftUI preview simulators; all are downloaded or made again, so the next build takes longer. A tool is skipped while it builds" ;;
    hf-old) echo "old revisions of Hugging Face models and datasets that no ref points to; the current revision of each stays, so a model in use keeps working" ;;
    media-caches) echo "render files and proxies of Final Cut Pro libraries and previews of Lightroom catalogs not changed for $(disk_media_days) days; the app makes them again, which can take time (proxies and smart previews only while the original media is there)" ;;
  esac
}
disk_apps_list() {
  case "$1" in hf-old) disk_hf_old_list ;; media-caches) disk_media_list ;; dev-caches) disk_dev_list ;; esac
}
disk_apps_run() {
  local l repo p rc=0 hub
  case "$1" in
    dev-caches) disk_dev_run ;;
    hf-old)
      hub="$(disk_hf_hub)"; l="$(disk_hf_old_list)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r repo _ _; do
        [ -n "$repo" ] || continue
        p="$(disk_hf_old_paths "$hub/$repo")"
        [ -z "$p" ] || while IFS= read -r p; do
          disk_apps_rm_ok "$p" "$hub/$repo/snapshots" "$hub/$repo/blobs" || continue
          rm -rf -- "$p" || rc=1
        done <<<"$p"
      done <<<"$l"; fi
      return "$rc" ;;
    media-caches)
      if disk_media_app_runs fcp || disk_media_app_runs lr; then echo "Final Cut Pro or Lightroom runs: their libraries and catalogs are skipped."; fi
      l="$(disk_media_list)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r repo _ _; do
        [ -n "$repo" ] || continue
        p="$(disk_media_paths "$repo")"
        [ -z "$p" ] || while IFS= read -r p; do
          # Only a cache folder of this library, or a previews folder next to this catalog.
          case "$repo" in
            *.fcpbundle) case "$p" in */"Render Files"|*/"Transcoded Media/Proxy Media") disk_apps_rm_ok "$p" "+$repo" || continue ;; *) continue ;; esac ;;
            *) [ "$p" = "${repo%.lrcat} Previews.lrdata" ] || [ "$p" = "${repo%.lrcat} Smart Previews.lrdata" ] || continue
               disk_apps_rm_ok "$p" "${repo%/*}" || continue ;;
          esac
          rm -rf -- "$p" || rc=1
        done <<<"$p"
      done <<<"$l"; fi
      return "$rc" ;;
  esac
}
