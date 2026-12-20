# shellcheck shell=bash
# lib/x-claude-usage.sh — `deploys claude-usage`: the tokens the Claude Code sessions on this Mac used, per session,
# project, model and day, read from their transcripts. Read only: it never changes, ends or archives a session.
#
# Source: ~/.claude/projects/<folder>/<session>.jsonl (DEPLOYS_CLAUDE_PROJECTS), subagent transcripts below it too. Each
# assistant line carries message.model and message.usage (input_tokens, output_tokens, cache_creation_input_tokens,
# cache_read_input_tokens). One answer is written as several lines with the same message id: it is counted once (its
# last line). Only the numbers are read, never a message text.
#
# The cost is an estimate at API list prices (USD per million tokens). A Claude subscription does not bill per token,
# so it is a measure of weight, not a bill. Prices: the table below, or <config>/claude-prices.json
# ({"claude-opus-5-5":{"in":4,"out":20,"cacheWrite":5,"cacheRead":0.2}}): the longest key that starts the model id wins.
# Tests: DEPLOYS_CLAUDE_PROJECTS points at made-up transcripts; DEPLOYS_CLAUDE_USAGE_NOW fixes the clock (epoch seconds).
# Bash 3.2.
# x-command: claude-usage | tokens and estimated cost of the Claude Code sessions per session, project, model and day | deploys claude-usage [--today|--days 7] [--project p] [--session id] [--top 10] [--json]

cu_projects() { echo "${DEPLOYS_CLAUDE_PROJECTS:-$HOME/.claude/projects}"; }
cu_now() { if [ -n "${DEPLOYS_CLAUDE_USAGE_NOW:-}" ]; then echo "$DEPLOYS_CLAUDE_USAGE_NOW"; else date +%s; fi; }

# List prices in USD per million tokens. A model the table does not know falls back to its family (opus, sonnet,
# haiku, fable); anything else stays unpriced (usd null).
CU_PRICES='{
  "claude-fable-5-2":{"in":8,"out":40,"cacheWrite":10,"cacheRead":0.2},
  "claude-fable":{"in":10,"out":50,"cacheWrite":12.5,"cacheRead":1},
  "claude-opus-5-5":{"in":4,"out":20,"cacheWrite":5,"cacheRead":0.2},
  "claude-opus":{"in":5,"out":25,"cacheWrite":6.25,"cacheRead":0.5},
  "claude-sonnet-5-5":{"in":2,"out":10,"cacheWrite":2.5,"cacheRead":0.1},
  "claude-sonnet-5":{"in":2,"out":10,"cacheWrite":2.5,"cacheRead":0.2},
  "claude-sonnet":{"in":3,"out":15,"cacheWrite":3.75,"cacheRead":0.3},
  "claude-haiku-5-5":{"in":0.1,"out":0.5,"cacheWrite":0.125,"cacheRead":0.01},
  "claude-haiku":{"in":1,"out":5,"cacheWrite":1.25,"cacheRead":0.1}
}'

# The price table: the built-in one with <config>/claude-prices.json on top (an unreadable file is left out).
cu_prices() {
  local f="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/claude-prices.json" own='{}'
  [ ! -f "$f" ] || own="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || own='{}'
  [ -n "$own" ] || own='{}'
  jq -nc --argjson a "$CU_PRICES" --argjson b "$own" '$a + $b'
}

# The model family of an id, for the rules of other commands: opus, sonnet, haiku, fable or other.
cu_family() {
  case "$1" in *opus*) echo opus ;; *sonnet*) echo sonnet ;; *haiku*) echo haiku ;; *fable*|*mythos*) echo fable ;; *) echo other ;; esac
}

# cu_since <days>: local midnight <days - 1> days back, in epoch seconds (1 = since midnight today).
cu_since() {
  # The calendar day first, then the offset in force at that midnight: a clock change in between does not shift it.
  jq -n --argjson n "$(cu_now)" --argjson d "${1:-1}" 'def off: (localtime | mktime) - .;
    (($n | strflocaltime("%Y-%m-%dT00:00:00Z") | fromdateiso8601) - (($d - 1) * 86400)) as $u | $u - (($u - ($u | off)) | off)'
}

