# shellcheck shell=bash
# lib/x-stale-branches.sh — `deploys stale-branches`: branches in your projects' repos that are merged or long untouched.
#
#   deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]
#
# For each project's GitHub repo (or each --repo), the branches are read with gh (at most 300), and each one is
# compared with the default branch: "merged" when it has no commit the default branch lacks or its tip is the head of
# a merged pull request (squash merges; the last 300 closed ones are looked at), "stale" when its last
# commit is older than --days days (90). The default branch, protected branches and branches with an open pull request
# are left out, and so are the merge queue's own branches (gh-readonly-queue/…: GitHub removes them; IDEEN-12 E #49).
# A comparison is kept in stale-branches-cache.json for as long as the branch and the default branch point at the same commits.
# Reads only: nothing is deleted. GitHub's own list to clean up: https://github.com/<repo>/branches/stale.
# Sourced by deploys; uses all_json, CONFIG_DIR, atomic_write, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: stale-branches | branches in your projects' repos that are merged or untouched for --days, oldest first | deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]

# sbr_repo <owner/repo> <cache JSON>: {repo, default, branches:[{name, sha, ahead, behind, date}]} and the cache, as
# two lines; nothing when the repo cannot be read.
sbr_repo() {
  local r="$1" cache="$2" dsha def list open page=1 got name sha c k out="[]" e partial=false merged="[]" m
  def="$(gh api "repos/$r" --jq .default_branch 2>/dev/null)" || return 0
  [ -n "$def" ] || return 0
  list="[]"
  while [ "$page" -le 3 ]; do
    # Without the first page nothing is known: not readable, not "nothing to clean up".
    got="$(gh api "repos/$r/branches?per_page=100&page=$page" 2>/dev/null)" \
      && got="$(jq -c '[.[]? | {name, sha: .commit.sha, protected: (.protected // false)}]' <<<"$got" 2>/dev/null)" && [ -n "$got" ] \
      || { [ "$page" -gt 1 ] || return 0; partial=true; break; }
    list="$(jq -c --argjson g "$got" '. + $g' <<<"$list")"
    [ "$(jq length <<<"$got")" -eq 100 ] || break
    page=$((page + 1))
    [ "$page" -le 3 ] || partial=true
  done
  # The head commits of merged pull requests: after a squash merge the branch still counts as ahead.
  page=1
  while [ "$page" -le 3 ]; do
    got="$(gh api "repos/$r/pulls?state=closed&sort=updated&direction=desc&per_page=100&page=$page" 2>/dev/null)" || break
    m="$(jq -c '[.[] | select(.merged_at != null) | .head.sha]' <<<"$got" 2>/dev/null)" && [ -n "$m" ] || break
    merged="$(jq -c --argjson g "$m" '. + $g' <<<"$merged")"
    [ "$(jq length <<<"$got")" -eq 100 ] || break
    page=$((page + 1))
  done
  # Every page: a branch whose PR is on page 2 has an open PR and is not stale.
  # Without the open pull requests a branch with one would look stale: the repo counts as not readable then.
  # Only this repo's own branches: a fork's pull request with the same branch name does not count.
  open="$(gh api --paginate "repos/$r/pulls?state=open&per_page=100" --jq '.[] | [(.head.repo.full_name // ""), .head.ref] | @tsv' 2>/dev/null)" || return 0
  open="$(jq -Rsc --arg r "$r" 'split("\n") | map(split("\t") | select(length == 2 and (.[0] | ascii_downcase) == ($r | ascii_downcase)) | .[1])' <<<"$open")" || return 0
  dsha="$(jq -r --arg def "$def" '[.[] | select(.name == $def) | .sha][0] // ""' <<<"$list")"
  while IFS=$'\x1f' read -r name sha; do
    [ -n "$name" ] || continue
    k="$r@$sha@$dsha"; c=""; [ -z "$dsha" ] || c="$(jq -c --arg k "$k" '.[$k] // empty' <<<"$cache")"
    if [ -z "$c" ]; then
      e="$(jq -rn --arg s "$name" '$s | @uri')"
      c="$(gh api "repos/$r/compare/$def...$e" --jq '{ahead: .ahead_by, behind: .behind_by, date: ((.commits | last | .commit.committer.date) // .merge_base_commit.commit.committer.date)}' 2>/dev/null)" || c=""
      [ -n "$c" ] || { partial=true; continue; }
      [ -z "$dsha" ] || cache="$(jq -c --arg k "$k" --argjson c "$c" '. + {($k): $c}' <<<"$cache")"
    fi
    out="$(jq -c --arg n "$name" --arg s "$sha" --argjson c "$c" --argjson m "$merged" '. + [{name: $n, sha: $s, mergedPR: any($m[]; . == $s)} + $c]' <<<"$out")"
  done < <(jq -r --arg def "$def" --argjson open "$open" '.[] | select(.name != $def and (.protected | not) and (.name | startswith("gh-readonly-queue/") | not) and (.name as $n | $open | index($n) | not)) | [.name, .sha] | join("\u001f")' <<<"$list")
  jq -c --arg r "$r" --arg def "$def" --argjson p "$partial" '{repo: $r, default: $def, partial: $p, branches: .}' <<<"$out"
  echo "$cache"
}

