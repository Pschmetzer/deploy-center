# shellcheck shell=bash
# lib/x-explain-error.sh — `deploys explain-error <code>`: what an error code of a platform call means and what to do.
#
#   deploys explain-error [<code>] [--json]
#
# The codes are the ones http_call (lib/http.sh) puts in its error line: E-<family>-<HTTP status>, 000 for no answer.
# Without a code: all families. Reads nothing and calls no one. Sourced by deploys; uses die, die_usage, json.
# x-command: explain-error | what an error code of a platform call means (E-AUTH-401) and what to do | deploys explain-error [<code>] [--json]

# family|example|meaning|what to do
EXPLAIN_ERRORS='AUTH|E-AUTH-401|The platform refused the key: wrong, expired or without the permission for this call.|Set it again (deploys <provider> set-key), or check the variable that holds it. deploys doctor --text says which key is affected.
NOTFOUND|E-NOTFOUND-404|The platform has nothing at that address: a project or deploy that was renamed or deleted.|Read the list again (deploys <provider> list) and use the name or id shown there.
RATE|E-RATE-429|Too many calls in a short time. It is asked again by itself; this means the limit stayed.|Wait a minute. Fewer reads at once: DEPLOYS_PARALLEL=2.
SERVER|E-SERVER-503|The platform had a problem (5xx). Reads are asked again by itself, a start never.|Try again later, and look at the status page of the platform. After a start: check deploys status before you start again.
NET|E-NET-000|No answer at all: no network, DNS, a proxy, TLS, or a time limit.|Check the connection. A slow platform: --http-timeout 120. See the call with --debug.
HTTP|E-HTTP-422|The platform refused the request for another reason; its own message follows the code.|Read that message. --debug shows the call (without the key).'

x_explain_error_main() {
  local usage="Usage: deploys explain-error [<code>] [--json]" code="" fam num rows
  while [ "$#" -gt 0 ]; do
    case "$1" in --json) json=1 ;; -*) die_usage "$usage" ;; *) [ -z "$code" ] || die_usage "$usage"; code="$1" ;; esac
    shift
  done
  rows="$EXPLAIN_ERRORS"
  if [ -n "$code" ]; then
    code="$(printf '%s' "$code" | tr '[:lower:]' '[:upper:]')"
    [[ "$code" =~ ^E-([A-Z]+)-([0-9]{3})$ ]] || die_usage "\"$code\" is no error code (like E-AUTH-401). $usage"
    fam="${BASH_REMATCH[1]}"; num="${BASH_REMATCH[2]}"
    rows="$(printf '%s\n' "$EXPLAIN_ERRORS" | awk -F'|' -v f="$fam" -v c="$code" '$1 == f { $2 = c; print $1 "|" $2 "|" $3 "|" $4 }')"
    [ -n "$rows" ] && { [ "$(http_error_code "$num")" = "$code" ] || [ "$code" = E-RATE-403 ]; } || die "No error code $code. All of them: deploys explain-error"
  fi
  if [ "${json:-0}" = 1 ]; then
    printf '%s\n' "$rows" | jq -R -s -c --arg one "$code" 'split("\n") | map(select(. != "") | split("|") | {code:.[1], meaning:.[2], fix:.[3]}) | if $one != "" then .[0] else {errors:.} end'
  else
    printf '%s\n' "$rows" | awk -F'|' '{ print $2 "  " $3 "\n  do: " $4 }'
  fi
}