# cu_records <days> [<until epoch>]: one compact line per answer of the last <days> days (1 = since local midnight),
# before <until> when given: {s: session, p: project, m: model, t: epoch, d: local day, i, o, cw, cr: tokens}.
# Transcripts older than that are not opened.
cu_records() {
  local root days="${1:-7}" until="${2:-0}" since
  root="$(cu_projects)"; [ -d "$root" ] || return 0
  since="$(cu_since "$days")" || return 0
  # mtime filter: a file last written before the window holds nothing for it (one extra day for the time zone).
  find "$root" -name '*.jsonl' -type f -mtime "-$((days + 1))" -print0 2>/dev/null \
    | xargs -0 grep -h '"output_tokens"' 2>/dev/null \
    | jq -Rc --argjson since "$since" --argjson until "$until" '
        fromjson? | objects | select(.type == "assistant") | .message as $m | select(($m.usage | type) == "object")
        | select(($m.model // "") != "<synthetic>")
        | ((.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null)) as $t
        | select($t != null and $t >= $since and ($until == 0 or $t < $until))
        | {k: (($m.id // .uuid // "") + "/" + (.requestId // "")), s: (.sessionId // ""),
           p: ((.cwd // "") | sub("/+$"; "") | split("/") | last // ""), m: ($m.model // "unknown"), t: $t,
           d: ($t | strflocaltime("%Y-%m-%d")),
           i: ($m.usage.input_tokens // 0), o: ($m.usage.output_tokens // 0),
           cw: ($m.usage.cache_creation_input_tokens // 0), cr: ($m.usage.cache_read_input_tokens // 0)}' 2>/dev/null
}

# cu_report <days> <top> <project> <session>: the JSON of `claude-usage --json`, from cu_records on stdin.
cu_report() {
  jq -sc --argjson days "$1" --argjson top "$2" --arg proj "$3" --arg sess "$4" --argjson prices "$(cu_prices)" '
    def price($m): ([$prices | keys[] | select(. as $k | $m | startswith($k))] | sort_by(-length) | .[0]) as $k
      | if $k == null then null else $prices[$k] end;
    def cost: price(.m) as $p | if $p == null then null
      else ((.i * ($p.in // 0)) + (.o * ($p.out // 0)) + (.cw * ($p.cacheWrite // 0)) + (.cr * ($p.cacheRead // 0))) / 1000000 end;
    def r2: if . == null then null else (. * 100 | round) / 100 end;
    def sum: {in: (map(.i) | add // 0), out: (map(.o) | add // 0), cacheWrite: (map(.cw) | add // 0), cacheRead: (map(.cr) | add // 0)}
      | . + {tokens: (.in + .out + .cacheWrite + .cacheRead)};
    def usd: ([.[].usd | numbers] | if length == 0 then null else add | r2 end);
    # One answer once: its last line holds the final output_tokens.
    (group_by(.k) | map(last) | map(. + {usd: cost})
      | map(select(($proj == "" or .p == $proj) and ($sess == "" or (.s | startswith($sess)))))) as $r
    | {days: $days, from: (($r | map(.d) | min) // null), to: (($r | map(.d) | max) // null),
       priced: ($r | all(.usd != null)), answers: ($r | length),
       total: (($r | sum) + {usd: ($r | usd)}),
       byDay: [$r | group_by(.d)[] | {day: .[0].d} + sum + {usd: usd}],
       byModel: ([$r | group_by(.m)[] | {model: .[0].m, answers: length} + sum + {usd: usd}] | sort_by(-.tokens)),
       byProject: ([$r | group_by(.p)[] | {project: .[0].p, sessions: (map(.s) | unique | length)} + sum + {usd: usd}] | sort_by(-(.usd // 0), -.tokens)),
       sessions: ([$r | group_by(.s)[] | sort_by(.t) | {session: .[0].s, project: (map(.p) | map(select(. != "")) | last // ""),
                   models: (map(.m) | unique), model: (group_by(.m) | max_by(length) | .[0].m), answers: length,
                   first: (.[0].t | todate), last: (.[-1].t | todate)} + sum + {usd: usd}]
                  | sort_by(-(.usd // 0), -.tokens) | .[:$top])}'
}

# 1234567 -> 1.2M, 45600 -> 45.6k.
cu_short() { awk -v n="${1:-0}" 'BEGIN { if (n >= 1e9) printf "%.1fG", n/1e9; else if (n >= 1e6) printf "%.1fM", n/1e6; else if (n >= 1e3) printf "%.1fk", n/1e3; else printf "%d", n }'; }

x_claude_usage_main() {
  local days=7 top=10 project="" session="" j=0 out
  [ "${json:-0}" = 1 ] && j=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --today) days=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes a number of days, 1 to 999"; days="$2"; shift ;;
      --top) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--top takes a number, 1 to 999"; top="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a folder name"; project="$2"; shift ;;
      --session) [[ "${2:-}" =~ ^[A-Za-z0-9-]{4,}$ ]] || die_usage "--session takes a session id (or its start)"; session="$2"; shift ;;
      --json) j=1 ;;
      -h|--help) echo "Usage: deploys claude-usage [--today|--days 7] [--project p] [--session id] [--top 10] [--json]"; return 0 ;;
      *) die_usage "Usage: deploys claude-usage [--today|--days 7] [--project p] [--session id] [--top 10] [--json]" ;;
    esac
    shift
  done
  out="$(cu_records "$days" | cu_report "$days" "$top" "$project" "$session")" || die "Could not read the Claude Code transcripts."
  if [ "$j" = 1 ]; then echo "$out"; return 0; fi
  local when="the last $days days"; [ "$days" = 1 ] && when="today"
  if [ "$(jq '.answers' <<<"$out")" = 0 ]; then echo "No Claude Code use $when (transcripts in $(cu_projects))."; return 0; fi
  local t usd
  t="$(jq -r '.total.tokens' <<<"$out")"; usd="$(jq -r '.total.usd // empty' <<<"$out")"
  echo "Claude Code $when: $(cu_short "$t") tokens$([ -z "$usd" ] || printf ' · about $%s at API list prices' "$usd")"
  jq -r '.total | "  in \(.in) · out \(.out) · cache write \(.cacheWrite) · cache read \(.cacheRead)"' <<<"$out"
  echo
  { printf 'MODEL\tANSWERS\tTOKENS\tUSD\n'
    jq -r '.byModel[] | [.model, "\(.answers)", "\(.tokens)", (.usd // "-" | tostring)] | @tsv' <<<"$out"; } | table
  echo
  { printf 'PROJECT\tSESSIONS\tTOKENS\tUSD\n'
    jq -r '.byProject[] | [(if .project == "" then "-" else .project end), "\(.sessions)", "\(.tokens)", (.usd // "-" | tostring)] | @tsv' <<<"$out"; } | table
  [ "$days" = 1 ] || { echo; { printf 'DAY\tTOKENS\tUSD\n'; jq -r '.byDay[] | [.day, "\(.tokens)", (.usd // "-" | tostring)] | @tsv' <<<"$out"; } | table; }
  echo
  { printf 'SESSION\tPROJECT\tMODEL\tTOKENS\tUSD\tLAST\n'
    jq -r '.sessions[] | [.session[:8], (if .project == "" then "-" else .project end), .model, "\(.tokens)", (.usd // "-" | tostring), .last] | @tsv' <<<"$out"; } | table
  jq -e '.priced' <<<"$out" >/dev/null || echo "A model without a known price shows '-': add it to ${CONFIG_DIR:-$HOME/.config/deploys}/claude-prices.json."
}
