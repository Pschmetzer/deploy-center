# shellcheck shell=bash
# lib/x-brief.sh — `deploys brief <project>`: back after weeks: where it stands, what is open and what to watch out for.
#
#   deploys brief <project> [--offline] [--json]
#
# Collects what is noted on this Mac (card, memo, promises, parked commits, state file, journal) and, unless
# --offline, the last commits and open pull requests from GitHub. Reads only.
# Sourced by deploys; uses journal_file, safe_name, all_json, SELF, CONFIG_DIR, die, die_usage, json.
# x-command: brief | back after weeks: card, notes, promises, last deploys, commits and open PRs of one project | deploys brief <project> [--offline] [--json]

brief_read() { # brief_read <file in CONFIG_DIR> <jq filter> <project>: the filter's result, or null
  local f="$CONFIG_DIR/$1"
  [ -s "$f" ] || { echo null; return 0; }
  jq -c --arg p "$3" "$2" "$f" 2>/dev/null || echo null
}

x_brief_main() {
  local usage='Usage: deploys brief <project> [--offline] [--json]' p="" offline=0 j card memo prom parked state repo="" commits='[]' prs='[]' deploys='[]' unread="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --offline) offline=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"; safe_name "$p"
  card="$(brief_read cards.json '.[$p]' "$p")"
  memo="$(brief_read memos.json '.[$p].text' "$p")"
  prom="$(brief_read promises.json '[.[] | select(.project == $p) | {due, text}]' "$p")"
  parked="$(brief_read parked.json '[.[] | select(.project == $p) | {sha, reason}]' "$p")"
  state="$("$SELF" state "$p" show </dev/null 2>/dev/null)" || state=""
  j="$(journal_all_file)"
  [ ! -s "$j" ] || deploys="$(jq -Rnc --arg p "$p" '[inputs | fromjson? | objects | select(.name == $p) | {at, result, detail: (.detail // "" | tostring | .[0:120])}] | .[-5:] | reverse' "$j")" || deploys='[]'
  if [ "$offline" = 0 ]; then
    if ! repo="$(all_json | jq -r --arg p "$p" '[.[] | select(.name == $p) | .repo // empty][0] // empty')"; then
      [ -n "$repo" ] || x_partial   # its repository may be on the platform that was not read
    fi
    if [ -n "$repo" ]; then
      # A read that failed is said (notRead), so that it does not look like "none".
      commits="$(gh api "repos/$repo/commits?per_page=5" --jq '[.[] | {sha: .sha[0:7], at: .commit.committer.date, title: (.commit.message | split("\n")[0])}]' </dev/null 2>/dev/null)" \
        || { commits='[]'; unread="last commits"; }
      prs="$(gh pr list -R "$repo" --limit 20 --json number,title </dev/null 2>/dev/null)" || { prs='[]'; unread="${unread:+$unread, }open pull requests"; }
      [ -z "$unread" ] || x_partial
    fi
  fi
  out="$(jq -nc --arg p "$p" --argjson card "$card" --argjson memo "$memo" --argjson prom "$prom" --argjson parked "$parked" --arg state "$state" \
    --argjson deploys "$deploys" --argjson commits "$commits" --argjson prs "$prs" --arg repo "$repo" --arg unread "$unread" \
    '{project: $p, notRead: ($unread | if . == "" then [] else split(", ") end),repo: (if $repo == "" then null else $repo end), card: $card, memo: $memo, promises: ($prom // []), parked: ($parked // []),
      deploys: $deploys, commits: $commits, pulls: $prs, state: $state}')" || die "The notes of $p could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'def clean: tostring | gsub("[\\x00-\\x08\\x0b-\\x1f\\x7f]"; " ");
    def part($title; $lines): if ($lines | length) == 0 then empty else "", $title, ($lines[] | "  " + clean) end;
    "# \(.project)\(if .card.purpose then ": " + (.card.purpose | clean) else "" end)",
    (if (.notRead | length) > 0 then "", "Not read from GitHub: \(.notRead | join(", ")). They are missing below." else empty end),
    part("Watch out";[(.memo // empty), (.parked[] | "parked \(.sha[0:7]) \(.reason)")]),
    part("Open"; [(.promises[] | "promised for \(.due): \(.text)"), (.card.todo // [] | .[]), (.pulls[] | "PR #\(.number) \(.title)")]),
    part("Last commits"; [.commits[] | "\(.at[0:10]) \(.sha) \(.title)"]),
    part("Last in the journal"; [.deploys[] | "\(.at[0:10]) \(.result) \(.detail)"]),
    part("State file"; (.state | split("\n") | map(select(. != "")) | .[0:40]))' <<<"$out"
}