# sbr_from <rows: [{repo, projects, default, branches}|{repo, projects, unreadable:true}]> <now> <days>: the report. Pure.
sbr_from() {
  jq -c --argjson now "$2" --argjson days "$3" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    [ .[] | select(.unreadable | not) | . as $r
      | [ .branches[] | ((.date | t) as $d | . + {ageDays: (if $d == null then null else (($now - $d) / 86400 | floor) end)})
          | . + {state: (if .ahead == 0 or .mergedPR then "merged" elif (.ageDays // 0) >= $days then "stale" else null end)}
          | select(.state != null) | {name, state, ahead, behind, ageDays, date} ] as $b
      | select(($b | length) > 0)
      | {repo, projects, default, branches: ($b | sort_by([(if .state == "merged" then 0 else 1 end), -(.ageDays // 0), .name])),
         merged: ([$b[] | select(.state == "merged")] | length), stale: ([$b[] | select(.state == "stale")] | length)} ] as $repos
    | {days: $days, repos: ($repos | sort_by([-(.merged + .stale), .repo])),
       merged: ([$repos[].merged] | add // 0), stale: ([$repos[].stale] | add // 0),
       unreadable: [.[] | select(.unreadable) | .repo], partial: [.[] | select(.partial) | .repo]}' <<<"$1"
}

sbr_print() {
  jq -r 'if (.repos | length) == 0 then "No merged or stale branch (untouched \(.days) day\(if .days == 1 then "" else "s" end)) in the repos."
    else "Branches to clean up: \(.merged) merged, \(.stale) untouched for \(.days) day\(if .days == 1 then "" else "s" end) or more",
      (.repos[] | "  \(.repo)  (default \(.default))",
        (.branches[] | "    \(.name)  \(if .state == "merged" then "merged" else "\(.ahead) commit\(if .ahead == 1 then "" else "s" end) not merged" end)\(if .ageDays != null then ", last commit \(.ageDays) day\(if .ageDays == 1 then "" else "s" end) ago" else "" end)"),
        "    https://github.com/\(.repo)/branches/stale")
    end,
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end),
    (if (.partial | length) > 0 then "Only some of the branches were read (at most 300, or GitHub did not answer): \(.partial | join(", "))" else empty end),
    (if (.repos | length) > 0 then "Nothing was deleted; delete on GitHub or with git push origin --delete <branch>." else empty end)' <<<"$1"
}

sbr_markdown() {
  jq -r '"## Branches to clean up", "",
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))", "" else empty end),
    (if (.partial | length) > 0 then "Only some of the branches were read: \(.partial | join(", "))", "" else empty end),
    if (.repos | length) == 0 then "No merged or stale branch." else
    "| Repo | Branch | State | Last commit |", "| --- | --- | --- | --- |",
    (.repos[] | .repo as $r | .branches[] | "| \($r) | `\(.name)` | \(if .state == "merged" then "merged" else "\(.ahead) ahead" end) | \(if .ageDays != null then "\(.ageDays) day\(if .ageDays == 1 then "" else "s" end) ago" else "–" end) |") end' <<<"$1"
}

x_stale_branches_main() {
  local days=90 md=0 repos="" all rows="[]" r ps res cache cf now out usage="Usage: deploys stale-branches [--days 90] [--repo <owner/repo>]... [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days, 1 or more"; shift ;;
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --markdown) md=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys stale-branches reads the branches with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ -n "$repos" ]; then
    all="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo | ascii_downcase)')"
  else
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    all="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$all")"
  fi
  cf="$CONFIG_DIR/stale-branches-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    res="$(sbr_repo "$r" "$cache")"
    if [ -z "$res" ]; then
      rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"
      continue
    fi
    cache="$(sed -n 2p <<<"$res")"
    rows="$(jq -c --argjson x "$(sed -n 1p <<<"$res")" --argjson ps "$ps" '. + [$x + {projects: $ps}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$all")
  # Only comparisons of commits a branch still points at are kept.
  cache="$(jq -c --argjson rows "$rows" '[$rows[] | select(.unreadable | not) | .repo as $r | .branches[] | "\($r)@\(.sha)"] as $keep
    | with_entries(select((.key | sub("@[^@]*$"; "")) as $k | $keep | index($k)))' <<<"$cache")"
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" | atomic_write "$cf" 2>/dev/null || true
  out="$(sbr_from "$rows" "$now" "$days")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then sbr_markdown "$out"; else sbr_print "$out"; fi
}
