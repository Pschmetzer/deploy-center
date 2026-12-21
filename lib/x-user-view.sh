# shellcheck shell=bash
# lib/x-user-view.sh — `deploys user-view`: waiting commits as "what your user will notice", in three sentences at most.
#
#   deploys user-view [--range <from>..<to>] [--json]        (commit subjects on stdin when there is no --range)
#
# Reads commit subjects (one per line on stdin, or `git log` of --range in the current repository) and drops what a user
# never sees: chore, docs, ci, test, build, refactor, style, dependency bumps, merges. What is left becomes at most three
# sentences, new things first, then fixes, then the rest; the remainder is counted. Reads only; it changes nothing.
# Sourced by deploys; uses die, die_usage.
# x-command: user-view | waiting commits in at most three sentences of what the user notices, the invisible ones left out | deploys user-view [--range <from>..<to>] [--json]

x_user_view_main() {
  local usage='Usage: deploys user-view [--range <from>..<to>] [--json]  (subjects on stdin without --range)' range="" subjects
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --range) [ -n "${2:-}" ] || die_usage "$usage"; case "$2" in -*|*[!A-Za-z0-9._/@^~-]*) die_usage "--range: a Git range like abc123..def456" ;; esac; range="$2"; shift ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  if [ -n "$range" ]; then subjects="$(git log --format=%s "$range" 2>/dev/null)" || die "git log $range failed here"
  else subjects="$(cat)"; fi
  jq -nrR --argjson json "${json:-0}" '
    def kind: if test("^(feat)(\\([^)]*\\))?!?:") then "new" elif test("^fix(\\([^)]*\\))?!?:") then "fix" elif test("^perf(\\([^)]*\\))?!?:") then "perf"
      elif test("^(chore|docs|ci|test|tests|build|refactor|style|revert)(\\([^)]*\\))?!?:|^Merge |^Bump |^build\\(deps") then "hidden" else "other" end;
    def text: gsub("[\\x00-\\x1f\\x7f]"; " ") | sub("^[a-z]+(\\([^)]*\\))?!?: *"; "") | ((.[0:1] | ascii_downcase) + .[1:]);
    [inputs | select(length > 0) | {k: kind, t: text}] as $all
    | ($all | map(select(.k != "hidden"))) as $v
    | ([$v[] | select(.k == "new") | "You can now \(.t)."] + [$v[] | select(.k == "fix") | "Fixed: \(.t)."]
       + [$v[] | select(.k == "perf") | "Faster: \(.t)."] + [$v[] | select(.k == "other") | "Changed: \(.t)."]) as $s
    | (if ($s | length) <= 3 then $s else $s[0:2] + ["And \(($s | length) - 2) more small changes."] end) as $out
    | {sentences: (if ($out | length) == 0 then ["Nothing your users will notice."] else $out end), visible: ($v | length), hidden: (($all | length) - ($v | length))}
    | if $json == 1 then tojson else (.sentences[], "(\(.visible) visible, \(.hidden) hidden)") end' <<<"$subjects"
}
