# shellcheck shell=bash
# lib/x-conflicts.sh — `deploys conflicts`: open pull requests that change the same files, with a suggested merge order.
#
#   deploys conflicts [--repo <owner/name>]... [--json]
#   deploys conflicts hot [--days <1-90>] [--repo <owner/name>]... [--json]     the files behind most conflicts
#   deploys conflicts split <owner/name> <file> --yes                          a `dispatch start` task that splits one
#
# Reads your open pull requests (the same GitHub query as `deploys prs`, the first 100 files of each) and groups the ones
# of one repo and one base branch that touch a common file. Per repo: the pull requests with who they share which files
# with, the files that most pull requests touch, and an order to merge them in: the smallest first (lines added and
# deleted), then the oldest. Only a display and a suggestion: nothing is held back, merged, closed or rebased.
# Every run notes which files two pull requests shared (conflict-log.json in the config folder, only this user can read
# it, kept 90 days), so `hot` can name the files that stand in the way week after week. A conflict is one file two pull
# requests both change: seen again in a later run it still counts once.
# Sourced by deploys; uses prs_fetch (lib/prs.sh), die, die_usage, json.
# x-command: conflicts | open pull requests that change the same files, with a suggested merge order; hot: the files behind most conflicts | deploys conflicts [--repo <owner/name>]... [--json] | hot [--days <n>] | split <owner/name> <file> --yes

