# shellcheck shell=bash
# lib/diskcompress.sh — `deploys disk clear compress [--refresh] [--yes] [--json]`: transparent APFS compression of the
# files in projects under the clean roots (clean.json) that nobody touched for DEPLOYS_COMPRESS_DAYS (30) days. The
# files stay where they are and read as before; macOS decompresses them on the fly. macOS only.
#
# A project is a main checkout two levels under a root (as `disk free` counts them), its Claude worktrees left out.
# Files of 32 KB and more with one link, owned by this user, not compressed yet. Left alone: .git/objects/pack,
# media and archives that are compressed already (mp4, mov, jpg, png, zip, gz, pt, safetensors and the like), files a
# process has open (lsof), symbolic links. With afsctool installed, `afsctool -c <file>`; else
# `ditto --hfsCompression <file> <tmp>`, the file's mode and mtime, `cmp`, then `mv <tmp> <file>`.
# The plan estimates the savings by compressing a sample of up to 100 files into a temp folder. It is kept in
# <config>/disk/compress.tsv for 6 hours (--refresh looks again).
# Sourced by deploys; uses die, journal_add, clean_cfg, clean_recent, DISK_DIR, disk_now, disk_free_kb, disk_gb.

disk_compress_os() { printf '%s' "${DEPLOYS_DISK_COMPRESS_OS:-$(uname -s)}"; }
disk_compress_what() { echo "transparent APFS compression of the files in projects untouched for ${DEPLOYS_COMPRESS_DAYS:-30} days; they stay where they are and open as before"; }
DISK_COMPRESS_SKIP_RE='\.(mp4|m4v|mov|avi|mkv|webm|jpe?g|png|gif|webp|heic|mp3|m4a|aac|ogg|flac|zip|gz|tgz|bz2|xz|zst|7z|rar|br|dmg|pkg|woff2?|pt|pth|safetensors|ckpt|onnx|gguf)$'

