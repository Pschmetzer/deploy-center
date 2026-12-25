# shellcheck shell=bash
# lib/x-explain-error.sh — `deploys explain-error`: what an error of a host or of deploys means and what to do.
#
#   deploys explain-error                      the list
#   deploys explain-error 429                  by HTTP code, by the "code" of --json, or as E-RATE-429
#   deploys explain-error "Render GET /services -> HTTP 429 (…)"   the whole message, as it was printed
#   --json                                     a list of {code, http, retry, title, meaning, fix}
#
# Reads nothing and calls nobody: the texts are in this file. `deploys exit-codes` explains the exit codes.
# x-command: explain-error | what an error of a host means (401, 429, no answer …) and what to do; takes the code or the whole message | deploys explain-error [<code>|"<message>"] [--json]

# explain_error_rows: "<code of --json>|<HTTP codes>|<retry: yes, wait, no>|<title>|<meaning>|<what to do>"
explain_error_rows() {
  cat <<'ROWS'
auth|401|no|not logged in|The host does not know the key: it is missing, mistyped, expired or was revoked.|Look with `deploys creds`, make a new key at the host and store it with `deploys <host> set-key`.
auth|403|no|not allowed|The host knows the key, but it may not do this: too few rights, the wrong team or account. GitHub also answers its rate limit this way; the message then says "rate limit".|Check the rights of the key and the team (`deploys creds`, `deploys where`).
not_found|404|no|not found|The project, service or deploy does not exist under this name, or the key must not see it.|`deploys list --refresh` reads the names again. Renamed or deleted at the host?
error|400,422|no|the request was refused|The host understood the call but not its content: an option it does not take, or a value out of range.|Read the end of the message: the host names the field. Run it again with `--debug` to see the call.
conflict|409|wait|something is in the way|Another deploy or change is running for this project, or it is locked.|Wait for the running one (`deploys watch <project>`), then try again.
error|402|no|a paid feature or an unpaid bill|The plan does not include this, or the account is on hold.|Look at the billing page of the host.
limit|429|wait|rate limit|Too many calls in a short time, from this Mac or from anything else that uses the same account. deploys waits up to a minute by itself and asks again.|Wait a few minutes. `DEPLOYS_PARALLEL=2` asks fewer things at once.
error|500,502,503,504|yes|the host has a problem|The host failed or is overloaded. Reads were asked again already; a start was not, because it may have arrived.|Look at the host's status page, then at `deploys status` before you start a deploy again.
network|000|yes|no answer|Nothing came back: no network, DNS, a proxy, a TLS problem or a timeout.|Check the network and the clock. Slow line: `DEPLOYS_HTTP_TIMEOUT=120`.
usage||no|a wrong call|An option or argument deploys does not know, or one that is missing.|`deploys help <command>` shows how it is written.
ROWS
}

# explain_error_find <code or message>: the rows that fit, best guess only for a message.
explain_error_find() {
  local q up http="" word=""
  q="$1"; up="$(printf '%s' "$q" | LC_ALL=C tr '[:lower:]' '[:upper:]')"
  case "$up" in
    [0-9][0-9][0-9]) http="$up" ;;
    E-[A-Z]*-[0-9][0-9][0-9]) http="${up##*-}" ;;
    *HTTP\ [0-9][0-9][0-9]*) http="${up#*HTTP }"; http="${http:0:3}" ;;
    AUTH|LIMIT|NETWORK|CONFLICT|NOT_FOUND|USAGE|ERROR) word="$(printf '%s' "$up" | LC_ALL=C tr '[:upper:]' '[:lower:]')" ;;
    *RATE\ LIMIT*) word=limit ;; *"NO ANSWER"*|*"TIMED OUT"*|*"COULD NOT RESOLVE"*) word=network ;;
    *"NOT LOGGED IN"*|*"WRONG OR EXPIRED"*) word=auth ;; *"UNKNOWN OPTION"*|*"UNKNOWN COMMAND"*|*USAGE:*) word=usage ;;
  esac
  # GitHub's 403 for a used-up budget is a limit, not a missing right.
  case "$http:$up" in 403:*"RATE LIMIT"*|403:*E-RATE-*) http=429 ;; esac
  # A code of the 500s that is not listed means the same as 500.
  case "$http" in 500|502|503|504) ;; 5??) http=500 ;; esac
  explain_error_rows | awk -F'|' -v h="$http" -v w="$word" '
    h != "" { n = split($2, a, ","); for (i = 1; i <= n; i++) if (a[i] == h) print; next }
    w != "" && $1 == w'
}

x_explain_error_main() {
  local q="" rows usage='Usage: deploys explain-error [<code>|"<message>"] [--json]'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -h|--help) echo "  $usage"; return 0 ;;
      --*) die_usage "Unknown option $1. $usage" ;;
      *) q="${q:+$q }$1" ;;
    esac
    shift
  done
  if [ -z "$q" ]; then rows="$(explain_error_rows)"
  else
    rows="$(explain_error_find "$q")"
    [ -n "$rows" ] || die "No explanation for \"$q\". \`deploys explain-error\` lists the ones there are; \`deploys exit-codes\` explains exit codes."
  fi
  if [ "${json:-0}" = 1 ]; then
    jq -Rn '[inputs | split("|") | {code: .[0], http: (.[1] | split(",") | map(select(. != ""))), retry: .[2], title: .[3], meaning: .[4], fix: .[5]}]' <<<"$rows"
    return 0
  fi
  if [ -z "$q" ]; then
    awk -F'|' '{ printf "%-10s %-16s %s\n", $1, ($2 == "" ? "-" : $2), $4 }' <<<"$rows"
    echo; echo "One of them: deploys explain-error 429, or the whole message in quotes."
    return 0
  fi
  awk -F'|' '{ if (NR > 1) print ""
    printf "%s%s: %s\n  %s\n  What to do: %s\n", $1, ($2 == "" ? "" : " (HTTP " $2 ")"), $4, $5, $6
    print "  Try again: " ($3 == "yes" ? "yes, it may pass by itself" : $3 == "wait" ? "yes, after a wait" : "no, not before something was changed") }' <<<"$rows"
}
