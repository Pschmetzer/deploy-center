# shellcheck shell=bash
# lib/x-beta-invite.sh — `deploys beta-invite`: a message draft that sends a preview link to testers and asks for feedback.
#
#   deploys beta-invite <project> --link <https url> [--to Ann,Ben] [--ask "what to look at"] [--json]
#
# Only prints one draft per tester (or one general draft); nothing is sent, shared or opened. The preview link comes from you
# (for example from `deploys preview-links`); a link is accepted only as https://.
# Sourced by deploys; uses safe_name, die, die_usage.
# x-command: beta-invite | draft messages that give testers a preview link and ask for feedback (printed only, never sent) | deploys beta-invite <project> --link <url> [--to Ann,Ben] [--ask "..."] [--json]

x_beta_invite_main() {
  local usage='Usage: deploys beta-invite <project> --link <https url> [--to Ann,Ben] [--ask "what to look at"] [--json]' p="" link="" to="" ask="the main flow, and anything that looks wrong or feels slow"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --link) case "${2:-}" in https://*[!A-Za-z0-9._~:/?#@!\$\&\'\(\)*+,\;=%-]*|https://) die_usage "--link takes an https:// URL without spaces" ;; https://*) link="$2" ;; *) die_usage "--link takes an https:// URL" ;; esac; shift ;;
      --to) [ -n "${2:-}" ] || die_usage "$usage"; to="$2"; shift ;;
      --ask) [ -n "${2:-}" ] || die_usage "$usage"; ask="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] && [ -n "$link" ] || die_usage "$usage"
  safe_name "$p"
  jq -nr --arg p "$p" --arg link "$link" --arg to "$to" --arg ask "$ask" --argjson json "${json:-0}" '
    def c: gsub("[\\x00-\\x1f\\x7f]"; " ");
    ($to | c | split(",") | map(gsub("^ +| +$"; "")) | map(select(length > 0))) as $names
    | ($ask | c | .[0:300]) as $a
    | (if ($names | length) == 0 then [""] else $names end) as $who
    | [$who[] | {to: ., text: "Hi\(if . == "" then "" else " \(.)" end), a new version of \($p | c) is ready to try before it goes live: \($link)\nCould you look at \($a)? Reply here with what you find, even a one-liner helps."}] as $d
    | if $json == 1 then ({project: $p, sent: false, drafts: $d} | tojson)
      else "DRAFTS (nothing is sent):", ($d[] | (if .to == "" then "" else "To: \(.to)\n" end) + .text + "\n") end'
}
