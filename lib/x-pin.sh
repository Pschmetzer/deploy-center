# shellcheck shell=bash
# lib/x-pin.sh — `deploys pin`: remember a known-good commit per project, for the day a deploy goes wrong.
#
#   deploys pin <project> <sha> ["note"]    remember that commit (7 to 40 hex characters) as known good
#   deploys pin <project> --live ["note"]   the commit of the newest production deploy that worked (from the journal)
#   deploys pin [list] [--json]             every pin, newest first
#   deploys pin <project> [--json]          the pin of one project
#   deploys pin <project> --remove          forget it
#   deploys pin restore <project> [--yes]   back to the pin: a rollback to its deploy when the journal knows the
#                                           deploy id, else a new build of that commit (deploy --sha); without --yes
#                                           it only says what it would do
#
# The pins live in pins.json as {"<project>": {"sha", "deployId", "platform", "note", "at"}}. `rollback --dry-run`
# and the Mac app's rollback question name the pin. Nothing starts without --yes. Sourced by deploys; uses CONFIG_DIR,
# journal_file, note_text (lib/notes.sh), file_lock, file_unlock, atomic_write, SELF, die, die_usage, json.
# x-command: pin | remember a known-good commit per project; restore goes back to it (only with --yes) | deploys pin <project> <sha>|--live ["note"] | <project> --remove | restore <project> [--yes] | [list] [--json]

pin_file() { echo "$CONFIG_DIR/pins.json"; }
pin_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# pin_all: every pin as an object; {} without a file or with a damaged one.
pin_all() {
  local f; f="$(pin_file)"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -c 'if type == "object" then with_entries(select((.value | type) == "object" and (.value.sha | type) == "string")) else {} end' "$f" 2>/dev/null || echo '{}'
}

# pin_get <project>: the pin of that project (also when it was pinned as <platform>:<name> or by its bare name), or nothing.
pin_get() {
  local n="$1" bare="${1#*:}"
  pin_all | jq -c --arg n "$n" --arg b "$bare" '(.[$n] // .[$b] // (to_entries | map(select((.key | sub("^[a-z0-9-]+:"; "")) == $b)) | .[0].value)) // empty'
}

# pin_line <project>: one line for rollback --dry-run and the like ("" without a pin).
pin_line() {
  local p; p="$(pin_get "$1")"; [ -n "$p" ] || return 0
  jq -r '"  known good  \(.sha[0:7])\(if .note then " (\(.note))" else "" end), pinned \(.at | strftime("%Y-%m-%d")) — back to it: deploys pin restore '"$1"'"' <<<"$p"
}

# pin_write <project> <JSON object|""> : sets or clears one pin under a lock.
pin_write() {
  local f l="" rc=0; f="$(pin_file)"
  file_lock "$f" && l=1
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    cp "$f" "$f.bak" || { [ -z "$l" ] || file_unlock "$f"; return 1; }
    echo "$f was damaged: it is kept as $f.bak, the pins start new." >&2
  fi
  { pin_all | jq -c --arg n "$1" --arg v "$2" 'if $v == "" then del(.[$n]) else . + {($n): ($v | fromjson)} end' | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

# pin_live <project>: {sha, deployId, platform} of the newest production deploy of it that worked, from the journal.
pin_live() {
  local jf bare="${1#*:}"; jf="$(journal_file)"
  [ -s "$jf" ] || return 1
  jq -c --arg n "$1" --arg b "$bare" 'select((.name == $n or .name == $b) and (.result == "live" or .result == "forced" or .result == "rollback")
      and (.sha | type) == "string" and (.sha | length) >= 7) | {sha, deployId:(.deployId // null), platform:(.platform // null)}' "$jf" 2>/dev/null | tail -n 1 | grep . || return 1
}

pin_list() {
  local all; all="$(pin_all)"
  if [ "${json:-0}" = 1 ]; then jq -c '[to_entries[] | {project:.key} + .value] | sort_by(-(.at // 0))' <<<"$all"; return 0; fi
  if [ "$(jq length <<<"$all")" = 0 ]; then echo "No pins. Remember a known-good commit: deploys pin <project> --live"; return 0; fi
  jq -r 'to_entries | sort_by(-(.value.at // 0))[] | "  \(.key)\t\(.value.sha[0:7])\t\(.value.at | strftime("%Y-%m-%d"))\t\(.value.note // "")"' <<<"$all" |
    while IFS=$'\t' read -r n s d t; do printf '%-30s %s  %s  %s\n' "$n" "$s" "$d" "$t"; done
}

pin_restore() {
  local p="" yes=0 pin sha id plat
  while [ "$#" -gt 0 ]; do
    case "$1" in --yes|-y) yes=1 ;; -*) die_usage "Unknown option $1. Usage: deploys pin restore <project> [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys pin restore <project> [--yes]"; p="$1" ;; esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys pin restore <project> [--yes]"
  pin="$(pin_get "$p")"; [ -n "$pin" ] || die "$p has no pin. Set one: deploys pin $p --live"
  sha="$(jq -r .sha <<<"$pin")"; id="$(jq -r '.deployId // ""' <<<"$pin")"; plat="$(jq -r '.platform // ""' <<<"$pin" | tr 'A-Z' 'a-z')"
  if [ "$yes" != 1 ]; then
    if [ -n "$id" ]; then echo "deploys pin restore $p --yes would roll production back to deploy $id (commit ${sha:0:7}); nothing builds."
    else echo "deploys pin restore $p --yes would build commit ${sha:0:7} again and put it live (deploy --sha; costs one build)."; fi
    echo "Nothing was started."; return 0
  fi
  if [ -n "$id" ]; then
    case "$plat" in ''|*[!a-z0-9-]*) exec "$SELF" rollback "$p" "$id" ;; *) exec "$SELF" rollback "$plat:${p#*:}" "$id" ;; esac
  fi
  exec "$SELF" deploy "$p" --sha "$sha"
}

