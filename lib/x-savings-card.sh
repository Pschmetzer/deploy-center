# shellcheck shell=bash
# lib/x-savings-card.sh — `deploys savings-card`: the total of `deploys ledger` (builds skipped and money saved since
# auto-deploy was turned off) as a small card to share: Markdown for a post, or an SVG image (IDEEN-3 #73). Only totals:
# no project name, no team, no repository is on it.
#
#   deploys savings-card [--last-month] [--svg] [--out <file>]
#
# --last-month is the card right after setting up, when nothing was turned off yet: how many builds of the last 30 days
# would not have had to run with one deploy a day, from `deploys simulate`. Only projects that still build on every push.
# The numbers are the estimate `deploys ledger --json` gives (it reads GitHub and the platforms); nothing is posted.
# Sourced by deploys; uses SELF, die, die_usage.
# x-command: savings-card | the builds skipped and money saved since auto-deploy is off (or --last-month: the builds that need not have run) as a shareable card (Markdown or --svg), totals only | deploys savings-card [--last-month] [--svg] [--out <file>]

# savings_first_from <simulate json> <md|svg>: the card of --last-month. Totals of the projects with auto-deploy on; a
# dollar figure only when every such project with pushes has a price (a partial sum would understate it in silence).
savings_first_from() {
  jq -r --arg kind "$2" '
    [.projects[] | select(.auto == true)] as $rows
    | ([$rows[].savingMonth.builds | numbers] | add // 0 | round) as $n
    | (if all($rows[] | select(.pushes > 0); .savingMonth.usd != null) then ([$rows[].savingMonth.usd | numbers] | add // 0) * 100 | round / 100 else 0 end) as $usd
    | (if $usd > 0 then "about $\($usd | tostring | if test("\\.[0-9]$") then . + "0" else . end)" else "" end) as $money
    | "\($n) build\(if $n == 1 then "" else "s" end)" as $builds
    | "An estimate by Deploy Center from the last 30 days: one deploy a day instead of one per push." as $note
    | if $kind == "svg" then
        "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1200\" height=\"630\" viewBox=\"0 0 1200 630\" role=\"img\" aria-label=\"Last month, \($builds) would not have had to run\">",
        "<rect width=\"1200\" height=\"630\" fill=\"#0f172a\"/>",
        "<g font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\">",
        "<text x=\"80\" y=\"150\" font-size=\"44\" fill=\"#94a3b8\">Last month</text>",
        "<text x=\"80\" y=\"300\" font-size=\"128\" font-weight=\"700\" fill=\"#f8fafc\">\($builds)</text>",
        "<text x=\"80\" y=\"390\" font-size=\"52\" fill=\"#e2e8f0\">would not have had to run</text>",
        (if $money != "" then "<text x=\"80\" y=\"465\" font-size=\"40\" fill=\"#94a3b8\">\($money)</text>" else empty end),
        "<text x=\"80\" y=\"560\" font-size=\"28\" fill=\"#64748b\">\($note)</text>",
        "</g></svg>"
      else
        "**Last month, \($builds) would not have had to run**\(if $money != "" then ", \($money)" else "" end).", "", "_\($note)_"
      end' <<<"$1"
}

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
  local kind=md out="" l month=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --svg) kind=svg ;;
      --last-month) month=1 ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;;
      *) die_usage "Usage: deploys savings-card [--last-month] [--svg] [--out <file>]" ;;
    esac
    shift
  done
  local from=savings_card_from
  if [ -n "$month" ]; then
    from=savings_first_from
    l="$("$SELF" simulate --days 30 --json 2>/dev/null)" || true
    jq -e 'type == "object" and (.projects | type) == "array"' <<<"${l:-x}" >/dev/null 2>&1 || die "deploys simulate gave no projects (see deploys simulate)"
  else
    l="$("$SELF" ledger --json 2>/dev/null)" || true
    jq -e 'type == "object" and (.total | type) == "object"' <<<"${l:-x}" >/dev/null 2>&1 || die "deploys ledger gave no totals (see deploys ledger)"
  fi
  if [ -n "$out" ]; then "$from" "$l" "$kind" > "$out" || die "Could not write $out"; echo "Written to $out." >&2
  else "$from" "$l" "$kind"; fi
}
