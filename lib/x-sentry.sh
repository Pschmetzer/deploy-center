# shellcheck shell=bash
# lib/x-sentry.sh — a finished production deploy told to Sentry: the release (the live commit) and a deploy of it
# (docs.sentry.io/api/releases). Off until a project is set up:
#
#   deploys sentry set <project> --org <slug> --project <slug> [--environment production] [--url https://de.sentry.io]
#   deploys sentry off <project> | list
#   deploys sentry report <project> [--yes]     without --yes only what would be sent
# `deploys verify` also says how many issues are new since the live deploy (token scope event:read); it only informs.
#   pbpaste | deploys sentry set-token | forget-token
#
# A project that is set up is also reported when `deploys watch` (deploy --wait, follow) sees its build become ready.
# Once per project and commit (sentry-sent.json). A report that fails never fails the deploy. The token comes from
# SENTRY_AUTH_TOKEN or the keychain and reaches curl on stdin only. Sourced by deploys; uses CONFIG_DIR, SELF,
# resolve, is_provider, http_call (lib/http.sh), require_write, readonly_from, atomic_write, key_shape_ok, die.
# x-command: sentry | tell Sentry about a finished deploy (release and deploy; off until set up per project) | deploys sentry list | set <p> --org <slug> --project <slug> [--environment <e>] [--url <https url>] | off <p> | report <p> [--yes] | set-token | forget-token

SENTRY_KEYCHAIN="deploy-center-sentry"
SENTRY_USAGE="Usage: deploys sentry list | set <project> --org <slug> --project <slug> [--environment <e>] [--url <https url>] | off <project> | report <project> [--yes] | set-token | forget-token"

sentry_token() {
  if [ -n "${SENTRY_AUTH_TOKEN:-}" ]; then printf '%s' "$SENTRY_AUTH_TOKEN"; return 0; fi
  command -v security >/dev/null 2>&1 || return 0
  security find-generic-password -a "${USER:-$(id -un)}" -s "$SENTRY_KEYCHAIN" -w 2>/dev/null || true
}

# The settings as {project: {org, project, environment, url}}; a damaged file is an error, never "off".
sentry_config() {
  local f="$CONFIG_DIR/sentry.json"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null || { echo "Error: $f could not be read (fix or remove it)." >&2; return 1; }
}

# sentry_send <settings json> <commit>: the release, then its deploy. Its own shell: http_call dies on an error.
sentry_send() (
  local c="$1" sha="$2" base org token
  token="$(sentry_token)"
  [ -n "$token" ] || die "No Sentry token: set SENTRY_AUTH_TOKEN, or pbpaste | deploys sentry set-token"
  key_shape_ok "$token" || die "The Sentry token holds a space or a quote"
  base="$(jq -r .url <<<"$c")"; org="$(jq -r .org <<<"$c")"
  # shellcheck disable=SC2034  # read by http_call (lib/http.sh)
  { HTTP_AUTH="Authorization: Bearer $token"; HTTP_FIX="deploys sentry set-token (scope project:releases or org:ci)"; HTTP_MAX_TIME=15; }
  http_call Sentry POST "$base/api/0/organizations/$org/releases/" "$(jq -c --arg v "$sha" '{version: $v, projects: [.project]}' <<<"$c")" >/dev/null
  http_call Sentry POST "$base/api/0/organizations/$org/releases/$sha/deploys/" "$(jq -c '{environment, projects: [.project]}' <<<"$c")" >/dev/null
)

# sentry_live_sha <platform id> <name>: the full commit the host says it serves, or nothing.
sentry_live_sha() {
  DEPLOYS_ONLY="$2" "$SELF" "$1" json </dev/null 2>/dev/null \
    | jq -r --arg n "$2" '[.[] | select(.name == $n or .id == $n)][0].lastSha // empty | select(test("^[0-9a-f]{7,64}$"))' 2>/dev/null
}

sentry_key() { jq -r --arg s "$2" '"\(.url)|\(.org)/\(.project)@\(.environment)@\($s)"' <<<"$1"; }
sentry_sent() { jq -e --arg k "$1" 'has($k)' "$CONFIG_DIR/sentry-sent.json" >/dev/null 2>&1; }
sentry_remember() {
  local f="$CONFIG_DIR/sentry-sent.json" seen
  seen="$(jq -c 'if type == "object" then . else error end' "$f" 2>/dev/null)" || seen='{}'
  jq -c --arg k "$1" --argjson at "$(date +%s)" '. + {($k): $at}' <<<"${seen:-"{}"}" | atomic_write "$f"
}

