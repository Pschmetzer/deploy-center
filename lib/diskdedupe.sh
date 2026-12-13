# shellcheck shell=bash
# lib/diskdedupe.sh — `deploys disk clear dedupe [--refresh] [--yes] [--json]`: byte-identical files in node_modules
# folders and Claude worktrees under the clean roots (clean.json) become APFS clones of one copy. Programs see the
# same files (content, mode, mtime); only the blocks are shared, so each extra copy stops taking space. macOS only.
#
# Files of 64 KB and more, grouped by size and volume, then by `shasum -a 256`. Left alone: files with hard links,
# files that already share blocks (APFS private size below the size), files of other users, symbolic links and paths
# with a tab, newline or backslash. Per group the copy that shares most stays (the keeper); every other one is
# replaced by `cp -c <keeper> <tmp>` (a clone), its mode and mtime, then `mv <tmp> <file>`, after `cmp` found it still
# equal. The plan is kept in <config>/disk/dedupe.tsv for 6 hours (--refresh searches again).
# Sourced by deploys; uses die, journal_add, clean_cfg, DISK_DIR, disk_now, disk_free_kb, disk_gb (lib/disk.sh).

disk_dedupe_os() { printf '%s' "${DEPLOYS_DISK_DEDUPE_OS:-$(uname -s)}"; }
disk_dedupe_what() { echo "byte-identical files of 64 KB and more in node_modules (also of the local check's clones) and Claude worktrees become APFS clones of one copy; programs see the same files, only the blocks are shared"; }

