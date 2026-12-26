# shellcheck shell=bash
# lib/x-currency.sh — `deploys currency`: dollar amounts in your own currency at the European Central Bank's daily rate.
#
#   deploys currency set EUR          the currency to use (any the ECB lists); `set USD` or `off` ends it
#   deploys currency [--json]         the rate, with its day
#   deploys currency 12.50            that many dollars in it
#   deploys currency costs [days]     Vercel's charges per project (deploys costs, default 7) in both
#
# With a currency set, the cost commands (currency_wanted) add the converted amounts behind each line with a $ amount, for a
# person only (on a terminal): pipes, --json, --csv, --md and --html stay as they are, in dollars.
#
# The rate is the ECB's reference rate of the last working day (eurofxref-daily.xml, no login). It is for orientation: your bank
# or card charges its own. It is kept in currency.json for a day; when the ECB cannot be reached the kept one is used and its day
# is shown. Nothing about you is sent. Sourced by deploys; uses CONFIG_DIR, SELF, atomic_write, table, die, die_usage, json.
# x-command: currency | dollar amounts in your currency at the ECB's daily rate, the day of the rate shown | deploys currency [--json] | set <code>|off | <usd> | costs [days] [--json]

currency_file() { echo "$CONFIG_DIR/currency.json"; }

# currency_rate_from <code>: stdin is the ECB's XML; {code, rate, day}, rate: one dollar in that currency. Fails without it.
currency_rate_from() {
  local xml day usd x; xml="$(tr '\n' ' ' | tr '"' "'")"
  day="$(grep -oE "time='[0-9]{4}-[0-9]{2}-[0-9]{2}'" <<<"$xml" | head -n 1 | cut -d"'" -f2)"
  usd="$(grep -oE "currency='USD' +rate='[0-9.]+'" <<<"$xml" | head -n 1 | cut -d"'" -f4)"
  if [ "$1" = EUR ]; then x=1; else x="$(grep -oE "currency='$1' +rate='[0-9.]+'" <<<"$xml" | head -n 1 | cut -d"'" -f4)"; fi
  [ -n "$day" ] && [ -n "$usd" ] && [ -n "$x" ] || return 1
  jq -nc --arg c "$1" --arg d "$day" --argjson u "$usd" --argjson x "$x" 'if $u > 0 then {code:$c, rate:(($x / $u * 1000000 | round) / 1000000), day:$d} else error("no rate") end' 2>/dev/null
}

# currency_now [<code>]: the rate JSON of the chosen currency, fetched when older than a day; nothing when none is set.
currency_now() {
  local f code new="" old=null; f="$(currency_file)"
  [ ! -s "$f" ] || old="$(jq -c 'if type == "object" and (.code | type) == "string" and (.rate | type) == "number" then . else null end' "$f" 2>/dev/null || echo null)"
  code="${1:-$(jq -r '.code // empty' <<<"$old")}"
  [ -n "$code" ] || return 0
  if jq -e --arg c "$code" '. != null and .code == $c and (.fetched // 0) > now - 86400' <<<"$old" >/dev/null; then echo "$old"; return 0; fi
  new="$(curl -fsS --max-time 15 https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml 2>/dev/null </dev/null | currency_rate_from "$code")" || new=""
  if [ -n "$new" ]; then
    new="$(jq -c '. + {fetched:(now | floor)}' <<<"$new")"; atomic_write "$f" <<<"$new" || die "Could not write $f"
    echo "$new"
  elif jq -e --arg c "$code" '. != null and .code == $c' <<<"$old" >/dev/null; then echo "$old"
  else return 1; fi
}

# currency_wanted <command words...>: a currency is set, the command prints money and a person reads it.
currency_wanted() {
  [ -z "${DEPLOYS_FX:-}" ] && [ "${json:-0}" = 0 ] && [ -z "${PLAIN_OUT:-}" ] || return 1
  case "${1:-}" in costs|budget|forecast|digest|morning|plan|ledger|saved|report|team-budget|project-budget|cost-centers|cost-per-pr|fail-cost|branch-cost|preview-cost|render-cost|rhythm|build-machines) ;; *) return 1 ;; esac
  case " $* " in *" --csv "*|*" --md "*|*" --markdown "*|*" --html "*) return 1 ;; esac
  [ -s "$(currency_file)" ] && { [ -n "${PAGED:-}" ] || page_tty; }
}

