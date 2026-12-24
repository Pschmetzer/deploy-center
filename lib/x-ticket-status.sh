# shellcheck shell=bash
# lib/x-ticket-status.sh — `deploys ticket-status`: the Linear or Jira tickets named by the pull requests of a live
# deploy are set to a chosen status. Off until a project is set up.
#
#   deploys ticket-status set <project> --jira https://acme.atlassian.net [--email <e>] --status Done [--auto]
#   deploys ticket-status set <project> --linear --status Done [--auto]
#   deploys ticket-status off <project> | list
#   deploys ticket-status <project> [--yes] [--json]   without --yes a dry run: which tickets would change
#   pbpaste | deploys ticket-status set-token jira|linear | forget-token jira|linear
#
# The pull requests come from the journal (live_last, lib/x-tag-live.sh, confirmed with the host), the ticket keys from
# their titles and commit messages (ticket_keys, lib/x-change.sh). With --auto, `deploys watch` (deploy --wait, follow)
# does it when a production build becomes ready. A failure never fails the deploy. Tokens: JIRA_API_TOKEN /
# LINEAR_API_KEY or the keychain, to curl on stdin only. Jira with --email is Jira Cloud (API 3, email + API token);
# without it a Data Center personal access token (API 2). Sourced by deploys; uses CONFIG_DIR, live_last_or_die,
# CHANGE_KEYS_JQ, http_call (lib/http.sh), require_write, readonly_from, atomic_write, key_shape_ok, die, json.
# x-command: ticket-status | Linear or Jira tickets of the pull requests that went live get a status (off until set up; dry run without --yes) | deploys ticket-status <p> [--yes] [--json] | set <p> (--jira <https url> [--email <e>] | --linear) --status <name> [--auto] | off <p> | list | set-token jira|linear | forget-token jira|linear

TS_USAGE="Usage: deploys ticket-status <project> [--yes] [--json] | set <project> (--jira <https url> [--email <e>] | --linear) --status <name> [--auto] | off <project> | list | set-token jira|linear | forget-token jira|linear"

ts_token() {  # ts_token jira|linear
  if [ "$1" = jira ] && [ -n "${JIRA_API_TOKEN:-}" ]; then printf '%s' "$JIRA_API_TOKEN"; return 0; fi
  if [ "$1" = linear ] && [ -n "${LINEAR_API_KEY:-}" ]; then printf '%s' "$LINEAR_API_KEY"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "deploy-center-$1" -w 2>/dev/null || true
}

ts_config() {
  local f="$CONFIG_DIR/ticket-status.json"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null || { echo "Error: $f could not be read (fix or remove it)." >&2; return 1; }
}

# ts_keys <live_last json>: the ticket keys of its pull requests, one per line. A pull request GitHub cannot be asked
# about still counts with its title, and that is said.
ts_keys() {
  local repo n text
  repo="$(jq -r .repo <<<"$1")"
  text="$(jq -r '.prs[] | .title // empty' <<<"$1")"
  while read -r n; do
    [ -n "$n" ] || continue
    if command -v gh >/dev/null 2>&1; then
      text="$text"$'\n'"$(gh api "repos/$repo/pulls/$n" --jq .title 2>/dev/null)"$'\n'"$(gh api "repos/$repo/pulls/$n/commits?per_page=100" --jq '.[].commit.message' 2>/dev/null)" \
        || echo "Note: the commits of #$n could not be read; only its title counts." >&2
    else echo "Note: without the GitHub CLI (gh) only the titles in the journal are read." >&2; break; fi
  done < <(jq -r '.prs[].n' <<<"$1")
  jq -rn --arg t "$text" "$CHANGE_KEYS_JQ"'$t | ticket_keys | unique[]'
}

