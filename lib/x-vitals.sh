# shellcheck shell=bash
# lib/x-vitals.sh — `deploys vitals`: Lighthouse figures of a site before and after a deploy, with what got worse.
#
#   deploys vitals <project|url> --save [--runs 3]     before the deploy: measure and keep (vitals.json)
#   deploys vitals <project|url> [--runs 3] [--json]   after it: measure again and compare with what was kept
#   deploys vitals --before <url> --after <url> [--runs 3] [--json]   two addresses against each other
#
# Lab figures of the lighthouse CLI (npm i -g lighthouse; it needs Chrome), the median of the runs. Lighthouse has no
# INP without a user; total blocking time stands for it. Read-only towards the site and the host: nothing is deployed.
# Exit 0 nothing got worse, 1 something did, 3 not measured. Sourced by deploys; uses CONFIG_DIR, x_all_json,
# atomic_write, die_usage, json.
# x-command: vitals | Lighthouse figures of a site before and after a deploy, and what got worse | deploys vitals <project|url> [--save] [--runs 3] [--json] | vitals --before <url> --after <url> [--runs 3] [--json]

VITALS_USAGE="Usage: deploys vitals <project|url> [--save] [--runs 3] [--json] | deploys vitals --before <url> --after <url> [--runs 3] [--json]"
vitals_stop() { echo "Error: $*" >&2; exit 3; }

# vitals_url <text>: an http(s) address, without a trailing slash.
vitals_url() { [[ "$1" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?([/?][A-Za-z0-9._~/?=\&%+-]*)?$ ]] && echo "${1%/}"; }

# vitals_read: stdin one Lighthouse report: {score, lcp, cls, tbt, fcp} (null when it has none), or nothing when the
# page could not be measured.
vitals_read() {
  jq -c 'if (.runtimeError.code // null) != null or (.categories.performance.score // null) == null then empty else
    {score: (.categories.performance.score * 100 | round),
     lcp: .audits["largest-contentful-paint"].numericValue, cls: .audits["cumulative-layout-shift"].numericValue,
     tbt: .audits["total-blocking-time"].numericValue, fcp: .audits["first-contentful-paint"].numericValue} end' 2>/dev/null
}

# vitals_measure <url> <runs>: the median of each figure over the runs.
vitals_measure() {
  local i=0 one all="" err
  err="$(mktemp)"
  while [ "$i" -lt "$2" ]; do
    i=$((i + 1))
    one="$(lighthouse "$1" --quiet --output=json --output-path=stdout --only-categories=performance \
      --no-enable-error-reporting --chrome-flags=--headless=new </dev/null 2>"$err" | vitals_read)" || one=""
    [ -z "$one" ] || all="$all$one"$'\n'
  done
  if [ -z "$all" ]; then
    echo "Lighthouse could not measure $1: $(grep -v '^[[:space:]]*$' "$err" | tail -n 1 | cut -c1-200)" >&2; rm -f "$err"; return 1
  fi
  rm -f "$err"
  printf '%s' "$all" | jq -sc 'def median: map(select(. != null)) | sort
      | if length == 0 then null elif length % 2 == 1 then .[(length - 1) / 2] else (.[length / 2 - 1] + .[length / 2]) / 2 end;
    . as $r | reduce ("score","lcp","cls","tbt","fcp") as $k ({}; .[$k] = ([$r[][$k]] | median)) | .runs = ($r | length)'
}

# vitals_compare <before> <after>: [{metric, before, after, change, worse}]. Lab figures move on their own, so a figure
# is worse only beyond both a share and a step: score -5 points; LCP and FCP +10 % and 200 ms; blocking time +10 % and
# 100 ms; layout shift +0.02.
vitals_compare() {
  jq -nc --argjson b "$1" --argjson a "$2" '
    [ ("score","lcp","cls","tbt","fcp") as $k | {metric: $k, before: $b[$k], after: $a[$k]} | select(.before != null and .after != null)
      | .change = (.after - .before)
      | .worse = (if .metric == "score" then .change <= -5
                  elif .metric == "cls" then .change > 0.02
                  else .change > (if .metric == "tbt" then 100 else 200 end) and .change > .before * 0.1 end) ]'
}

