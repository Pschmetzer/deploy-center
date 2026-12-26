# shellcheck shell=bash
# lib/x-keystore.sh — keys without a macOS keychain (Linux, a server), and keys per profile.
#
# Every command keeps its keys through `security`, the keychain tool of macOS. Where there is none and DEPLOYS_KEY_STORE=file is
# set (or a key was saved that way before), `security` is a function here that does what those calls mean with files:
# <config>/keys/<service>, folder 0700, file 0600, plain text. A key never stands on a command line. A keychain that exists is
# always used; a password manager is the better place where you have one (RENDER_API_KEY_CMD and the like, docs/KEYS.md).
#
# With DEPLOYS_PROFILE the names in a real keychain end in "@<profile>", so two accounts of one host keep two keys. The files
# of a profile are in its own config folder already.
#
#   deploys key-store [--json]        where keys go, and the names (never a key) of those in files
#   (to remove a key kept in a file, delete that file)
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, json.
# x-command: key-store | where keys are kept, and the names of keys kept in files on a machine without a keychain | deploys key-store [--json]

kst_dir() { echo "$CONFIG_DIR/keys"; }
kst_real() { [ -n "$(type -P security 2>/dev/null)" ]; }
kst_wanted() { ! kst_real && { [ "${DEPLOYS_KEY_STORE:-}" = file ] || [ -d "$(kst_dir)" ]; }; }
kst_name_ok() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._:@-]{0,120}$ ]] && [[ "$1" != *..* ]]; }

# kst_save <service>: stdin is the key; written aside and renamed.
kst_save() {
  local d t; d="$(kst_dir)"
  ( umask 077; mkdir -p "$d" ) && chmod 700 "$d" || return 1
  t="$(umask 077; mktemp "$d/.new.XXXXXX")" || return 1
  if cat > "$t" && chmod 600 "$t" && mv -f "$t" "$d/$1"; then return 0; fi
  rm -f "$t"; return 1
}
# kst_words <line of `security -i`>: sets KST_CMD, KST_S and KST_W. Values stand bare or in "…"; no caller sends a quote in one.
kst_words() {
  local re_s=' -s "?([^" ]+)"?' re_wq=' -w "([^"]*)"' re_w=' -w ([^ ]+)'
  KST_CMD="${1%% *}"; KST_S=""; KST_W=""
  [[ "$1" =~ $re_s ]] && KST_S="${BASH_REMATCH[1]}"
  if [[ "$1" =~ $re_wq ]] || [[ "$1" =~ $re_w ]]; then KST_W="${BASH_REMATCH[1]}"; fi
}
kst_security() {  # the `security` calls this program makes; the exit codes of the real one (44: no such item)
  local cmd="${1:-}" s="" w="" line f; [ $# = 0 ] || shift
  if [ "$cmd" = -i ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ -n "$line" ] || continue
      kst_words "$line"
      [ "$KST_CMD" = add-generic-password ] && kst_name_ok "$KST_S" && [ -n "$KST_W" ] || return 1
      printf '%s' "$KST_W" | kst_save "$KST_S" || return 1
      echo "Kept in $(kst_dir)/$KST_S (a file only you can read; there is no keychain here)." >&2
    done
    return 0
  fi
  while [ $# -gt 0 ]; do case "$1" in -s) s="${2:-}"; shift ;; -a|-l) shift ;; -w) w=1 ;; esac; shift; done
  kst_name_ok "$s" || return 44
  f="$(kst_dir)/$s"
  case "$cmd" in
    find-generic-password)
      [ -f "$f" ] || return 44
      # Somebody opened the file to others: closed again before it is used.
      [ -z "$(find "$f" -perm -004 -o -perm -040 2>/dev/null)" ] || chmod 600 "$f" 2>/dev/null || true
      if [ -n "$w" ]; then cat "$f"; echo
      else printf '    "mdat"<timedate>="%sZ"\n' "$(date -u -r "$f" +%Y%m%d%H%M%S 2>/dev/null)"; fi ;;
    delete-generic-password) [ -f "$f" ] || return 44; rm -f "${f:?}" ;;
    *) return 1 ;;   # internet passwords (test logins) need a real keychain
  esac
}
# With a profile the service names of a real keychain carry it (once: most callers add KC_SUFFIX themselves); everything else
# passes through.
kst_profiled() {
  local a=() x prev="" t="@$DEPLOYS_PROFILE"
  if [ "${1:-}" = -i ]; then sed -E "s/ -s \"?(deploy-center[A-Za-z0-9._:-]*)($t)?\"?/ -s \\1$t/" | command security -i; return; fi
  for x in "$@"; do case "$prev$x" in -sdeploy-center*) x="${x%"$t"}$t" ;; esac; a+=("$x"); prev="$x"; done
  command security ${a[@]+"${a[@]}"}
}
if kst_wanted; then security() { kst_security "$@"; }
elif [ -n "${DEPLOYS_PROFILE:-}" ] && kst_real; then security() { kst_profiled "$@"; }; fi

x_key_store_main() {
  local d how names; d="$(kst_dir)"
  [ $# = 0 ] || die_usage "Usage: deploys key-store [--json]   (to remove a key kept in a file, delete that file)"
  if kst_real; then how=keychain; elif kst_wanted; then how=files; else how=none; fi
  names="$({ find "$d" -maxdepth 1 -type f ! -name '.*' 2>/dev/null || true; } | sed 's#.*/##' | sort | jq -Rn '[inputs]')"
  if [ "${json:-0}" = 1 ]; then jq -nc --arg h "$how" --arg d "$d" --arg p "${DEPLOYS_PROFILE:-}" --argjson n "${names:-[]}" '{store:$h, folder:(if $h == "files" then $d else null end), profile:(if $p == "" then null else $p end), names:$n}'; return 0; fi
  case "$how" in
    keychain) echo "Keys are in the macOS keychain (deploy-center-<host>${DEPLOYS_PROFILE:+@$DEPLOYS_PROFILE})." ;;
    files) echo "Keys are in $d, files only you can read:"; jq -r '.[] | "  " + .' <<<"$names" ;;
    none) echo "There is no keychain here. Give keys as environment variables or by a command (RENDER_API_KEY_CMD, docs/KEYS.md),"
          echo "or let deploys keep them in files only you can read: DEPLOYS_KEY_STORE=file deploys render set-key" ;;
  esac
}