# The folders to look in: node_modules (the top one of each tree) and .claude/worktrees under the clean roots.
disk_dedupe_dirs() {
  declare -F clean_cfg >/dev/null || return 0
  local r
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    nice -n 19 find "$r" -xdev -name .git -prune -o -type d \( -name node_modules -o -path '*/.claude/worktrees' \) -prune -print 2>/dev/null
  done < <(clean_cfg '.roots[]?')
  # The local check's kept clones (lib/prscheck.sh): their node_modules too, not while a check runs (its .lock).
  local pd="${PRSCHECK_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/prscheck}" d
  for d in "$pd"/*/node_modules; do
    [ -d "$d" ] || continue; r="${d%/node_modules}"
    [ ! -e "$r.lock" ] && printf '%s\n' "$d"
  done
  return 0
}

# "<bytes>\t<dev>\t<inode>\t<private kb>\t<mode>\t<path>" per regular file of at least 64 KB with one link, owned by
# this user. The private size is what APFS would free on deletion (getattrlist ATTR_CMNEXT_PRIVATESIZE); -1 when unknown.
disk_dedupe_stat() {
  perl -e '
    my $uid = $<;
    while (my $f = <STDIN>) {
      chomp $f; next if $f =~ /[\t\\]/;
      my @s = lstat($f) or next;
      next unless -f _ && $s[3] == 1 && $s[4] == $uid && $s[7] >= 65536;
      my $priv = -1;
      if ($^O eq "darwin") {
        # struct attrlist: ATTR_BIT_MAP_COUNT, ATTR_CMN_RETURNED_ATTRS, forkattr ATTR_CMNEXT_PRIVATESIZE;
        # options FSOPT_NOFOLLOW | FSOPT_ATTR_CMN_EXTENDED. SYS_getattrlist is 220.
        my $al = pack("SSLLLLL", 5, 0, 0x80000000, 0, 0, 0, 0x8);
        my $buf = "\0" x 64; my $p = $f;
        if (syscall(220, $p, $al, $buf, length($buf), 0x21) == 0) {
          my ($len, $c, $v, $d, $fi, $fork, $ps) = unpack("LLLLLLq", $buf);
          $priv = int($ps / 1024) if $fork & 0x8;
        }
      }
      printf "%d\t%d\t%d\t%d\t%o\t%s\n", $s[7], $s[0], $s[1], $priv, $s[2] & 07777, $f;
    }'
}

# Adds the SHA-256 to the stat lines on stdin, with one shasum for many files: "<bytes>\t<dev>\t<hash>\t<private>\t<path>".
disk_dedupe_hash() {
  local list; list="$(mktemp "${TMPDIR:-/tmp}/dc-dedupe.XXXXXX")" || return 1
  cat > "$list"
  awk -F'\t' '{ print $6 }' "$list" | tr '\n' '\0' | xargs -0 nice -n 19 shasum -a 256 2>/dev/null |
    awk -F'\t' 'FILENAME != "-" { b[$6] = $1; d[$6] = $2; p[$6] = $4; next }
      { h = substr($0, 1, 64); f = substr($0, 67); if (f in b) printf "%s\t%s\t%s\t%s\t%s\n", b[f], d[f], h, p[f], f }' "$list" -
  rm -f -- "$list"
}

# The plan: "<keeper>\t<file>\t<kb>" per file to clone, <kb> what it frees.
disk_dedupe_plan() {
  local d hashed
  hashed="$(disk_dedupe_dirs | while IFS= read -r d; do
      nice -n 19 find "$d" -xdev -name .git -prune -o -type f -size +63k -print 2>/dev/null
    done | disk_dedupe_stat |
    # Only sizes on one volume that more than one file has; a file listed twice (a node_modules inside a worktree) once.
    awk -F'\t' '!seen[$2 ":" $3]++ { k = $1 "\t" $2; n[k]++; line[NR] = $0; key[NR] = k } END { for (i = 1; i <= NR; i++) if (line[i] != "" && n[key[i]] > 1) print line[i] }' |
    disk_dedupe_hash)"
  [ -n "$hashed" ] || return 0
  # Per group (size, volume, hash): the keeper is the file that shares most (smallest private size), then the first
  # path. Every other file whose blocks are all its own is cloned; one that shares blocks already is left alone.
  printf '%s\n' "$hashed" | awk -F'\t' '$3 != ""' | sort -t "$(printf '\t')" -k1,1n -k2,2 -k3,3 -k4,4n -k5,5 |
    awk -F'\t' '{ k = $1 "\t" $2 "\t" $3
      if (k != last) { last = k; keeper = $5; next }
      kb = int(($1 + 1023) / 1024)
      if ($4 >= 0 && $4 < kb - 4) next
      print keeper "\t" $5 "\t" ($4 >= 0 ? $4 : kb) }'
}

# The cached plan, searched again after 6 hours or with refresh=1.
disk_dedupe_cached() {  # disk_dedupe_cached <refresh 0|1>
  local f="$DISK_DIR/dedupe.tsv" t=0
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && t="$(head -n 1 "$f" | sed -n 's/^# time //p')"
  if [ "$1" = 1 ] || [ $(( $(disk_now) - ${t:-0} )) -ge 21600 ]; then
    { echo "# time $(disk_now)"; disk_dedupe_plan; } > "$f.$$" && mv -f "$f.$$" "$f"
  fi
  grep -v '^#' "$f" || true
}

# A file's inode, size and modification time (to the fraction of a second): equal means nobody wrote it in between.
disk_file_sig() { perl -MTime::HiRes -e 'my @s = Time::HiRes::lstat($ARGV[0]) or exit 1; print "@s[1,7,9]"' "$1"; }

# One file: clone the keeper next to it, give the clone the file's mode and mtime, swap. Never when they differ.
disk_dedupe_one() (  # disk_dedupe_one <keeper> <file> <mode>; its own shell, so a stop removes the temp file
  local k="$1" f="$2" tmp sig
  [ -f "$k" ] && [ -f "$f" ] && [ ! -L "$f" ] || return 1
  sig="$(disk_file_sig "$f")" || return 1
  cmp -s -- "$k" "$f" || { echo "changed since the plan, left alone: $f"; return 1; }
  tmp="$(dirname "$f")/.dc-dedupe.$$.$(basename "$f")"
  trap 'rm -f -- "$tmp"' EXIT; trap 'exit 130' INT TERM HUP
  if cp -c -- "$k" "$tmp" && chmod "$3" "$tmp" && touch -r "$f" "$tmp" && cmp -s -- "$tmp" "$f" && [ "$(disk_file_sig "$f")" = "$sig" ] && mv -f -- "$tmp" "$f"; then return 0; fi
  rm -f -- "$tmp"; echo "could not clone, left alone: $f"; return 1
)

disk_dedupe_main() {
  local yes=0 rf=0 a l n kb before after freed rc=0 nd=0 k f mode
  for a in "$@"; do case "$a" in dedupe|--json) ;; --yes) yes=1 ;; --refresh) rf=1 ;; *) die "Usage: deploys disk clear dedupe [--refresh] [--yes] [--json]" ;; esac; done
  if [ "$(disk_dedupe_os)" != Darwin ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg w "$(disk_dedupe_what)" '{deleted:false, id:"dedupe", kb:0, count:0, supported:false, what:$w}'
    else echo "Sharing identical files needs APFS clones (macOS); nothing was done on this system."; fi
    return 0
  fi
  l="$(disk_dedupe_cached "$rf")"
  n="$(printf '%s' "$l" | grep -c . || true)"
  kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$3} END{print s+0}')"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$kb" --argjson n "${n:-0}" --arg w "$(disk_dedupe_what)" '{deleted:false, id:"dedupe", kb:$k, count:$n, gb:($k / 1048576 * 10 | round / 10), supported:true, what:$w}'
    else echo "Would share $n identical files as APFS clones and save about $(disk_gb "$kb") GB: $(disk_dedupe_what). Nothing was changed; add --yes."; fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  before="$(disk_free_kb)"
  if [ -n "$l" ]; then
    while IFS=$'\t' read -r k f _; do
      mode="$(perl -e 'my @s = lstat($ARGV[0]) or exit 1; printf "%o", $s[2] & 07777' "$f" 2>/dev/null)" || { rc=1; continue; }
      if disk_dedupe_one "$k" "$f" "$mode" >> "$DISK_DIR/free.log" 2>&1; then nd=$(( nd + 1 )); else rc=1; fi
    done <<<"$l"
  fi
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/dedupe.tsv" "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared dedupe: $nd files shared, $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" --argjson f "$freed" --argjson a "${after:-0}" --argjson c "$nd" --argjson n "${n:-0}" \
      '{deleted:true, id:"dedupe", ok:$ok, freedKB:$f, freeKB:$a, count:$c, failed:($n - $c), steps:[]}'
  else echo "dedupe: $nd of $n files now share their blocks, $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now.$([ "$rc" = 0 ] || echo " Some were left alone (log: $DISK_DIR/free.log).")"; fi
  return "$rc"
}
