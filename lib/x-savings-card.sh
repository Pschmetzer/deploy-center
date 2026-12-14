# shellcheck shell=bash
# lib/x-savings-card.sh — `deploys savings-card`: the total of `deploys ledger` (builds skipped and money saved since
# auto-deploy was turned off) as a small card to share: Markdown for a post, or an SVG image (IDEEN-3 #73). Only totals:
# no project name, no team, no repository is on it.
#
#   deploys savings-card [--svg] [--out <file>]
#
# The numbers are the estimate `deploys ledger --json` gives (it reads GitHub and the platforms); nothing is posted.
# Sourced by deploys; uses SELF, die, die_usage.
# x-command: savings-card | the builds skipped and money saved since auto-deploy is off as a shareable card (Markdown or --svg), totals only | deploys savings-card [--svg] [--out <file>]

# savings_card_from <ledger json> <md|svg>: the card. The SVG is the one of `deploys ledger --card` (sv_card in
# lib/savings.sh, 1200×630): one card, not two drawn apart.
savings_card_from() {
  if [ "$2" = svg ]; then load_savings; sv_card <<<"$1"; return; fi
  jq -r '
    (.total // {}) as $t
    | ($t.skipped // 0) as $sk
    | (if ($t.usd // null) == null then null else ($t.usd | tostring | if test("\\.[0-9]$") then . + "0" else . end) end) as $usd
    | (((($t.vercelMinutes // 0) + ($t.renderMinutes // 0)) | round)) as $min
    | ("since " + (.since // "auto-deploy was turned off")) as $since
    | "**\($sk) build\(if $sk == 1 then "" else "s" end) skipped** \($since)\(if $usd then ", about **$\($usd)** saved" else "" end)\(if $min > 0 then " (\($min) build minutes)" else "" end).",
      "",
      "_Auto-deploy off, deploys by hand with Deploy Center. An estimate (deploys ledger)._"' <<<"$1"
}

x_savings_card_main() {
  local kind=md out="" l
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --svg) kind=svg ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;;
      *) die_usage "Usage: deploys savings-card [--svg] [--out <file>]" ;;
    esac
    shift
  done
  l="$("$SELF" ledger --json 2>/dev/null)" || true
  jq -e 'type == "object" and (.total | type) == "object"' <<<"${l:-x}" >/dev/null 2>&1 || die "deploys ledger gave no totals (see deploys ledger)"
  if [ -n "$out" ]; then savings_card_from "$l" "$kind" > "$out" || die "Could not write $out"; echo "Written to $out." >&2
  else savings_card_from "$l" "$kind"; fi
}