# currency_suffix <rate JSON>: stdin is a command's text; each line with $ amounts gets them converted at its end (so no
# column moves), then the rate with its day. Unchanged when the text says its amounts are not dollars (deploys costs).
currency_suffix() {
  local code rate day
  IFS=$'\t' read -r code rate day < <(jq -r '[.code, .rate, .day] | @tsv' <<<"$1")
  LC_ALL=C awk -v code="$code" -v rate="$rate" -v day="$day" '
    { line[NR] = $0 } /the \$ stands for that/ { other = 1 }
    END {
      for (i = 1; i <= NR; i++) {
        rest = line[i]; add = ""
        while (!other && match(rest, /\$[0-9]+(\.[0-9]+)?/)) {
          add = add (add == "" ? "" : ", ") sprintf("%.2f %s", substr(rest, RSTART + 1, RLENGTH - 1) * rate, code)
          rest = substr(rest, RSTART + RLENGTH); n++
        }
        print line[i] (add == "" ? "" : "  (≈ " add ")")
      }
      if (n) printf "≈ at $1 = %s %s (ECB, %s); your bank may use another rate.\n", rate, code, day
    }'
}

# currency_run <command words...>: the command again, its text through currency_suffix; its own exit status. Without a
# rate (the ECB cannot be reached and none is kept) the command runs as it is.
currency_run() {
  local r color=() rc=0
  r="$(currency_now)" || r=""
  [ -n "$r" ] || { DEPLOYS_FX=1 DEPLOYS_PAGED="${PAGED:-}" "$SELF" "$@"; return; }
  [ -z "${RED:-}" ] || color=(--color=always)
  DEPLOYS_FX=1 DEPLOYS_PAGED=1 "$SELF" "$@" ${color[@]+"${color[@]}"} | currency_suffix "$r" && rc="${PIPESTATUS[0]}" || rc="${PIPESTATUS[0]}"
  return "$rc"
}

x_currency_main() {
  local usage="Usage: deploys currency [--json] | set <code>|off | <usd> | costs [days] [--json]" r c days
  case "${1:-}" in
    -*) die_usage "$usage" ;;
    set|off)
      c="${2:-off}"; [ "$1" = set ] && [ "$#" = 2 ] || { [ "$1" = off ] && [ "$#" = 1 ]; } || die_usage "$usage"
      c="$(tr '[:lower:]' '[:upper:]' <<<"$c")"
      case "$c" in OFF|USD) rm -f "$(currency_file)"; echo "Amounts stay in dollars."; return 0 ;; [A-Z][A-Z][A-Z]) ;; *) die_usage "The currency is a code of three letters: EUR, CHF, GBP" ;; esac
      r="$(currency_now "$c")" || die "No rate for $c: the ECB does not list it or could not be reached. Nothing was changed."
      jq -r '"$1 = \(.rate) \(.code) (ECB, \(.day))"' <<<"$r"; return 0 ;;
  esac
  r="$(currency_now)" || r=""
  [ -n "$r" ] || { [ "$#" = 0 ] || die "No currency is set: deploys currency set EUR"; if [ "${json:-0}" = 1 ]; then echo null; else echo "No currency is set; amounts are in dollars (deploys currency set EUR)."; fi; return 0; }
  case "${1:-}" in
    "") if [ "${json:-0}" = 1 ]; then jq 'del(.fetched)' <<<"$r"; else jq -r '"$1 = \(.rate) \(.code) (ECB, \(.day))"' <<<"$r"; fi ;;
    costs)
      days="${2:-7}"; [ "$#" -le 2 ] && [[ "$days" =~ ^[0-9]{1,2}$ ]] || die_usage "$usage"
      c="$("$SELF" --json costs "$((10#$days))" 2>/dev/null)" && jq -e '.projects | type == "array"' <<<"$c" >/dev/null 2>&1 || die "Could not read Vercel's charges (deploys costs $days)."
      c="$(jq -c --argjson r "$r" --argjson d "$((10#$days))" 'def r2: (. * 100 | round) / 100;
        {code:$r.code, rate:$r.rate, rateDay:$r.day, days:$d, projects:([.projects[] | {name, usd:((.build // 0) | r2), amount:((.build // 0) * $r.rate | r2)} | select(.usd > 0)] | sort_by(-.usd))}
        | .total = {usd:([.projects[].usd] | add // 0 | r2), amount:([.projects[].amount] | add // 0 | r2)}' <<<"$c")"
      if [ "${json:-0}" = 1 ]; then jq . <<<"$c"; return 0; fi
      jq -r '.code as $c | (["Project", "$", $c] | @tsv), (.projects[] | [.name, .usd, .amount] | @tsv), (["Total", .total.usd, .total.amount] | @tsv)' <<<"$c" | table
      jq -r '"Build charges of \(.days) day(s) at $1 = \(.rate) \(.code) (ECB, \(.rateDay)); your bank may use another rate."' <<<"$c" ;;
    *)
      [ "$#" = 1 ] && [[ "$1" =~ ^[0-9]{1,9}([.][0-9]{1,4})?$ ]] || die_usage "$usage"
      jq -r --arg u "$1" --argjson j "${json:-0}" '(($u | tonumber) * .rate * 100 | round / 100) as $x
        | if $j == 1 then {usd:($u | tonumber), amount:$x, code, rate, rateDay:.day} else "$\($u) ≈ \($x) \(.code) (ECB, \(.day))" end' <<<"$r" ;;
  esac
}
