# shellcheck shell=bash
# lib/x-siteshot.sh — `deploys siteshot <project>`: where the before/after pictures of a site lie on this Mac.
#
#   deploys siteshot <project> [--json]
#
# The Mac app keeps them (app/SiteShot.swift, Settings: "Keep a picture of the site after going live"): the last two per
# project, plus two in phone width when that is switched on. This only names the files and their times, so that a Claude
# session can open them after a deploy. Nothing is loaded, taken or uploaded. <project> is a name, platform:name, or the
# app's own key platform/id. --json: {project, before, after, phoneBefore, phoneAfter}, each {path, at} or null.
# Sourced by deploys; uses x_all_json, safe_name, die, die_usage, json.
# x-command: siteshot | the paths and times of the before/after pictures the Mac app took of a project's site (reads only) | deploys siteshot <project> [--json]

# The app's folder (AppDirs.support in app/Tool.swift, DEPLOYCENTER_DATA_DIR overrides it there too).
siteshot_dir() {
  if [ -n "${DEPLOYCENTER_DATA_DIR:-}" ]; then echo "$DEPLOYCENTER_DATA_DIR/support/siteshots"
  else echo "$HOME/Library/Application Support/app.deploycenter.mac/siteshots"; fi
}

# siteshot_file <key> <before|after>: the file name SiteShot.fileName gives (everything but letters, digits, - and . is _).
siteshot_file() { jq -rn --arg k "$1" --arg w "$2" '($k | gsub("[^\\p{L}\\p{N}.-]"; "_")) + "-" + $w + ".png"'; }

# siteshot_entry <file>: {path, at} of a picture that is there, else null.
siteshot_entry() {
  local t
  [ -f "$1" ] || { echo null; return 0; }
  t="$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null)" || t=""
  jq -nc --arg p "$1" --arg t "$t" '{path: $p, at: (if $t == "" then null else ($t | tonumber | todate) end)}'
}

x_siteshot_main() {
  local usage="Usage: deploys siteshot <project> [--json]" p="" all hits n key d out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  case "$p" in
    */*) if is_provider "${p%%/*}"; then key="$p"; fi ;;
  esac
  if [ -z "${key:-}" ]; then
    safe_name "$p"
    all="$(x_all_json)" || true
    hits="$(jq -c --arg n "$p" '[.[] | select(.name == $n or "\(.platform):\(.name)" == $n)]' <<<"$all" 2>/dev/null)" || die "Could not read the projects (deploys list)"
    n="$(jq length <<<"$hits")"
    [ "$n" != 0 ] || die "No project called $p (deploys list)"
    [ "$n" = 1 ] || die "$p is on more than one platform: say $(jq -r '[.[] | "\(.platform):\(.name)"] | join(" or ")' <<<"$hits")"
    key="$(jq -r '.[0] | "\(.platform)/\(.id)"' <<<"$hits")"
  fi
  d="$(siteshot_dir)"
  out="$(jq -nc --arg p "$p" \
    --argjson b "$(siteshot_entry "$d/$(siteshot_file "$key" before)")" --argjson a "$(siteshot_entry "$d/$(siteshot_file "$key" after)")" \
    --argjson pb "$(siteshot_entry "$d/$(siteshot_file "$key phone" before)")" --argjson pa "$(siteshot_entry "$d/$(siteshot_file "$key phone" after)")" \
    '{project: $p, before: $b, after: $a, phoneBefore: $pb, phoneAfter: $pa}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  if jq -e '[.before, .after, .phoneBefore, .phoneAfter] | all(. == null)' <<<"$out" >/dev/null; then
    # shellcheck disable=SC1111  # the quotes belong to the text
    echo "No picture of $p yet. The Mac app takes them after going live, once “Keep a picture of the site after going live” is on in its settings."
    return 0
  fi
  jq -r '[["before", .before], ["after", .after], ["phone before", .phoneBefore], ["phone after", .phoneAfter]][]
    | select(.[1] != null) | "\(.[0]): \(.[1].at // "time unknown")  \(.[1].path)"' <<<"$out"
}
