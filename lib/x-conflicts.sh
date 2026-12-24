# shellcheck shell=bash
# lib/x-conflicts.sh — `deploys conflicts`: open pull requests that change the same files, with a suggested merge order.
#
#   deploys conflicts [--repo <owner/name>]... [--json]
#
# Reads your open pull requests (the same GitHub query as `deploys prs`, the first 100 files of each) and groups the ones
# of one repo and one base branch that touch a common file. Per repo: the pull requests with who they share which files
# with, the files that most pull requests touch, and an order to merge them in: the smallest first (lines added and
# deleted), then the oldest. Only a display and a suggestion: nothing is held back, merged, closed or rebased.
# Sourced by deploys; uses prs_fetch (lib/prs.sh), die, die_usage, json.
# x-command: conflicts | open pull requests that change the same files, with a suggested merge order (reads only) | deploys conflicts [--repo <owner/name>]... [--json]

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

x_conflicts_main() {
  local repos=() raw nodes out usage="Usage: deploys conflicts [--repo <owner/name>]... [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo|-r) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos+=("$2"); shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "conflicts needs the GitHub CLI (gh), signed in."
  raw="$(prs_fetch)"
  if jq -e '.error' >/dev/null 2>&1 <<<"$raw"; then die "Could not read your pull requests: $(jq -r '.error' <<<"$raw" | head -c 200)"; fi
  nodes="$(jq -c '.search.nodes // []' <<<"$raw")"
  if [ "${#repos[@]}" -gt 0 ]; then
    nodes="$(jq -c --argjson r "$(printf '%s\n' "${repos[@]}" | jq -Rc '[., ""] | .[0]' | jq -sc 'map(ascii_downcase)')" \
      '[.[] | select((.repository.nameWithOwner // "" | ascii_downcase) as $n | $r | index($n))]' <<<"$nodes")"
  fi
  out="$(conflicts_from "$nodes")" || die "Could not compare the pull requests."
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  conflicts_print "$out"
  jq -e '.pageError' >/dev/null 2>&1 <<<"$raw" && echo "Only part of your pull requests was read, so overlaps may be missing: $(jq -r .pageError <<<"$raw" | head -n 1 | cut -c1-160)" >&2
  return 0
}
