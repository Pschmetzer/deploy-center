# shellcheck shell=bash
# lib/x-chroma-sync.sh — `deploys chroma-sync`: does every pull request of a main repo have its companion pull request?
#
#   deploys chroma-sync [--json]
#
# For repos that must be built twice (a main repo and a companion repo): lists the pull requests of the main repo that
# have neither a companion pull request nor a "Chroma" section in their description. The pairs come from
# $CONFIG_DIR/chroma-sync.json, only on this Mac (no repo name belongs in the repository):
#   {"pairs": [{"main": "owner/main-repo", "companion": "owner/companion-repo", "section": "Chroma"}]}
# "section" is the heading to look for in the description ("Chroma" when left out). A companion pull request counts when
# its title or description names the main pull request (owner/repo#12 or its address) or it has the same branch name.
# Open pull requests and those merged lately are looked at; closed unmerged ones are not. Reads only (gh).
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, json.
# x-command: chroma-sync | pull requests of a main repo without a companion pull request or a "Chroma" section in their description (pairs from the config; reads only) | deploys chroma-sync [--json]

# chroma_missing <main repo> <section> <main PRs json> <companion PRs json>: [{number, title, url, state}] without a match. Pure.
chroma_missing() {
  jq -nc --arg repo "$1" --arg sec "$2" --argjson m "$3" --argjson c "$4" '
    ($sec | gsub("[^A-Za-z0-9 _-]"; "")) as $s
    | [$m[] | . as $p | select(.state != "CLOSED")
        | select(((.body // "") | test("(?im)^\\s*(#{1,6}\\s*|\\*\\*)" + $s + "\\b")) | not)
        | select([$c[] | (((.title // "") + " " + (.body // ""))) as $t | select(($t | contains("\($repo)#\($p.number)")) or ($t | contains($p.url)) or (.headRefName == $p.headRefName))] | length == 0)
        | {number, title, url, state}]'
}

chroma_print() {
  if [ "$(jq length <<<"$1")" = 0 ]; then echo "Every pull request has its companion pull request or a section for it."; return 0; fi
  jq -r '.[] | "\(.repo)#\(.number)  \(.title)  (\(.state | ascii_downcase))"' <<<"$1"
  echo "Missing: a companion pull request or a section in the description. Nothing was changed."
}

x_chroma_sync_main() {
  local cf="$CONFIG_DIR/chroma-sync.json" pairs i n main comp sec m c miss all="[]" usage="Usage: deploys chroma-sync [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  pairs="$(jq -c '(.pairs // []) | map(select((.main // "") != "" and (.companion // "") != ""))' "$cf" 2>/dev/null)"
  if [ -z "$pairs" ] || [ "$pairs" = "[]" ]; then
    echo "chroma-sync: nothing configured. Put {\"pairs\": [{\"main\": \"owner/main-repo\", \"companion\": \"owner/companion-repo\"}]} into $cf"; return 0
  fi
  command -v gh >/dev/null 2>&1 || die "chroma-sync needs the GitHub CLI (gh), signed in."
  n="$(jq length <<<"$pairs")"; i=0
  while [ "$i" -lt "$n" ]; do
    main="$(jq -r --argjson i "$i" '.[$i].main' <<<"$pairs")"; comp="$(jq -r --argjson i "$i" '.[$i].companion' <<<"$pairs")"
    sec="$(jq -r --argjson i "$i" '.[$i].section // "Chroma"' <<<"$pairs")"; i=$((i + 1))
    [[ "$main" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$comp" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "chroma-sync: skipped a pair with a bad repo name" >&2; continue; }
    m="$(gh pr list -R "$main" --state all --limit 50 --json number,title,body,url,state,headRefName 2>/dev/null)" || { echo "chroma-sync: could not read $main" >&2; continue; }
    c="$(gh pr list -R "$comp" --state all --limit 100 --json number,title,body,url,state,headRefName 2>/dev/null)" || { echo "chroma-sync: could not read $comp" >&2; continue; }
    miss="$(chroma_missing "$main" "$sec" "$m" "$c")" || continue
    all="$(jq -c --arg r "$main" --argjson x "$miss" '. + ($x | map(. + {repo: $r}))' <<<"$all")"
  done
  if [ "${json:-0}" = 1 ]; then echo "$all"; return 0; fi
  chroma_print "$all"
}
