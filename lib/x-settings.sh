# shellcheck shell=bash
# lib/x-settings.sh — `deploys settings export|import`: move this Mac's settings (rules, deploy window, budget, groups, prices,
# ignored projects, project names, the remembered Vercel repos, autoship, tasks, notes, pins, cards, subscriptions ...) to another Mac in one JSON file.
#
#   deploys settings export [--out <file>]       one JSON document (stdout without --out; the file is 0600)
#   deploys settings import <file> [--yes]       without --yes: says which files would be new, changed or the same
#   deploys settings list                        the files that travel
#   deploys settings backup [--dir <d>] [--keep 14]   the export as a dated file in a folder (config/backups by default);
#                                                the oldest over --keep go; nothing is written when nothing changed
#   deploys settings backups [--dir <d>] [--json]     the backups, newest first (back with: settings import <file>)
#   deploys settings backup schedule on [HH:MM] [--dir <d>] [--keep n] | off   once a day (launchd, or the cron line);
#                                                --dir: a folder off this disk or synced (iCloud Drive) survives losing config
#   deploys settings diff <file> [--json]        field by field: what an import of <file> would change here
#
# The team repos (a text file, one owner/name per line) and the observer switch travel too: an import adds the repos it
# does not know (and says which) and may switch observer mode on, never off. Only the files named in SETTINGS_FILES travel, never keys, tokens, webhook URLs, the journal or caches. A file whose text
# holds something the secret mask would change is left out and said so. Import accepts only those names, only valid JSON, and
# keeps each file it replaces as <name>.bak.<time> (and as <name>.bak when there is none yet, so the first original stays). Every file is
# written aside and backed up first, then all are renamed: a full disk or a stop in between leaves the settings as they were. Nothing is deployed. Sourced by deploys; uses CONFIG_DIR, af_mask, atomic_write, die.
# x-command: settings | export, import and back up this Mac's settings (rules, window, budget, groups ...) without keys | deploys settings export [--out <file>] | import <file> [--yes] | list | backup [--keep 14] | backup schedule on|off [--dir <folder>] | backups | diff <file>

SETTINGS_FILES="providers.json rules.json window.json budget.json prices.json groups.json ignored.json ignore-notes.json autoship.json overrides.json names.json tasks.json prepare.json guard.json nightly.json autofix-limits.json schedule.json project-locks.json team-budgets.json project-budgets.json owners.json limits.json checklists.json slo.json oncall.json zones.json merges.json prs.json speed.json disk.json deputies.json mcp-policy.json stars.json cards.json subscriptions.json retire.json health-paths.json health-pages.json sys-watch.json stuck-checks.json tasks-routines vercel-repos.json pins.json cost-centers.json clients.json sessions.json memos.json parked.json promises.json env-diff.json model-rule.json long-sessions.json autofix-never.json claude-prices.json muted-errors.json autofix-hang.json sentry.json ticket-status.json notify-rules.json currency.json findings-state.json"

# 0 when nothing in the pretty-printed JSON on stdin would be masked. af_mask cuts a line over 4000 characters, which is
# no secret: a long line is checked in overlapping windows (a key is far shorter than the 1000 characters they overlap).
settings_clean() {
  local txt in; in="$(cat | mask_neutral_keys)" || return 1
  txt="$(printf '%s\n' "$in" | awk '{ n = length($0); if (n <= 3500) print; else for (i = 1; i <= n; i += 2000) print substr($0, i, 3000) }')"
  [ "$(printf '%s\n' "$txt" | AF_MASK_SCAN=1 af_mask 2>/dev/null)" = "$txt" ] || return 1
  # The windows cut an assignment from its quoted value (TOKEN='<6000 characters>'): the same lines with every long run
  # of characters shortened keep the quotes and the name together.
  txt="$(printf '%s\n' "$in" | perl -pe 'if (length($_) > 3500) { s/([A-Za-z0-9_+\/=.-]{200})[A-Za-z0-9_+\/=.-]+/$1/g }')" || return 1
  [ "$(printf '%s\n' "$txt" | AF_MASK_SCAN=1 af_mask 2>/dev/null)" = "$txt" ]
}

settings_team_repos() {  # the valid owner/name lines of the team-repos file, one per line
  [ -s "$CONFIG_DIR/team-repos" ] || return 0
  grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' "$CONFIG_DIR/team-repos" 2>/dev/null | grep -v -E '(^|/)\.\.?(/|$)' || true
}

