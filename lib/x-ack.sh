# shellcheck shell=bash
# lib/x-ack.sh — `deploys ack <project> "why"`: acknowledge a failure, so the others know someone looks at it.
#
# Writes one line to the journal (result "ack", like `deploys note`) and only for a project that fails right now (its
# newest start or failure is a failure, see `deploys failing`). `deploys failing` and `deploys handover` then show the
# failure as acknowledged, with the text; `deploys failing --unacked` leaves it out. The next start or failure of the
# project ends it: a new failure needs a new ack. Nothing is started; the text is refused when it looks like a secret.
# Sourced by deploys; uses journal_file, journal_add, note_text (lib/notes.sh), failing_from (lib/x-failing.sh), die and
# die_usage.
# x-command: ack | acknowledge a failure ("someone looks at it"); failing and handover show it as known | deploys ack <project> "why"

x_ack_main() {
  local name="${1:-}" text jf now hit
  case "$name" in -h|--help) echo "Usage: deploys ack <project> \"why\""; return 0 ;; esac
  [ "$#" -ge 2 ] || die_usage "Usage: deploys ack <project> \"why\""
  shift
  case "$name" in -*) die_usage "Usage: deploys ack <project> \"why\"" ;; *[!A-Za-z0-9._:/@-]*|'') die_usage "A project name has letters, digits and . _ : / @ - only" ;; esac
  text="$(note_text "$*")" || exit 1
  jf="$(journal_all_file)"; now="$(date +%s)"; [ -s "$jf" ] || jf=/dev/null
  hit="$(failing_from "$now" < "$jf" | jq -c --arg n "$name" '[.projects[] | select(.name == $n or .project == $n)]')" || die "Could not read the journal"
  case "$(jq length <<<"$hit")" in
    0) die "$name does not fail now (its newest start or failure worked, or it is not in the journal): nothing to acknowledge. See deploys failing" ;;
    1) ;;
    *) die "$name fails on more than one platform; name one: $(jq -r 'map(.project) | join(", ")' <<<"$hit")" ;;
  esac
  name="$(jq -r '.[0].name' <<<"$hit")"
  # With its platform: an ack of vercel:shop is not one of a failing render:shop (an older ack, platform cli, is by name).
  journal_add "$(jq -r '.[0].platform' <<<"$hit")" "$name" ack "$text"
  if [ "${json:-0}" = 1 ]; then jq -nc --arg n "$name" --arg t "$text" '{ok:true, name:$n, ack:$t}'; else echo "Acknowledged for $name: $text"; fi
}
