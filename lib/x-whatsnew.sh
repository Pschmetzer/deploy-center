# shellcheck shell=bash
# lib/x-whatsnew.sh — `deploys whatsnew`: what changed in the installed version, from the CHANGELOG, in the terminal.
#
#   deploys whatsnew [<version>] [--since <version>] [--json]
#
# Shows the section of CHANGELOG.md for this version (or <version>); --since <version> shows every section after that one
# up to this version, newest first (what an update brought). The file next to the script is read when it is there (a
# checkout, or a release package that holds it); otherwise the CHANGELOG of this version's tag on GitHub
# (DEPLOYS_CHANGELOG_URL overrides where; file:// in tests). It changes nothing.
# Sourced by deploys; uses SELF, script_dir, deploys_version, selfupdate_newer (lib/selfupdate.sh), die, die_usage.
# x-command: whatsnew | what changed in the installed version (or since an older one), from the CHANGELOG | deploys whatsnew [<version>] [--since <version>] [--json]

WHATSNEW_DEFAULT_BASE="https://raw.githubusercontent.com/Pschmetzer/deploy-center"

# whatsnew_sections: stdin is CHANGELOG.md. One JSON object per released section: {version, date, text}.
whatsnew_sections() {
  awk '
    /^## [0-9]+\.[0-9]+\.[0-9]+/ { if (v != "") print v "\t" d "\t" t; v = $2; d = ($4 != "" ? $4 : ""); t = ""; next }
    /^## / { if (v != "") print v "\t" d "\t" t; v = ""; t = ""; next }
    v != "" { gsub(/\t/, "  "); gsub(/\036/, ""); t = t $0 "\036" }
    END { if (v != "") print v "\t" d "\t" t }' \
  | jq -cR 'split("\t") | {version: .[0], date: (if .[1] == "" then null else .[1] end), text: (.[2] // "" | gsub("\u001e"; "\n") | sub("^\n+"; "") | sub("\n+$"; ""))}'
}

# whatsnew_text <version>: CHANGELOG.md as text, from next to the script or else from the version's tag.
whatsnew_text() {
  local f url
  f="$(script_dir "$SELF" 2>/dev/null)/CHANGELOG.md"
  if [ -s "$f" ]; then cat "$f"; return 0; fi
  url="${DEPLOYS_CHANGELOG_URL:-$WHATSNEW_DEFAULT_BASE/v$1/CHANGELOG.md}"
  curl -fsSL --proto '=https,file' --proto-redir '=https' --connect-timeout 10 --max-time 30 --retry 2 "$url" 2>/dev/null
}

x_whatsnew_main() {
  local want="" since="" cur all out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --since) [[ "${2:-}" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || die_usage "--since takes a version like 0.15.0"; since="${2#v}"; shift ;;
      -*) die_usage "Unknown option $1. Usage: deploys whatsnew [<version>] [--since <version>] [--json]" ;;
      *) [ -z "$want" ] && [[ "$1" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+$ ]] || die_usage "Usage: deploys whatsnew [<version>] [--since <version>] [--json]"; want="${1#v}" ;;
    esac
    shift
  done
  cur="$(deploys_version 2>/dev/null)"; [ -n "$want" ] || want="$cur"
  [[ "$want" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "This copy has no version (VERSION is missing); name one: deploys whatsnew 0.16.0"
  all="$(whatsnew_text "$want" | whatsnew_sections)" || all=""
  [ -n "$all" ] || die "The changelog could not be read (no CHANGELOG.md next to deploys, and GitHub did not answer)"
  if [ -n "$since" ]; then
    out="$(printf '%s\n' "$all" | while IFS= read -r s; do
      v="$(jq -r .version <<<"$s")"
      if selfupdate_newer "$v" "$since" && ! selfupdate_newer "$v" "$want"; then printf '%s\n' "$s"; fi
    done)"
    [ -n "$out" ] || { [ "${json:-0}" = 1 ] && echo '[]' && return 0; echo "Nothing between $since and $want in the changelog."; return 0; }
  else
    out="$(printf '%s\n' "$all" | jq -c --arg v "$want" 'select(.version == $v)')"
    [ -n "$out" ] || die "The changelog has no section for $want (a version made from a checkout between releases?)"
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out" | jq -s .; return 0; fi
  printf '%s\n' "$out" | jq -r '"\(.version)\(if .date then " (\(.date))" else "" end)", "", .text, ""'
}
