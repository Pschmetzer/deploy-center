# shellcheck shell=bash
# lib/x-prsusage.sh — what the Claude conflict fixes of `deploys prs` used, per repo. sc_claude (deploys) hands its
# answer to prs_usage_record; only a run for a pull request (PRS_USAGE_REPO set) is noted.
# x-command: prs-usage | Claude runs and tokens of the conflict fixes per repo, last 7 days | deploys prs-usage [--days 7] [--json]

prs_usage_file() { echo "$CONFIG_DIR/prs-usage.jsonl"; }

# stdin: the JSON answer of `claude -p`. Kept: time, repo, tokens and the cost the CLI names; no text.
prs_usage_record() {
  local repo="${PRS_USAGE_REPO:-}" line
  if [ -z "$repo" ]; then cat >/dev/null; return 0; fi
  line="$(jq -c --arg r "$repo" --argjson at "$(date +%s)" '{at: $at, repo: $r,
    inTokens: ((.usage.input_tokens // 0) + (.usage.cache_creation_input_tokens // 0) + (.usage.cache_read_input_tokens // 0)),
    outTokens: (.usage.output_tokens // 0), usd: (.total_cost_usd // null)}' 2>/dev/null)" || return 0
  # A write that fails (full disk) must not end the conflict fix that called it: its answer comes after this.
  [ -z "$line" ] || { printf '%s\n' "$line" >> "$(prs_usage_file)"; } 2>/dev/null || true
  return 0
}

x_prs_usage_main() {
  local days=7 out f
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes a number of days, 1 to 999"; days="$2"; shift ;;
      --json) json=1 ;;
      *) die_usage "Usage: deploys prs-usage [--days 7] [--json]" ;;
    esac
    shift
  done
  f="$(prs_usage_file)"
  out="$( { cat "$f" 2>/dev/null || true; } | jq -Rsc --argjson since "$(( $(date +%s) - days * 86400 ))" --argjson d "$days" '
    [split("\n")[] | fromjson? | objects | select((.at // 0) >= $since)] | {days: $d, repos: ([group_by(.repo)[] |
      {repo: .[0].repo, runs: length, inTokens: (map(.inTokens // 0) | add), outTokens: (map(.outTokens // 0) | add),
       usd: ([.[].usd | numbers] | if length == 0 then null else add end)}] | sort_by(-(.inTokens + .outTokens)))}')"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  if [ "$(jq '.repos | length' <<<"$out")" = 0 ]; then echo "No conflict fix by Claude in the last $days day$([ "$days" = 1 ] || echo s)."; return 0; fi
  jq -r '.repos[] | [.repo, "\(.runs)", "\(.inTokens)", "\(.outTokens)"] | @tsv' <<<"$out" | (printf 'REPO\tRUNS\tTOKENS IN\tTOKENS OUT\n'; cat) | table
}
