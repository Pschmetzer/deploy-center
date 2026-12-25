# shellcheck shell=bash
# lib/configio.sh — `deploys config export [<file>]` and `deploys config import <file> [--yes]`: this Mac's settings
# (prices, rules, budget, window, providers, overrides, vercel repos) as one JSON file, to set up another Mac or keep a
# copy. No keys (they live in the keychain), no journal, no hook URLs, not the observer switch. import checks the file
# (every part must be JSON, nothing that looks like a key or token), says what it would write, and writes only with --yes.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, af_mask.

CFG_PARTS="providers.json prices.json rules.json budget.json window.json overrides.json vercel-repos.json"

# configio_main config export|import [<file>] [--yes]
configio_main() {
  local cx cf cfile cdo names stamp bak line masked new bad pretty
  if [ "$2" = export ]; then
    cx="{}"
    for cf in $CFG_PARTS; do
      [ -s "$CONFIG_DIR/$cf" ] || continue
      cx="$(jq -c --arg k "$cf" --slurpfile v "$CONFIG_DIR/$cf" '.[$k] = $v[0]' <<<"$cx")" || die "$cf is not valid JSON; fix it first (deploys doctor)"
    done
    cx="$(jq -c '{kind:"deploys-config", version:1, files:.}' <<<"$cx")"
    if [ -n "${3:-}" ]; then
      ( umask 077; printf '%s\n' "$cx" | jq . > "$3.tmp.$$" && mv -f "$3.tmp.$$" "$3" ) || { rm -f "$3.tmp.$$"; die "Cannot write $3"; }
      echo "Wrote $(jq '.files | length' <<<"$cx") settings files to $3 (no keys, no journal)."
    else printf '%s\n' "$cx" | jq .; fi
    exit 0
  fi
  cfile="${3:-}"; [ -n "$cfile" ] && [ -r "$cfile" ] || die_usage "Usage: deploys config import <file> [--yes]"
  cdo=""; case "${4:-}" in --yes) cdo=1 ;; "") ;; *) die_usage "Usage: deploys config import <file> [--yes]" ;; esac
  jq -e '.kind == "deploys-config" and .version == 1 and (.files | type == "object")' "$cfile" >/dev/null 2>&1 || die "$cfile is not a file made by deploys config export"
  # Every settings file is a JSON object: a null or a list would be written and break budget, rules and doctor.
  bad="$(jq -r '[.files | to_entries[] | select((.value | type) != "object") | .key] | join(", ")' "$cfile")"
  [ -z "$bad" ] || die "$cfile holds settings that are no JSON object ($bad); nothing was written"
  # A key or token that found its way in is refused: the masker of the logs is the judge. The line is named, not its text.
  # Compared in the shape `jq .` gives: the masker cuts lines over 4000 characters, and a compact export is one line.
  pretty="$(jq . "$cfile")" || die "$cfile could not be read; nothing was written"
  # Project names are keys of these files ("my-auth": {...}) and an address is no secret: names made neutral, no e-mail masking.
  pretty="$(mask_neutral_keys <<<"$pretty")" || die "$cfile could not be read; nothing was written"
  masked="$(AF_MASK_SCAN=1 af_mask <<<"$pretty")" || die "$cfile could not be checked for keys; nothing was written"
  line="$(awk 'FILENAME == "-" { a[FNR] = $0; next } a[FNR] != $0 { print FNR; exit }' - <(printf '%s\n' "$pretty") <<<"$masked")"
  [ -z "$line" ] || die "$cfile holds something that looks like a key or token (line $line); remove it, keys belong in the keychain"
  names="$(jq -r '.files | keys[]' "$cfile")"
  while IFS= read -r cf; do
    [ -n "$cf" ] || continue
    case "$cf" in *" "*) die "$cfile names a file this command does not import: $cf" ;; esac
    case " $CFG_PARTS " in *" $cf "*) ;; *) die "$cfile names a file this command does not import: $cf" ;; esac
  done <<<"$names"
  stamp="$(date -u +%Y%m%dT%H%M%SZ)"
  while IFS= read -r cf; do
    [ -n "$cf" ] || continue
    if [ -s "$CONFIG_DIR/$cf" ] && [ "$(jq -S . "$CONFIG_DIR/$cf" 2>/dev/null)" = "$(jq -S --arg k "$cf" '.files[$k]' "$cfile")" ]; then echo "  $cf: the same already"
    elif [ -s "$CONFIG_DIR/$cf" ]; then echo "  $cf: would replace the one here (kept as $cf.bak.<time>)"
    else echo "  $cf: new"; fi
  done <<<"$names"
  if [ -z "$cdo" ]; then echo "Nothing written. Add --yes to write it."; exit 0; fi
  mkdir -p "$CONFIG_DIR" || die "Cannot write $CONFIG_DIR"
  # Every part is written and backed up first, then they are renamed: a full disk leaves the settings as they were.
  new=""
  while IFS= read -r cf; do
    [ -n "$cf" ] || continue
    new="$new $cf"
    bak="$CONFIG_DIR/$cf.bak.$stamp"; [ ! -e "$bak" ] || bak="$bak.$$"
    if ! { { [ ! -s "$CONFIG_DIR/$cf" ] || cp "$CONFIG_DIR/$cf" "$bak"; } \
      && ( umask 077; jq --arg k "$cf" '.files[$k]' "$cfile" > "$CONFIG_DIR/$cf.tmp.$$" ); }; then
      for cf in $new; do rm -f "$CONFIG_DIR/$cf.tmp.$$"; done
      die "Cannot write the settings in $CONFIG_DIR; nothing was changed"
    fi
  done <<<"$names"
  for cf in $new; do mv -f "$CONFIG_DIR/$cf.tmp.$$" "$CONFIG_DIR/$cf" || die "Cannot write $CONFIG_DIR/$cf"; done
  ! declare -F event_add >/dev/null || event_add cli config settings "Imported $(jq '.files | length' "$cfile") settings files"
  echo "Imported $(jq '.files | length' "$cfile") settings files."
}
