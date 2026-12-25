# shellcheck shell=bash
# lib/x-saved.sh — `deploys saved`: the savings of `deploys ledger` in things one can picture, its CO2, and per repo.
#
#   deploys saved [--coffee <usd>] [--domain <usd>] [--watts <n>] [--grid <g per kWh>] [--json]
#   deploys saved --by-repo [--json]     which repos skipped the most builds (repos, never people)
#
# The numbers are the estimate of `deploys ledger --json`. A coffee is $4 and a domain a year $15 unless you say otherwise.
# CO2 is a rough figure with its method printed: skipped build minutes x 50 W (a small build machine under load, with its
# share of the data centre) x 400 g CO2 per kWh (near the world's average). Unknown minutes or dollars stay unknown, never 0.
# Reads only. Sourced by deploys; uses SELF, die, die_usage, json.
# x-command: saved | the saved money in coffees or domains, a rough CO2 figure with its method, and which repos skipped the most builds | deploys saved [--coffee <usd>] [--domain <usd>] [--watts <n>] [--grid <g per kWh>] | --by-repo

# saved_from <coffee> <domain> <watts> <grid>: stdin is the ledger.
saved_from() {
  jq -c --argjson c "$1" --argjson d "$2" --argjson w "$3" --argjson g "$4" '
    (.total // {}) as $t | (if .minutesComplete == true then (($t.vercelMinutes // 0) + ($t.renderMinutes // 0)) else null end) as $min
    | {since, skipped: ($t.skipped // 0), usd: $t.usd, usdComplete: ($t.usdComplete == true), minutes: $min,
       coffees: (if $t.usd == null then null else ($t.usd / $c | floor) end), domainYears: (if $t.usd == null then null else ($t.usd / $d | floor) end),
       co2Grams: (if $min == null then null else ($min / 60 * $w / 1000 * $g | round) end), method: {coffeeUsd: $c, domainUsd: $d, watts: $w, gramsPerKwh: $g}}'
}

# saved_repos_from <[{platform, name, repo}]>: stdin is the ledger; the projects of one repo together, most skipped builds first.
saved_repos_from() {
  jq -c --argjson l "$1" 'def repokey: ascii_downcase | sub("^(https://)?(http://)?(git@github\\.com:)?(github\\.com/)?"; "") | sub("/+$"; "") | sub("\\.git$"; "");   # as in lib/x-now.sh
    ($l | map({key: "\(.platform)/\(.name)", value: .repo}) | from_entries) as $r
    | {since, repos: ([.projects[] | . + {repo: ($r["\(.platform)/\(.name)"] // "(repo unknown)")}] | group_by(.repo | repokey)
        | map({repo: .[0].repo, projects: (map(.name) | sort), skipped: (map(.skipped) | add), pushes: (map(.pushes) | add),
               usd: (if any(.[]; .skipped > 0 and .savedUsd == null) then null else (map(.savedUsd // 0) | add * 100 | round / 100) end)})
        | sort_by(-.skipped, .repo))}'
}

x_saved_main() {
  local coffee=4 domain=15 watts=50 grid=400 repos=0 l list rc=0 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --coffee|--domain|--watts|--grid)
        [[ "${2:-}" =~ ^[0-9]{1,5}(\.[0-9]{1,2})?$ ]] && [[ "$2" =~ [1-9] ]] || die_usage "$1 takes a number above 0"
        case "$1" in --coffee) coffee="$2" ;; --domain) domain="$2" ;; --watts) watts="$2" ;; *) grid="$2" ;; esac; shift ;;
      --by-repo) repos=1 ;;
      *) die_usage "Usage: deploys saved [--coffee <usd>] [--domain <usd>] [--watts <n>] [--grid <g per kWh>] [--json] | --by-repo [--json]" ;;
    esac
    shift
  done
  l="$("$SELF" ledger --json </dev/null)" || rc=$?
  jq -e '(.total | type) == "object"' <<<"${l:-x}" >/dev/null 2>&1 || die "deploys ledger gave no totals (see deploys ledger)."
  if [ "$repos" = 1 ]; then
    list="$("$SELF" list --json </dev/null 2>/dev/null)" || rc=1
    jq -e 'type == "array"' <<<"${list:-x}" >/dev/null 2>&1 || die "The projects could not be read (deploys list)."
    out="$(saved_repos_from "$list" <<<"$l")"
    if [ "${json:-0}" = 1 ]; then echo "$out"; return "$rc"; fi
    jq -r 'if (.repos | length) == 0 then "Auto-deploy was not turned off here yet: nothing saved so far." else "Builds skipped per repo since \(.since) (estimate):",
      (.repos | to_entries[] | "  \(.key + 1). \(.value.repo): \(.value.skipped) of \(.value.pushes) push\(if .value.pushes == 1 then "" else "es" end)\(if .value.usd == null then "" else ", ≈ $\(.value.usd)" end)") end' <<<"$out"
    return "$rc"
  fi
  out="$(saved_from "$coffee" "$domain" "$watts" "$grid" <<<"$l")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return "$rc"; fi
  jq -r 'def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    if .since == null then "Auto-deploy was not turned off here yet: nothing saved so far." else
      "Saved since \(.since): \(.skipped | n("build"))\(if .usd == null then "" else ", \(if .usdComplete then "" else "at least " end)≈ $\(.usd)" end) (estimate)",
      (if (.coffees // 0) > 0 then "  that is ≈ \(.coffees | n("coffee"))\(if .domainYears > 0 then ", or \(.domainYears | n("year")) of a domain" else "" end)" else empty end),
      (if .co2Grams == null then "  CO2: unknown, the build minutes are not known for every project" else
        "  CO2: ≈ \(if .co2Grams >= 1000 then "\(.co2Grams / 100 | round / 10) kg" else "\(.co2Grams) g" end) (\(.minutes) build minutes x \(.method.watts) W x \(.method.gramsPerKwh) g per kWh, a rough figure)" end) end' <<<"$out"
  return "$rc"
}
