# shellcheck shell=bash
# lib/x-line-cost.sh — `deploys line-cost`: tokens of a session against the lines it got merged.
#
#   deploys line-cost [--days 14] [--top 10] [--json]
#
# Tokens: input, output and cache writes. Lines: added and deleted of the session's merged pull requests (`gh pr view`,
# 40 pull requests at most). "Empty" are sessions with many tokens and no merged pull request. Reads only. Sourced by
# deploys; uses tx_files, tx_mask, TX_DEFS, session_budget_file (lib/x-recall.sh, x-session-budget.sh), die, die_usage, json.
# x-command: line-cost | tokens per merged line of each session, and the expensive ones with nothing merged | deploys line-cost [--days 14] [--top 10] [--json]

x_line_cost_main() {
  local usage="Usage: deploys line-cost [--days 14] [--top 10] [--json]" days=14 top=10 f list="" out url r prs='{}' n=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; top="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "line-cost asks GitHub for the lines: install gh and sign in"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    r="$(session_budget_file "$f" 2>/dev/null || true)"
    [ -n "$r" ] || continue
    list+="$(jq -c --argjson p "$(jq -Rnc '[inputs | fromjson? | select(.type == "pr-link") | .prUrl] | unique' "$f" 2>/dev/null || echo '[]')" '. + {prs: $p}' <<<"$r")"$'\n'
  done <<<"$(tx_files "$days")"
  # the dearest sessions first, so the limit of 40 cuts the small ones
  while IFS= read -r url; do
    [[ "$url" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/pull/[0-9]+$ ]] || continue
    [ "$n" -lt 40 ] || break
    n=$((n + 1))
    r="$(gh pr view "$url" --json state,additions,deletions </dev/null 2>/dev/null)" || continue
    prs="$(jq -c --arg u "$url" --argjson r "$r" '.[$u] = $r' <<<"$prs")"
  done < <(printf '%s' "$list" | jq -rs 'sort_by(-.tokens) | [.[].prs[]] | reduce .[] as $u ([]; if index([$u]) then . else . + [$u] end) | .[]')
  out="$(printf '%s' "$list" | jq -sc --argjson prs "$prs" --argjson top "$top" '
    map(([.prs[] | $prs[.] // null]) as $r
      | . + {unknown: ($r | any(. == null)), lines: ([$r[] | select(.state? == "MERGED") | .additions + .deletions] | add // 0), prs: (.prs | length)}
      | .tokensPerLine = (if .lines > 0 then (.tokens / .lines | floor) else null end))
    | {tokens: (map(.tokens) | add // 0), lines: (map(.lines) | add // 0),
       merged: (map(select(.lines > 0)) | sort_by(-.tokensPerLine)[:$top]),
       empty: (map(select(.lines == 0 and (.unknown | not) and .tokens > 0)) | sort_by(-.tokens)[:$top])}' | tx_mask)" || die "Could not build the list"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '"\(.tokens) tokens, \(.lines) merged line(s) in the sessions of this time.",
      (if .merged != [] then "Most tokens per merged line:", (.merged[] | "  \(.tokensPerLine)/line  \(.lines) lines  \(.project)  \(.title)") else empty end),
      (if .empty != [] then "Nothing merged:", (.empty[] | "  \(.tokens)  \(.project)  \(.title)") else empty end)' <<<"$out"
  fi
}