x_pin_main() {
  local p="" sha="" live=0 remove=0 note="" pin now
  case "${1:-}" in
    ""|list|--list) [ "$#" -le 1 ] || die_usage "Usage: deploys pin [list] [--json]"; pin_list; return 0 ;;
    restore) shift; pin_restore "$@"; return $? ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --live) live=1 ;;
      --remove|--undo) remove=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys pin <project> <sha>|--live [\"note\"] | <project> --remove" ;;
      *) if [ -z "$p" ]; then p="$1"
         elif [ "$live" = 0 ] && [ -z "$sha" ] && [[ "$1" =~ ^[0-9a-fA-F]{7,40}$ ]]; then sha="$1"
         elif [ -z "$note" ]; then note="$1"
         else die_usage "Usage: deploys pin <project> <sha>|--live [\"note\"] (put the note in quotes)"; fi ;;
    esac
    shift
  done
  case "$p" in *[!A-Za-z0-9._:/@-]*) die "A project name has letters, digits and . _ : / @ - only" ;; esac
  if [ "$remove" = 1 ]; then
    [ -n "$(pin_get "$p")" ] || { echo "$p has no pin."; return 0; }
    pin_write "$p" "" || die "Could not write $(pin_file)"
    echo "The pin of $p is forgotten."; return 0
  fi
  if [ "$live" = 0 ] && [ -z "$sha" ]; then
    [ -z "$note" ] || die_usage "\"$note\" is no commit (7 to 40 hex characters). Usage: deploys pin <project> <sha>|--live [\"note\"]"
    pin="$(pin_get "$p")"
    if [ "${json:-0}" = 1 ]; then if [ -n "$pin" ]; then jq -c --arg p "$p" '{project:$p} + .' <<<"$pin"; else echo null; fi; return 0; fi
    if [ -n "$pin" ]; then pin_line "$p"; else echo "$p has no pin. Set one: deploys pin $p --live"; fi
    return 0
  fi
  [ -z "$note" ] || note="$(note_text "$note")" || exit 1
  now="$(pin_now)"
  if [ "$live" = 1 ]; then
    pin="$(pin_live "$p")" || die "The journal has no production deploy of $p that worked with its commit. Name the commit: deploys pin $p <sha>"
  else
    pin="$(jq -nc --arg s "$(printf '%s' "$sha" | tr 'A-F' 'a-f')" '{sha:$s, deployId:null, platform:null}')"
  fi
  pin="$(jq -c --arg t "$note" --argjson at "$now" '. + {note:(if $t == "" then null else $t end), at:$at}' <<<"$pin")"
  pin_write "$p" "$pin" || die "Could not write $(pin_file)"
  if [ "${json:-0}" = 1 ]; then jq -c --arg p "$p" '{ok:true, project:$p} + .' <<<"$pin"; return 0; fi
  echo "Pinned $(jq -r '.sha[0:7]' <<<"$pin") as known good for $p. Back to it later: deploys pin restore $p --yes"
}
