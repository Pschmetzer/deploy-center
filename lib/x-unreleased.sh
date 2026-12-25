# shellcheck shell=bash
# lib/x-unreleased.sh — `deploys unreleased`: how much has landed on each repo's default branch since its last release.
#
#   deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]
#
# For each project's GitHub repo (or each --repo): its latest release (repos/<repo>/releases/latest), else its newest
# tag, is compared with the default branch (gh). Shown: how many commits came after it, since when, the first lines
# of the newest few, and the pull requests among them (merge and squash titles ending in "(#123)"). Most commits first;
# --min leaves out repos with fewer. A repo with no release and no tag is "never released". Reads only: nothing is tagged
# or published.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: unreleased | the commits on each repo's default branch since its last release or tag, most first | deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]

# unrel_compare <owner/repo> <base...head> [<query>]: {ahead, base, commits} with the commits oldest first, as GitHub sends them.
unrel_compare() {
  gh api "repos/$1/compare/$2${3:-}" --jq '{ahead: .ahead_by, base: (.merge_base_commit.commit.committer.date // null),
      commits: [.commits[] | {sha: .sha[0:7], title: (.commit.message | split("\n")[0] | .[0:120]), date: .commit.committer.date}]}' 2>/dev/null
}

# unrel_repo <owner/repo>: {repo, default, release:{tag, date, kind}|null, ahead, commits:[{sha, title, date}]}; nothing
# when the repo cannot be read.
unrel_repo() {
  local r="$1" def rel tag="" kind="" date="" e cmp
  def="$(gh api "repos/$r" --jq .default_branch 2>/dev/null)" || return 0
  [ -n "$def" ] || return 0
  if rel="$(gh api "repos/$r/releases/latest" --jq '[.tag_name, (.published_at // .created_at // "")] | join("\u001f")' 2>/dev/null)" && [ -n "$rel" ]; then
    tag="${rel%%$'\x1f'*}"; date="${rel#*$'\x1f'}"; kind=release
  elif tag="$(gh api "repos/$r/tags?per_page=1" --jq '.[0].name // empty' 2>/dev/null)" && [ -n "$tag" ]; then
    kind=tag
  fi
  if [ -z "$tag" ]; then
    jq -nc --arg r "$r" --arg d "$def" '{repo: $r, default: $d, release: null, ahead: null, commits: []}'
    return 0
  fi
  e="$(jq -rn --arg a "$tag" --arg b "$def" '"\($a | @uri)...\($b | @uri)"')"
  cmp="$(unrel_compare "$r" "$e")" || return 0
  # One answer holds at most 250 commits, the OLDEST first. With more, the last two pages of 100 are the newest; the
  # pull requests among them are then only some of them.
  local ahead got partial=false last one two
  read -r ahead got <<<"$(jq -r '"\(.ahead) \(.commits | length)"' <<<"$cmp")"
  if [ "$ahead" -gt "$got" ]; then
    last=$(( (ahead + 99) / 100 ))
    one="$(unrel_compare "$r" "$e" "?per_page=100&page=$((last - 1))")" || return 0
    two="$(unrel_compare "$r" "$e" "?per_page=100&page=$last")" || return 0
    cmp="$(jq -c --argjson a "$one" --argjson b "$two" '.commits = $a.commits + $b.commits' <<<"$cmp")" || return 0
    partial=true
  fi
  cmp="$(jq -c --argjson p "$partial" '.commits |= reverse | .pullRequestsAtLeast = $p' <<<"$cmp")"
  jq -c --arg r "$r" --arg d "$def" --arg t "$tag" --arg k "$kind" --arg dt "$date" \
    '{repo: $r, default: $d, release: {tag: $t, kind: $k, date: (if $dt == "" then .base else $dt end)}, ahead, commits, pullRequestsAtLeast}' <<<"$cmp"
}

# unrel_from <rows> <now> <min>: the report. Pure.
unrel_from() {
  jq -c --argjson now "$2" --argjson min "$3" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    [ .[] | select(.unreadable | not)
      | . + {releaseDays: (if .release == null then null else (.release.date | t) as $d | if $d == null then null else (($now - $d) / 86400 | floor) end end),
             pullRequests: ([.commits[].title | (capture("\\(#(?<n>[0-9]+)\\)$")? | .n | tonumber)] | unique),
             commits: .commits[0:10]}
      | select(.release == null or .ahead >= $min) ] as $repos
    | {min: $min,
       repos: ($repos | sort_by([(if .release == null then 1 else 0 end), -(.ahead // 0), .repo])),
       unreleased: ([$repos[] | select(.release != null and .ahead > 0)] | length),
       neverReleased: [$repos[] | select(.release == null) | .repo],
       unreadable: [.[] | select(.unreadable) | .repo]}' <<<"$1"
}

unrel_print() {
  jq -r 'if (.repos | length) == 0 then "Nothing unreleased: every repo'"'"'s default branch is at its last release."
    else "Since the last release, most commits first:",
      (.repos[] | select(.release != null) | "  \(.repo)  \(.ahead) commit\(if .ahead == 1 then "" else "s" end) on \(.default) since \(.release.tag)\(if .releaseDays != null then " (\(.releaseDays) day\(if .releaseDays == 1 then "" else "s" end) ago)" else "" end)\(if (.pullRequests | length) > 0 then ", \(if .pullRequestsAtLeast then "at least " else "" end)\(.pullRequests | length) pull request\(if (.pullRequests | length) == 1 then "" else "s" end)" else "" end)",
        (.commits[0:5][] | "    \(.sha)  \(.title)"),
        (if .ahead > 5 then "    … https://\(env.GITHUB_WEB_HOST // "github.com")/\(.repo)/compare/\(.release.tag)...\(.default)" else empty end)),
      (if (.neverReleased | length) > 0 then "Never released (no release, no tag): \(.neverReleased | join(", "))" else empty end)
    end,
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end)' <<<"$1"
}

unrel_markdown() {
  jq -r '"## Unreleased", "",
    if (.repos | map(select(.release != null)) | length) == 0 then "Every repo is at its last release." else
    "| Repo | Since | Commits | Pull requests |", "| --- | --- | --- | --- |",
    (.repos[] | select(.release != null) | "| \(.repo) | \(.release.tag)\(if .releaseDays != null then " (\(.releaseDays) days)" else "" end) | \(.ahead) | \(if .pullRequestsAtLeast then "at least: " else "" end)\(.pullRequests | map("#\(.)") | join(", ") | if . == "" then "–" else . end) |") end' <<<"$1"
}

x_unreleased_main() {
  local min=1 md=0 repos="" list rows="[]" r ps x now out usage="Usage: deploys unreleased [--repo <owner/repo>]... [--min 1] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --min) min="${2:-}"; [[ "$min" =~ ^[0-9]+$ ]] || die_usage "--min takes a number of commits"; shift ;;
      --markdown) md=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys unreleased reads the repos with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ -n "$repos" ]; then
    list="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo)')"
  else
    list="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    list="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$list")"
  fi
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    x="$(unrel_repo "$r")"
    if [ -n "$x" ]; then rows="$(jq -c --argjson ps "$ps" --argjson x "$x" '. + [$x + {projects: $ps}]' <<<"$rows")"
    else rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"; fi
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$list")
  out="$(unrel_from "$rows" "$now" "$min")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then unrel_markdown "$out"; else unrel_print "$out"; fi
}
