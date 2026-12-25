# shellcheck shell=bash
# lib/x-shipped.sh — which pull requests a deploy takes live, and `deploys shipped [<project>] [--days 7] [--json]`.
#
# A deploy started by `deploy-changed` or `deploy` writes the pull requests between the live commit and the commit it
# builds into its journal line: {repo, fromSha, sha, prs:[{n, title}], prsPartial}. They come from the compare of the
# two commits on GitHub (the same answer `changed` already read, cached for five minutes): a squash merge names its PR
# as "Title (#12)", a merge commit as "Merge pull request #12 from …" with the title on the next line. A rebase merge
# names none and is not listed. GitHub lists 250 commits at most; past that the list is a floor (prsPartial).
# `changed --json` carries the same list as pendingList: what the next deploy would take live.
# `deploys shipped` reads the journal only. Sourced by deploys; uses journal_file, CONFIG_DIR, SELF, githost_of, die.
# x-command: shipped | the pull requests each deploy took live, from the journal | deploys shipped [<project>] [--days 7] [--json]

# shippr: a compare answer → [{n, title}] for the pull requests named in its commit messages, newest first, each once.
# Exported: pending_of runs in the parallel readers (xargs bash -c).
# shellcheck disable=SC2089,SC2090  # a jq program, handed to jq as one argument
SHIP_PR_DEF='def shippr: [(.commits // [])[] | (.commit.message // "" | split("\n")) as $l
    | if ($l[0] | test("^Merge pull request #[0-9]+")) then
        {n: ($l[0] | capture("#(?<n>[0-9]+)").n | tonumber), title: ([$l[1:][] | select(test("\\S"))][0] // $l[0])}
      elif ($l[0] | test("\\(#[0-9]+\\)")) then
        # the last (#n): a revert names the reverted pull request first
        ([$l[0] | scan("\\(#([0-9]+)\\)") | .[0]] | last) as $n
        | ($l[0] | split("(#\($n))")) as $parts
        | {n: ($n | tonumber), title: (($parts[0:-1] | join("(#\($n))") | sub("\\s+$"; "")) + $parts[-1])}
      else empty end
    | .title |= (gsub("^\\s+|\\s+$"; "") | .[0:200])] | reverse | unique_by(.n) | sort_by(-.n) | .[0:200];'
# shellcheck disable=SC2090  # a jq program, handed to jq as one argument
export SHIP_PR_DEF

# ship_compare <repo> <from sha> <to sha>: {repo, fromSha, sha, prs, prsPartial} on stdout; nothing when GitHub
# could not tell (no gh, a 404, a rate limit). The same call as pending_of, so a deploy right after `changed` costs nothing.
ship_compare() {
  local cmp
  [ -n "$1" ] && [ -n "$2" ] && [ -n "$3" ] || return 0
  [ "$2" != "$3" ] || { jq -nc --arg r "$1" --arg s "$3" '{repo:$r, fromSha:$s, sha:$s, prs:[], prsPartial:false}'; return 0; }
  cmp="$(gh api --cache 5m "repos/$1/compare/$2...$3" 2>/dev/null)" || return 0
  printf '%s' "$cmp" | jq -c --arg r "$1" --arg f "$2" --arg t "$3" "$SHIP_PR_DEF"'
    {repo:$r, fromSha:$f, sha:$t, prs:shippr, prsPartial:((.ahead_by // 0) > ((.commits // []) | length))}' 2>/dev/null || true
}

# ship_for <platform> <name> [<sha>]: the journal extra of a start (ship_compare's answer), or nothing.
# The project comes from $list (deploy-changed has it) or else from the platform's own list. The commit that is
# built: <sha> when one was asked for, else the branch head. GitHub only; DEPLOYS_NO_SHIP=1 turns it off.
ship_for() {
  local rec="" repo from to ref
  [ -z "${DEPLOYS_NO_SHIP:-}" ] && command -v gh >/dev/null 2>&1 || return 0
  if [ -n "${list:-}" ]; then
    rec="$(printf '%s' "$list" | jq -c --arg p "$1" --arg n "$2" 'if type == "array" then (map(select(.platform == $p and .name == $n)) | .[0] // empty) else empty end' 2>/dev/null)" || rec=""
  fi
  if [ -z "$rec" ]; then
    rec="$("$SELF" "$1" json 2>/dev/null </dev/null | jq -c --arg n "$2" 'if type == "array" then (map(select(.name == $n or .id == $n)) | .[0] // empty) else empty end' 2>/dev/null)" || rec=""
  fi
  [ -n "$rec" ] || return 0
  repo="$(printf '%s' "$rec" | jq -r '.repo // empty')"; from="$(printf '%s' "$rec" | jq -r '.lastSha // empty')"
  ref="$(printf '%s' "$rec" | jq -r '.ref // empty')"; to="${3:-$(printf '%s' "$rec" | jq -r '.headSha // empty')}"
  [ -n "$repo" ] && [ "$(githost_of "$repo" 2>/dev/null)" = github ] || return 0
  ship_remember "$repo"
  if [ -z "$to" ] && [ -n "$ref" ]; then to="$(gh api "repos/$repo/commits/$(ref_enc "$ref")" --jq '.sha' 2>/dev/null)" || to=""; fi
  # A short sha (--sha abc1234) is made full, so the journal and the app compare like with like.
  local full; if [ -n "$to" ] && [ "${#to}" -lt 40 ] && full="$(gh api --cache 1h "repos/$repo/commits/$to" --jq '.sha' 2>/dev/null)" && [ -n "$full" ]; then to="$full"; fi
  # The branch it was built from goes into the journal too (IDEEN-44-5-12 #7): the digest counts deploys per branch.
  ship_compare "$repo" "$from" "$to" | jq -c --arg ref "$ref" '. + (if $ref == "" then {} else {ref:$ref} end)' 2>/dev/null || true
}

# ship_note <extra JSON>: " · 3 PRs (#14, #13, #12)" for the journal's text; nothing without a list.
ship_note() {
  [ -n "${1:-}" ] || return 0
  printf '%s' "$1" | jq -r '(.prs // []) as $p | if ($p | length) == 0 then "" else
    " · \($p | length)\(if .prsPartial then "+" else "" end) PR\(if ($p | length) == 1 then "" else "s" end) (\([$p[0:5][] | "#\(.n)"] | join(", "))\(if ($p | length) > 5 then ", …" else "" end))" end' 2>/dev/null || true
}

# A repo a deploy came from is remembered for `deploys merges` (merges-repos.txt, one owner/repo a line).
ship_remember() {
  local f="$CONFIG_DIR/merges-repos.txt"
  grep -qxF "$1" "$f" 2>/dev/null && return 0
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$1" >> "$f" 2>/dev/null || true
}

# shipped_from <now> <days> <project>: stdin is the journal. The starts and deploys with a PR list, newest first.
shipped_from() {
  jq -cRs --argjson now "$1" --argjson days "$2" --arg project "$3" '
    [split("\n")[] | select(length > 0) | (try fromjson catch null) | select(type == "object" and (.prs | type) == "array")
      | select(.result != "failed" and .result != "cancelled" and .result != "skipped")
      | . as $e | (try (.at | fromdateiso8601) catch null) as $t | select($t != null and $t > $now - $days * 86400 and $t <= $now + 60)
      | select($project == "" or ((.name // "") | tostring) == $project
          or "\(.platform // ""):\(.name // "")" == $project or "\(.platform // "")/\(.name // "")" == $project)
      | {at, t:$t, platform:(.platform // ""), name:(.name // ""), result, repo:(.repo // null), fromSha:(.fromSha // null),
         sha:(.sha // null), deployId:(.deployId // null), prsPartial:(.prsPartial // false), prs:[.prs[] | {n, title}]}]
    | sort_by(-.t) | {days:$days, deploys:map(del(.t)), prs:(map(.prs | length) | add // 0)}'
}

x_shipped_main() {
  local days=7 project="" jf now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      -*) die "Unknown option $1. Usage: deploys shipped [<project>] [--days 7] [--json]" ;;
      *) [ -z "$project" ] || die "Usage: deploys shipped [<project>] [--days 7] [--json]"; project="$1" ;;
    esac
    shift
  done
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  jf="$(journal_all_file)"; now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"; [ -s "$jf" ] || jf=/dev/null
  if [ "${json:-0}" = 1 ]; then shipped_from "$now" "$days" "$project" < "$jf" | jq .; return; fi
  shipped_from "$now" "$days" "$project" < "$jf" | jq -r '
    "Pull requests taken live, the last \(.days) days: \(.prs)",
    (if (.deploys | length) == 0 then "  no deploy with a pull request list in the journal for this time" else
      (.deploys[] | "  \(.at | fromdateiso8601 | strflocaltime("%Y-%m-%d %H:%M"))  \(.platform)/\(.name)  \(.result)\(if .sha then " at \(.sha[0:7])" else "" end): \(.prs | length)\(if .prsPartial then "+" else "" end) PRs",
        (.prs[0:20][] | "      #\(.n) \(.title)"), (if (.prs | length) > 20 then "      … and \((.prs | length) - 20) more" else empty end)) end)'
}
