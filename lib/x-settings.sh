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
#   deploys settings backup schedule on [HH:MM] | off   once a day (launchd, or the cron line)
#   deploys settings diff <file> [--json]        field by field: what an import of <file> would change here
#
# Only the files named in SETTINGS_FILES travel, never keys, tokens, webhook URLs, the journal or caches. A file whose text
# holds something the secret mask would change is left out and said so. Import accepts only those names, only valid JSON, and
# keeps the file it replaces as <name>.bak. Nothing is deployed. Sourced by deploys; uses CONFIG_DIR, af_mask, atomic_write, die.
# x-command: settings | export, import and back up this Mac's settings (rules, window, budget, groups ...) without keys | deploys settings export [--out <file>] | import <file> [--yes] | list | backup [--keep 14] | backups | diff <file>

SETTINGS_FILES="providers.json rules.json window.json budget.json prices.json groups.json ignored.json autoship.json overrides.json names.json tasks.json prepare.json guard.json nightly.json autofix-limits.json schedule.json project-locks.json team-budgets.json project-budgets.json owners.json limits.json checklists.json slo.json oncall.json zones.json merges.json prs.json speed.json disk.json deputies.json mcp-policy.json stars.json cards.json subscriptions.json retire.json health-paths.json sys-watch.json stuck-checks.json tasks-routines vercel-repos.json pins.json cost-centers.json sessions.json memos.json parked.json promises.json env-diff.json model-rule.json long-sessions.json autofix-never.json claude-prices.json muted-errors.json autofix-hang.json sentry.json ticket-status.json"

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

settings_export_doc() {  # the document on stdout; skipped files on stderr; no content ever on a command line
  local f d; d="$(mktemp -d)" || return 1
  for f in $SETTINGS_FILES; do
    [ -s "$CONFIG_DIR/$f" ] || continue
    # decoded once: the check and the export see the same text (an escaped \u0067hp_... is decoded before it is looked at)
    jq -S . "$CONFIG_DIR/$f" > "$d/$f" 2>/dev/null || { echo "Left out $f: it is not valid JSON" >&2; rm -f "$d/$f"; continue; }
    if ! settings_clean < "$d/$f"; then echo "Left out $f: it holds something that looks like a key" >&2; rm -f "$d/$f"; fi
  done
  local rc=0
  if [ -n "$(ls "$d")" ]; then
    jq -n '{deployCenterSettings:1, files:(reduce inputs as $x ({}; . + {(input_filename | sub(".*/"; "")): $x}))}' "$d"/* || rc=$?
  else jq -n '{deployCenterSettings:1, files:{}}' || rc=$?; fi
  rm -rf "$d"
  return "$rc"
}

settings_import() {  # settings_import <file> <yes>
  local src="$1" yes="$2" f bad n=0 new=0 chg=0 same=0 cur
  [ -f "$src" ] || die "No such file: $src"
  jq -e '.deployCenterSettings == 1 and (.files | type == "object")' "$src" >/dev/null 2>&1 || die "$src is not a Deploy Center settings file (deploys settings export)"
  bad="$(jq -r --arg ok "$SETTINGS_FILES" '($ok | split(" ")) as $a | .files | keys[] | select(. as $k | ($a | map(. == $k) | any) | not) | @json' "$src")"
  [ -z "$bad" ] || die "$src holds a name that is not a setting that travels: $(printf '%s' "$bad" | head -n 1). Nothing was changed."
  while IFS= read -r f; do
    n=$((n+1)); cur=""
    [ -s "$CONFIG_DIR/$f" ] && cur="$(jq -S . "$CONFIG_DIR/$f" 2>/dev/null || true)"
    if [ -z "$cur" ] && [ -e "$CONFIG_DIR/$f" ]; then chg=$((chg+1)); echo "  changed  $f (the file here is empty or not valid JSON)"
    elif [ -z "$cur" ]; then new=$((new+1)); echo "  new      $f"
    elif [ "$cur" = "$(jq -S --arg f "$f" '.files[$f]' "$src")" ]; then same=$((same+1)); echo "  same     $f"
    else chg=$((chg+1)); echo "  changed  $f"; fi
    if [ "$yes" = 1 ] && [ "$cur" != "$(jq -S --arg f "$f" '.files[$f]' "$src")" ]; then
      [ -s "$CONFIG_DIR/$f" ] && cp "$CONFIG_DIR/$f" "$CONFIG_DIR/$f.bak"
      jq --arg f "$f" '.files[$f]' "$src" | atomic_write "$CONFIG_DIR/$f" || die "Could not write $f"
    fi
  done < <(jq -r '.files | keys[]' "$src")
  echo "$n file(s): $new new, $chg changed, $same the same."
  if [ "$yes" = 1 ]; then echo "Imported. A replaced file is kept as <name>.bak."; elif [ $((new+chg)) -gt 0 ]; then echo "Nothing written. To import: deploys settings import $src --yes"; fi
}

SETTINGS_BACKUP_LABEL="app.deploycenter.settings-backup"

# settings_backup <dir> <keep>: one dated export in <dir> (0700, files 0600) unless it equals the newest; then the oldest over keep go.
settings_backup() {
  local dir="$1" keep="$2" f new last n
  ( umask 077; mkdir -p "$dir" ) || die "Could not make $dir"
  new="$(mktemp "$dir/.new.XXXXXX")" || die "Could not write in $dir"
  ( umask 077; settings_export_doc > "$new" ) || { rm -f "$new"; die "Could not export the settings"; }
  last="$(settings_backup_files "$dir" | head -n 1)"
  if [ -n "$last" ] && [ "$(jq -S .files "$dir/$last" 2>/dev/null)" = "$(jq -S .files "$new")" ]; then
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
}

x_settings_main() {
  local sub="${1:-}" out="" src="" yes=0
  [ "$#" -gt 0 ] && shift
  case "$sub" in
    list) if [ "${json:-0}" = 1 ]; then for f in $SETTINGS_FILES; do [ ! -s "$CONFIG_DIR/$f" ] || echo "$f"; done | jq -Rnc '{files:[inputs]}'; return 0; fi
      for f in $SETTINGS_FILES; do if [ -s "$CONFIG_DIR/$f" ]; then echo "$f"; fi; done ;;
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
        case "${2:-}" in
          on) [ -z "${3:-}" ] || at="$3"
              [[ "$at" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || die_usage "Usage: deploys settings backup schedule on [HH:MM]"
              require_write "settings backup schedule on"
              job_on "$SETTINGS_BACKUP_LABEL" "@$at" DeployCenter-settings-backup settings backup
              command -v launchctl >/dev/null 2>&1 && echo "The settings are backed up every day at $at (log: ~/Library/Logs/DeployCenter-settings-backup.log)." ;;
          off) job_off "$SETTINGS_BACKUP_LABEL"; echo "The settings are no longer backed up by themselves." ;;
          *) die_usage "Usage: deploys settings backup schedule on [HH:MM] | off" ;;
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
