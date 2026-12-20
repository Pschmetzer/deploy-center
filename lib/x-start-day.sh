# shellcheck shell=bash
# lib/x-start-day.sh — `deploys start-day`: the first look of the day, in one command. Read only, nothing is deployed.
#
#   deploys start-day [--json]
#
# 1. Sign-ins: each platform key (`deploys creds`) and each saved Claude account (signed in or not): status read only.
# 2. Failed builds: every project whose newest build failed (the autofix rule), with the failure kind when the log is
#    at hand, and a pointer to `deploys fix-job <platform> <project>` for the job text.
# 3. Fix sessions: an open autofix pull request per failed project, if there is one (so nobody starts a second fix).
# 4. The Claude account with the most limit left (`deploys best-account`).
# No build, deploy, rollback or message is started; no secret is printed. Sourced by deploys; uses all_json,
# AUTOFIX_FAILED, af_prs, cp_list_json, cp_rank, bestacct_pick, SELF, json.
# x-command: start-day | the first look of the day: sign-ins, failed builds, fix sessions, account with room; reads only | deploys start-day [--json]

x_start_day_main() {
  while [ $# -gt 0 ]; do
    case "$1" in --json) json=1 ;; *) die_usage "Usage: deploys start-day [--json]" ;; esac
    shift
  done
  local creds accts failed best all row repo name rows="[]" open
  creds="$("$SELF" creds --json 2>/dev/null)" || true   # exit 1 = a key is refused; the JSON is still the answer
  local unread=""
  printf '%s' "$creds" | jq -e 'type == "array"' >/dev/null 2>&1 || { creds='[]'; unread="host keys"; }
  creds="$(jq -c 'map({platform, label: (.label // .platform), ok: (.accepted == true), source: (.source // "")})' <<<"$creds")"
  accts='[]'; best=""
  if declare -F cp_list_json >/dev/null; then
    local l; l="$(cp_list_json 2>/dev/null)" || l=''
    accts="$(jq -c 'map({name, active: (.active == true), signedIn: (.loggedIn == true)})' <<<"$l" 2>/dev/null)" && [ -n "$accts" ] \
      || { accts='[]'; unread="$unread${unread:+, }Claude accounts"; }
    best="$(cp_rank <<<"$l" 2>/dev/null | bestacct_pick 2>/dev/null | jq -r '.best // ""' 2>/dev/null)" || best=""
  fi
  af_rule
  local incomplete=false
  # Exit 1 can still carry the providers that could be read: keep them and say the overview is incomplete.
  all="$(af_all 2>/dev/null)" || incomplete=true
  printf '%s' "$all" | jq -e 'type == "array"' >/dev/null 2>&1 || { all='[]'; incomplete=true; }
  failed="$(jq -c "[.[] | select($AUTOFIX_FAILED) | {platform, name, repo: (.repo // null), deployId: (.latestId // null)}]" <<<"$all" 2>/dev/null)" || { failed='[]'; incomplete=true; }
  while IFS= read -r row; do
    [ -n "$row" ] || continue
    repo="$(jq -r '.repo // ""' <<<"$row")"; name="$(jq -r .name <<<"$row")"; open='[]'
    if [ -n "$repo" ] && declare -F af_prs >/dev/null; then open="$(af_prs "$repo" "$name" open 2>/dev/null | jq -c '[.[] | {number, url}]' 2>/dev/null)" && [ -n "$open" ] || open=null; fi
    rows="$(jq -c --argjson r "$row" --argjson o "$open" '. + [$r + {fixPRs: $o}]' <<<"$rows")"
  done < <(jq -c '.[]' <<<"$failed")
  local out
  out="$(jq -cn --argjson c "$creds" --argjson a "$accts" --argjson f "$rows" --arg b "$best" --argjson inc "$incomplete" --arg u "$unread" \
    '{incomplete: $inc, signIns: {platforms: $c, claudeAccounts: $a, unread: $u, problems: ([$c[] | select(.ok | not) | .label] + [$a[] | select(.signedIn | not) | "Claude " + .name])},
      failedBuilds: $f, bestAccount: (if $b == "" then null else $b end)}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '
    "Sign-ins: " + (if (.signIns.problems | length) > 0 then "check " + (.signIns.problems | join(", ")) elif .signIns.unread == "" then "all fine" else "no problem seen" end)
      + (if .signIns.unread != "" then " (could not read: \(.signIns.unread))" else "" end),
    "Failed builds: \(.failedBuilds | length)" + (if .incomplete then " (incomplete: a host could not be read)" else "" end),
    (.failedBuilds[] | "  \(.platform) \(.name)" + (if .fixPRs == null then " — its fix pull requests could not be read" elif (.fixPRs | length) > 0 then " — fix pull request open: #\(.fixPRs[0].number)" else " — no fix session yet: deploys fix-job \(.platform) \(.name)" end)),
    (if .bestAccount != null then "Claude account with the most room: \(.bestAccount)" else "No Claude account has room right now." end),
    "Nothing was deployed or started."' <<<"$out"
}