vitals_table() {  # vitals_table <report>
  jq -r 'def name: {score:"performance score", lcp:"largest contentful paint", cls:"layout shift", tbt:"total blocking time", fcp:"first contentful paint"}[.];
    def fig($k): if $k == "cls" then (. * 1000 | round / 1000 | tostring) elif $k == "score" then (round | tostring) else "\(round) ms" end;
    "before: \(.before.url)\(if .before.commit then " (\(.before.commit))" else "" end)",
    "after:  \(.after.url)\(if .after.commit then " (\(.after.commit))" else "" end)",
    (.metrics[] | .metric as $k | "  \(.metric | name): \(.before | fig($k)) -> \(.after | fig($k))\(if .worse then "  WORSE" else "" end)"),
    (if (.worse | length) == 0 then "Nothing got worse." else "Worse: \([.worse[] | name] | join(", "))" end)' <<<"$1"
}

# vitals_target <project|url>: "url<TAB>commit" (the commit the host says is live; empty for a plain address).
vitals_target() {
  local u all
  if u="$(vitals_url "$1")"; then printf '%s\t\n' "$u"; return 0; fi
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || vitals_stop "Could not read the projects (deploys list)"
  jq -r --arg n "$1" '[ .[] | select(.name == $n or "\(.platform):\(.name)" == $n)
      | ((.domain // "") | if . == "" then null elif test("^https?://") then . else "https://" + . end) as $d
      | ($d // .url // "") as $u | select($u | test("^https?://[A-Za-z0-9.-]+"))
      | "\($u | sub("/+$"; ""))\t\((.lastSha // "")[0:12])" ][0] // empty' <<<"$all"
}

x_vitals_main() {
  local p="" save=0 runs=3 bu="" au="" t url commit before after now f all report
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --save) save=1 ;;
      --runs) runs="${2:-}"; shift ;;
      --before) bu="${2:-}"; shift ;;
      --after) au="${2:-}"; shift ;;
      -*) die_usage "$VITALS_USAGE" ;;
      *) [ -z "$p" ] || die_usage "$VITALS_USAGE"; p="$1" ;;
    esac
    [ "$#" = 0 ] || shift
  done
  [[ "$runs" =~ ^[1-9]$ ]] || die_usage "--runs takes a number from 1 to 9"
  if [ -n "$bu$au" ]; then
    [ -z "$p" ] && [ "$save" = 0 ] && bu="$(vitals_url "$bu")" && au="$(vitals_url "$au")" || die_usage "$VITALS_USAGE"
  else [ -n "$p" ] || die_usage "$VITALS_USAGE"; fi
  command -v lighthouse >/dev/null 2>&1 || vitals_stop "deploys vitals needs the lighthouse CLI and Chrome, and lighthouse is not installed: npm i -g lighthouse"
  if [ -n "$bu" ]; then
    before="$(vitals_measure "$bu" "$runs")" || exit 3
    after="$(vitals_measure "$au" "$runs")" || exit 3
    before="$(jq -c --arg u "$bu" '. + {url: $u}' <<<"$before")"; after="$(jq -c --arg u "$au" '. + {url: $u}' <<<"$after")"
  else
    t="$(vitals_target "$p")" || exit 3
    [ -n "$t" ] || vitals_stop "No production address for $p. The projects: deploys list"
    url="${t%%$'\t'*}"; commit="${t#*$'\t'}"
    f="$CONFIG_DIR/vitals.json"; all='{}'
    if [ -s "$f" ]; then all="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || vitals_stop "$f could not be read (fix or remove it)."; fi
    before="$(jq -c --arg u "$url" '.[$u] // empty' <<<"$all")"
    [ "$save" = 1 ] || [ -n "$before" ] || vitals_stop "Nothing is kept for $url yet. Before the deploy: deploys vitals $p --save"
    now="$(vitals_measure "$url" "$runs")" || exit 3
    after="$(jq -c --arg u "$url" --arg c "$commit" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '. + {url: $u, at: $at, commit: (if $c == "" then null else $c end)}' <<<"$now")"
    if [ "$save" = 1 ]; then
      mkdir -p "$CONFIG_DIR"
      jq --arg u "$url" --argjson m "$after" '.[$u] = $m' <<<"$all" | atomic_write "$f" || vitals_stop "Could not write $f"
      if [ "${json:-0}" = 1 ]; then jq -c '{saved: .}' <<<"$after"
      else echo "Kept for $url: score $(jq -r .score <<<"$after"). After the deploy: deploys vitals $p"; fi
      return 0
    fi
  fi
  report="$(jq -nc --argjson b "$before" --argjson a "$after" --argjson m "$(vitals_compare "$before" "$after")" \
    '{before: $b, after: $a, metrics: $m, worse: [$m[] | select(.worse) | .metric]}')"
  if [ "${json:-0}" = 1 ]; then echo "$report"; else vitals_table "$report"; fi
  [ "$(jq '.worse | length' <<<"$report")" = 0 ]
}
