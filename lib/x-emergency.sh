# shellcheck shell=bash
# lib/x-emergency.sh — `deploys emergency <project>`: one printable page for whoever stands in: what runs where,
# how to roll back and whom to call.
#
#   deploys emergency <project> [--json]
#
# Markdown from the project's live state (read only) and its card (`deploys card`). It rolls back nothing.
# Sourced by deploys; uses project_row, safe_name, CONFIG_DIR, die, die_usage, json.
# x-command: emergency | a printable page per project for a stand-in: what runs where, how to roll back, whom to call | deploys emergency <project> [--json]

# project_row <project>: the platform's row of one project as JSON, with "platform"
project_row() {
  local j
  safe_name "$1"; resolve "$1"
  j="$(DEPLOYS_ONLY="$PNAME" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json </dev/null)" || die "$PNAME could not be read"
  jq -ce --arg p "$PNAME" --arg id "$PID" --arg pl "$PLAT" '[.[] | select(.id == $id or .name == $p)][0] // empty | . + {platform: $pl}' <<<"$j" || die "$PNAME not found"
}

x_emergency_main() {
  local usage='Usage: deploys emergency <project> [--json]' p="" row card="{}" f out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  row="$(project_row "$p")" || exit 1
  f="$CONFIG_DIR/cards.json"
  [ ! -s "$f" ] || card="$(jq -c --arg p "$p" '.[$p] // {}' "$f" 2>/dev/null)" || card="{}"
  out="$(jq -c --arg p "$p" --argjson c "$card" '{project: $p, platform, repo: (.repo // null), live: (.lastSha // null),
    site: ($c.domain // .domain // .url // null), purpose: ($c.purpose // null), contact: ($c.contact // null)}' <<<"$row")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'def v: if . == null then "not noted" else tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") end;
    "# Emergency sheet: \(.project)", "",
    "- What it is: \(.purpose | v)", "- Site: \(.site | v)", "- Runs on: \(.platform)", "- Code: \(.repo | v)",
    "- Live commit at printing: \(.live | v)", "- Call: \(.contact | v)", "",
    "## Is it down?", "Open the site. Then: `deploys logs \(.project)`", "",
    "## Roll back to the deploy before",
    "1. See what it would do: `deploys rollback \(.project) --dry-run`",
    "2. Roll back (starts at once): `deploys rollback \(.project)`",
    "Without the CLI: sign in at \(.platform), open the project, pick the last deploy that worked and make it live again."' <<<"$out"
}
