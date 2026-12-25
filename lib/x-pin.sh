# shellcheck shell=bash
# lib/x-pin.sh — `deploys pin`: remember a known-good commit per project, for the day a deploy goes wrong.
#
#   deploys pin <project> <sha> ["note"]    remember that commit (7 to 40 hex characters) as known good, with its
#                                           deploy when the journal has one of that commit
#   deploys pin <project> --live ["note"]   the commit of the newest production deploy that worked (from the journal)
#   deploys pin --all --live ["note"]       the same for every project the journal saw live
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
# x-command: pin | remember a known-good commit per project; restore goes back to it (only with --yes) | deploys pin <project> <sha>|--live ["note"] | --all --live | <project> --remove | restore <project> [--yes] | [list] [--json]

pin_file() { echo "$CONFIG_DIR/pins.json"; }
pin_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# pin_all: every pin as an object; {} without a file or with a damaged one.
pin_all() {
  local f; f="$(pin_file)"
  [ -s "$f" ] || { echo '{}'; return 0; }
  jq -c 'if type == "object" then with_entries(select((.value | type) == "object" and (.value.sha | type) == "string")) else {} end' "$f" 2>/dev/null || echo '{}'
}

# pin_label <platform>: the platform as the journal writes it (the provider's label), in lower case.
pin_label() {
  local l=""; ! is_provider "$1" 2>/dev/null || l="$(meta_str "$1" label 2>/dev/null)"
  printf '%s' "${l:-$1}" | tr 'A-Z' 'a-z'
}

# pin_id <journal platform>: the provider id for it ("Cloudflare Pages" -> cloudflare).
pin_id() {
  local want p; want="$(printf '%s' "$1" | tr 'A-Z' 'a-z')"
  for p in ${PROVIDERS[@]+"${PROVIDERS[@]}"}; do
    [ "$(pin_label "$p")" != "$want" ] || { echo "$p"; return 0; }
  done
  echo "$want"
}

