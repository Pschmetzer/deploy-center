# shellcheck shell=bash
# lib/x-transcript-secrets.sh — `deploys transcript-secrets`: keys that were printed into a session.
#
#   deploys transcript-secrets [--days 14] [--json]
#
# Looks for keys with a known shape in the transcripts (commands, their output, messages). Says which kind, how many
# different ones and in which session, never a value. Exit 1 when one is found. Reads only. Sourced by deploys; uses
# tx_files, TX_DEFS (lib/x-recall.sh), die, die_usage, json.
# x-command: transcript-secrets | keys printed into a Claude Code session, to rotate (never shows one) | deploys transcript-secrets [--days 14] [--json]

transcript_secrets_file() {
  jq -Rnc --arg s "$(basename "$1" .jsonl)" "$TX_DEFS"'
    [["Anthropic/OpenAI key", "\\bsk-(ant-|proj-)[A-Za-z0-9_-]{20,}"],
     ["Stripe live key", "\\b(sk|rk)_live_[A-Za-z0-9]{16,}"],
     ["GitHub token", "\\b(gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,})"],
     ["GitLab token", "\\bglpat-[A-Za-z0-9_-]{20,}"],
     ["Slack token", "\\bxox[abprs]-[0-9]{8,}-[A-Za-z0-9-]{10,}"],
     ["AWS access key", "\\bAKIA[A-Z0-9]{16}\\b"],
     ["Google API key", "\\bAIza[A-Za-z0-9_-]{35}"],
     ["npm token", "\\bnpm_[A-Za-z0-9]{36}"],
     ["Render key", "\\brnd_[A-Za-z0-9]{24,}"],
     ["Vercel token", "\\b(vcp|vck)_[A-Za-z0-9_-]{24,}"],
     ["webhook secret", "\\bwhsec_[A-Za-z0-9]{24,}"],
     ["private key", "-----BEGIN [A-Z ]*PRIVATE KEY-----[\\\\nr\\s]+[A-Za-z0-9+/]{20,}"],
     ["database password", "postgres(ql)?://[^/\\s:@\"*]+:[^@\\s\"*<>$\\[\\]{}]{8,}@[A-Za-z0-9.-]+\\.[a-z]{2,}"]] as $kinds
    | [inputs | fromjson? | objects] as $l
    | [$l[] | .message.content? | if type == "string" then . else (.[]? | (.text?, (.input? | .. | strings), (.content? | if type == "string" then . else (.[]? | .text?) end))) end | strings] as $t
    | [$kinds[] as $k | [$t[] | match($k[1]; "g").string] | unique | length | select(. > 0) | {kind: $k[0], count: .}] as $f
    | select($f != [])
    | {session: $s, project: ([$l[] | .cwd // empty] | last | project), at: ([$l[] | epoch // empty] | max // 0), found: $f}' "$1"
}

x_transcript_secrets_main() {
  local usage="Usage: deploys transcript-secrets [--days 14] [--json]" days=14 f list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    list+="$(transcript_secrets_file "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$list" | jq -sc '{sessions: (sort_by(-.at) | map(.at |= (if . > 0 then strftime("%Y-%m-%d") else null end)))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.sessions | length) == 0 then "No key with a known shape in the sessions of this time."
      else (.sessions[] | "\(.at // "?")  \(.project)  \(.session): \([.found[] | "\(.count) \(.kind)"] | join(", "))"),
        "Rotate these at their service: what a session saw is stored in its transcript. Test values from fixtures can be ignored." end' <<<"$out"
  fi
  [ "$(jq '.sessions | length' <<<"$out")" = 0 ]
}
