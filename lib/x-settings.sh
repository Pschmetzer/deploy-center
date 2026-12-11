# shellcheck shell=bash
# lib/x-settings.sh — `deploys settings export|import`: move this Mac's settings (rules, deploy window, budget, groups, prices,
# ignored projects, project names, autoship, tasks ...) to another Mac in one JSON file.
#
#   deploys settings export [--out <file>]       one JSON document (stdout without --out; the file is 0600)
#   deploys settings import <file> [--yes]       without --yes: says which files would be new, changed or the same
#   deploys settings list                        the files that travel
#
# Only the files named in SETTINGS_FILES travel, never keys, tokens, webhook URLs, the journal or caches. A file whose text
# holds something the secret mask would change is left out and said so. Import accepts only those names, only valid JSON, and
# keeps the file it replaces as <name>.bak. Nothing is deployed. Sourced by deploys; uses CONFIG_DIR, af_mask, atomic_write, die.
# x-command: settings | export and import this Mac's settings (rules, window, budget, groups ...) without keys | deploys settings export [--out <file>] | import <file> [--yes] | list

SETTINGS_FILES="providers.json rules.json window.json budget.json prices.json groups.json ignored.json autoship.json overrides.json names.json tasks.json prepare.json guard.json nightly.json autofix-limits.json schedule.json project-locks.json"

settings_ok_name() { case " $SETTINGS_FILES " in *" $1 "*) return 0 ;; esac; return 1; }

settings_export_doc() {  # the document on stdout; skipped files on stderr
  local f doc='{}' txt
  for f in $SETTINGS_FILES; do
    [ -s "$CONFIG_DIR/$f" ] || continue
    jq -e . "$CONFIG_DIR/$f" >/dev/null 2>&1 || { echo "Left out $f: it is not valid JSON" >&2; continue; }
    txt="$(cat "$CONFIG_DIR/$f")"
    if [ "$(printf '%s\n' "$txt" | af_mask 2>/dev/null)" != "$txt" ]; then echo "Left out $f: it holds something that looks like a key" >&2; continue; fi
    doc="$(jq -c --arg f "$f" --slurpfile c "$CONFIG_DIR/$f" '. + {($f): $c[0]}' <<<"$doc")"
  done
  jq -n --argjson files "$doc" '{deployCenterSettings:1, files:$files}'
}

settings_import() {  # settings_import <file> <yes>
  local src="$1" yes="$2" f n=0 new=0 chg=0 same=0 cur
  [ -f "$src" ] || die "No such file: $src"
  jq -e '.deployCenterSettings == 1 and (.files | type == "object")' "$src" >/dev/null 2>&1 || die "$src is not a Deploy Center settings file (deploys settings export)"
  while IFS= read -r f; do
    settings_ok_name "$f" || die "$src holds \"$f\", which is not a setting that travels. Nothing was changed."
  done < <(jq -r '.files | keys[]' "$src")
  while IFS= read -r f; do
    n=$((n+1)); cur=""
    [ -s "$CONFIG_DIR/$f" ] && cur="$(jq -S . "$CONFIG_DIR/$f" 2>/dev/null || true)"
    if [ -z "$cur" ]; then new=$((new+1)); echo "  new      $f"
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

x_settings_main() {
  local sub="${1:-}" out="" src="" yes=0
  [ "$#" -gt 0 ] && shift
  case "$sub" in
    list) for f in $SETTINGS_FILES; do if [ -s "$CONFIG_DIR/$f" ]; then echo "$f"; fi; done ;;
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
    *) die_usage "Usage: deploys settings export [--out <file>] | import <file> [--yes] | list" ;;
  esac
}
