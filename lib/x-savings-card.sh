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

# savings_card_from <ledger json> <md|svg>: the card.
savings_card_from() {
  jq -r --arg kind "$2" '
    (.total // {}) as $t
    | ($t.skipped // 0) as $sk
    | (if ($t.usd // null) == null then null else ($t.usd | tostring | if test("\\.[0-9]$") then . + "0" else . end) end) as $usd
    | (((($t.vercelMinutes // 0) + ($t.renderMinutes // 0)) | round)) as $min
    | ("since " + (.since // "auto-deploy was turned off")) as $since
    | if $kind == "svg" then
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"480\" height=\"200\" viewBox=\"0 0 480 200\" role=\"img\" aria-label=\"\($sk) builds skipped\(if $usd then ", about $\($usd) saved" else "" end) \($since)\">",
        "  <rect width=\"480\" height=\"200\" rx=\"16\" fill=\"#0f172a\"/>",
        "  <text x=\"32\" y=\"52\" font-family=\"-apple-system, Segoe UI, sans-serif\" font-size=\"18\" fill=\"#94a3b8\">Deploy Center, \($since)</text>",
        "  <text x=\"32\" y=\"110\" font-family=\"-apple-system, Segoe UI, sans-serif\" font-size=\"44\" font-weight=\"700\" fill=\"#f8fafc\">\($sk) builds skipped</text>",
        "  <text x=\"32\" y=\"156\" font-family=\"-apple-system, Segoe UI, sans-serif\" font-size=\"22\" fill=\"#4ade80\">\(if $usd then "about $\($usd) saved" else "money saved: not known yet" end)\(if $min > 0 then " · \($min) build minutes" else "" end)</text>",
        "</svg>"
      else
        "**\($sk) builds skipped** \($since)\(if $usd then ", about **$\($usd)** saved" else "" end)\(if $min > 0 then " (\($min) build minutes)" else "" end).",
        "",
        "_Auto-deploy off, deploys by hand with Deploy Center. An estimate (deploys ledger)._"
      end' <<<"$1"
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