# settings_export_doc: the document on stdout; skipped files on stderr (and their names in $SETTINGS_LEFTOUT, a file, when
# the caller sets it); no content ever on a command line.
settings_export_doc() {
  local f d tr; d="$(mktemp -d)" || return 1
  [ -z "${SETTINGS_LEFTOUT:-}" ] || : > "$SETTINGS_LEFTOUT"
  for f in $SETTINGS_FILES; do
    [ -s "$CONFIG_DIR/$f" ] || continue
    # decoded once: the check and the export see the same text (an escaped \u0067hp_... is decoded before it is looked at)
    jq -S . "$CONFIG_DIR/$f" > "$d/$f" 2>/dev/null || { echo "Left out $f: it is not valid JSON" >&2; rm -f "$d/$f"; [ -z "${SETTINGS_LEFTOUT:-}" ] || echo "$f" >> "$SETTINGS_LEFTOUT"; continue; }
    if ! settings_clean < "$d/$f"; then echo "Left out $f: it holds something that looks like a key" >&2; rm -f "$d/$f"; [ -z "${SETTINGS_LEFTOUT:-}" ] || echo "$f" >> "$SETTINGS_LEFTOUT"; fi
  done
  tr="$(settings_team_repos)"
  local rc=0 extra='{}'
  [ -z "$tr" ] || extra="$(jq -nc --arg t "$tr" '{text: {"team-repos": ($t + "\n")}}')"
  [ ! -e "$CONFIG_DIR/readonly" ] || extra="$(jq -c '. + {observer: true}' <<<"$extra")"
  if [ -n "$(ls "$d")" ]; then
    jq -n --argjson x "$extra" '{deployCenterSettings:1, files:(reduce inputs as $x ({}; . + {(input_filename | sub(".*/"; "")): $x}))} + $x' "$d"/* || rc=$?
  else jq -n --argjson x "$extra" '{deployCenterSettings:1, files:{}} + $x' || rc=$?; fi
  rm -rf "$d"
  return "$rc"
}

# settings_new_repos <file>: the team repos in <file> this Mac does not have yet, one per line.
settings_new_repos() {
  jq -r '.text["team-repos"] // "" | split("\n")[] | select(length > 0)' "$1" 2>/dev/null | while IFS= read -r r; do
    grep -qxF "$r" "$CONFIG_DIR/team-repos" 2>/dev/null || echo "$r"
  done
}

# settings_check_extra <file>: dies for a text name that does not travel, a bad team repo line or a non-boolean observer.
settings_check_extra() {
  local src="$1" bad
  jq -e '(.text // {} | type) == "object" and ((.observer // false) | type) == "boolean"' "$src" >/dev/null 2>&1 || die "$src has a malformed text or observer part. Nothing was changed."
  bad="$(jq -r '.text // {} | keys[] | select(. != "team-repos") | @json' "$src")"
  [ -z "$bad" ] || die "$src holds a text name that is not a setting that travels: $(printf '%s' "$bad" | head -n 1). Nothing was changed."
  jq -e '(.text["team-repos"] // "") | type == "string"' "$src" >/dev/null 2>&1 || die "The team repos in $src are not text. Nothing was changed."
  bad="$(jq -r '.text["team-repos"] // "" | split("\n")[] | select(length > 0) | select(test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$") | not) | @json' "$src" | head -n 1)"
  [ -z "$bad" ] || die "The team repos in $src hold a line that is not owner/name: $bad. Nothing was changed."
}

settings_import() {  # settings_import <file> <yes>
  local src="$1" yes="$2" f bad n=0 new=0 chg=0 same=0 cur added todo="" stamp bak target t r
  [ -f "$src" ] || die "No such file: $src"
  jq -e '.deployCenterSettings == 1 and (.files | type == "object")' "$src" >/dev/null 2>&1 || die "$src is not a Deploy Center settings file (deploys settings export)"
  bad="$(jq -r --arg ok "$SETTINGS_FILES" '($ok | split(" ")) as $a | .files | keys[] | select(. as $k | ($a | map(. == $k) | any) | not) | @json' "$src")"
  [ -z "$bad" ] || die "$src holds a name that is not a setting that travels: $(printf '%s' "$bad" | head -n 1). Nothing was changed."
  settings_check_extra "$src"
  stamp="$(date '+%Y%m%d-%H%M%S')"
  while IFS= read -r f; do
    n=$((n+1)); cur=""
    [ -s "$CONFIG_DIR/$f" ] && cur="$(jq -S . "$CONFIG_DIR/$f" 2>/dev/null || true)"
    if [ -z "$cur" ] && [ -e "$CONFIG_DIR/$f" ]; then chg=$((chg+1)); echo "  changed  $f (the file here is empty or not valid JSON)"
    elif [ -z "$cur" ]; then new=$((new+1)); echo "  new      $f"
    elif [ "$cur" = "$(jq -S --arg f "$f" '.files[$f]' "$src")" ]; then same=$((same+1)); echo "  same     $f"
    else chg=$((chg+1)); echo "  changed  $f"; fi
    [ "$cur" = "$(jq -S --arg f "$f" '.files[$f]' "$src")" ] || todo="$todo $f"
  done < <(jq -r '.files | keys[]' "$src")
  # Team repos known only from `team add` and the observer switch: not JSON, so they travel beside the files.
  added="$(settings_new_repos "$src")"
  if [ -n "$added" ]; then
    n=$((n+1)); if [ -s "$CONFIG_DIR/team-repos" ]; then chg=$((chg+1)); echo "  changed  team-repos (adds: $(printf '%s' "$added" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'))"
    else new=$((new+1)); echo "  new      team-repos ($(printf '%s' "$added" | tr '\n' ' ' | sed 's/ $//; s/ /, /g'))"; fi
    todo="$todo team-repos"
  elif jq -e '(.text["team-repos"] // "") != ""' "$src" >/dev/null 2>&1; then n=$((n+1)); same=$((same+1)); echo "  same     team-repos"; fi
  if jq -e '.observer == true' "$src" >/dev/null 2>&1; then
    n=$((n+1))
    if [ -e "$CONFIG_DIR/readonly" ]; then same=$((same+1)); echo "  same     readonly (observer mode is on here too)"
    else new=$((new+1)); echo "  new      readonly (observer mode would be switched on; an import never switches it off)"; todo="$todo readonly"; fi
  fi
  if [ "$yes" = 1 ] && [ -n "$todo" ]; then
    # Everything is written aside and backed up first, then renamed: a stop in between leaves the settings as they were.
    mkdir -p "$CONFIG_DIR" || die "Cannot write $CONFIG_DIR"
    for f in $todo; do
      target="$(real_path "$CONFIG_DIR/$f")"; t="$target.tmp.$$"; bak="$target.bak.$stamp"; [ ! -e "$bak" ] || bak="$bak.$$"
      if ! { { [ ! -s "$target" ] || cp "$target" "$bak"; } && ( umask 077
          case "$f" in
            team-repos) { [ ! -s "$target" ] || cat "$target"; printf '%s\n' "$added"; } | awk 'NF' > "$t" ;;
            readonly) : > "$t" ;;
            *) jq --arg f "$f" '.files[$f]' "$src" > "$t" && [ -s "$t" ] ;;
          esac ); }; then
        for r in $todo; do rm -f "$(real_path "$CONFIG_DIR/$r")".tmp.$$; done
        die "Cannot write the settings in $CONFIG_DIR; nothing was changed"
      fi
    done
    for f in $todo; do
      target="$(real_path "$CONFIG_DIR/$f")"
      [ ! -s "$target" ] || [ -e "$target.bak" ] || cp "$target" "$target.bak" 2>/dev/null || true
      mv -f "$target.tmp.$$" "$target" || die "Cannot write $target"
    done
  fi
  echo "$n file(s): $new new, $chg changed, $same the same."
  if [ "$yes" = 1 ]; then echo "Imported. A replaced file is kept as <name>.bak.<time> (and as <name>.bak when there was none)."; elif [ $((new+chg)) -gt 0 ]; then echo "Nothing written. To import: deploys settings import $src --yes"; fi
}

SETTINGS_BACKUP_LABEL="app.deploycenter.settings-backup"

# settings_backup_problem_file: where an incomplete backup is remembered until a complete one is made (doctor reads it).
settings_backup_problem_file() { echo "$CONFIG_DIR/settings-backup-problem.json"; }

# settings_backup <dir> <keep>: one dated export in <dir> (0700, files 0600) unless it equals the newest; then the oldest over keep go.
# A file the export leaves out (damaged JSON, something that looks like a key) is taken over from the newest backup that has
# it, so the good copy does not run out after <keep> more backups; the gap is said (stderr, notification, doctor) and the
# command ends with 1. A complete backup clears the note.
settings_backup() {
  local dir="$1" keep="$2" f new last n lo left carried="" lost="" m
  ( umask 077; mkdir -p "$dir" ) || die "Could not make $dir"
  new="$(mktemp "$dir/.new.XXXXXX")" || die "Could not write in $dir"
  lo="$(mktemp)" || { rm -f "$new"; die "Could not write a temporary file"; }
  ( umask 077; SETTINGS_LEFTOUT="$lo" settings_export_doc > "$new" ) || { rm -f "$new" "$lo"; die "Could not export the settings"; }
  last="$(settings_backup_files "$dir" | head -n 1)"
  left="$(sort -u "$lo")"; rm -f "$lo"
  for f in $left; do
    if [ -n "$last" ] && jq -e --arg f "$f" '.files | has($f)' "$dir/$last" >/dev/null 2>&1 \
       && m="$(mktemp "$dir/.merge.XXXXXX")" \
       && jq --arg f "$f" --slurpfile o "$dir/$last" '.files[$f] = $o[0].files[$f]' "$new" > "$m" 2>/dev/null && [ -s "$m" ]; then
      mv "$m" "$new"; carried="$carried $f"
    else rm -f "${m:-}"; lost="$lost $f"; fi
  done
  if [ -n "$last" ] && [ "$(jq -S '{files, text, observer}' "$dir/$last" 2>/dev/null)" = "$(jq -S '{files, text, observer}' "$new")" ]; then
    rm -f "$new"; echo "Nothing changed since $last: no new backup."
  else
    # A number after the time keeps two backups of one second apart, and the names in the order they were made:
    # one past the highest of that second, never a gap left by a backup already removed (it would sort as older).
    f="$(date '+%Y-%m-%d-%H%M%S')"; n=0
    for last in "$dir/settings-$f-"*.json; do
      [ -f "$last" ] || continue; last="${last##*-}"; last="${last%.json}"
      case "$last" in ''|*[!0-9]*) continue ;; esac
      [ "$((10#$last))" -gt "$n" ] && n="$((10#$last))"
    done
    n=$((n + 1))
    f="settings-$f-$(printf '%02d' "$n").json"
    chmod 600 "$new" 2>/dev/null || true; mv "$new" "$dir/$f" || die "Could not write $dir/$f"
    echo "Backed up $(jq '.files | length' "$dir/$f") file(s) to $dir/$f"
  fi
  settings_backup_files "$dir" | tail -n +"$((keep + 1))" | while IFS= read -r f; do rm -f "$dir/$f"; echo "Removed the old backup $f"; done
  if [ -z "$carried$lost" ]; then rm -f "$(settings_backup_problem_file)"; return 0; fi
  m="The settings backup is incomplete:"
  [ -z "$carried" ] || m="$m$carried left out (damaged or secret-like), taken over from the last backup;"
  [ -z "$lost" ] || m="$m$lost left out and in no earlier backup (not saved at all);"
  m="$m fix the file, then: deploys settings backup"
  jq -nc --arg at "$(date +%s)" --arg c "${carried# }" --arg l "${lost# }" '{at: ($at | tonumber), carried: ($c | split(" ") | map(select(. != ""))), lost: ($l | split(" ") | map(select(. != "")))}' | atomic_write "$(settings_backup_problem_file)" || true
  echo "$m" >&2
  if declare -F notify_send >/dev/null; then notify_send "Deploy Center: $m" >/dev/null 2>&1 || true; fi
  return 1
}

# settings_backup_doctor: a line for `deploys doctor --text` while the last backup was incomplete.
settings_backup_doctor() {
  local pf; pf="$(settings_backup_problem_file)"; [ -s "$pf" ] || return 0
  printf 'FIX  the last settings backup was incomplete: %s   -> deploys settings backup\n' \
    "$(jq -r '[(.carried | map(. + " (kept from the earlier backup)")), (.lost | map(. + " (not saved)"))] | add | join(", ")' "$pf" 2>/dev/null || echo "see $pf")"
}

# settings_backup_files <dir>: the backup file names, newest first (the names sort by time).
settings_backup_files() {
  local f
  for f in "$1"/settings-*.json; do
    [ -f "$f" ] || continue; f="${f##*/}"
    if [[ "$f" =~ ^settings-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{6}-[0-9]{2,}\.json$ ]]; then echo "$f"; fi
  done | sort -r
}

