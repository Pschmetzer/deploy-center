# shellcheck shell=bash
# lib/x-star.sh — `deploys star`: favourite projects that come first, in the terminal and in the Mac app.
#
#   deploys star <project>...              star them (a name, or <platform>:<name> for one platform only)
#   deploys star <project>... --off        not any more
#   deploys star [list] [--json]           every star
#   deploys star --clear                   no stars
#
# The stars live in stars.json as a list of names. `changed`, `plan` and `deploy-changed` put starred projects first
# (in the order they had otherwise) and mark them "starred": true in --json; with --starred they look at the starred
# ones only. The Mac app pins starred projects to the top of its list and stars what you pin there. A star changes
# no order of builds on its own and starts nothing. Sourced by deploys; uses CONFIG_DIR, file_lock, file_unlock,
# atomic_write, die, die_usage, json.
# x-command: star | favourite projects: first in changed, plan and deploy-changed (--starred: only them) and pinned in the app | deploys star <project>... [--off] | [list] [--json] | --clear

star_file() { echo "$CONFIG_DIR/stars.json"; }

# star_all: the stars as a JSON list of strings; [] without a file or with a damaged one.
star_all() {
  local f; f="$(star_file)"
  [ -s "$f" ] || { echo '[]'; return 0; }
  jq -c 'if type == "array" then map(select(type == "string" and . != "")) | unique else [] end' "$f" 2>/dev/null || echo '[]'
}

# star_first: reads a list of rows ({name, platform}); starred rows first (stable), each with "starred": true.
# With starred=1 in the caller (--starred) only those. Used by changed_json.
star_first() {
  local s; s="$(star_all)"
  if [ "$s" = '[]' ] && [ "${starred:-}" != 1 ]; then cat; return 0; fi
  jq -c --argjson s "$s" --arg only "${starred:-}" '
    map(. as $r | if ($s | index($r.name)) != null or ($s | index("\($r.platform):\($r.name)")) != null then . + {starred: true} else . end)
    | (map(select(.starred == true)) + (if $only == "1" then [] else map(select(.starred != true)) end))'
}

# star_write <jq filter> [jq args]: the stars through the filter, read and written under one lock, so a star from the
# app and one from a terminal at the same moment are both kept.
star_write() {
  local f l="" rc=0 flt="$1"; shift; f="$(star_file)"
  mkdir -p "$CONFIG_DIR" || return 1
  file_lock "$f" && l=1
  if [ -s "$f" ] && ! jq -e 'type == "array"' "$f" >/dev/null 2>&1; then
    cp "$f" "$f.bak" || { [ -z "$l" ] || file_unlock "$f"; return 1; }
    echo "$f was damaged: it is kept as $f.bak, the stars start new." >&2
  fi
  { star_all | jq -c "$@" "$flt | unique" | atomic_write "$f"; } || rc=1
  [ -z "$l" ] || file_unlock "$f"
  return "$rc"
}

star_print() {
  local s; s="$(star_all)"
  if [ "${json:-0}" = 1 ]; then echo "$s"; return 0; fi
  if [ "$s" = '[]' ]; then
    echo "No stars yet. Star a project: deploys star <project> (it then comes first in changed, plan and the app)."
    return 0
  fi
  echo "Starred ($(jq length <<<"$s")):"
  jq -r '.[] | "  ★ \(.)"' <<<"$s"
  echo "Only them: deploys changed --starred · deploys plan --starred"
}

x_star_main() {
  local off="" clear="" names=() n s
  while [ "$#" -gt 0 ]; do
    case "$1" in
      list) [ "${#names[@]}" = 0 ] || die_usage "Usage: deploys star <project>... [--off] | [list] [--json] | --clear" ;;
      --off|--remove) off=1 ;;
      --clear) clear=1 ;;
      -h|--help) echo "Usage: deploys star <project>... [--off] | [list] [--json] | --clear"; return 0 ;;
      -*) die_usage "Unknown option $1. Usage: deploys star <project>... [--off] | [list] [--json] | --clear" ;;
      *) case "$1" in *[!A-Za-z0-9._:/-]*|:*|*:) die_usage "Not a project name: $1" ;; esac
         names+=("$1") ;;
    esac
    shift
  done
  if [ -n "$clear" ]; then
    [ "${#names[@]}" = 0 ] && [ -z "$off" ] || die_usage "--clear takes no project"
    star_write '[]' || die "Could not write $(star_file)."
    [ "${json:-0}" = 1 ] && echo '[]' || echo "No stars any more."
    return 0
  fi
  if [ "${#names[@]}" = 0 ]; then
    [ -z "$off" ] || die_usage "Which project? deploys star <project> --off"
    star_print; return 0
  fi
  s="$(star_all)"
  if [ -n "$off" ]; then
    for n in "${names[@]}"; do [ "$(jq --arg n "$n" 'index($n) != null' <<<"$s")" = true ] || echo "$n was not starred." >&2; done
  fi
  s="$(printf '%s\n' "${names[@]}" | jq -Rnc '[inputs | select(length > 0)]')"
  if [ -n "$off" ]; then star_write '[.[] | select(. as $x | $n | index($x) | not)]' --argjson n "$s" || die "Could not write $(star_file)."
  else star_write '. + $n' --argjson n "$s" || die "Could not write $(star_file)."; fi
  if [ "${json:-0}" = 1 ]; then star_all; return 0; fi
  if [ -n "$off" ]; then echo "Not starred any more: ${names[*]}"
  else echo "Starred: ${names[*]} — first in changed, plan and deploy-changed, and pinned in the app."; fi
}