# pin_key <project>: the entry of pins.json that belongs to it, or nothing. <platform>:<name> never takes the pin of
# another platform: that would roll back (or forget) the wrong live project.
pin_key() {
  local n="$1" bare="${1#*:}" pre="" lab=""
  case "$n" in *:*) pre="$(printf '%s' "${n%%:*}" | tr 'A-Z' 'a-z')"; lab="$(pin_label "$pre")" ;; esac
  pin_all | jq -r --arg n "$n" --arg b "$bare" --arg pre "$pre" --arg lab "$lab" '
    def fits: $pre == "" or ((.platform // "") | ascii_downcase) as $p | $p == "" or $p == $pre or $p == $lab;
    if .[$n] then $n
    elif .[$b] and (.[$b] | fits) then $b
    else ([to_entries[] | select((.key | sub("^[a-z0-9-]+:"; "")) == $b)
            | select($pre == "" or ((.value.platform // "") | ascii_downcase) as $p | $p == $pre or $p == $lab) | .key][0] // empty) end'
}

# pin_get <project>: the pin of that project (also when it was pinned as <platform>:<name> or by its bare name), or nothing.
pin_get() {
  local k; k="$(pin_key "$1")"; [ -n "$k" ] || return 0
  pin_all | jq -c --arg k "$k" '.[$k] // empty'
}

# pin_line <project>: one line for rollback --dry-run and the like ("" without a pin).
pin_line() {
  local p; p="$(pin_get "$1")"; [ -n "$p" ] || return 0
  jq -r '"  known good  \(.sha[0:7])\(if .note then " (\(.note))" else "" end), pinned \(.at | if type == "number" then strflocaltime("%Y-%m-%d") else "?" end) — back to it: deploys pin restore '"$1"'"' <<<"$p"
}

# pin_write <project> <JSON object|""> : sets or clears one pin under a lock.
pin_write() {
  local f l="" rc=0; f="$(pin_file)"
  config_lock "$f"; l=1
  if [ -s "$f" ] && ! jq -e 'type == "object"' "$f" >/dev/null 2>&1; then
    cp "$f" "$f.bak" || { [ -z "$l" ] || file_unlock "$f"; return 1; }
    echo "$f was damaged: it is kept as $f.bak, the pins start new." >&2
  fi
  { pin_all | jq -c --arg n "$1" --arg v "$2" 'if $v == "" then del(.[$n]) else . + {($n): ($v | fromjson)} end' | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

# pin_live <project> [<sha>]: {sha, deployId, platform} of the newest production deploy of it that worked, from the
# journal; with <sha> (lower case) the newest one of that commit. <platform>:<name> takes that platform's deploys only.
# Lines that are no JSON are passed over.
pin_live() {
  local jf bare="${1#*:}" pre="" lab=""; jf="$(journal_all_file)"
  [ -s "$jf" ] || return 1
  case "$1" in *:*) pre="$(printf '%s' "${1%%:*}" | tr 'A-Z' 'a-z')"; lab="$(pin_label "$pre")" ;; esac
  jq -Rc --arg n "$1" --arg b "$bare" --arg pre "$pre" --arg lab "$lab" --arg want "${2:-}" 'fromjson? | objects
      | select((.name == $n or .name == $b) and (.result == "live" or .result == "forced" or .result == "rollback")
          and (.sha | type) == "string" and (.sha | length) >= 7)
      | select($want == "" or (.sha | ascii_downcase) as $s | ($s | startswith($want)) or ($want | startswith($s)))
      | select($pre == "" or ((.platform // "") | ascii_downcase) as $p | $p == $pre or $p == $lab)
      | {sha, deployId:(.deployId // null), platform:(.platform // null)}' "$jf" 2>/dev/null | tail -n 1 | grep . || return 1
}

# pin_all_live <note> <now>: pin --all --live, the current commit of every project the journal saw live (before a big
# round of merges). A name that is on two platforms is pinned as <platform>:<name>.
pin_all_live() {
  local jf rows name plat key pin n=0 names="[]"; jf="$(journal_all_file)"
  [ -s "$jf" ] || die "The journal has no production deploy that worked with its commit."
  rows="$(jq -Rr 'fromjson? | objects | select((.result == "live" or .result == "forced" or .result == "rollback")
      and (.sha | type) == "string" and (.sha | length) >= 7 and (.name // "") != "" and (.platform // "") != "")
      | [.name, (.platform | ascii_downcase)] | @tsv' "$jf" 2>/dev/null | sort -u)"
  [ -n "$rows" ] || die "The journal has no production deploy that worked with its commit."
  while IFS=$'\t' read -r name plat; do
    case "$name" in *[!A-Za-z0-9._/@-]*) continue ;; esac
    key="$name"
    [ "$(awk -F'\t' -v n="$name" '$1 == n' <<<"$rows" | wc -l | tr -d ' ')" -le 1 ] || key="$(pin_id "$plat"):$name"
    pin="$(pin_live "$key")" || continue
    pin="$(jq -c --arg t "$1" --argjson at "$2" '. + {note:(if $t == "" then null else $t end), at:$at}' <<<"$pin")"
    pin_write "$key" "$pin" || die "Could not write $(pin_file)"
    names="$(jq -c --arg k "$key" '. + [$k]' <<<"$names")"; n=$((n+1))
  done <<<"$rows"
  if [ "${json:-0}" = 1 ]; then jq -c '{ok:true, projects:.}' <<<"$names"; return 0; fi
  echo "Pinned the live commit of $n project(s). The list: deploys pin"
}

pin_list() {
  local all; all="$(pin_all)"
  if [ "${json:-0}" = 1 ]; then jq -c '[to_entries[] | {project:.key} + .value] | sort_by(-(.at // 0))' <<<"$all"; return 0; fi
  if [ "$(jq length <<<"$all")" = 0 ]; then echo "No pins. Remember a known-good commit: deploys pin <project> --live"; return 0; fi
  jq -r 'to_entries | sort_by(-(.value.at | numbers // 0))[] | "  \(.key)\t\(.value.sha[0:7])\t\(.value.at | if type == "number" then strflocaltime("%Y-%m-%d") else "?" end)\t\(.value.note // "")"' <<<"$all" |
    while IFS=$'\t' read -r n s d t; do printf '%-30s %s  %s  %s\n' "$n" "$s" "$d" "$t"; done
}

pin_restore() {
  local p="" yes=0 pin sha id plat target how
  while [ "$#" -gt 0 ]; do
    case "$1" in --yes|-y) yes=1 ;; -*) die_usage "Unknown option $1. Usage: deploys pin restore <project> [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys pin restore <project> [--yes]"; p="$1" ;; esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys pin restore <project> [--yes]"
  pin="$(pin_get "$p")"; [ -n "$pin" ] || die "$p has no pin. Set one: deploys pin $p --live"
  sha="$(jq -r .sha <<<"$pin")"; id="$(jq -r '.deployId // ""' <<<"$pin")"; plat="$(jq -r '.platform // ""' <<<"$pin")"
  target="$p"
  [ -z "$plat" ] || { plat="$(pin_id "$plat")"; case "$plat" in *[!a-z0-9-]*) ;; *) target="$plat:${p#*:}" ;; esac; }
  # What the platform's rollback takes: Coolify wants the commit; these cannot roll back to a named deploy from here
  # (Firebase wants a version id, the journal has the release): there the commit is built again.
  how="$id"
  case "$plat" in
    coolify) [ -z "$id" ] || how="$sha" ;;
    cloudbuild|deno|dokploy|sevalla|firebase|fly|ghpages|hook|koyeb|northflank) how="" ;;
  esac
  if [ "$yes" != 1 ]; then
    if [ -n "$how" ]; then echo "deploys pin restore $p --yes would roll production back to deploy $how (commit ${sha:0:7}); nothing builds."
    else echo "deploys pin restore $p --yes would build commit ${sha:0:7} again and put it live (deploy --sha; costs one build)."; fi
    echo "Nothing was started."; return 0
  fi
  # --force "why" was taken off the command line by deploys itself: hand it on.
  local force=()
  [ "${forced:-0}" != 1 ] || force=(--force "${force_reason:-}")
  [ -z "$how" ] || exec "$SELF" rollback "$target" "$how" ${force[@]+"${force[@]}"}
  exec "$SELF" deploy "$target" --sha "$sha" ${force[@]+"${force[@]}"}
}

x_pin_main() {
  local p="" sha="" live=0 remove=0 note="" pin now key all=0
  case "${1:-}" in
    ""|list|--list) [ "$#" -le 1 ] || die_usage "Usage: deploys pin [list] [--json]"; pin_list; return 0 ;;
    restore) shift; pin_restore "$@"; return $? ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --live) live=1 ;;
      --all) all=1 ;;
      --remove|--undo) remove=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys pin <project> <sha>|--live [\"note\"] | <project> --remove" ;;
      *) if [ -z "$p" ]; then p="$1"
         elif [ "$live" = 0 ] && [ -z "$sha" ] && [[ "$1" =~ ^[0-9a-fA-F]{7,40}$ ]]; then sha="$1"
         elif [ -z "$note" ]; then note="$1"
         else die_usage "Usage: deploys pin <project> <sha>|--live [\"note\"] (put the note in quotes)"; fi ;;
    esac
    shift
  done
  if [ "$all" = 1 ]; then
    [ "$live" = 1 ] && [ "$remove" = 0 ] && [ -z "$note" ] || die_usage "Usage: deploys pin --all --live [\"note\"]"
    [ -z "$p" ] || note="$(note_text "$p")" || exit 1
    pin_all_live "$note" "$(pin_now)"; return $?
  fi
  case "$p" in *[!A-Za-z0-9._:/@-]*) die_usage "A project name has letters, digits and . _ : / @ - only" ;; esac
  if [ "$remove" = 1 ]; then
    key="$(pin_key "$p")"
    [ -n "$key" ] || { echo "$p has no pin."; return 0; }
    pin_write "$key" "" || die "Could not write $(pin_file)"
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
    # the journal knows the deploy of most commits: then restore rolls back to it instead of building again
    sha="$(printf '%s' "$sha" | tr 'A-F' 'a-f')"
    pin="$(pin_live "$p" "$sha")" || pin='{"deployId":null,"platform":null}'
    pin="$(jq -c --arg s "$sha" '.sha = $s' <<<"$pin")"
  fi
  pin="$(jq -c --arg t "$note" --argjson at "$now" '. + {note:(if $t == "" then null else $t end), at:$at}' <<<"$pin")"
  pin_write "$p" "$pin" || die "Could not write $(pin_file)"
  if [ "${json:-0}" = 1 ]; then jq -c --arg p "$p" '{ok:true, project:$p} + .' <<<"$pin"; return 0; fi
  echo "Pinned $(jq -r '.sha[0:7]' <<<"$pin") as known good for $p. Back to it later: deploys pin restore $p --yes"
}