# settings_diff <file>: one JSON row per value an import of <file> would change: {file, path, here, there, kind}, kind
# changed, added (only in the file) or removed (only here, in a file the import replaces). A file the export lacks is
# left alone by an import, so it is not named. Only the names of SETTINGS_FILES.
settings_diff() {
  local src="$1" f here there
  [ -f "$src" ] || die "No such file: $src"
  jq -e '.deployCenterSettings == 1 and (.files | type == "object")' "$src" >/dev/null 2>&1 || die "$src is not a Deploy Center settings file (deploys settings export)"
  for f in $SETTINGS_FILES; do
    there="$(jq -c --arg f "$f" '.files[$f] // null' "$src")"
    [ "$there" != null ] || continue
    here=null; [ ! -s "$CONFIG_DIR/$f" ] || here="$(jq -c . "$CONFIG_DIR/$f" 2>/dev/null || echo '"(not valid JSON)"')"
    jq -nc --arg f "$f" --argjson a "$here" --argjson b "$there" '
      def leaves: [paths(scalars or (type == "array" and length == 0) or (type == "object" and length == 0)) as $p | {key:($p | tojson), p:$p, v:getpath($p)}]
        + (if (type == "array" or type == "object") then [] else [{key:"[]", p:[], v:.}] end);
      def path_text: map(if type == "number" then "[\(.)]" else "." + tostring end) | join("") | if . == "" then "." else . end;
      (if $a == null then [] else ($a | leaves) end) as $la | ($b | leaves) as $lb
      | ($la | map({(.key): .}) | add // {}) as $ma | ($lb | map({(.key): .}) | add // {}) as $mb
      | (($ma | keys) + ($mb | keys) | unique)[] as $k
      | if ($ma | has($k)) and ($mb | has($k)) then (if $ma[$k].v != $mb[$k].v then {file:$f, path:($ma[$k].p | path_text), here:$ma[$k].v, there:$mb[$k].v, kind:"changed"} else empty end)
        elif ($mb | has($k)) then {file:$f, path:($mb[$k].p | path_text), here:null, there:$mb[$k].v, kind:"added"}
        else {file:$f, path:($ma[$k].p | path_text), here:$ma[$k].v, there:null, kind:"removed"} end'
  done
  # The team repos this Mac lacks, and observer mode when the file has it on and this Mac does not (never a removal).
  settings_check_extra "$src"
  settings_new_repos "$src" | while IFS= read -r f; do
    jq -nc --arg r "$f" '{file:"team-repos", path:".", here:null, there:$r, kind:"added"}'
  done
  if jq -e '.observer == true' "$src" >/dev/null 2>&1 && [ ! -e "$CONFIG_DIR/readonly" ]; then
    jq -nc '{file:"readonly", path:".", here:false, there:true, kind:"added"}'
  fi
}

x_settings_main() {
  local sub="${1:-}" out="" src="" yes=0
  [ "$#" -gt 0 ] && shift
  case "$sub" in
    list) if [ "${json:-0}" = 1 ]; then { for f in $SETTINGS_FILES; do [ ! -s "$CONFIG_DIR/$f" ] || echo "$f"; done; [ -z "$(settings_team_repos)" ] || echo team-repos; [ ! -e "$CONFIG_DIR/readonly" ] || echo readonly; } | jq -Rnc '{files:[inputs]}'; return 0; fi
      for f in $SETTINGS_FILES; do if [ -s "$CONFIG_DIR/$f" ]; then echo "$f"; fi; done
      [ -z "$(settings_team_repos)" ] || echo team-repos
      [ ! -e "$CONFIG_DIR/readonly" ] || echo readonly ;;
    export)
      while [ "$#" -gt 0 ]; do
        case "$1" in --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;; *) die_usage "Usage: deploys settings export [--out <file>]" ;; esac
        shift
      done
      command -v perl >/dev/null 2>&1 || die "perl is missing, so secrets cannot be masked; nothing is exported"
      if [ -n "$out" ]; then
        ( umask 077; settings_export_doc > "$out" ) || die "Could not write $out"
        chmod 600 "$out" 2>/dev/null || true
        echo "Wrote $out ($(jq '.files | length' "$out") files)."
      else settings_export_doc; fi ;;
    import)
      while [ "$#" -gt 0 ]; do
        case "$1" in --yes) yes=1 ;; -*) die_usage "Usage: deploys settings import <file> [--yes]" ;; *) [ -z "$src" ] || die_usage "Usage: deploys settings import <file> [--yes]"; src="$1" ;; esac
        shift
      done
      [ -n "$src" ] || die_usage "Usage: deploys settings import <file> [--yes]"
      [ "$yes" = 0 ] || require_write "settings import"
      settings_import "$src" "$yes" ;;
    diff)
      local src="${1:-}" rows
      [ -n "$src" ] && [ "$#" = 1 ] || die_usage "Usage: deploys settings diff <file> [--json]"
      rows="$(settings_diff "$src" | jq -sc .)" || exit $?
      if [ "${json:-0}" = 1 ]; then echo "$rows"; return 0; fi
      if [ "$rows" = "[]" ]; then echo "No difference: importing $src would change nothing."; return 0; fi
      echo "What importing $src would change here:"
      jq -r 'group_by(.file)[] | "  \(.[0].file)", (.[] | "    \(if .kind == "added" then "+" elif .kind == "removed" then "-" else "~" end) \(.path): \(if .kind == "added" then (.there | tojson) elif .kind == "removed" then (.here | tojson) else "\(.here | tojson) -> \(.there | tojson)" end)")' <<<"$rows"
      echo "+ comes with the file, - goes (the import replaces the whole file), ~ changes. Import: deploys settings import $src" ;;
    backup|backups)
      local dir="$CONFIG_DIR/backups" keep=14 at="03:30"
      if [ "$sub" = backup ] && [ "${1:-}" = schedule ]; then
        local usage="Usage: deploys settings backup schedule on [HH:MM] [--dir <folder>] [--keep 14] | off" jobargs=() when=""
        case "${2:-}" in
          on) shift 2
              while [ "$#" -gt 0 ]; do
                case "$1" in
                  --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"
                    # launchd starts the job in /: a relative folder would be another one there.
                    case "$2" in /*) dir="$2" ;; *) dir="$PWD/$2" ;; esac; jobargs+=(--dir "$dir"); shift ;;
                  --keep) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--keep takes a number, 1 or more" ;; esac; [ "${#2}" -le 5 ] && [ -n "${2//0/}" ] || die_usage "--keep takes a number, 1 or more"; jobargs+=(--keep "$((10#$2))"); shift ;;
                  -*) die_usage "$usage" ;;
                  *) [ -z "$when" ] || die_usage "$usage"; when="$1" ;;
                esac
                shift
              done
              [ -z "$when" ] || at="$when"
              [[ "$at" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || die_usage "$usage"
              require_write "settings backup schedule on"
              # A folder that cannot be made is said now, not by a job that fails in its log every night.
              ( umask 077; mkdir -p "$dir" ) || die "Could not make $dir"
              job_on "$SETTINGS_BACKUP_LABEL" "@$at" DeployCenter-settings-backup settings backup ${jobargs[@]+"${jobargs[@]}"}
              command -v launchctl >/dev/null 2>&1 && echo "The settings are backed up every day at $at to $dir (log: ~/Library/Logs/DeployCenter-settings-backup.log)." ;;
          off) job_off "$SETTINGS_BACKUP_LABEL"; echo "The settings are no longer backed up by themselves." ;;
          *) die_usage "$usage" ;;
        esac
        return 0
      fi
      while [ "$#" -gt 0 ]; do
        case "$1" in
          --dir) [ -n "${2:-}" ] || die_usage "--dir takes a folder"; dir="$2"; shift ;;
          --keep) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--keep takes a number, 1 or more" ;; esac; [ "${#2}" -le 5 ] && [ -n "${2//0/}" ] || die_usage "--keep takes a number, 1 or more"; keep=$((10#$2)); shift ;;
          *) die_usage "Usage: deploys settings backup [--dir <folder>] [--keep 14] | backups [--dir <folder>] [--json]" ;;
        esac
        shift
      done
      if [ "$sub" = backup ]; then
        command -v perl >/dev/null 2>&1 || die "perl is missing, so secrets cannot be masked; nothing is backed up"
        settings_backup "$dir" "$keep"
      elif [ "${json:-0}" = 1 ]; then
        settings_backup_files "$dir" | while IFS= read -r f; do jq -c --arg f "$dir/$f" '{file:$f, files:(.files | keys)}' "$dir/$f" 2>/dev/null; done | jq -sc .
      else
        [ -n "$(settings_backup_files "$dir")" ] || { echo "No backup in $dir (deploys settings backup)."; return 0; }
        settings_backup_files "$dir" | while IFS= read -r f; do echo "  $f  $(jq '.files | length' "$dir/$f" 2>/dev/null || echo '?') file(s)"; done
        echo "Back to one: deploys settings import $dir/<file> (shows the changes; --yes writes)"
      fi ;;
    *) die_usage "Usage: deploys settings export [--out <file>] | import <file> [--yes] | list | backup [--keep 14] | backups" ;;
  esac
}
