# shellcheck shell=bash
# lib/x-copies.sh — `deploys copies <folder> <folder>...`: files copied between projects that have since drifted apart.
#
#   deploys copies <folder> <folder>... [--json]
#
# Git-tracked source files with the same path in two folders, different content and at least half of their lines
# in common. The newest one first (its last commit), so you see where the fix is. Reads only; nothing is copied.
# Sourced by deploys; uses die, die_usage, json.
# x-command: copies | files copied between projects that drifted apart, newest version first | deploys copies <folder> <folder>... [--json]

x_copies_main() {
  local usage='Usage: deploys copies <folder> <folder>... [--json]' i j rel t a b n m c same=0 rows="" out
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
  t="$(mktemp -d)"
  for ((i = 0; i < ${#dirs[@]}; i++)); do
    git -C "${dirs[$i]}" -c core.quotePath=false ls-files -- '*.ts' '*.tsx' '*.js' '*.jsx' '*.mjs' '*.swift' '*.py' '*.rb' '*.go' '*.sh' '*.css' | sort > "$t/$i"
  done
  cat "$t"/* | sort | uniq -d > "$t/shared"
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    a=-1
    for ((i = 0; i < ${#dirs[@]}; i++)); do
      [ -f "${dirs[$i]}/$rel" ] || continue
      if [ "$a" = -1 ]; then a=$i; continue; fi
      if cmp -s "${dirs[$a]}/$rel" "${dirs[$i]}/$rel"; then same=$((same + 1)); continue; fi
      grep -v '^[[:space:]]*$' "${dirs[$a]}/$rel" | sort > "$t/a" || true
      grep -v '^[[:space:]]*$' "${dirs[$i]}/$rel" | sort > "$t/b" || true
      n="$(wc -l < "$t/a")"; m="$(wc -l < "$t/b")"; [ "$n" -ge "$m" ] || n=$m
      c="$(comm -12 "$t/a" "$t/b" | wc -l)"
      [ "$n" -gt 0 ] && [ "$((c * 2))" -ge "$n" ] || continue
      for j in "$a" "$i"; do
        b="$(git -C "${dirs[$j]}" log -1 --format=%ct -- "$rel" 2>/dev/null)" || b=""
        rows="$rows$rel"$'\t'"$((c * 100 / n))"$'\t'"${dirs[$j]##*/}"$'\t'"${b:-0}"$'\n'
      done
    done
  done < "$t/shared"
  rm -rf "${t:?}"
  out="$(printf '%s' "$rows" | jq -Rnc --argjson same "$same" '
    [inputs | split("\t")] | group_by(.[0])
    | {drifted: map({path: .[0][0], similarity: (map(.[1] | tonumber) | min),
         folders: (map({folder: .[2], changed: (.[3] | tonumber | todate)}) | unique_by(.folder) | sort_by(.changed) | reverse)}),
       identical: $same}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'if .drifted == [] then "No drifted copies." else .drifted[]
    | "\(.path)  (\(.similarity)% the same)", (.folders[] | "    \(.changed[0:10])  \(.folder)") end,
    "\(.identical) identical cop\(if .identical == 1 then "y" else "ies" end)."' <<<"$out"
}
