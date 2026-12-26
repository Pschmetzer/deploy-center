# shellcheck shell=bash
# lib/plan.sh — what the daily deploy would do and cost, before it does it:
#   deploys plan [--when-green] [--json]   the deploy-changed preview with a price per build
#   deploys price [set <provider> <usd per minute> | unset <provider>]
#   deploys budget [set <usd a month> [--strict] | off]   the budget brake of deploy-changed --yes
# Sourced by deploys, after lib/savings.sh (price(), mins(), sv_builds, sv_costs come from there).
#
# Files in the config folder:
#   prices.json  {"vercelUsdPerMinute":0.0, "<provider id>UsdPerMinute":0.0, …}   (the env variables win)
#   budget.json  {"monthlyUsd":50, "strict":false}

BUDGET="$CONFIG_DIR/budget.json"

# A provider id that has a file in providers/ (or is loaded): the only ids a price can be stored for.
price_known_id() {
  case "$1" in ''|*[!a-z0-9-]*) return 1 ;; esac
  [ -f "$LIB_DIR/../providers/$1.sh" ] || declare -F "${1//-/_}_meta" >/dev/null
}

price_main() {  # price_main [set <p> <usd> | unset <p>]
  local p="${2:-}" v="${3:-}" id up out
  case "${1:-}" in
    set|unset)
      price_known_id "$p" || die "Usage: deploys price set <provider> <usd per build minute> | unset <provider> (a provider id such as vercel, render or netlify)"
      [ -f "$PRICES" ] || echo '{}' > "$PRICES"
      json_keep "$PRICES"
      if [ "$1" = set ]; then
        [[ "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "The price is dollars per build minute, a number like 0.008."
        v="$(printf '%s' "$v" | sed -E 's/^0+([0-9])/\1/')"  # 007 is no JSON number
        jq --arg k "${p}UsdPerMinute" --argjson v "$v" '.[$k] = $v' "$PRICES" | atomic_write "$PRICES" || die "Could not write $PRICES."
        echo "One $p build minute costs \$$v here (for plan, simulate and ledger, where no billing says it)."
      else
        jq --arg k "${p}UsdPerMinute" 'del(.[$k])' "$PRICES" | atomic_write "$PRICES" || die "Could not write $PRICES."
        echo "No price set for $p."
      fi ;;
    "")
      out="$(sv_rates_json | jq -c --slurpfile f <(cat "$PRICES" 2>/dev/null || echo '{}') '. as $r
        | $r + {source:([$r | keys[] | sub("UsdPerMinute$"; "")] | map({(.): (if ($f[0][. + "UsdPerMinute"] // null) != null then "file" else null end)}) | add)}')"
      for id in $(jq -r '.source | keys[]' <<<"$out"); do
        up="$(printf '%s' "$id" | tr 'a-z-' 'A-Z_')"
        [ -z "$(printenv "DEPLOYS_${up}_USD_PER_MIN" 2>/dev/null)" ] || out="$(jq -c --arg i "$id" '.source[$i] = "env"' <<<"$out")"
      done
      if [ "${json:-0}" = 1 ]; then echo "$out"
      else echo "$out" | jq -r '. as $o | .source | keys[] | . as $i | "\($i): \($o[$i + "UsdPerMinute"] // "not set")\(if $o.source[$i] == "env" then " (DEPLOYS_\($i | ascii_upcase | gsub("-"; "_"))_USD_PER_MIN)" else "" end)"'; fi ;;
    *) die "Usage: deploys price [set <provider> <usd per build minute> | unset <provider>]" ;;
  esac
}

# ---------- plan ----------

PLAN_METHOD='Estimate. Each project that would start is one build, priced at the project'"'"'s average: minutes from its last finished production builds (up to 20), dollars from Vercel billing per build over 7 days, else the team'"'"'s price per build minute, else the price per minute you set (deploys price). A build that waits for CI counts too; a skipped one does not.'
PLAN_METHOD_DE='Schätzung. Jedes Projekt, das starten würde, ist ein Build zum Durchschnitt des Projekts: Minuten aus den letzten fertigen Production-Builds (bis 20), Dollar aus der Vercel-Abrechnung je Build über 7 Tage, sonst der Minutenpreis des Teams, sonst der eingestellte Minutenpreis (deploys price). Ein Build, der auf CI wartet, zählt mit; ein übersprungener nicht.'

# The facts price() needs, for the projects of a preview only: their builds, and billing when one is on Vercel.
plan_facts() {  # plan_facts <preview list JSON>
  local list="$1" t n i costs=null pl billing='{}'
  # What an unpriced host charges for, as its provider says (_meta.billing), to show where a "?" would be.
  for pl in $(echo "$list" | jq -r '[.[].platform] | unique[]'); do
    declare -F "${pl//-/_}_meta" >/dev/null || continue
    billing="$(jq -c --arg p "$pl" --arg b "$("${pl//-/_}_meta" 2>/dev/null | jq -r '.billing // empty' 2>/dev/null)" 'if $b == "" then . else . + {($p): $b} end' <<<"$billing")"
  done
  t="$(mktemp -d)"; n="$(echo "$list" | jq length)"
  if [ "$(echo "$list" | jq 'any(.[]; .platform == "vercel")')" = true ]; then costs="$(sv_costs)"; fi
  for ((i = 0; i < n; i++)); do
    [ $((i % 6)) = 0 ] && [ "$i" -gt 0 ] && wait
    (
      IFS=$'\x1f' read -r plat name id < <(echo "$list" | jq -r ".[$i] | [.platform, .name, (.id // .name)] | join(\"\u001f\")")
      b="$(sv_builds "$plat" "$name" "$id" </dev/null)"; [ -n "$b" ] || b=null
      jq -nc --arg p "$plat" --arg n "$name" --argjson b "$b" '{platform:$p, name:$n, builds:$b}' > "$t/$(printf '%04d' "$i").json"
    ) &
  done
  wait
  cat_all "$t"/*.json | jq -sc --argjson costs "${costs:-null}" --argjson rates "$(sv_rates_json)" --argjson billing "$billing" \
    '{costs:$costs, projects:., rates:$rates, billing:$billing}'
  rm -rf "$t"
}

# The preview rows with a price each, and the sum of what would start. Pure jq on <facts>.
plan_from() {  # plan_from <preview rows JSON> <facts JSON>  (rows as deploy-changed --json prints them)
  jq -nc --argjson rows "$1" --argjson f "$2" --arg method "$PLAN_METHOD" --arg methodDe "$PLAN_METHOD_DE" "$SV_JQ_LIB"'
    teamrate($f) as $team
    | [ $rows[] | . as $r | (($f.projects // []) | map(select(.platform == $r.platform and .name == $r.name)) | .[0] // {platform:$r.platform}) as $p
        | price($f; $p; $team) as $pr
        | $r + {minutes:(mins($p) | r1), usd:($pr.usd | r2), priceSource:$pr.source}
          + (if $pr.usd == null and (($f.billing // {})[$r.platform] // null) != null then {billing:$f.billing[$r.platform]} else {} end) ] as $out
    | ($out | map(select(.action != "would-skip" and .action != "held-by-rule"))) as $go
    | {estimate:true, kind:"plan", currency:"USD", method:$method, methodDe:$methodDe,
       projects:$out,
       total:{builds:($go | length), usd:([ $go[].usd | numbers ] | add // 0 | r2),
              unpriced:([ $go[] | select(.usd == null) ] | length),
              minutes:([ $go[].minutes | numbers ] | add // 0 | r1)}}'
}

plan_print() {  # stdin: plan JSON
  jq -r 'def usd: if . == null then "?" else "$\(. * 100 | round / 100)" end;
    (.projects[] | ("  \(.platform)  \(.name)  \(.action)\(if .commits then "  (\(.commits) commit\(if .commits == 1 then "" else "s" end))" else "" end)  ≈ \(.usd | usd)\(if .usd == null and .billing then " (billed by: \(.billing); set a minute price: deploys price set \(.platform) <usd>)" else "" end)\(if .minutes then ", \(.minutes) min" else "" end)\(if .rule then "  rule: \(.rule.name // "#\(.rule.index + 1)") -> \(.rule.then)\(if .rule.reason then " (\(.rule.reason))" else "" end)" else "" end)\(if .ci then "  checks: \(.ci.state)" else "" end)\(if .reason then "  (\(.reason))" else "" end)"),
      (if .envDiff then "      env names: production and preview differ" + ([(if (.envDiff.onlyProduction | length) > 0 then " — only in production: \(.envDiff.onlyProduction | join(", "))" else empty end),
         (if (.envDiff.onlyPreview | length) > 0 then " — only in preview: \(.envDiff.onlyPreview | join(", "))" else empty end)] | join("")) else empty end)),
    (if any(.projects[]; .envDiff != null) then "Variable names differ between production and preview in \([.projects[] | select(.envDiff != null)] | length) project(s): names only, see deploys env-diff <project>." else empty end),
    (.projects[] | select(.action == "would-skip" or .action == "held-by-rule") |
       "To ship \(.name): " + (if .action == "held-by-rule" then "change the rule (deploys rules), or deploys deploy \(.name)"
         elif (.reason // "" | test("build failed")) then "deploys logs \(.name), then deploys autofix \(.name)"
         elif (.reason // "" | test("^risk is")) then "look at deploys diff \(.name), then deploys deploy \(.name)"
         elif .ci then "deploys deploy-changed --when-green --only \(.name) --yes once its checks pass"
         else "deploys deploy \(.name)" end)),
    "Would start \(.total.builds) build\(if .total.builds == 1 then "" else "s" end), ≈ \(.total.usd | usd)\(if .total.unpriced > 0 then " (\(.total.unpriced) without a price)" else "" end).",
    (if .window.denied then "The deploy window is closed now (\(.window.reason)): --yes needs --force \"why\"." else empty end),
    (if .budget then
       (if .budget.spentUsd == null then "Budget $\(.budget.monthlyUsd) a month: what was spent this month could not be read."
        else "Budget: $\(.budget.spentUsd) of $\(.budget.monthlyUsd) spent this month\(if .budget.over | not then "" elif (.budget.from // "budget.json") == "budget.json" then "; this run would go over it (--yes needs --force \"why\")" else "; this run would go over the team'"'"'s number (\(.budget.from)), which stops nothing" end)." end)
     else empty end),
    "", .method'
}

# ---------- budget ----------

# Build dollars spent this calendar month (UTC): Vercel from its billing ("deploys costs"), Render (which has no
# billing API) from its build minutes times your price (`deploys price set render <usd>`), without a price not counted.
# The other hosts have no build times to read. Prints {spentUsd, renderUsd?} or {spentUsd:null, why}.
budget_spent() {
  local v r rate
  r="$(budget_render_spent)"
  # Only Render in use, with a price: no Vercel token is no unknown Vercel bill.
  if [ -n "$r" ] && declare -F vercel_ready >/dev/null && ! ( vercel_ready ) >/dev/null 2>&1 && ! keychain_broken vercel; then
    v='{"spentUsd":0}'
  else v="$(budget_vercel_spent)"; fi
  [ -n "$r" ] || { echo "$v"; return 0; }
  jq -nc --argjson v "$v" --argjson r "$r" 'if $v.spentUsd == null then $v elif $r.usd == null then {spentUsd:null, why:$r.why}
    else {spentUsd:(($v.spentUsd + $r.usd) * 100 | round / 100), renderUsd:$r.usd} end'
}

# Render's part, {usd} or {usd:null, why}; nothing without a price for a Render minute or without Render.
budget_render_spent() {
  local rate today list id name b one sum=0
  rate="$(sv_rate render)"
  [ -n "$rate" ] && declare -F render_ready >/dev/null && ( render_ready ) >/dev/null 2>&1 || return 0
  today="$(utc_today)"
  list="$(render_services 2>/dev/null | jq -r '.[] | [.id, .name] | @tsv')" || { echo '{"usd":null,"why":"the Render services could not be read"}'; return 0; }
  while IFS="$(printf '\t')" read -r id name; do
    [ -n "$id" ] || continue
    b="$(sv_builds render "$name" "$id" </dev/null)"
    # A full page whose oldest build is of this month: older ones of the month may be missing.
    one="$(printf '%s' "$b" | jq -c --arg m "${today%-*}" 'if .error then {why:.error}
      elif (.full | not) and ((.oldestAt // 0 | strftime("%Y-%m")) == $m) then {why:"a Render service has over 100 builds this month"}
      else {min:([.built[] | select(.at | strftime("%Y-%m") == $m) | .min // 0] | add // 0)} end' 2>/dev/null)" || one=""
    [ -n "$one" ] || one='{"why":"Render deploys could not be read"}'
    if [ "$(jq 'has("min")' <<<"$one")" != true ]; then jq -c '{usd:null, why}' <<<"$one"; return 0; fi
    sum="$(jq -n --argjson a "$sum" --argjson m "$one" '$a + $m.min')"
  done <<<"$list"
  jq -nc --argjson m "$sum" --arg r "$rate" '{usd:($m * ($r | tonumber) * 100 | round / 100)}'
}

budget_vercel_spent() {
  local today dom c; today="$(utc_today)"; dom="${today##*-}"; dom="$((10#$dom))"
  c="$("$SELF" costs "$dom" 2>/dev/null)" || c=""
  # No answer at all: jq on empty input prints nothing and succeeds, so the fallback below would never run and the
  # caller's --argjson would stop with a jq error (the budget brake of deploy-changed --yes with it).
  if ! nonblank "$c"; then echo '{"spentUsd":null,"why":"Vercel billing could not be read"}'; return 0; fi
  echo "$c" | jq -c --arg m "${today%-*}" 'if (.days | type) != "array" then error("no days")
      elif (.missingDays // 0) > 0 then {spentUsd:null, why:"Vercel billing could not be read for \(.missingDays) of this month'"'"'s days"}
      else {spentUsd:([.days[] | select(.day | startswith($m)) | .build] | add // 0 | (. * 100 | round) / 100)} end' 2>/dev/null \
    || echo '{"spentUsd":null,"why":"Vercel billing could not be read"}'
}

# The limit to compare with: budget.json of this Mac, else "budget" of deploy-center.json, which only informs (budget_check
# warns and never stops). {monthlyUsd, strict, from}, or null without both. from: budget.json, or the shared file.
budget_limit() {
  local b=null t=null
  if [ -f "$BUDGET" ]; then
    b="$(jq -c '{monthlyUsd:(.monthlyUsd | numbers), strict:(.strict // false), from:"budget.json"}' "$BUDGET" 2>/dev/null)" && [ -n "$b" ] \
      || die "$BUDGET could not be read (not JSON): it holds {\"monthlyUsd\": 50}; fix it or set the budget again (deploys budget set 50)."
  fi
  if declare -F team_effective >/dev/null; then t="$(team_effective 2>/dev/null | jq -c '.budget // null | if . then {monthlyUsd:.value.monthlyUsd, strict:false, from} else null end' 2>/dev/null)" && [ -n "$t" ] || t=null; fi
  if [ "$b" != null ]; then echo "$b"; else echo "$t"; fi
}

# The budget as plan and deploy-changed see it: null without one (budget_limit).
budget_json() {  # budget_json <usd this run would add>
  local b s; b="$(budget_limit)" || exit 1
  [ "$b" != null ] || { echo null; return 0; }
  s="$(budget_spent)"
  jq -nc --argjson b "$b" --argjson s "$s" --argjson add "${1:-0}" \
    '$b + $s + {addUsd:$add, over:(if $s.spentUsd == null then null else ($s.spentUsd + $add) > $b.monthlyUsd end)}'
}

budget_main() {  # budget_main [set <usd> [--strict] | off]
  case "${1:-}" in
    set)
      [[ "${2:-}" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "Usage: deploys budget set <dollars a month> [--strict]"
      set -- "$1" "$(printf '%s' "$2" | sed -E 's/^0+([0-9])/\1/')" "${@:3}"  # 050 is no JSON number
      case "$2" in 0|0.*[!1-9]|0.0*|00*) [[ "$2" =~ [1-9] ]] || die "Usage: deploys budget set <dollars a month> [--strict] (0 would stop every deploy-changed --yes: use deploys budget off to remove the budget)" ;; esac
      local strict=false; [ "${3:-}" != --strict ] || strict=true
      jq -n --argjson v "$2" --argjson s "$strict" '{monthlyUsd:$v, strict:$s}' | atomic_write "$BUDGET" || die "Could not write $BUDGET."
      echo "Budget: \$$2 a month of build charges (Vercel; Render at your price). deploy-changed --yes stops before going over it$([ "$strict" = true ] && echo ", and when the spending cannot be read")." ;;
    off)
      rm -f "$BUDGET"; local left; left="$(budget_limit)"
      if [ "$left" = null ]; then echo "No budget."; else echo "No budget of this Mac's own; the shared one stays: $(jq -r '"$\(.monthlyUsd) a month (\(.from))"' <<<"$left")."; fi ;;
    "")
      local out; out="$(budget_json 0)"
      if [ "${json:-0}" = 1 ]; then echo "$out"
      elif [ "$out" = null ]; then echo "No budget (deploys budget set 50)."
      else echo "$out" | jq -r '"$\(.spentUsd // "?") of $\(.monthlyUsd) spent this month\(if .renderUsd then " (Render ≈ $\(.renderUsd) of it)" else "" end)\(if .spentUsd == null then " (\(.why))" else "" end)\(if .strict then "; strict" else "" end)\(if (.from // "budget.json") == "budget.json" then "" else " (limit from \(.from))" end)."'; fi ;;
    *) die "Usage: deploys budget [set <dollars a month> [--strict] | off]" ;;
  esac
}

# The brake of deploy-changed --yes: over budget (or unknown, with strict) needs --force "why".
# Sets budget_over to the text the journal gets when the run goes ahead with --force.
# shellcheck disable=SC2034  # budget_over is read by deploy-changed in deploys
budget_over=""
# shellcheck disable=SC2034  # budget_over is read by deploy-changed in deploys
budget_check() {  # budget_check <preview rows JSON>
  local add b; b="$(budget_limit)" || exit 1; [ "$b" != null ] || return 0
  add="$(plan_from "$1" "$(plan_facts "$1")" | jq '.total.usd')"
  b="$(budget_json "$add")"
  if [ "$(echo "$b" | jq -r '.spentUsd == null')" = true ]; then
    if [ "$(echo "$b" | jq -r .strict)" = true ]; then
      budget_over="budget unknown: $(echo "$b" | jq -r .why)"
      [ "${forced:-0}" = 1 ] || die "The budget is strict and this month's spending is unknown ($(echo "$b" | jq -r .why)). To deploy anyway: --force \"why\""
    else
      echo "Warning: the budget is not checked: $(echo "$b" | jq -r .why)." >&2
    fi
    return 0
  fi
  if [ "$(echo "$b" | jq -r .over)" = true ]; then
    # The shared number is for information: only this Mac's own budget stops a run.
    if [ "$(echo "$b" | jq -r '.from // "budget.json"')" != budget.json ]; then echo "Warning: over the team's budget: $(echo "$b" | jq -r '"$\(.spentUsd) spent this month + ≈ $\(.addUsd) for this run > $\(.monthlyUsd) (\(.from))"')." >&2; return 0; fi
    budget_over="$(echo "$b" | jq -r '"over budget: $\(.spentUsd) spent + ≈ $\(.addUsd) of $\(.monthlyUsd)"')"
    [ "${forced:-0}" = 1 ] || die "Over budget: $(echo "$b" | jq -r '"$\(.spentUsd) spent this month + ≈ $\(.addUsd) for this run > $\(.monthlyUsd)"'). To deploy anyway: --force \"why\""
  fi
}
