# shellcheck shell=bash
# lib/x-issue-report.sh — `deploys issue-report`: what a bug report needs, as one Markdown block to paste into a GitHub
# issue (IDEEN-4 #165, "doctor --report"): version, system, tools, which platforms are on and set up, which settings
# files exist (names only), the result of `deploys doctor`, and the last lines of the journal with their results only.
#
#   deploys issue-report [--out <file>] [--copy]
#
# Nothing goes out: the text is printed (or written to --out) for you to read first. Keys are masked (af_mask), the
# home folder becomes ~ and the user name "user"; no project name, team id or address is in it (the journal part keeps
# only time, platform and result). Sourced by deploys; uses SELF, CONFIG_DIR, deploys_version, af_mask, die, die_usage.
# x-command: issue-report | version, system, tools, platforms and doctor as one masked Markdown block for a bug report (sends nothing) | deploys issue-report [--out <file>] [--copy]

# issue_report_scrub: stdin to stdout, the home folder and the user name taken out, then af_mask.
issue_report_scrub() {
  local h="${HOME:-/nonexistent}" u="${USER:-}"
  H="$h" U="$u" perl -pe 'BEGIN { $h = quotemeta($ENV{H}); $u = $ENV{U} } s/$h/~/g; if (length($u) >= 3) { s/\b\Q$u\E\b/user/g }' | af_mask
}

x_issue_report_main() {
  local out="" copy=0 tmpf doc prov os files jr
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;;
      --copy) copy=1 ;;
      *) die_usage "Usage: deploys issue-report [--out <file>] [--copy]" ;;
    esac
    shift
  done
  # An allow list: booleans, versions, where a key comes from. Hook names, account ids, orgs and URLs stay out.
  doc="$( { "$SELF" doctor 2>/dev/null || true; } | jq -c 'def keep: with_entries(
      if .key == "error" then (if .value == null then empty else .value = "yes" end)
      elif (.value | type) == "object" then (.value |= keep | select(.value != {}))
      elif (.value | type) == "boolean" or (.key | test("Version$|[kK]eySource$|^keyOk$|^jobsMissing$")) then .
      else empty end); keep' 2>/dev/null)" || doc=""
  [ -n "$doc" ] || doc='"doctor gave no answer"'
  prov="$( { "$SELF" providers --json 2>/dev/null || true; } | jq -r '(if type == "array" then . else [] end)[] | select(.enabled == true) | "- \(.id // "?"): on\(if .ready == true then ", set up" else ", not set up" end)"' 2>/dev/null)" || prov=""
  os="$(uname -sr 2>/dev/null)"; ! command -v sw_vers >/dev/null 2>&1 || os="macOS $(sw_vers -productVersion 2>/dev/null) ($(uname -m 2>/dev/null))"
  files="$(cd "$CONFIG_DIR" 2>/dev/null && find . -maxdepth 1 -type f -name '*.json' 2>/dev/null | sed 's|^\./||' | sort | paste -sd, - | sed 's/,/, /g')"
  jr="$(tail -n 5 "$(journal_file 2>/dev/null)" 2>/dev/null | jq -rR 'fromjson? | select(type == "object") | "- \(.at // "?") \(.platform // "?") \(.result // "?")"' 2>/dev/null)" || jr=""  # a cut-off line hides only itself
  tmpf="$(mktemp)" || die "Could not make a temp file"
  {
    echo "### Deploy Center"
    echo
    echo "- Version: $(deploys_version 2>/dev/null || echo unknown)"
    echo "- System: ${os:-unknown}"
    echo "- bash ${BASH_VERSION%%(*}, $(jq --version 2>/dev/null || echo "no jq"), $(command -v gh >/dev/null 2>&1 && gh --version 2>/dev/null | head -n 1 || echo "no gh")"
    echo "- Settings files: ${files:-none}"
    echo
    echo "#### Platforms"
    echo "${prov:-"- none could be read"}"
    echo
    echo "#### deploys doctor"
    echo '```json'
    jq . <<<"$doc" 2>/dev/null || echo "$doc"
    echo '```'
    echo
    echo "#### The last journal lines (time, platform, result)"
    echo "${jr:-"- none"}"
    echo
    echo "_Made by \`deploys issue-report\`: read it before you paste it. Keys are masked, names left out._"
  } | issue_report_scrub > "$tmpf" || { rm -f "$tmpf"; die "Could not mask the report"; }
  if [ -n "$out" ]; then cp "$tmpf" "$out" || { rm -f "$tmpf"; die "Could not write $out"; }; echo "Written to $out. Read it, then paste it into the issue." >&2
  else cat "$tmpf"; fi
  if [ "$copy" = 1 ]; then clip_copy < "$tmpf" && echo "(copied: read it before you paste it)" >&2 || { rm -f "$tmpf"; die "No clipboard tool (pbcopy, wl-copy or xclip)."; }; fi
  rm -f "$tmpf"
}
