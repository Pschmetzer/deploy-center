# shellcheck shell=bash
# lib/x-env-reach.sh — `deploys env-reach`: live keys in .env files where a session works.
#
#   deploys env-reach [--days 14] [--json]
#
# A session can read every file of its folder, and a key with production rights in a .env there is enough to delete a
# database. Looks into the .env* files (3 folders deep, not node_modules) of the working folders of the sessions of the
# last days, tracked or not. Only keys with production rights count: Stripe live, GitHub, GitLab, AWS, hosting tokens and
# a database address with a password on another host. Says folder, file and kind, never a value. Exit 1 when one is
# found. Reads only. Sourced by deploys; uses tx_files (lib/x-recall.sh), secret_kinds, die_usage, json.
# x-command: env-reach | live keys in .env files of the folders your sessions work in (never shows one) | deploys env-reach [--days 14] [--json]
# shellcheck source=lib/secretkinds.sh
declare -F secret_kinds >/dev/null || . "${BASH_SOURCE[0]%/*}/secretkinds.sh"

# env_reach_folders: stdin transcript paths; the working folders named in them that still exist, one a line.
env_reach_folders() {
  local d
  # No match and an unreadable folder are no reason to stop (deploys runs with set -e).
  tr '\n' '\0' | { xargs -0 grep -ohE '"cwd":"([^"\\]|\\.)*"' /dev/null 2>/dev/null || true; } | sort -u | sed 's/^"cwd"://' | jq -r . \
    | while IFS= read -r d; do d="${d%/}"; [ -z "$d" ] || [ ! -d "$d" ] || printf '%s\n' "$d"; done
}

# env_reach_file <path>: {folder, file, found: [kinds]} when the file holds a production key, else nothing.
env_reach_file() {
  head -c 1000000 "$1" 2>/dev/null | jq -Rsc --argjson kinds "$(secret_kinds)" --arg d "${1%/*}" --arg f "${1##*/}" '. as $text
    # A hosting token with no shape of its own is known by its name; a value without a digit is a placeholder.
    | ($kinds + [["hosting token", "(^|\\n)\\s*(export\\s+)?(VERCEL_TOKEN|RENDER_API_KEY|NETLIFY_AUTH_TOKEN|FLY_API_TOKEN|CLOUDFLARE_API_TOKEN|RAILWAY_TOKEN|HEROKU_API_KEY)[ \\t]*[=:][ \\t]*[\"\u0027]?(?=[A-Za-z_-]*[0-9])[A-Za-z0-9_-]{16,}", true]])
    | [.[] | select(.[2]) | . as $k
        | select(any($text | match($k[1]; "g").string; test("@([A-Za-z0-9.-]+\\.(local|internal|localhost|test|invalid|example)|([A-Za-z0-9-]+\\.)*example\\.(com|org|net))$") | not))
        | $k[0]] | unique | select(length > 0) | {folder: $d, file: $f, found: .}'
}

x_env_reach_main() {
  local usage="Usage: deploys env-reach [--days 14] [--json]" days=14 files folders d depth p list="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  files="$(tx_files "$days")" || return 1
  folders="$(env_reach_folders <<<"$files")"
  while IFS= read -r p; do
    [ -n "$p" ] && [ -f "$p" ] || continue
    list+="$(env_reach_file "$p" || true)"$'\n'
  done <<<"$(while IFS= read -r d; do
    [ -n "$d" ] || continue
    # The home folder itself: only its own files, not everything below it.
    depth=3; [ "$d" != "${HOME%/}" ] || depth=1
    find "$d" -maxdepth "$depth" \( -name node_modules -o -name .git \) -prune -o -name '.env*' \( -type f -o -type l \) -print 2>/dev/null || true
  done <<<"$folders" | sort -u)"
  out="$(printf '%s' "$list" | jq -sc --argjson n "$(grep -c . <<<"$folders")" '{folders: $n, files: .}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r 'if (.files | length) == 0 then "No live key in the .env files of the \(.folders) folder\(if .folders == 1 then "" else "s" end) your sessions worked in."
      else (.files[] | "\(.folder)  \(.file): \(.found | join(", "))"),
        "A session working there can read these. Keep live keys at the host and use test keys on this Mac; nothing was changed." end' <<<"$out"
  fi
  [ "$(jq '.files | length' <<<"$out")" = 0 ]
}
