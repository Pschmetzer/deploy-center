# shellcheck shell=bash
# lib/x-leak-check.sh — `deploys leak-check <domain|project>`: does the live site hand out what it should not?
#
#   deploys leak-check <domain|project> [--json]
#
# Asks for /.env and /.git/HEAD, reads the home page and up to 20 of its own scripts, and looks for reachable source
# maps, secret or Stripe test keys and localhost addresses in them. GET requests only. Exit 1 with findings, 2 when the
# site did not answer. Sourced by deploys; uses die, die_usage, json.
# x-command: leak-check | are .env, .git or source maps public, or test keys in the live scripts (exit 1: findings) | deploys leak-check <domain|project> [--json]

leak_get() { curl -fsSL --max-time 15 --max-filesize 8000000 --proto '=http,https' "$1" 2>/dev/null; }

x_leak_check_main() {
  local usage="Usage: deploys leak-check <domain|project> [--json]" d="" base page body src url found="" n=0 out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$d" ] || die_usage "$usage"; d="$1" ;;
    esac
    shift
  done
  [ -z "$d" ] || d="$(probe_domain "$d")" || return 1
  d="${d#https://}"; d="${d%/}"
  [[ "$d" =~ ^[A-Za-z0-9.-]+(:[0-9]+)?$ ]] || die_usage "$usage"
  base="https://$d"
  page="$(leak_get "$base/")" || { echo "Error: $d did not answer" >&2; return 2; }
  leak_add() { found+="$1"$'\t'"$2"$'\n'; }
  body="$(leak_get "$base/.env" | head -c 4000)" || true
  ! grep -qE '^(export )?[A-Z][A-Z0-9_]{2,}=' <<<"$body" || leak_add env /.env
  body="$(leak_get "$base/.git/HEAD" | head -c 200)" || true
  ! grep -qE '^(ref: refs/|[0-9a-f]{40}$)' <<<"$body" || leak_add git /.git/HEAD
  # the page's own scripts only: a full address counts when it is on this domain
  while IFS= read -r src; do
    case "$src" in
      "$base"/*) url="$src" ;;
      //*|*://*) continue ;;
      /*) url="$base$src" ;;
      *) url="$base/$src" ;;
    esac
    n=$((n+1)); [ "$n" -le 20 ] || break
    body="$(leak_get "$url")" || continue
    ! grep -qE '(sk|rk)_(live|test)_[A-Za-z0-9]{16}' <<<"$body" || leak_add secretKey "${url#"$base"}"
    ! grep -qE 'pk_test_[A-Za-z0-9]{16}' <<<"$body" || leak_add testKey "${url#"$base"}"
    ! grep -qE '["'"'"'`]https?://(localhost|127\.0\.0\.1):[0-9]+' <<<"$body" || leak_add localhost "${url#"$base"}"
    # a map counts only when it really is one: many hosts answer every path with the home page
    body="$(leak_get "${url%%\?*}.map" | head -c 300)" || true
    ! grep -q '"version"[[:space:]]*:[[:space:]]*3' <<<"$body" || leak_add sourceMap "${url#"$base"}.map"
  done < <(grep -oE '<script[^>]+src=["'"'"'][^"'"'"']+' <<<"$page" | sed -E 's/.*src=["'"'"']//')
  out="$(printf '%s' "$found" | jq -Rnc --arg d "$d" --argjson n "$((n > 20 ? 20 : n))" \
    '{domain: $d, scripts: $n, findings: [inputs | split("\t") | {kind: .[0], path: .[1]}]}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '{env: "environment file is public", git: "git folder is public", sourceMap: "source map is public",
      secretKey: "secret key in a script: replace it now", testKey: "Stripe test key in the live script", localhost: "localhost address in a script"} as $t
      | if .findings == [] then "Nothing found on \(.domain) (\(.scripts) script(s) read)."
        else (.findings[] | "\($t[.kind]): \(.path)") end' <<<"$out"
  fi
  [ -z "$found" ] || return 1
}