# sentry_live <platform id> <name> [<preview>]: called by watch when a build became ready. Says what it did on
# stderr and always returns 0: the deploy is live whatever Sentry answers.
sentry_live() {
  local c sha k
  [ -z "${3:-}" ] && [ -s "$CONFIG_DIR/sentry.json" ] || return 0
  c="$(sentry_config | jq -c --arg p "$2" '.[$p] // empty')" || return 0
  [ -n "$c" ] || return 0
  [ -z "$(readonly_from)" ] || return 0
  ! declare -F team_observer_from >/dev/null || [ -z "$(team_observer_from)" ] || return 0
  sha="$(sentry_live_sha "$1" "$2")" || sha=""
  [ -n "$sha" ] || { echo "Sentry: $1 names no live commit of $2, so nothing was reported." >&2; return 0; }
  k="$(sentry_key "$c" "$sha")"
  ! sentry_sent "$k" || return 0
  if sentry_send "$c" "$sha" >&2; then sentry_remember "$k" || true; echo "Sentry: reported ${sha:0:7} of $2." >&2
  else echo "Sentry: the report of $2 failed; the deploy itself is not affected. Again: deploys sentry report $2 --yes" >&2; fi
  return 0
}

# When what is live went live (Unix seconds): liveAt; else lastAt, which off Vercel is the newest attempt, so
# only when that one is ready.
sentry_live_since() {
  DEPLOYS_ONLY="$2" "$SELF" "$1" json </dev/null 2>/dev/null \
    | jq -r --arg n "$2" --arg plat "$1" '[.[] | select(.name == $n or .id == $n)][0]
        | (.liveAt // (if $plat == "vercel" or .phase == "ready" then .lastAt else null end)) // empty | numbers | floor' 2>/dev/null
}

# How many issues Sentry first saw after <since> (ISO): a number, or "100+" for a full page.
sentry_new_count() (
  local c="$1" since="$2" base org proj env token out
  token="$(sentry_token)"
  [ -n "$token" ] || die "No Sentry token: set SENTRY_AUTH_TOKEN, or pbpaste | deploys sentry set-token"
  key_shape_ok "$token" || die "The Sentry token holds a space or a quote"
  base="$(jq -r .url <<<"$c")"; org="$(jq -r .org <<<"$c")"; proj="$(jq -r .project <<<"$c")"; env="$(jq -r .environment <<<"$c")"
  # shellcheck disable=SC2034  # read by http_call (lib/http.sh)
  { HTTP_AUTH="Authorization: Bearer $token"; HTTP_FIX="deploys sentry set-token (scope event:read)"; HTTP_MAX_TIME=10; }
  out="$(http_call Sentry GET "$base/api/0/projects/$org/$proj/issues/?query=firstSeen%3A%3E$since&environment=$env&limit=100")" || exit 1
  jq -r 'if type == "array" then (if length >= 100 then "100+" else length end) else error("not a list") end' <<<"$out" 2>/dev/null \
    || die "Sentry did not answer with a list of issues"
)

# sentry_new <platform id> <name>: for verify. Only informs: prints one line (stderr with --json), sets SENTRY_NEW
# to {newIssues, since} (newIssues null: unreadable, never 0) or leaves it empty when the project is not set up.
# Always returns 0.
sentry_new() {
  local c since="" at="" n="" line
  SENTRY_NEW=""
  [ -s "$CONFIG_DIR/sentry.json" ] || return 0
  if c="$(sentry_config)"; then
    c="$(jq -c --arg p "$2" '.[$p] // empty' <<<"$c")" || return 0
    [ -n "$c" ] || return 0
    at="$(sentry_live_since "$1" "$2")" || at=""
    if [ -n "$at" ]; then
      since="$(date -u -r "$at" +%Y-%m-%dT%H:%M:%S 2>/dev/null || date -u -d "@$at" +%Y-%m-%dT%H:%M:%S 2>/dev/null)" || since=""
    fi
    if [ -n "$since" ]; then n="$(sentry_new_count "$c" "$since")" || n=""
    else echo "Sentry: $1 does not say when what is live of $2 went live." >&2; fi
  fi
  if [ -n "$n" ]; then line="Sentry: $n new issue$([ "$n" = 1 ] || echo s) since the live deploy (${since/T/ } UTC, $(jq -r .environment <<<"$c"))."
  else line="Sentry: new issues since the deploy could not be read (not the same as none)."; fi
  SENTRY_NEW="$(jq -nc --arg n "$n" --arg s "$since" '{newIssues: (if $n == "" then null elif $n == "100+" then 100 else ($n | tonumber) end),
    atLeast: ($n == "100+"), since: (if $s == "" then null else $s + "Z" end)}')"
  if [ "${json:-0}" = 1 ]; then echo "$line" >&2; else echo "$line"; fi
  return 0
}

