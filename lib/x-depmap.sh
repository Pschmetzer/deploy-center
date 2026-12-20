# shellcheck shell=bash
# lib/x-depmap.sh — `deploys depmap <folder>...`: which of your projects calls which.
#
#   deploys depmap <folder> <folder>... [--json]
#
# A project is its folder's name. Its addresses: <name>.vercel.app, .onrender.com, .netlify.app and the domain of
# its card (`deploys card`). Searched in the tracked files and .env* files of the other folders. Only project and
# file names are printed, never a line or a value. Reads only.
# Sourced by deploys; uses CONFIG_DIR, die, die_usage, json.
# x-command: depmap | which of your projects calls which, from the addresses in their code and env files | deploys depmap <folder> <folder>... [--json]

x_depmap_main() {
  local usage='Usage: deploys depmap <folder> <folder>... [--json]' i j name dom re files f rows="" cards="{}" out
  local dirs=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) git -C "$1" rev-parse --git-dir >/dev/null 2>&1 || die "$1 is not a folder with a git repository"
         dirs+=("$(cd "$1" && pwd)") ;;
    esac
    shift
  done
  [ "${#dirs[@]}" -ge 2 ] || die_usage "$usage"
  [ ! -s "$CONFIG_DIR/cards.json" ] || cards="$(jq -c . "$CONFIG_DIR/cards.json" 2>/dev/null)" || cards="{}"
  for ((j = 0; j < ${#dirs[@]}; j++)); do
    name="${dirs[$j]##*/}"
    dom="$(jq -r --arg p "$name" '.[$p].domain // empty' <<<"$cards")"
    re="$(printf '%s\n' "$name.vercel.app" "$name.onrender.com" "$name.netlify.app" "$dom" | grep . | sed 's/[^A-Za-z0-9-]/\\&/g' | paste -sd'|' -)"
    re="(^|[^A-Za-z0-9.-])($re)(\$|[^A-Za-z0-9-])"
    for ((i = 0; i < ${#dirs[@]}; i++)); do
      [ "$i" != "$j" ] || continue
      # tracked files, and the .env* files that git ignores
      files="$( { git -C "${dirs[$i]}" -c core.quotePath=false grep -lIiE "$re" -- . || true
                  for f in "${dirs[$i]}"/.env*; do [ ! -f "$f" ] || ! grep -qiE "$re" "$f" || echo "${f##*/}"; done; } | sort -u)"
      while IFS= read -r f; do
        [ -z "$f" ] || rows="$rows${dirs[$i]##*/}"$'\t'"$name"$'\t'"$f"$'\n'
      done <<<"$files"
    done
  done
  out="$(printf '%s' "$rows" | jq -Rnc '{edges: ([inputs | split("\t")] | group_by([.[0], .[1]]) | map({from: .[0][0], to: .[0][1], files: map(.[2])}))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .edges == [] then "No project names another." else .edges[] | "\(.from) -> \(.to)  (\(.files[0:5] | join(", ")))" end' <<<"$out"
}