# ts_http <settings> <method> <path or ""> [<body>]: one call to the tracker.
ts_http() {
  local c="$1" tr token email
  tr="$(jq -r .tracker <<<"$c")"; token="$(ts_token "$tr")"
  [ -n "$token" ] || die "No $tr token: pbpaste | deploys ticket-status set-token $tr"
  key_shape_ok "$token" || die "The $tr token holds a space or a quote"
  # shellcheck disable=SC2034  # read by http_call (lib/http.sh)
  { HTTP_FIX="deploys ticket-status set-token $tr"; HTTP_MAX_TIME=15; }
  if [ "$tr" = linear ]; then
    # shellcheck disable=SC2034  # read by http_call, like the two below
    HTTP_AUTH="Authorization: $token"
    http_call Linear "$2" "https://api.linear.app/graphql" "${4:-}"
  else
    email="$(jq -r '.email // ""' <<<"$c")"
    # shellcheck disable=SC2034  # read by http_call
    { if [ -n "$email" ]; then HTTP_AUTH="Authorization: Basic $(printf '%s:%s' "$email" "$token" | base64 | tr -d '\n')"
      else HTTP_AUTH="Authorization: Bearer $token"; fi; }
    http_call Jira "$2" "$(jq -r '.url + "/rest/api/" + (if (.email // "") != "" then "3" else "2" end)' <<<"$c")$3" "${4:-}"
  fi
}

# ts_ticket <settings> <key> <apply 0|1>: {key, from, to, state: would|changed|already|failed, why}. Its own shell:
# http_call dies on an error.
ts_ticket() (
  local c="$1" k="$2" apply="$3" tr to r from id q
  tr="$(jq -r .tracker <<<"$c")"; to="$(jq -r .status <<<"$c")"
  out() { jq -nc --arg k "$k" --arg f "${from:-}" --arg t "$to" --arg s "$1" --arg w "${2:-}" \
    '{key: $k, from: (if $f == "" then null else $f end), to: $t, state: $s} + (if $w == "" then {} else {why: $w} end)'; exit 0; }
  if [ "$tr" = linear ]; then
    q='query($id: String!) { issue(id: $id) { id state { name } team { states { nodes { id name } } } } }'
    r="$(ts_http "$c" POST "" "$(jq -nc --arg q "$q" --arg id "$k" '{query: $q, variables: {id: $id}}')" 2>&1)" || out failed "${r:0:200}"
    from="$(jq -r '.data.issue.state.name // empty' <<<"$r" 2>/dev/null)"
    [ -n "$from" ] || out failed "$(jq -r '.errors[0].message // "not found"' <<<"$r" 2>/dev/null)"
  else
    r="$(ts_http "$c" GET "/issue/$k?fields=status" 2>&1)" || out failed "${r:0:200}"
    from="$(jq -r '.fields.status.name // empty' <<<"$r" 2>/dev/null)"
    [ -n "$from" ] || out failed "no status in the answer"
  fi
  [ "$(jq -rn --arg a "$from" --arg b "$to" '($a | ascii_downcase) == ($b | ascii_downcase)')" != true ] || out already
  if [ "$tr" = linear ]; then
    id="$(jq -r --arg t "$to" '[.data.issue.team.states.nodes[] | select((.name | ascii_downcase) == ($t | ascii_downcase)) | .id][0] // empty' <<<"$r")"
    [ -n "$id" ] || out failed "its team has no status \"$to\""
    [ "$apply" = 1 ] || out would
    q='mutation($id: String!, $state: String!) { issueUpdate(id: $id, input: {stateId: $state}) { success } }'
    r="$(ts_http "$c" POST "" "$(jq -nc --arg q "$q" --arg id "$k" --arg s "$id" '{query: $q, variables: {id: $id, state: $s}}')" 2>&1)" || out failed "${r:0:200}"
    [ "$(jq -r '.data.issueUpdate.success // false' <<<"$r" 2>/dev/null)" = true ] || out failed "$(jq -r '.errors[0].message // "Linear did not change it"' <<<"$r" 2>/dev/null)"
  else
    r="$(ts_http "$c" GET "/issue/$k/transitions" 2>&1)" || out failed "${r:0:200}"
    id="$(jq -r --arg t "$to" '($t | ascii_downcase) as $t | [.transitions[] | select((.to.name | ascii_downcase) == $t) | .id][0] // empty' <<<"$r" 2>/dev/null)"
    [ -n "$id" ] || out failed "no transition from \"$from\" to \"$to\""
    [ "$apply" = 1 ] || out would
    r="$(ts_http "$c" POST "/issue/$k/transitions" "$(jq -nc --arg i "$id" '{transition: {id: $i}}')" 2>&1)" || out failed "${r:0:200}"
  fi
  out changed
)