x_sentry_main() {
  local verb="${1:-list}" p="" org="" proj="" env="production" url="https://sentry.io" yes=0 all c sha key
  [ "$#" = 0 ] || shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --org) org="${2:-}"; shift ;;
      --project) proj="${2:-}"; shift ;;
      --environment) env="${2:-}"; shift ;;
      --url) url="${2:-}"; url="${url%/}"; shift ;;
      --yes) yes=1 ;;
      -*) die_usage "$SENTRY_USAGE" ;;
      *) [ -z "$p" ] || die_usage "$SENTRY_USAGE"; p="$1" ;;
    esac
    [ "$#" = 0 ] || shift
  done
  case "$verb" in
    set-token)
      if [ -t 0 ]; then printf 'Sentry auth token: ' >&2; IFS= read -rs key || true; echo >&2; else IFS= read -r key || true; fi
      key="$(printf '%s' "$key" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      [ -n "$key" ] || die "Pipe the token in: pbpaste | deploys sentry set-token"
      key_shape_ok "$key" || die "That does not look like a Sentry token"
      # On stdin to `security -i`: the token is never an argument anyone can see.
      printf 'add-generic-password -U -a %s -s %s -w %s\n' "$USER" "$SENTRY_KEYCHAIN" "$key" | security -i >/dev/null \
        || die "Could not save the token in the keychain"
      echo "Sentry token saved." ;;
    forget-token)
      security delete-generic-password -a "$USER" -s "$SENTRY_KEYCHAIN" >/dev/null 2>&1 && echo "Sentry token removed." || echo "No Sentry token was saved." ;;
    list)
      all="$(sentry_config)" || exit 1
      if [ "${json:-0}" = 1 ]; then echo "$all"
      elif [ "$all" = '{}' ]; then echo "No project reports to Sentry. $SENTRY_USAGE"
      else jq -r 'to_entries[] | "\(.key): \(.value.org)/\(.value.project), \(.value.environment), \(.value.url)"' <<<"$all"; fi ;;
    set)
      [ -n "$p" ] && [[ "$org" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] && [[ "$proj" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || die_usage "$SENTRY_USAGE"
      [[ "$env" =~ ^[A-Za-z0-9._-]{1,64}$ ]] || die_usage "--environment takes letters, digits, . _ -"
      [[ "$url" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] || die_usage "--url takes an https address, such as https://de.sentry.io"
      all="$(sentry_config)" || exit 1
      jq --arg p "$p" --arg o "$org" --arg r "$proj" --arg e "$env" --arg u "$url" '.[$p] = {org: $o, project: $r, environment: $e, url: $u}' <<<"$all" \
        | atomic_write "$CONFIG_DIR/sentry.json" || die "Could not write $CONFIG_DIR/sentry.json"
      echo "$p reports to Sentry $org/$proj ($env)."
      [ -n "$(sentry_token)" ] || echo "No token yet: pbpaste | deploys sentry set-token (or SENTRY_AUTH_TOKEN)." ;;
    off)
      [ -n "$p" ] || die_usage "$SENTRY_USAGE"
      all="$(sentry_config)" || exit 1
      jq --arg p "$p" 'del(.[$p])' <<<"$all" | atomic_write "$CONFIG_DIR/sentry.json" || die "Could not write $CONFIG_DIR/sentry.json"
      echo "$p does not report to Sentry." ;;
    report)
      [ -n "$p" ] || die_usage "$SENTRY_USAGE"
      [ "$yes" != 1 ] || require_write "sentry report"
      resolve "$p"
      all="$(sentry_config)" || exit 1
      c="$(jq -c --arg p "$PNAME" '.[$p] // empty' <<<"$all")"
      [ -n "$c" ] || die "$PNAME is not set up for Sentry: deploys sentry set $PNAME --org <slug> --project <slug>"
      sha="$(sentry_live_sha "$PLAT" "$PNAME")" || sha=""
      [ -n "$sha" ] || die "$PLAT names no live commit of $PNAME, so there is nothing to report."
      if [ "$yes" != 1 ]; then
        echo "Would report release ${sha:0:12} and a deploy to $(jq -r '"\(.org)/\(.project) (\(.environment)) at \(.url)"' <<<"$c")."
        echo "Do it: deploys sentry report $PNAME --yes"
        return 0
      fi
      sentry_send "$c" "$sha" || die "The report to Sentry failed"
      sentry_remember "$(sentry_key "$c" "$sha")" || true
      echo "Reported ${sha:0:7} of $PNAME to Sentry." ;;
    *) die_usage "$SENTRY_USAGE" ;;
  esac
}
