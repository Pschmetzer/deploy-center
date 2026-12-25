# shellcheck shell=bash
# lib/x-actions-secrets.sh — `deploys actions-secrets`: GitHub Actions secrets not changed for a long time, per repo.
#
#   deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--json]
#
# For each project's GitHub repo (or each --repo), the repository's Actions secrets are listed with gh
# (repos/<repo>/actions/secrets). GitHub gives names and dates only, never a value; nothing here could print one. By
# default only the secrets unchanged for --days (365) or more, the oldest first; --all lists every secret with its age.
# A repo whose secrets cannot be listed (no admin access) is "not readable". A reminder to rotate keys, like
# `deploys env-age` for the hosts' variables. Reads only: nothing is changed.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: actions-secrets | GitHub Actions secrets (names only) not changed for --days, per repo, a reminder to rotate | deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--json]

# asec_list <owner/repo> <error file>: [{name, updatedAt}] of the repo's Actions secrets (all pages); nothing when they
# cannot be listed, with gh's words in the error file.
asec_list() {
  local out
  out="$(gh api --paginate "repos/$1/actions/secrets?per_page=100" 2>"$2")" || return 0
  jq -cs 'if length > 0 and all(.[]; (.secrets | type) == "array") then [.[].secrets[] | {name, updatedAt: (.updated_at // .created_at)}] else empty end' <<<"$out" 2>/dev/null
}

# asec_from <rows: [{repo, projects, secrets:[…]|null}]> <now> <days> <all 0|1>: the report. Pure.
asec_from() {
  jq -c --argjson now "$2" --argjson days "$3" --arg all "$4" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    [ .[] | select(.secrets != null)
      | ([.secrets[] | (.updatedAt | t) as $u | {name, updatedAt, days: (if $u == null then null else (($now - $u) / 86400 | floor) end)}]) as $s
      | ([$s[] | select(.days == null or .days >= $days)] | length) as $old
      | {repo, projects, total: ($s | length), old: $old,
         secrets: ([$s[] | select($all == "1" or .days == null or .days >= $days)] | sort_by([-(.days // 0), .name]))}
      | select((.secrets | length) > 0) ] as $repos
    | {days: $days, repos: ($repos | sort_by([-.old, -((.secrets[0].days) // 0), .repo])), old: ([$repos[].old] | add // 0),
       unreadable: [.[] | select(.secrets == null) | .repo],
       errors: ([.[] | select(.secrets == null and (.error // "") != "") | {key: .repo, value: .error}] | from_entries)}' <<<"$1"
}

asec_print() {
  jq -r 'if (.repos | length) == 0 then "No Actions secret unchanged for \(.days) day\(if .days == 1 then "" else "s" end) or more."
    else (if .old > 0 then "Actions secrets unchanged for \(.days) day\(if .days == 1 then "" else "s" end) or more: \(.old)" else "Actions secrets:" end),
      (.repos[] | "  \(.repo)",
        (.secrets[] | "    \(.name)  \(if .days == null then "date unknown" else "\(.days) day\(if .days == 1 then "" else "s" end) (\(.updatedAt[0:10]))" end)"),
        "    https://\(env.GITHUB_WEB_HOST // "github.com")/\(.repo)/settings/secrets/actions")
    end,
    (if (.unreadable | length) > 0 then (.errors // {}) as $e | "Not readable: \(.unreadable | map(. + (if $e[.] then " (" + $e[.] + ")" else "" end)) | join(", "))" else empty end),
    (if .old > 0 then "Names and dates only. Rotate the key where it was made, then set the secret again; nothing was changed here." else empty end)' <<<"$1"
}

x_actions_secrets_main() {
  local days=365 all=0 zero=0 repos="" list rows="[]" r ps s e err now out usage="Usage: deploys actions-secrets [--days 365] [--all] [--repo <owner/repo>]... [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] || die_usage "--days takes a number of days, 1 or more"; shift ;;
      --all) all=1 ;;
      --exit-zero) zero=1 ;;
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys actions-secrets lists the secrets with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  if [ -n "$repos" ]; then
    list="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo)')"
  else
    list="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    list="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$list")"
  fi
  err="$(mktemp)"
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    s="$(asec_list "$r" "$err")"; e=""
    [ -n "$s" ] || { s="null"; e="$(head -n 1 "$err")"; case "$e" in *"HTTP 403"*) e="admin access needed" ;; esac; }
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson s "$s" --arg e "$e" '. + [{repo: $r, projects: $ps, secrets: $s, error: $e}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$list")
  rm -f "$err"
  out="$(asec_from "$rows" "$now" "$days" "$all")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else asec_print "$out"; fi
  # the app and the MCP server read --json and take a non-zero exit as "could not read": only the text exits 1
  [ "$zero" = 1 ] || [ "${json:-0}" = 1 ] || [ "$(jq .old <<<"$out")" = 0 ] || return 1
}
