# shellcheck shell=bash
# lib/x-scan-alerts.sh — `deploys scan-alerts`: the open secret-scanning and code-scanning alerts of each project's repo.
#
#   deploys scan-alerts [--exit-zero] [--json]
#
# For every project with a GitHub repo (`deploys list`), gh reads the open secret-scanning alerts (hide_secret, and
# only the type, date, validity and link are kept: the secret itself never reaches this shell, a log or the output)
# and the open code-scanning alerts (rule, severity, tool, file). A repo where a kind is off or not readable says so
# for that kind. Repos with a leaked secret first, then by the worst code alert. Exit 1 when a secret alert or a
# critical or high code alert is open (--exit-zero: 0 all the same). Reads only.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: scan-alerts | open secret-scanning and code-scanning alerts of each project's repo; exit 1 on a leaked secret or a high one | deploys scan-alerts [--exit-zero] [--json]

# sa_from <rows: [{repo, projects, secrets: [..]|null, code: [..]|null}]> <now>: the report. Pure.
sa_from() {
  jq -c --argjson now "$2" '
    def rank: {critical: 4, high: 3, error: 3, medium: 2, warning: 2, low: 1, note: 1}[. // "low"] // 1;
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    def days: if (.created | t) then ((($now - (.created | t)) / 86400) | floor) else null end;
    [ .[] | select((.repo // "") != "") | . as $r
      | {repo, projects,
         secretsReadable: (.secrets != null), codeReadable: (.code != null),
         secrets: [(.secrets // [])[] | . + {ageDays: days}] | sort_by(-(.ageDays // 0)),
         code: [(.code // [])[] | . + {ageDays: days}] | sort_by([-(.severity | rank), .rule])}
      | . + {worst: (.code[0].severity // null),
             high: ([.code[] | select((.severity | rank) >= 3)] | length)} ] as $all
    | [$all[] | select((.secrets | length) + (.code | length) > 0)] as $repos
    | {repos: ($repos | sort_by([-(.secrets | length), -(.worst | rank), -(.code | length), .repo])),
       secrets: ([$repos[].secrets | length] | add // 0), active: ([$repos[].secrets[] | select(.validity == "active")] | length),
       code: ([$repos[].code | length] | add // 0), high: ([$repos[].high] | add // 0),
       secretsOff: [$all[] | select(.secretsReadable | not) | .repo], codeOff: [$all[] | select(.codeReadable | not) | .repo],
       readable: ([$all[] | select(.secretsReadable or .codeReadable)] | length),
       noRepo: ([.[] | select((.repo // "") == "")] | length)}' <<<"$1"
}

sa_print() {
  if jq -e '((.secretsOff | length) > 0 or (.codeOff | length) > 0) and .readable == 0' <<<"$1" >/dev/null; then
    echo "No repo's alerts could be read: this is not an all-clear. Check gh auth status and the access to the repos."
  elif [ "$(jq '.secrets + .code' <<<"$1")" = 0 ]; then
    echo "No open secret-scanning or code-scanning alert in the projects' repos."
  else
    jq -r '
      def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
      "Open scanning alerts: \(.secrets | n("leaked secret"))\(if .active > 0 then " (\(.active) still valid)" else "" end), \(.code | n("code alert"))\(if .high > 0 then " (\(.high) critical or high)" else "" end)",
      (.repos[] | "", "  \(.repo)  (\(.projects | join(", ")))",
        (.secrets[] | "    SECRET  \(.type)\(if .validity == "active" then ", STILL VALID" elif .validity == "inactive" then ", revoked" else "" end)\(if .ageDays != null then ", \(.ageDays | n("day")) open" else "" end)  \(.url // "")"),
        (.code[0:5][] | "    \(.severity)  \(.rule)  \(.path // "")\(if .tool then "  (\(.tool))" else "" end)"),
        (if (.code | length) > 5 then "    … \((.code | length) - 5) more: https://\(env.GITHUB_WEB_HOST // "github.com")/\(.repo)/security/code-scanning" else empty end))' <<<"$1"
  fi
  jq -r 'if (.secretsOff | length) > 0 then "Secret scanning off or not readable: \(.secretsOff | join(", "))" else empty end,
         if (.codeOff | length) > 0 then "Code scanning off or not readable: \(.codeOff | join(", "))" else empty end' <<<"$1"
  [ "$(jq .secrets <<<"$1")" = 0 ] || echo "Revoke a leaked secret at its provider first, then close the alert; removing it from the code is not enough. Nothing was changed here."
}

x_scan_alerts_main() {
  local zero=0 all repos rows="[]" r ps s c now out usage="Usage: deploys scan-alerts [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  repos="$(jq -c 'def gh: (.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$");
    [(map(select(gh)) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}),
     (.[] | select(gh | not) | {repo: "", projects: ["\(.platform):\(.name)"]})]' <<<"$all")"
  if jq -e 'any(.[]; .repo != "")' <<<"$repos" >/dev/null && ! command -v gh >/dev/null 2>&1; then
    die "deploys scan-alerts reads the alerts with gh: install it and run gh auth login"
  fi
  while IFS=$'\x1f' read -r r ps; do
    s=null; c=null
    if [ -n "$r" ]; then
      # Only these fields leave gh: never .secret.
      # Every page (one item per line, put together after), not only the newest 100.
      s="$(gh api --paginate "repos/$r/secret-scanning/alerts?state=open&hide_secret=true&per_page=100" \
            --jq '.[] | {number, type: (.secret_type_display_name // .secret_type // "secret"), created: .created_at, validity: (.validity // "unknown"), url: .html_url}' 2>/dev/null)" \
        && s="$(jq -cs . <<<"$s")" || s=""
      jq -e 'type == "array"' <<<"$s" >/dev/null 2>&1 || s=null
      c="$(gh api --paginate "repos/$r/code-scanning/alerts?state=open&per_page=100" \
            --jq '.[] | {number, rule: (.rule.description // .rule.id // "?" | .[0:160]), severity: (.rule.security_severity_level // .rule.severity // "warning" | ascii_downcase),
                         tool: (.tool.name // null), path: (.most_recent_instance.location.path // null), created: .created_at, url: .html_url}' 2>/dev/null)" \
        && c="$(jq -cs . <<<"$c")" || c=""
      jq -e 'type == "array"' <<<"$c" >/dev/null 2>&1 || c=null
    fi
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson s "$s" --argjson c "$c" '. + [{repo: $r, projects: $ps, secrets: $s, code: $c}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$repos")
  out="$(sa_from "$rows" "$now")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else sa_print "$out"; fi
  [ "$zero" = 1 ] || jq -e '.secrets + .high == 0 and (.readable > 0 or ((.secretsOff + .codeOff) | length) == 0)' <<<"$out" >/dev/null || return 1
}