# The idle projects: "<path>" per main checkout under the clean roots unchanged for the days.
disk_compress_projects() {
  declare -F clean_cfg >/dev/null && declare -F clean_recent >/dev/null || return 0
  local days="${DEPLOYS_COMPRESS_DAYS:-30}" r repo
  while IFS= read -r r; do
    [ -n "$r" ] || continue; r="${r/#\~/$HOME}"; [ -d "$r" ] || continue
    for repo in "$r"/*/ "$r"/*/*/; do
      repo="${repo%/}"
      [ -d "$repo/.git" ] && [ ! -L "$repo" ] || continue
      case "$repo" in */.claude/worktrees/*) continue ;; esac
      clean_recent "$repo" "$days" && continue
      (cd "$repo" && pwd -P)   # the real path, as lsof names open files (/private/var, not /var)
    done
  done < <(clean_cfg '.roots[]?')
  return 0
}

# "<kb>\t<path>" per file to compress (stdin: paths). Uses getattrlist ATTR_CMN_FLAGS for UF_COMPRESSED on macOS.
disk_compress_filter() {
  perl -e '
    my $uid = $<;
    while (my $f = <STDIN>) {
      chomp $f; next if $f =~ /[\t\\]/;
      my @s = lstat($f) or next;
      next unless -f _ && $s[3] == 1 && $s[4] == $uid && $s[7] >= 32768;
      if ($^O eq "darwin") {
        # ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_FLAGS, FSOPT_NOFOLLOW; SYS_getattrlist is 220; UF_COMPRESSED is 0x20.
        my $al = pack("SSLLLLL", 5, 0, 0x80000000 | 0x40000, 0, 0, 0, 0);
        my $buf = "\0" x 64; my $p = $f;
        if (syscall(220, $p, $al, $buf, length($buf), 0x1) == 0) {
          my ($len, $c, $v, $d, $fi, $fork, $fl) = unpack("LLLLLLL", $buf);
          next if ($c & 0x40000) && ($fl & 0x20);
        }
      }
      printf "%d\t%s\n", int(($s[7] + 1023) / 1024), $f;
    }'
}

# Paths that a process of this user has open, one per line. Fails without the list: an open file must not be replaced.
disk_compress_open() {
  local l; l="$(disk_lsof -nP -u "$(id -u)" -Fn)" || { echo "compress: the open files could not be listed (lsof), all left alone" >&2; return 1; }
  printf '%s\n' "$l" | sed -n 's/^n//p' | sort -u
}

# The plan: "<kb>\t<path>" per file, open ones left out.
disk_compress_plan() {
  local p busy
  # A file, not the environment: the open files of a busy Mac are longer than a command line may be.
  busy="$(mktemp "$(tmp_base)/dc-compress.XXXXXX")" || return 1
  disk_compress_open > "$busy" || { rm -f -- "$busy"; return 1; }
  disk_compress_projects | while IFS= read -r p; do
    disk_find_limited 600 "$p" -xdev \( -path "$p/.git/objects/pack" -o -path "$p/.claude/worktrees" \) -prune -o -type f -size +31k -print || true
  done | grep -Eiv "$DISK_COMPRESS_SKIP_RE" | disk_compress_filter |
    awk -F'\t' 'FILENAME == ARGV[1] { busy[$0] = 1; next } !($2 in busy)' "$busy" -
  rm -f -- "$busy"
}

# One file compressed in place; its mode and mtime stay. Never when the copy reads differently.
disk_compress_one() (  # disk_compress_one <file>
  local f="$1" tmp="" mode sig when=""
  [ -f "$f" ] && [ ! -L "$f" ] || return 1
  if command -v afsctool >/dev/null 2>&1; then afsctool -c "$f"; return; fi
  # A stop must not leave .dc-compress.* files in a project (this function runs in its own shell).
  trap 'rm -f -- "$tmp" "$when"' EXIT; trap 'exit 130' INT TERM HUP
  mode="$(perl -e 'my @s = lstat($ARGV[0]) or exit 1; printf "%o", $s[2] & 07777' "$f")" || return 1
  tmp="$(dirname "$f")/.dc-compress.$$.$(basename "$f")"
  sig="$(disk_file_sig "$f")" || return 1
  # The folder keeps its time too: the temp file must not make an idle project look worked on (clean_recent).
  local dir rc=0; dir="$(dirname "$f")"; when="$(mktemp "$(tmp_base)/dc-compress.XXXXXX")" || return 1
  touch -r "$dir" "$when"
  if ! { ditto --hfsCompression "$f" "$tmp" && chmod "$mode" "$tmp" && touch -r "$f" "$tmp" && cmp -s -- "$tmp" "$f" && [ "$(disk_file_sig "$f")" = "$sig" ] && mv -f -- "$tmp" "$f"; }; then
    rm -f -- "$tmp"; echo "could not compress, left alone: $f"; rc=1
  fi
  touch -r "$when" "$dir"; rm -f -- "$when"; return "$rc"
)

# The savings of a sample of up to 100 files of the plan (stdin), in per mille of their size: each is compressed into a
# temp folder and measured with du. 0 when nothing could be measured.
disk_compress_ratio() {
  local d f b a n=0 tb=0 ta=0 all step i=0
  all="$(cat)"; [ -n "$all" ] || { echo 0; return 0; }
  step=$(( $(printf '%s\n' "$all" | wc -l) / 100 + 1 ))
  d="$(mktemp -d "$(tmp_base)/dc-compress.XXXXXX")" || { echo 0; return 0; }
  while IFS=$'\t' read -r _ f; do
    i=$(( i + 1 )); [ $(( (i - 1) % step )) = 0 ] || continue
    b="$(du -k -- "$f" 2>/dev/null | cut -f1)"; [ -n "$b" ] || continue
    ditto --hfsCompression "$f" "$d/s" 2>/dev/null || continue
    a="$(du -k -- "$d/s" | cut -f1)"; rm -f "$d/s"
    tb=$(( tb + b )); ta=$(( ta + a )); n=$(( n + 1 ))
  done <<<"$all"
  rm -rf "$d"
  if [ "$tb" -gt 0 ]; then echo $(( (tb - ta) * 1000 / tb )); else echo 0; fi
}

# The cached plan: "# time <s>" and "# ratio <per mille>", then the files; searched again after 6 hours or refresh=1.
disk_compress_cached() {  # disk_compress_cached <refresh 0|1>
  local f="$DISK_DIR/compress.tsv" t=0 l
  mkdir -p "$DISK_DIR"
  [ -f "$f" ] && t="$(sed -n 's/^# time //p' "$f" | head -n 1)"
  if [ "$1" = 1 ] || [ $(( $(disk_now) - ${t:-0} )) -ge 21600 ]; then
    l="$(disk_compress_plan)" || return 1
    { echo "# time $(disk_now)"; echo "# ratio $(printf '%s' "$l" | disk_compress_ratio)"; [ -z "$l" ] || printf '%s\n' "$l"; } > "$f.$$" && mv -f "$f.$$" "$f"
  fi
  cat "$f"
}

disk_compress_main() {
  local yes=0 rf=0 a c l n kb ratio est before after freed rc=0 nd=0 f open
  for a in "$@"; do case "$a" in compress|--json) ;; --yes) yes=1 ;; --refresh) rf=1 ;; *) die "Usage: deploys disk clear compress [--refresh] [--yes] [--json]" ;; esac; done
  if [ "$(disk_compress_os)" != Darwin ]; then
    if [ "${json:-0}" = 1 ]; then jq -nc --arg w "$(disk_compress_what)" '{deleted:false, id:"compress", kb:0, count:0, supported:false, what:$w}'
    else echo "Transparent compression needs APFS (macOS); nothing was done on this system."; fi
    return 0
  fi
  c="$(disk_compress_cached "$rf")" || die "The files to compress could not be listed; nothing was changed. Try again."
  ratio="$(printf '%s\n' "$c" | sed -n 's/^# ratio //p' | head -n 1)"; ratio="${ratio:-0}"
  l="$(printf '%s\n' "$c" | grep -v '^#' || true)"
  n="$(printf '%s' "$l" | grep -c . || true)"
  kb="$(printf '%s\n' "$l" | awk -F'\t' '{s+=$1} END{print s+0}')"
  est=$(( kb * ratio / 1000 ))
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --argjson k "$est" --argjson t "$kb" --argjson n "${n:-0}" --argjson r "$ratio" --arg w "$(disk_compress_what)" \
        '{deleted:false, id:"compress", kb:$k, filesKB:$t, count:$n, savedPercent:($r / 10), gb:($k / 1048576 * 10 | round / 10), supported:true, estimated:true, what:$w}'
    else echo "Would compress $(plural "$n" file files) ($(disk_gb "$kb") GB) and save about $(disk_gb "$est") GB (estimated from a sample): $(disk_compress_what). Nothing was changed; add --yes."; fi
    return 0
  fi
  mkdir -p "$DISK_DIR"
  before="$(disk_free_kb)"
  open="$(mktemp "$(tmp_base)/dc-compress.XXXXXX")" || die "Could not make a temp file"
  disk_compress_open > "$open" || { rm -f -- "$open"; die "Nothing was compressed. Try again."; }
  # The plan can be hours old: only files of projects that are still idle, and not open now (matched in one pass).
  local idle; idle="$(disk_compress_projects)"
  l="$([ -z "$l" ] || printf '%s\n' "$l" | DISK_IDLE="$idle" awk -F'\t' 'BEGIN { n = split(ENVIRON["DISK_IDLE"], d, "\n") }
    FILENAME == ARGV[1] { busy[$0] = 1; next }
    !($2 in busy) { for (i = 1; i <= n; i++) if (d[i] != "" && index($2, d[i] "/") == 1) { print; next } }' "$open" -)"
  rm -f -- "$open"
  if [ -n "$l" ]; then
    local i=0 total; total="$(printf '%s\n' "$l" | wc -l | tr -d ' ')"
    while IFS=$'\t' read -r _ f; do
      i=$(( i + 1 )); [ $(( i % 200 )) != 0 ] || echo "compress: $i of $total files" >&2
      if disk_compress_one "$f" >> "$DISK_DIR/free.log" 2>&1; then nd=$(( nd + 1 )); else rc=1; fi
    done <<<"$l"
  fi
  after="$(disk_free_kb)"; freed=$(( ${after:-0} - ${before:-0} )); [ "$freed" -ge 0 ] || freed=0
  rm -f "$DISK_DIR/compress.tsv" "$DISK_DIR/report.json"
  journal_add cli disk live "Cleared compress: $nd files compressed, $(disk_gb "$freed") GB" 2>/dev/null || true
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" --argjson f "$freed" --argjson a "${after:-0}" --argjson c "$nd" --argjson n "${n:-0}" \
      '{deleted:true, id:"compress", ok:$ok, freedKB:$f, freeKB:$a, count:$c, failed:($n - $c), steps:[]}'
  else echo "compress: $nd of $n files compressed, $(disk_gb "$freed") GB freed, $(disk_gb "$after") GB free now.$([ "$rc" = 0 ] || echo " Some were left alone (log: $DISK_DIR/free.log).")"; fi
  return "$rc"
}