# conflicts_from <search nodes of prs_fetch>: [{repo, order: [numbers], hotFiles: [{file, prs}], prs: [{number, title, url, lines,
# partial, draft, createdAt, overlaps: [{number, files}]}]}], only repos with an overlap. Pure.
conflicts_from() {
  jq -c '
    [.[] | select(.number != null) | {repo: (.repository.nameWithOwner // ""), number, title: (.title // ""), url: (.url // ""),
        draft: (.isDraft // false), base: (.baseRefName // ""), createdAt: (.createdAt // ""),
        lines: ([.files.nodes[]? | (.additions // 0) + (.deletions // 0)] | add // 0),
        partial: ((.files.totalCount // 0) > ((.files.nodes // []) | length)),
        files: [.files.nodes[]?.path | select(type == "string")]}]
    | group_by(.repo) | map(. as $all | .[0].repo as $repo
        | ($all | map(. as $p | $p + {overlaps: [$all[] | select(.number != $p.number and .base == $p.base) | . as $q
              | {number: $q.number, files: ($p.files - ($p.files - $q.files))} | select(.files | length > 0)]})
           | map(select(.overlaps | length > 0))) as $in
        | select(($in | length) > 0)
        | {repo: $repo,
           order: ($in | sort_by([.lines, .createdAt, .number]) | map(.number)),
           hotFiles: ([$in[] | .files[] ] | group_by(.) | map({file: .[0], prs: length}) | map(select(.prs >= 2)) | sort_by([-.prs, .file]) | .[0:5]),
           prs: ($in | sort_by([.createdAt, .number]) | map(del(.files, .base, .repo)))})
    | sort_by(.repo)' <<<"$1"
}

conflicts_print() {
  if [ "$(jq length <<<"$1")" = 0 ]; then echo "No two of your open pull requests change the same file."; return 0; fi
  jq -r '.[] | . as $r
    | "\(.repo): \(.prs | length) open pull requests share files",
      "  Suggested merge order (smallest first, then oldest): " + (.order | map("#\(.)") | join(", ")),
      (.prs[] | "  #\(.number)  \(.lines) lines  \(.title)" + (if .draft then "  (draft)" else "" end) + (if .partial then "  (only the first 100 files were compared)" else "" end),
         (.overlaps[] | "      with #\(.number): \(.files | .[0:3] | join(", "))" + (if (.files | length) > 3 then " and \(.files | length - 3) more" else "" end))),
      (if (.hotFiles | length) > 0 then "  Most touched: " + (.hotFiles | map("\(.file) (\(.prs))") | join(", ")) else empty end),
      ""' <<<"$1"
  echo "This is a suggestion only: nothing is held back, merged or rebased."
}

CONFLICT_LOG="$CONFIG_DIR/conflict-log.json"
conflicts_now() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_NOW:-}" ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
conflicts_log_read() { { [ -s "$CONFLICT_LOG" ] && jq -c '[.entries[]? | select(.at != null)]' "$CONFLICT_LOG" 2>/dev/null; } || echo '[]'; }

# conflicts_log_add <result of conflicts_from>: notes each (repo, file, pair of pull requests) with the time it was last seen.
conflicts_log_add() {
  local now; now="$(conflicts_now)"
  ( umask 077
    conflicts_log_read | jq -c --slurpfile cur <(printf '%s' "$1") --argjson now "$now" '
      [$cur[0][] | .repo as $r | .prs[] | .number as $a | .overlaps[] | .number as $b | select($a < $b)
        | .files[] | {repo: $r, file: ., a: $a, b: $b, at: $now}] as $new
      | {entries: ((. + $new) | map(select(.at > $now - 90 * 86400)) | group_by([.repo, .file, .a, .b]) | map(max_by(.at)))}' \
      | atomic_write "$CONFLICT_LOG" ) 2>/dev/null || echo "conflicts: could not write $CONFLICT_LOG" >&2
}

# conflicts_hot <log entries> <since> <owner/names JSON, [] for all>: {total, share, files: [{repo, file, conflicts, percent}]},
# the three files behind most conflicts and their share of all of them. Pure.
conflicts_hot() {
  jq -c --argjson since "$2" --argjson r "$3" '
    [.[] | select(.at >= $since) | select(($r | length) == 0 or (.repo | ascii_downcase) as $n | $r | index($n))] as $e
    | ($e | length) as $t
    | ($e | group_by([.repo, .file]) | map({repo: .[0].repo, file: .[0].file, conflicts: length})
        | sort_by([-.conflicts, .repo, .file]) | .[0:3]) as $top
    | {total: $t, share: (if $t == 0 then 0 else (([$top[].conflicts] | add) * 100 / $t | round) end),
       files: [$top[] | . + {percent: (.conflicts * 100 / $t | round)}]}' <<<"$1"
}

conflicts_hot_print() {
  jq -r 'if .total == 0 then "No conflict noted in the last \(.days) days (each deploys conflicts run notes them)."
    else "\(if (.files | length) == 1 then "This file causes" else "These \(.files | length) files cause" end) \(.share) % of the conflicts of the last \(.days) days (\(.total) in all):",
      (.files[] | "  \(.percent) %  \(.repo)  \(.file)  (\(.conflicts))"),
      "A task to split one: deploys conflicts split <owner/name> <file> --yes" end' <<<"$1"
}

# conflicts_split <owner/name> <file> --yes: hands "split this file" to `dispatch start`, which starts a Claude session.
conflicts_split() {
  local repo="" file="" yes="" use="Usage: deploys conflicts split <owner/name> <file> --yes"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes|-y) yes=1 ;;
      -*) die_usage "$use" ;;
      *) if [ -z "$repo" ]; then repo="$1"; elif [ -z "$file" ]; then file="$1"; else die_usage "$use"; fi ;;
    esac
    shift
  done
  [[ "$repo" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]*/[A-Za-z0-9_.-]+$ ]] || die_usage "$use"
  # The path comes from a pull request and goes into the prompt of a session: a plain path or nothing.
  [[ "$file" =~ ^[][A-Za-z0-9_.@+()/\ -]{1,200}$ ]] || die_usage "$use"
  [ -n "$yes" ] || die_usage "deploys conflicts split starts a Claude session: add --yes."
  declare -F dispatch_own_start >/dev/null || die "conflicts split needs lib/x-dispatch.sh next to deploys."
  dispatch_own_start --repo "$repo" --sessions 1 --yes -- \
    "Split the file \"$file\" into smaller files by topic: open pull requests keep colliding in it. Move code only, change no behaviour, keep every test green, and say in the pull request which part went where."
}

x_conflicts_main() {
  local sub="" days=30
  case "${1:-}" in
    split) shift; conflicts_split "$@"; return ;;
    hot) sub=hot; shift ;;
  esac
  local repos=() raw nodes out usage="Usage: deploys conflicts [hot [--days <1-90>]] [--repo <owner/name>]... [--json] | split <owner/name> <file> --yes"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo|-r) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos+=("$2"); shift ;;
      --days) [ "$sub" = hot ] && [[ "${2:-}" =~ ^([1-9]|[1-8][0-9]|90)$ ]] || die_usage "$usage"; days="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  if [ "$sub" = hot ]; then
    local only='[]'
    [ "${#repos[@]}" -eq 0 ] || only="$(printf '%s\n' "${repos[@]}" | jq -Rsc 'split("\n") | map(select(. != "") | ascii_downcase)')"
    out="$(conflicts_hot "$(conflicts_log_read)" "$(($(conflicts_now) - days * 86400))" "$only" | jq -c --argjson d "$days" '{days: $d} + .')" || die "Could not read $CONFLICT_LOG"
    if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
    conflicts_hot_print "$out"; return 0
  fi
  command -v gh >/dev/null 2>&1 || die "conflicts needs the GitHub CLI (gh), signed in."
  raw="$(prs_fetch)"
  if jq -e '.error' >/dev/null 2>&1 <<<"$raw"; then die "Could not read your pull requests: $(jq -r '.error' <<<"$raw" | head -c 200)"; fi
  nodes="$(jq -c '.search.nodes // []' <<<"$raw")"
  if [ "${#repos[@]}" -gt 0 ]; then
    nodes="$(jq -c --argjson r "$(printf '%s\n' "${repos[@]}" | jq -Rc '[., ""] | .[0]' | jq -sc 'map(ascii_downcase)')" \
      '[.[] | select((.repository.nameWithOwner // "" | ascii_downcase) as $n | $r | index($n))]' <<<"$nodes")"
  fi
  out="$(conflicts_from "$nodes")" || die "Could not compare the pull requests."
  conflicts_log_add "$out"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  conflicts_print "$out"
}