# ts_run <project> <settings> <live_last json> <apply 0|1>: [{key, from, to, state}]. A ticket set for this commit once
# is left alone afterwards (ticket-status-done.json), so a ticket someone reopened stays open.
ts_run() {
  local c="$2" l="$3" apply="$4" f="$CONFIG_DIR/ticket-status-done.json" seen keys k id r rows='[]'
  seen="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || seen='{}'
  [ -n "$seen" ] || seen='{}'
  keys="$(ts_keys "$l")" || return 1
  for k in $keys; do  # keys are [A-Z0-9-] only
    id="$(jq -r --arg k "$k" --argjson l "$l" '"\(.tracker)|\(.url // "")|\($k)|\(.status)|\($l.sha)"' <<<"$c")"
    if jq -e --arg i "$id" 'has($i)' <<<"$seen" >/dev/null; then
      r="$(jq -c --arg k "$k" '{key: $k, from: null, to: .status, state: "done-before"}' <<<"$c")"
    else r="$(ts_ticket "$c" "$k" "$apply")"; fi
    if [ "$apply" = 1 ] && [[ "$(jq -r .state <<<"$r")" =~ ^(changed|already)$ ]]; then
      seen="$(jq -c --arg i "$id" --argjson at "$(date +%s)" '. + {($i): $at}' <<<"$seen")"
      printf '%s\n' "$seen" | atomic_write "$f" || echo "Could not write $f" >&2
    fi
    rows="$(jq -c --argjson r "$r" '. + [$r]' <<<"$rows")"
  done
  echo "$rows"
}

ts_lines() {  # ts_lines <rows>
  jq -r '.[] | "  \(.key): " + (
    if .state == "would" then "\(.from) -> \(.to) (would change)" elif .state == "changed" then "\(.from) -> \(.to)"
    elif .state == "already" then "already \(.to)" elif .state == "done-before" then "set for this deploy before"
    else "not changed: \(.why)" end)' <<<"$1"
}

# ticket_status_live <platform id> <name> [<preview>]: called by watch when a build became ready. Only with --auto;
# talks on stderr and always returns 0.
ticket_status_live() {
  local c l rows
  [ -z "${3:-}" ] && [ -s "$CONFIG_DIR/ticket-status.json" ] || return 0
  c="$(ts_config | jq -c --arg p "$2" '.[$p] // empty | select(.auto)')" || return 0
  [ -n "$c" ] || return 0
  [ -z "$(readonly_from)" ] || return 0
  ! declare -F team_observer_from >/dev/null || [ -z "$(team_observer_from)" ] || return 0
  if ! l="$(live_last_or_die "$2")"; then echo "Tickets of $2 were not touched. Look: deploys ticket-status $2" >&2; return 0; fi
  rows="$(ts_run "$2" "$c" "$l" 1)" || { echo "Tickets of $2 could not be set; the deploy itself is not affected." >&2; return 0; }
  [ "$rows" = '[]' ] || { echo "Tickets of $2:"; ts_lines "$rows"; } >&2
  return 0
}

