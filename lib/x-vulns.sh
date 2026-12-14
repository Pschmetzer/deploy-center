# shellcheck shell=bash
# lib/x-vulns.sh — `deploys vulns`: the open Dependabot security alerts of each project's GitHub repo, worst first.
#
#   deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]
#
# For every project with a GitHub repo (`deploys list`), the repo's open Dependabot alerts are read once with gh
# (repos/<repo>/dependabot/alerts?state=open). Per repo: how many of each severity, the packages, the fix version where
# there is one, and since when the oldest is open. A repo whose alerts cannot be read (Dependabot off, or no access) is
# "not readable", not a failure. --min leaves out alerts below that severity (low: all). Exit 1 when an alert is left
# (--exit-zero: 0 all the same, what the Mac app reads). Reads only: no alert is dismissed, nothing is deployed.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: vulns | the open Dependabot security alerts of each project's repo, worst first; exit 1 when one is open | deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]

# vulns_alerts <owner/repo>: the open alerts, shortened, as a JSON list; nothing when they cannot be read.
vulns_alerts() {
  local out
  # Every page: newest first, so a repo with more than 100 open alerts would lose its oldest (and a critical one).
  out="$(gh api --paginate "repos/$1/dependabot/alerts?state=open&per_page=100" 2>/dev/null)" || return 0
  out="$(jq -cs 'if length > 0 and all(.[]; type == "array") then add else "not a list" end' <<<"$out" 2>/dev/null)" || return 0
  jq -c 'if type == "array" then [.[] | {severity: (.security_advisory.severity // .security_vulnerability.severity // "low" | ascii_downcase),
      package: (.security_vulnerability.package.name // .dependency.package.name // "?"), ecosystem: (.security_vulnerability.package.ecosystem // .dependency.package.ecosystem // ""),
      summary: (.security_advisory.summary // "" | .[0:200]), fix: (.security_vulnerability.first_patched_version.identifier // null),
      manifest: (.dependency.manifest_path // null), created: (.created_at // null), url: (.html_url // null)}] else empty end' <<<"$out" 2>/dev/null
}

# vulns_from <rows: [{repo, projects:[…], alerts:[…]|null}]> <now> <min>: {min, repos:[…], open, unreadable, noRepo}. Pure.
vulns_from() {
  jq -c --argjson now "$2" --arg min "$3" '
    def rank: {critical: 4, high: 3, medium: 2, moderate: 2, low: 1}[.] // 1;
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    ($min | rank) as $m
    | [ .[] | select(.alerts != null) | . as $r
        | ([.alerts[] | select((.severity | rank) >= $m) | .severity = (if .severity == "moderate" then "medium" else .severity end)] | sort_by([-(.severity | rank), .package])) as $a
        | select(($a | length) > 0)
        | {repo, projects, open: ($a | length),
           counts: {critical: ([$a[] | select(.severity == "critical")] | length), high: ([$a[] | select(.severity == "high")] | length),
                    medium: ([$a[] | select(.severity == "medium")] | length), low: ([$a[] | select(.severity == "low")] | length)},
           worst: $a[0].severity,
           oldestDays: ([$a[] | .created | t | select(. != null)] | if length == 0 then null else ((($now - min) / 86400) | floor) end),
           alerts: $a} ] as $repos
    | {min: $min,
       repos: ($repos | sort_by([-(.counts.critical), -(.counts.high), -(.counts.medium), -(.open), .repo])),
       open: ([$repos[].open] | add // 0),
       unreadable: [.[] | select(.alerts == null and (.repo // "") != "") | .repo],
       noRepo: ([.[] | select((.repo // "") == "")] | length)}' <<<"$1"
}

vulns_print() {
  if [ "$(jq .open <<<"$1")" = 0 ]; then
    echo "No open security alert$(jq -r 'if .min != "low" then " at \(.min) or above" else "" end' <<<"$1") in the projects' repos."
  else
    echo "Open security alerts, worst first:"
    jq -r '.repos[] | "  \(.repo)  \([(if .counts.critical > 0 then "\(.counts.critical) critical" else empty end), (if .counts.high > 0 then "\(.counts.high) high" else empty end),
        (if .counts.medium > 0 then "\(.counts.medium) medium" else empty end), (if .counts.low > 0 then "\(.counts.low) low" else empty end)] | join(", "))\(if .oldestDays != null then ", oldest \(.oldestDays) day\(if .oldestDays == 1 then "" else "s" end)" else "" end)",
      "    projects: \(.projects | join(", "))",
      (.alerts[0:5][] | "    \(.severity)  \(.package)\(if .fix then " → \(.fix)" else " (no fix yet)" end)  \(.summary)"),
      (if (.alerts | length) > 5 then "    … \((.alerts | length) - 5) more: https://github.com/\(.repo)/security/dependabot" else empty end)' <<<"$1"
  fi
  jq -r 'if (.unreadable | length) > 0 then "Not readable (Dependabot alerts off, or no access): \(.unreadable | join(", "))" else empty end' <<<"$1"
  [ "$(jq .open <<<"$1")" = 0 ] || echo "Merge the Dependabot pull requests or update the packages; nothing was changed here."
}

x_vulns_main() {
  local min=low zero=0 all repos rows="[]" r ps a now out usage="Usage: deploys vulns [--min low|medium|high|critical] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --min) min="${2:-}"; case "$min" in low|medium|high|critical) ;; *) die_usage "--min takes low, medium, high or critical" ;; esac; shift ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(all_json 2>/dev/null)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  # One entry per repo with the projects on it; a project without a GitHub repo only counts.
  repos="$(jq -c 'def gh: (.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$");
    [(map(select(gh)) | group_by(.repo)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}),
     (.[] | select(gh | not) | {repo: "", projects: ["\(.platform):\(.name)"]})]' <<<"$all")"
  if jq -e 'any(.[]; .repo != "")' <<<"$repos" >/dev/null && ! command -v gh >/dev/null 2>&1; then
    die "deploys vulns reads the alerts with gh: install it and run gh auth login"
  fi
  while IFS=$'\x1f' read -r r ps; do
    a="null"
    if [ -n "$r" ]; then a="$(vulns_alerts "$r")"; [ -n "$a" ] || a="null"; fi
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson a "$a" '. + [{repo: $r, projects: $ps, alerts: $a}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$repos")
  out="$(vulns_from "$rows" "$now" "$min")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else vulns_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq .open <<<"$out")" = 0 ] || return 1
}
