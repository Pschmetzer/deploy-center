# shellcheck shell=bash
# lib/x-effort.sh — `deploys effort`: how much time went into which project, and into the one you chose to focus on.
#
#   deploys effort [--days 7] [focus <project> | focus --clear] [--json]
#
# An estimate from the times in your Claude Code transcripts (project = the folder) and the deploy journal: entries
# less than 30 minutes apart are one work block, a block counts 10 minutes at least. Reads only times and folders.
# Sourced by deploys; uses journal_file, safe_name, atomic_write, CONFIG_DIR, die, die_usage, json.
# x-command: effort | work blocks and hours per project, and the share of your focus project (an estimate) | deploys effort [--days 7] [focus <project>|focus --clear] [--json]

effort_events() { # effort_events <days>: "<iso time>\t<project>"
  local d="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects" j
  if [ -d "$d" ]; then
    find "$d" -maxdepth 2 -name '*.jsonl' -mtime -"$(($1 + 1))" -exec cat {} + 2>/dev/null \
      | jq -rR 'fromjson? | objects | select(.timestamp and .cwd) | "\(.timestamp)\t\(.cwd | sub("/\\.claude/worktrees/.*"; "") | split("/") | last)"' 2>/dev/null || true
  fi
  j="$(journal_all_file)"
  [ ! -s "$j" ] || jq -rR 'fromjson? | objects | select(.at and .name) | "\(.at)\t\(.name)"' "$j" 2>/dev/null || true
}

x_effort_main() {
  local usage='Usage: deploys effort [--days 7] [focus <project> | focus --clear] [--json]' days=7 f focus="" now out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0|????*) die_usage "$usage" ;; esac; days="$2"; shift ;;
      focus)
        f="$CONFIG_DIR/focus.json"
        case "${2:-}" in
          --clear) rm -f "$f"; echo "No focus project."; return 0 ;;
          ''|-*) die_usage "$usage" ;;
          *) safe_name "$2"; jq -nc --arg p "$2" '{project: $p}' | atomic_write "$f" || die "$f could not be written"
             echo "Focus: $2"; return 0 ;;
        esac ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ ! -s "$CONFIG_DIR/focus.json" ] || focus="$(jq -r '.project // empty' "$CONFIG_DIR/focus.json" 2>/dev/null)" || focus=""
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  out="$(effort_events "$days" | jq -Rnc --argjson now "$now" --argjson d "$days" --arg focus "$focus" '
    [inputs | split("\t") | {t: (.[0] | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null)), p: .[1]}
      | select(.t != null and .t >= $now - $d * 86400 and (.p // "") != "")]
    | group_by(.p | ascii_downcase)
    | map(.[0].p as $n | (map(.t) | sort) as $t
        | reduce $t[] as $x ([]; if length > 0 and $x - .[-1][1] <= 1800 then .[-1][1] = $x else . + [[$x, $x]] end)
        | {project: $n, blocks: length, minutes: (map([.[1] - .[0], 600] | max) | add / 60 | floor)})
    | sort_by(-.minutes, .project) | . as $all
    | ($all | map(.minutes) | add // 0) as $sum
    | {days: $d, minutes: $sum, projects: $all,
       focus: (if $focus == "" then null else
         ([$all[] | select((.project | ascii_downcase) == ($focus | ascii_downcase)) | .minutes] | add // 0) as $m
         | {project: $focus, minutes: $m, percent: (if $sum == 0 then 0 else ($m * 100 / $sum | round) end)} end)}')" \
    || die "The times could not be read."
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r 'def h: "\(. / 60 | floor)h \(. % 60)m";
    if .projects == [] then "No activity in the last \(.days) days."
    else "About \(.minutes | h) in the last \(.days) days (an estimate from session and deploy times)",
      (.projects[0:20][] | "  \(.project | gsub("[\\x00-\\x1f\\x7f]"; " "))  \(.minutes | h) in \(.blocks) block(s)") end,
    (if .focus then "Focus \(.focus.project): \(.focus.percent)% (\(.focus.minutes | h))" else empty end)' <<<"$out"
}
