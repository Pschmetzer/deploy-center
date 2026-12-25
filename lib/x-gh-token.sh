# shellcheck shell=bash
# lib/x-gh-token.sh — `deploys gh-token [--json]`: when the GitHub token in use ends, and whether it may do more than needed.
# GitHub names both in the headers of any answer: github-authentication-token-expiration (only a token that ends has it) and
# x-oauth-scopes (classic tokens and gh's own login; a fine-grained token has none). One call that costs no rate limit.
# Reads only, the token is never shown. Exit 1 when it ends within --warn days (14) or is over.
# Sourced by deploys; uses die, die_usage, json.
# x-command: gh-token | when the GitHub token in use ends, and its rights that Deploy Center does not need | deploys gh-token [--warn 14] [--json]

# What nothing here asks for. "workflow" is not in it: pull requests that touch a workflow file need it.
GH_TOKEN_WIDE='["delete_repo","admin:org","admin:enterprise","admin:org_hook","admin:repo_hook","admin:public_key","admin:gpg_key","admin:ssh_signing_key","delete:packages","site_admin","user"]'

# gh_token_json: {expires, daysLeft, scopes, wide}; fails when GitHub does not answer.
gh_token_json() {
  local raw
  raw="$(gh api -i rate_limit 2>/dev/null | sed '/^[[:space:]]*$/q')" || raw=""
  [ -n "$raw" ] || return 1
  jq -Rsc --argjson now "$(date +%s)" --argjson wide "$GH_TOKEN_WIDE" '
    def head($n): [split("\n")[] | sub("\r$"; "") | capture("^(?<k>[A-Za-z0-9-]+):[ ]*(?<v>.*)$") | select((.k | ascii_downcase) == $n) | .v] | .[0];
    (head("github-authentication-token-expiration") // "") as $e
    | ([$e | capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}) (?<t>[0-9:]{8})") | "\(.d)T\(.t)Z" | fromdateiso8601] | .[0]) as $at
    | ([$e | capture(" (?<s>[+-])(?<h>[0-9]{2})(?<m>[0-9]{2})$") | (if .s == "-" then 1 else -1 end) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60)] | .[0] // 0) as $off
    | (head("x-oauth-scopes") | if . == null or . == "" then null else (split(",") | map(gsub("^ +| +$"; ""))) end) as $sc
    | {expires:(if $at then ($at + $off | todate) else null end), daysLeft:(if $at then (($at + $off - $now) / 86400 | floor) else null end),
       scopes:$sc, wide:(($sc // []) | map(select(. as $s | $wide | index($s))))}' <<<"$raw"
}

# gh_token_doctor: a line for `doctor --text` only when the token ends within two weeks.
gh_token_doctor() {
  local d; [ -z "${DEPLOYS_NO_GITHUB:-}" ] && command -v gh >/dev/null 2>&1 || return 0
  d="$(gh_token_json 2>/dev/null | jq -r '.daysLeft // empty')" || return 0
  if [ -z "$d" ] || [ "$d" -gt 14 ]; then return 0; fi
  if [ "$d" -lt 0 ]; then echo "FIX  the GitHub token is over   -> gh auth login"; else echo "FIX  the GitHub token ends in $d day(s)   -> gh auth login, or a new token"; fi
}

x_gh_token_main() {
  local warn=14 j d
  while [ $# -gt 0 ]; do
    case "$1" in
      --warn) case "${2:-}" in ''|*[!0-9]*|?????*) die_usage "--warn takes a number of days" ;; esac; warn="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys gh-token [--warn 14] [--json]" ;;
    esac
    shift
  done
  j="$(gh_token_json)" || die "GitHub did not answer (gh auth status says whether you are logged in)."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$j"
  else
    jq -r '(if .expires == null then "The GitHub token has no end date (or GitHub names none)."
        elif .daysLeft < 0 then "The GitHub token is over since \(.expires[0:10])."
        else "The GitHub token ends in \(.daysLeft) day\(if .daysLeft == 1 then "" else "s" end) (\(.expires[0:10]))." end),
      (if .scopes == null then "Its rights are not listed (a fine-grained token or an app)." else "Rights: \(.scopes | join(", "))" end),
      (if (.wide | length) > 0 then "Not needed by Deploy Center: \(.wide | join(", ")). To give them up: gh auth refresh --remove-scopes \(.wide | join(","))" else empty end)' <<<"$j"
  fi
  d="$(jq -r '.daysLeft // empty' <<<"$j")"; [ -z "$d" ] || [ "$d" -gt "$warn" ] || return 1
}