x_ticket_status_main() {
  local verb="run" p="" tracker="" url="" email="" status="" auto=false yes=0 all c l rows key
  case "${1:-}" in set|off|list|set-token|forget-token) verb="$1"; shift ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --jira) tracker=jira; url="${2:-}"; url="${url%/}"; shift ;;
      --linear) tracker=linear ;;
      --email) email="${2:-}"; shift ;;
      --status) status="${2:-}"; shift ;;
      --auto) auto=true ;;
      --yes) yes=1 ;;
      -*) die_usage "$TS_USAGE" ;;
      *) [ -z "$p" ] || die_usage "$TS_USAGE"; p="$1" ;;
    esac
    [ "$#" = 0 ] || shift
  done
  case "$verb" in
    set-token)
      case "$p" in jira|linear) ;; *) die_usage "$TS_USAGE" ;; esac
      if [ -t 0 ]; then printf '%s token: ' "$p" >&2; IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
      key="$(printf '%s' "$key" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys ticket-status set-token $p"
      key_shape_ok "$key" || die "That does not look like a $p token"
      # On stdin to `security -i`: the token is never an argument anyone can see.
      printf 'add-generic-password -U -a %s -s %s -w %s\n' "$USER" "deploy-center-$p" "$key" | security -i >/dev/null \
        || die "Could not save the token in the keychain"
      echo "$p token saved." ;;
    forget-token)
      case "$p" in jira|linear) ;; *) die_usage "$TS_USAGE" ;; esac
      security delete-generic-password -a "$USER" -s "deploy-center-$p" >/dev/null 2>&1 && echo "$p token removed." || echo "No $p token was saved." ;;
    list)
      all="$(ts_config)" || exit 1
      if [ "${json:-0}" = 1 ]; then echo "$all"
      elif [ "$all" = '{}' ]; then echo "No project sets ticket statuses. $TS_USAGE"
      else jq -r 'to_entries[] | "\(.key): \(.value.tracker)\(if .value.url then " \(.value.url)" else "" end), status \(.value.status)\(if .value.auto then ", automatic" else ", by hand" end)"' <<<"$all"; fi ;;
    set)
      [ -n "$p" ] && [ -n "$tracker" ] && [ -n "$status" ] || die_usage "$TS_USAGE"
      [ "$tracker" != jira ] || [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] || die_usage "--jira takes the https address of the site, such as https://acme.atlassian.net"
      [ "$tracker" = jira ] || url=""
      [ -z "$email" ] || [[ "$email" =~ ^[^[:space:]:\"]+@[^[:space:]:\"]+$ ]] || die_usage "--email takes the address of the Jira account"
      all="$(ts_config)" || exit 1
      jq --arg p "$p" --arg t "$tracker" --arg u "$url" --arg e "$email" --arg s "$status" --argjson a "$auto" \
        '.[$p] = ({tracker: $t, status: $s, auto: $a} + (if $u == "" then {} else {url: $u} end) + (if $e == "" or $t != "jira" then {} else {email: $e} end))' <<<"$all" \
        | atomic_write "$CONFIG_DIR/ticket-status.json" || die "Could not write $CONFIG_DIR/ticket-status.json"
      echo "$p: tickets that go live become \"$status\" in $tracker$([ "$auto" = true ] && echo ", automatically once watch sees the build ready" || echo " when you run: deploys ticket-status $p --yes")."
      [ -n "$(ts_token "$tracker")" ] || echo "No token yet: pbpaste | deploys ticket-status set-token $tracker" ;;
    off)
      [ -n "$p" ] || die_usage "$TS_USAGE"
      all="$(ts_config)" || exit 1
      jq --arg p "$p" 'del(.[$p])' <<<"$all" | atomic_write "$CONFIG_DIR/ticket-status.json" || die "Could not write $CONFIG_DIR/ticket-status.json"
      echo "$p sets no ticket statuses." ;;
    run)
      [ -n "$p" ] || die_usage "$TS_USAGE"
      p="${p#*:}"
      all="$(ts_config)" || exit 1
      c="$(jq -c --arg p "$p" '.[$p] // empty' <<<"$all")"
      [ -n "$c" ] || die "$p is not set up: deploys ticket-status set $p --linear|--jira <url> --status <name>"
      [ "$yes" != 1 ] || require_write "ticket-status"
      l="$(live_last_or_die "$p")" || exit 1
      rows="$(ts_run "$p" "$c" "$l" "$yes")" || die "Could not read the tickets"
      if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$p" --argjson r "$rows" --argjson d "$([ "$yes" = 1 ] && echo false || echo true)" '{project: $p, dryRun: $d, tickets: $r}'
      elif [ "$rows" = '[]' ]; then echo "The pull requests of the newest deploy of $p name no ticket."
      else ts_lines "$rows"; [ "$yes" = 1 ] || echo "Nothing was changed. Do it: deploys ticket-status $p --yes"; fi
      [ "$(jq '[.[] | select(.state == "failed")] | length' <<<"$rows")" = 0 ] ;;
  esac
}
