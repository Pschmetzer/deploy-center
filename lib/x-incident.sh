# shellcheck shell=bash
# lib/x-incident.sh — `deploys incident [start|end] …`: one command for the first minutes of an incident
# (IDEEN-NEU #168). It does four things, all of which only ever hold things back, and shows them before it does any:
#   1. closes deploys for every day (one `freeze add daily 00:00` rule, reason "incident: …"),
#   2. with --rollback <project>: production of that project back to the deploy before (`deploys rollback <p> --yes`),
#   3. one line in the journal (`deploys note`, on the rolled-back project or --project),
#   4. a postmortem template with the journal of the last 24 hours as its timeline, a Markdown file in the config folder (incidents/<date>-<slug>.md), whose path it prints.
#   deploys incident start "<what is wrong>" [--rollback <project>] [--project <p>] [--yes]
#   deploys incident end [--yes]        removes the rule of 1 again (the rollback is not undone) and adds end and duration to the postmortem
# Without --yes it only prints this plan. The rollback is the one step that changes production: it is only taken when
# --rollback names a project and --yes is there. Telling the team stays yours: `deploys handover` writes the report to send.
# Sourced by deploys; uses SELF, CONFIG_DIR, require_write, atomic_write, die, die_usage.
# x-command: incident | the first minutes of an incident in one step: close all deploys, optionally roll one project back, a journal line, a postmortem template (only with --yes) | deploys incident start "<what>" [--rollback <p>] [--project <p>] [--yes] | end [--yes]

# incident_timeline <project>: the journal lines of that project from the last 24 hours as Markdown rows (time, action, commit, who).
incident_timeline() {
  local jf; jf="$(journal_file 2>/dev/null)" || return 0
  [ -s "$jf" ] || return 0
  jq -rR --arg p "$1" 'fromjson? | select(type == "object" and .name == $p and (.at | type) == "string"
      and ((.at | fromdateiso8601? // 0) >= (now - 86400)))
    | "| \(.at) | \(([.result, .detail] | map(. // "") | map(select(. != "")) | join(": ")) | gsub("[\\r\\n|]"; " ") | .[0:120]) | \((.sha // .commit // "") | tostring | .[0:7]) | \(.by // "") |"' "$jf" 2>/dev/null || true
}
# incident_end_note: appends the end and the duration to the newest postmortem that has none yet.
incident_end_note() {
  local f="" g start now_s dur
  while IFS= read -r g; do   # line by line: the config folder's path may hold a space
    grep -q '^- Started: ' "$g" && ! grep -q '^- Ended: ' "$g" && { f="$g"; break; }
  done < <(ls -1t "$CONFIG_DIR"/incidents/*.md 2>/dev/null)
  [ -n "$f" ] || return 0
  start="$(sed -n 's/^- Started: //p' "$f" | head -n 1)"
  now_s="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  dur="$(jq -nr --arg a "$start" --arg b "$now_s" '(($b | fromdateiso8601) - ($a | fromdateiso8601)) as $d | "\($d / 3600 | floor) h \(($d % 3600) / 60 | floor) min"' 2>/dev/null)" || dur="?"
  { cat "$f"; printf '\n## Ended\n\n- Ended: %s\n- Duration: %s\n' "$now_s" "$dur"; } | atomic_write "$f" && echo "Postmortem: end and duration added to $f"
}

x_incident_main() {
  local sub="${1:-}" what="" rb="" proj="" yes=0 slug f day usage='Usage: deploys incident start "<what is wrong>" [--rollback <project>] [--project <p>] [--yes] | end [--yes]'
  case "$sub" in start|end) shift ;; -h|--help) echo "$usage"; return 0 ;; *) die_usage "$usage" ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      --rollback) [ -n "${2:-}" ] || die_usage "--rollback takes a project"; rb="$2"; shift ;;
      --project) [ -n "${2:-}" ] || die_usage "--project takes a project"; proj="$2"; shift ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) what="${what:+$what }$1" ;;
    esac
    shift
  done
  if [ "$sub" = end ]; then
    if [ "$yes" != 1 ]; then echo "Would remove the rule \"incident\" that closes deploys every day. Do it: deploys incident end --yes"; return 0; fi
    "$SELF" freeze remove --match "daily 00:00" || return
    incident_end_note || true
    return
  fi
  [ -n "$what" ] || die_usage "$usage"
  what="$(printf '%s' "$what" | tr -d '\r\n"\\' | cut -c1-120)"
  [ -n "$proj" ] || proj="$rb"
  [[ -z "$proj" || "$proj" =~ ^[A-Za-z0-9._-]+$ ]] || die_usage "Not a project name: $proj"
  [[ -z "$rb" || "$rb" =~ ^[A-Za-z0-9._-]+$ ]] || die_usage "Not a project name: $rb"
  slug="$(printf '%s' "$what" | tr '[:upper:]' '[:lower:]' | tr -cs 'a-z0-9' '-' | sed 's/^-//; s/-$//' | cut -c1-40)"; [ -n "$slug" ] || slug=incident
  day="$(date +%Y-%m-%d)"; f="$CONFIG_DIR/incidents/$day-$slug.md"
  echo "Incident: $what"
  echo "  1. close deploys every day:        deploys freeze add daily 00:00 --reason \"incident: $what\""
  [ -z "$rb" ] || echo "  2. roll back production of $rb:  deploys rollback $rb --yes"
  [ -z "$proj" ] || echo "  3. one journal line on $proj:    deploys note $proj \"incident: $what\""
  echo "  4. a postmortem template:          $f"
  if [ "$yes" != 1 ]; then echo "Nothing was done. Do it: deploys incident start \"$what\"${rb:+ --rollback $rb} --yes"; return 0; fi
  require_write "incident"
  "$SELF" freeze add daily 00:00 --reason "incident: $what" || die "Could not close deploys; nothing else was done."
  if [ -n "$rb" ]; then "$SELF" rollback "$rb" --yes || echo "The rollback of $rb failed: see the message above; deploys are closed all the same." >&2; fi
  [ -z "$proj" ] || "$SELF" note "$proj" "incident: $what" >/dev/null 2>&1 || true
  mkdir -p "$CONFIG_DIR/incidents"
  if [ ! -e "$f" ]; then
    local tl=""; [ -z "$proj" ] || tl="$(incident_timeline "$proj")"
    [ -n "$tl" ] || tl="(no journal entries of the last 24 hours${proj:+ for $proj}: add the events by hand)"
    printf '# Postmortem: %s\n\n- Date: %s\n- Started: %s\n- Project: %s\n- Rolled back: %s\n\n## What happened\n\n## Impact (who, how long)\n\n## Timeline (journal, last 24 hours)\n\n%s\n\n## Root cause\n\n## What went well / what did not\n\n## Follow-ups (owner, date)\n' \
      "$what" "$day" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${proj:-?}" "$([ -n "$rb" ] && echo "$rb" || echo no)" "$( [ "${tl:0:1}" = "|" ] && printf '| Time (UTC) | Action | Commit | Who |\n|---|---|---|---|\n%s' "$tl" || printf '%s' "$tl")" | atomic_write "$f"
  fi
  echo "Deploys are closed. Postmortem template: $f"
  echo "When it is over: deploys incident end --yes. To tell the team: deploys handover."
}
