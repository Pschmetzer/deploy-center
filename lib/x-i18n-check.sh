# shellcheck shell=bash
# lib/x-i18n-check.sh — `deploys i18n-check`: translation keys that one language has and another lacks.
#
#   deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]
#
# A folder holds one JSON file per language (en.json, de.json …; nested objects count as dotted keys). The base is the
# language given with --base, else the one with the most keys. A key is missing when another language has no such key or
# an empty text for it. Reads only; nothing is translated or written. Exit 1 when a key is missing (--exit-zero: 0).
# Sourced by deploys; uses die, die_usage, json.
# x-command: i18n-check | translation keys one language has and another lacks, from the language files of a folder (exit 1: a key is missing) | deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]

# i18n_keys: one language file on stdin to its keys with a non-empty text, one per line. Pure.
i18n_keys() {
  jq -r '[paths(scalars) as $p | select(getpath($p) | tostring | length > 0) | $p | map(tostring) | join(".")] | .[]' 2>/dev/null
}

# i18n_from <base or ""> <{lang: [keys]}>: {base, languages:[{lang, keys, missing:[…]}], missing}. Pure.
i18n_from() {
  jq -c --arg b "$1" '. as $all | (if $b != "" and has($b) then $b else (to_entries | sort_by([-(.value | length), .key]) | .[0].key) end) as $base
    | {base: $base, languages: [to_entries[] | select(.key != $base) | {lang: .key, keys: (.value | length),
        missing: (($all[$base] - .value) | sort)}] | sort_by(.lang)}
    | .missing = ([.languages[].missing | length] | add // 0)' <<<"$2"
}

x_i18n_check_main() {
  local usage="Usage: deploys i18n-check <folder>... [--base <lang>] [--exit-zero] [--json]" zero=0 base="" dirs=() d f l all rows="[]" r total=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --exit-zero) zero=1 ;;
      --base) shift; base="${1:-}"; [[ "$base" =~ ^[A-Za-z0-9_-]{1,16}$ ]] || die_usage "$usage" ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "$usage" ;;
      *) dirs+=("$1") ;;
    esac
    shift
  done
  [ "${#dirs[@]}" -gt 0 ] || die_usage "$usage"
  for d in "${dirs[@]}"; do
    [ -d "$d" ] || die "$d is not a folder"
    all="{}"
    for f in "$d"/*.json; do
      [ -f "$f" ] || continue
      l="$(basename "$f" .json)"
      jq -e 'type == "object"' "$f" >/dev/null 2>&1 || { echo "Warning: $f is not a JSON object; left out." >&2; continue; }
      all="$(jq -c --arg l "$l" --argjson k "$(i18n_keys < "$f" | jq -Rnc '[inputs]')" '.[$l] = $k' <<<"$all")"
    done
    [ "$(jq length <<<"$all")" -ge 2 ] || die "$d has fewer than two language files (*.json)"
    r="$(i18n_from "$base" "$all")"
    rows="$(jq -c --arg d "$d" --argjson r "$r" '. + [$r + {folder: $d}]' <<<"$rows")"
    total=$((total + $(jq .missing <<<"$r")))
  done
  if [ "${json:-0}" = 1 ]; then jq -c --argjson t "$total" '{folders: ., missing: $t}' <<<"$rows"
  else
    jq -r '.[] | "\(.folder)  base \(.base)", (.languages[] | if (.missing | length) == 0 then "  \(.lang)  complete (\(.keys) keys)"
        else "  \(.lang)  \(.missing | length) missing", (.missing[:20][] | "    \(.)"), (if (.missing | length) > 20 then "    … \((.missing | length) - 20) more" else empty end) end)' <<<"$rows"
  fi
  [ "$zero" = 1 ] || [ "$total" = 0 ]
}
