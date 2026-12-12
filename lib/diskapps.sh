# shellcheck shell=bash
# lib/diskapps.sh — `deploys disk clear` ids for app data that comes back or is not used any more.
#
#   deploys disk clear hf-old [--yes] [--json]   Hugging Face hub cache: snapshot revisions and blobs that no ref in refs/
#                                                points to. The current revision of each model stays.
#
# The ids run through disk_clear_more (lib/diskextra.sh): disk_apps_list / disk_apps_run / disk_apps_what.
# Sourced by deploys.

disk_apps_ids() { echo "hf-old"; }  # the ids disk_clear_more (lib/diskextra.sh) takes from here

disk_hf_hub() { printf '%s' "${HF_HUB_CACHE:-${HF_HOME:-$HOME/.cache/huggingface}/hub}"; }

# The paths in one repo folder of the hub cache (models--org--name) that no ref needs, one per line: snapshot folders
# of other revisions and the blobs only they link to. Kept: every revision a file in refs/ names; without any ref the
# newest snapshot (it is the one in use). A repo with a download in progress (*.incomplete) is left alone.
disk_hf_old_paths() {
  local repo="$1" keep="" s r l b
  [ -d "$repo/snapshots" ] && [ ! -L "$repo" ] || return 0
  [ -z "$(find "$repo/blobs" -maxdepth 1 -name '*.incomplete' -print -quit 2>/dev/null)" ] || return 0
  if [ -d "$repo/refs" ]; then
    keep="$(find "$repo/refs" -type f 2>/dev/null | while IFS= read -r r; do tr -d ' \n\r' < "$r"; echo; done | grep -E '^[0-9a-f]{7,64}$' | sort -u)"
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
    used="$used$(find "$repo/snapshots/$s" -type l 2>/dev/null | while IFS= read -r l; do b="$(readlink "$l")"; printf '%s\n' "${b##*/}"; done)
"
  done
  for s in "$repo/snapshots"/*; do
    [ -d "$s" ] || continue
    printf '%s\n' "$keep" | grep -qxF "${s##*/}" && continue
    printf '%s\n' "$s"
  done
  [ -d "$repo/blobs" ] || return 0
  for b in "$repo/blobs"/*; do
    [ -f "$b" ] && [ ! -L "$b" ] || continue
    printf '%s' "$used" | grep -qxF "${b##*/}" && continue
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
    kb="$(printf '%s\n' "$p" | tr '\n' '\0' | xargs -0 du -sk 2>/dev/null | awk '{s+=$1} END{print s+0}')"
    n="${repo##*/}"; t="${n%%--*}"; n="${n#*--}"; n="${n//--//}"
    printf '%s\t%s\t%s (%s)\n' "${repo##*/}" "$kb" "$n" "${t%s}"
  done
}

disk_apps_what() {
  case "$1" in
    hf-old) echo "old revisions of Hugging Face models and datasets that no ref points to; the current revision of each stays, so a model in use keeps working" ;;
  esac
}
disk_apps_list() {
  case "$1" in hf-old) disk_hf_old_list ;; esac
}
disk_apps_run() {
  local l repo p rc=0 hub
  case "$1" in
    hf-old)
      hub="$(disk_hf_hub)"; l="$(disk_hf_old_list)"
      if [ -n "$l" ]; then while IFS=$'\t' read -r repo _ _; do
        [ -n "$repo" ] || continue
        p="$(disk_hf_old_paths "$hub/$repo")"
        [ -z "$p" ] || while IFS= read -r p; do rm -rf -- "$p" || rc=1; done <<<"$p"
      done <<<"$l"; fi
      return "$rc" ;;
  esac
}
