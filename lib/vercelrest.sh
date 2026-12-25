# shellcheck shell=bash
# Vercel's REST API without the `vercel` CLI, for providers/vercel.sh and the costs. Sourced by deploys;
# uses vercel_token (providers/vercel.sh).

# REST instead of the CLI: DEPLOYS_VERCEL_REST=1, or no CLI on this machine (no Node needed then); =0 keeps the CLI.
# Only with curl and a token: the CLI login cannot be used this way.
vercel_use_rest() {
  case "${DEPLOYS_VERCEL_REST:-}" in 0) return 1 ;; 1) ;; *) ! type -P vercel >/dev/null 2>&1 || return 1 ;; esac
  command -v curl >/dev/null 2>&1 && [ -n "$(vercel_token)" ]
}

# vercel_rest <path> [--method M] [--input file] [--dangerously-skip-permissions]: the same call as
# `vercel api`, straight to api.vercel.com with the token: no Node start per call, no CLI login state.
# Chosen by vercel_use_rest. The token goes to curl on stdin as a
# config line, never as an argument (ps would show it). Prints the body; a non-2xx answer fails with
# the API's own error message on stderr.
vercel_rest() {
  local path="$1" m=GET inp="" t out code rc=0; shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --method) m="$(echo "${2:-GET}" | tr '[:lower:]' '[:upper:]')"; shift ;;
      --input) inp="${2:-}"; shift ;;
    esac
    shift
  done
  t="$(vercel_token)"; [ -n "$t" ] || { echo "vercel: no token for the REST API" >&2; return 1; }
  out="$(mktemp)"
  code="$(printf 'header = "Authorization: Bearer %s"\n' "$t" \
    | curl -sS -K - --max-time "${VERCEL_TIMEOUT:-60}" -X "$m" ${inp:+--data-binary "@$inp" -H "Content-Type: application/json"} \
        -o "$out" -w '%{http_code}' "https://api.vercel.com$path" 2>"$out.err")" || rc=$?
  if [ "$rc" = 0 ] && [ "${code:0:1}" = 2 ]; then cat "$out"; rm -f "$out" "$out.err"; return 0; fi
  local r; r="$(jq -r '.error.message // empty' "$out" 2>/dev/null | head -n 1 | cut -c1-300)"
  [ -n "$r" ] || r="$(head -n 1 "$out.err" 2>/dev/null | cut -c1-300)"
  echo "vercel: ${r:-curl exit $rc} (HTTP ${code:-000})" >&2
  rm -f "$out" "$out.err"; return 1
}
