# shellcheck shell=bash
# lib/x-companion-sync.sh — `deploys companion-sync`: does every pull request of a main repo have its companion pull request?
#
#   deploys companion-sync [--json]
#
# For repos that must be built twice (a main repo and a companion repo): lists the pull requests of the main repo that
# have neither a companion pull request nor a section for it in their description. The pairs come from
# $CONFIG_DIR/companion-sync.json (the older chroma-sync.json still counts), only on this Mac (no repo name belongs
# in the repository):
#   {"pairs": [{"main": "owner/main-repo", "companion": "owner/companion-repo", "section": "Companion"}]}
# "section" is the heading to look for in the description, per pair or for all pairs at the top; left out, it is the
# name of the companion repo (any case). A companion pull request counts when its title or description names the main
# pull request (owner/repo#12 or its address) or it has the same branch name. Open pull requests and those merged
# lately are looked at; closed unmerged ones are not. Reads only (gh). `deploys chroma-sync` is the old name.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, json.
# x-command: companion-sync | pull requests of a main repo without a companion pull request or a section for it in their description (pairs from the config; reads only) | deploys companion-sync [--json]

# companion_missing <main repo> <section> <main PRs json> <companion PRs json>: [{number, title, url, state}] without a match. Pure.
companion_missing() {
  jq -nc --arg repo "$1" --arg sec "$2" --argjson m "$3" --argjson c "$4" '
    ($sec | gsub("(?<c>[][\\\\.+*?^$(){}|])"; "\\\(.c)")) as $s
    | [$m[] | . as $p | select(.state != "CLOSED")
        | select(((.body // "") | test("(?im)^\\s*(#{1,6}\\s*|\\*\\*)" + $s + "(?![A-Za-z0-9_])")) | not)
        | select([$c[] | (((.title // "") + " " + (.body // ""))) as $t | select(($t | test(($repo + "#" + ($p.number | tostring) | gsub("\\."; "\\.")) + "(?![0-9])")) or ($t | contains($p.url)) or (.headRefName == $p.headRefName))] | length == 0)
        | {number, title, url, state}]'
}

companion_print() {
  if [ "$(jq length <<<"$1")" = 0 ]; then
    [ -n "${2:-}" ] || echo "Every pull request has its companion pull request or a section for it."
    return 0
  fi
  jq -r '.[] | "\(.repo)#\(.number)  \(.title)  (\(.state | ascii_downcase))"' <<<"$1"
  echo "Missing: a companion pull request or a section in the description. Nothing was changed."
}

x_companion_sync_main() {
  local cf="$CONFIG_DIR/companion-sync.json" pairs i n main comp sec m c miss all="[]" bad="" usage="Usage: deploys companion-sync [--json]"
  [ -f "$cf" ] || [ ! -f "$CONFIG_DIR/chroma-sync.json" ] || cf="$CONFIG_DIR/chroma-sync.json"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  pairs="[]"
  if [ -f "$cf" ]; then
    pairs="$(jq -c '.section as $all | (.pairs // []) | map(select((.main // "") != "" and (.companion // "") != "")
      | .section = (.section // $all // (.companion | split("/") | last)))' "$cf" 2>/dev/null)" || die "companion-sync: cannot read $cf (not valid JSON)."
  fi
  if [ -z "$pairs" ] || [ "$pairs" = "[]" ]; then
    local hint="companion-sync: nothing configured. Put {\"pairs\": [{\"main\": \"owner/main-repo\", \"companion\": \"owner/companion-repo\"}]} into $cf"
    # --json: stdout carries JSON only, and an empty list would read as "all there"
    if [ "${json:-0}" = 1 ]; then echo "$hint" >&2; return 1; fi
    echo "$hint"; return 0
  fi
  command -v gh >/dev/null 2>&1 || die "companion-sync needs the GitHub CLI (gh), signed in."
  n="$(jq length <<<"$pairs")"; i=0
  while [ "$i" -lt "$n" ]; do
    main="$(jq -r --argjson i "$i" '.[$i].main' <<<"$pairs")"; comp="$(jq -r --argjson i "$i" '.[$i].companion' <<<"$pairs")"
    sec="$(jq -r --argjson i "$i" '.[$i].section' <<<"$pairs")"; i=$((i + 1))
    [[ "$main" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$comp" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "companion-sync: skipped a pair with a bad repo name" >&2; bad=1; continue; }
    m="$(gh pr list -R "$main" --state all --limit 50 --json number,title,body,url,state,headRefName 2>/dev/null)" || { echo "companion-sync: could not read $main" >&2; bad=1; continue; }
    # deeper than the main list: the counterpart of an older pull request must still be found
    c="$(gh pr list -R "$comp" --state all --limit 500 --json number,title,body,url,state,headRefName 2>/dev/null)" || { echo "companion-sync: could not read $comp" >&2; bad=1; continue; }
    miss="$(companion_missing "$main" "$sec" "$m" "$c")" || { bad=1; continue; }
    all="$(jq -c --arg r "$main" --argjson x "$miss" '. + ($x | map(. + {repo: $r}))' <<<"$all")"
  done
  if [ "${json:-0}" = 1 ]; then
    [ -n "$bad" ] && [ "$all" = "[]" ] || echo "$all"
  else companion_print "$all" "$bad"; fi
  [ -z "$bad" ] || { echo "companion-sync: not everything could be checked." >&2; return 1; }
}

# the old command name
x_chroma_sync_main() { x_companion_sync_main "$@"; }
