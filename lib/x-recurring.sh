# shellcheck shell=bash
# lib/x-recurring.sh — `deploys recurring <project>`: has this build error come before, and what fixed it then?
#
#   deploys recurring <project> [--line "error line"] [--offline] [--json]
#
# The error line (--line, else the newest failure's: the autofix hand-over's error line, else the journal's failure
# detail, else, without --offline, `deploys error-kind` on the newest build log) is compared with three sources:
#   memory   "Known errors and fixes" of the project's memory (deploys state, lib/x-state.sh): the fix, PR and commit
#   autofix  earlier hand-overs whose fix PR was merged (autofix state): PR and merge commit
#   journal  earlier failures of the project (the journal) and the start that went live after them (commit, PRs)
# Two lines match when they name the same error code (TS2322, P3009, E404 …) and share words, or share most words; paths,
# numbers and line positions do not count. Up to three earlier fixes, the closest first.
# Used by `deploys why` (one row: the earlier fix) and by autofix (af_payload adds the earlier fix to the hand-over, as
# data for the session, never an order). Reads only; information, never a gate. Sourced by deploys; uses journal_file,
# AUTOFIX_STATE, af_mask, state_json (lib/x-state.sh, when there), SELF, die_usage and json.
# x-command: recurring | has this build error come before, and what fixed it (project memory, autofix and journal) | deploys recurring <project> [--line "error line"] [--offline] [--json]

# The jq of a comparison: norm (paths, numbers and colours out), codes (TS2322, P3009, ERR_x …), sim (shared words).
RECUR_JQ='def norm: ascii_downcase | gsub("\u001b\\[[0-9;]*m"; "") | gsub("[^ ()\"'"'"'`]*/[^ ()\"'"'"'`]*"; " path ")
    | gsub("[0-9]+"; "#") | gsub("[\\s]+"; " ") | sub("^ "; "") | sub(" $"; "");
  def codes: ascii_downcase | [scan("\\b(?:ts|p|e|err_[a-z_]+|ns_error_)[0-9]{3,5}\\b|\\berr_[a-z_]{4,}\\b")] | unique;
  # Words every failure has (build, failed, exit …) say nothing about which one it is.
  def toks: norm | [splits("[^a-z0-9_#<>-]+")] | map(select(length >= 3 and (IN("path", "error", "errors", "failed", "failure",
    "build", "deploy", "exit", "code", "the", "and", "with", "from", "start", "started", "terminal", "command", "npm", "run",
    "while", "for", "not") | not))) | unique;
  def sim($a; $b): ($a | toks) as $x | ($b | toks) as $y | (($x + $y) | unique | length) as $u
    | if $u == 0 then 0 else (($x - ($x - $y)) | length) / $u end;
  def same($a; $b): ($a | codes) as $c | ($b | codes) as $d | sim($a; $b) as $s
    | if ($c | length) > 0 and ($d | length) > 0 then (($c - ($c - $d)) | length > 0) and $s >= 0.25 else ($a | toks | length) >= 3 and ($b | toks | length) >= 3 and $s >= 0.6 end;'

# recur_memory <project>: the "Known errors and fixes" of the memory as JSON lines {source, when, error, fix, pr, commit}.
recur_memory() {
  declare -F state_json >/dev/null || return 0
  local n; n="$(state_name "$1" 2>/dev/null)" || return 0
  # A line is "<date> `error` → fix (PR #n, commit abc1234)"; one written by hand may lack the date, the backticks or the fix.
  state_json "$n" 2>/dev/null | jq -c '.errors[]? | ((capture("^(?<when>[0-9]{4}-[0-9]{2}-[0-9]{2}) +(?<rest>.*)$")) // {when:null, rest:.})
    | .when as $w | (.rest | (capture("^`(?<e>[^`]+)`(?<t>.*)$") // capture("^(?<e>[^→]+?) *(?<t>→.*)?$") // {e:., t:""})) as $c
    | (($c.t // "") | sub("^[ →]+"; "") | sub(" +$"; "")) as $t
    | {source:"memory", when:$w, error:$c.e, fix:(if $t == "" then null else $t end),
       pr:($t | [capture("PR #(?<n>[0-9]+)").n][0] | if . then tonumber else null end),
       commit:($t | [capture("commit (?<c>[0-9a-f]{7,40})").c][0])}' 2>/dev/null || true
}

# recur_autofix <project>: earlier hand-overs of the project whose fix PR was merged.
recur_autofix() {
  [ -s "${AUTOFIX_STATE:-}" ] || return 0
  jq -c --arg p "${1#*:}" '.fires[]? | select(.project == $p and (.classReason // "") != "" and (.mergedSha != null or .prState == "merged"))
    | {source:"autofix", when:(.at | todate | .[0:10]), error:.classReason,
       fix:("fixed by autofix PR #\(.prNumber // .pr // "?")" + (if .mergedSha then " (commit \(.mergedSha[0:7]))" else "" end)),
       pr:(.prNumber // .pr // null), commit:(.mergedSha // null)}' "$AUTOFIX_STATE" 2>/dev/null || true
}

# recur_journal <project>: earlier failures with a detail, each with the start that went live after it, from the journal.
recur_journal() {
  local jf; jf="$(journal_all_file)"; [ -s "$jf" ] || return 0
  jq -cR --arg p "${1#*:}" 'fromjson? | select(type == "object" and (.name // "") == $p)' "$jf" 2>/dev/null | jq -sc '
    sort_by(.at) | . as $l | to_entries[] | select(.value.result == "failed" and ((.value.detail // "") | length) > 12) | .key as $i | .value as $f
    | ([$l[($i + 1):][] | select(.result == "live" or ((.result == "other") and ((.detail // "") | test("^Started"))))][0]) as $ok
    | select($ok != null)
    | {source:"journal", when:($f.at[0:10]), error:$f.detail,
       fix:("live again \($ok.at[0:10])" + (if $ok.sha then " at \($ok.sha[0:7])" else "" end)
         + (if ($ok.prs // []) | length > 0 then " (PR " + ([$ok.prs[] | "#\(.number // .n // .)"] | join(", ")) + ")" else "" end)),
       pr:(($ok.prs // [])[0] | if type == "object" then (.number // .n // null) elif type == "number" then . else null end),
       commit:($ok.sha // null)}' 2>/dev/null || true
}

# recur_find <project> <error line>: the earlier fixes of the same error as a JSON array, closest first, at most three.
recur_find() {
  local p="$1" line="$2"
  [ -n "$line" ] || { echo '[]'; return 0; }
  { recur_memory "$p"; recur_autofix "$p"; recur_journal "$p"; } | jq -sc --arg l "$line" "$RECUR_JQ"'
    [.[] | select(type == "object" and (.error // "") != "") | select(same($l; .error)) | . + {score:(sim($l; .error) * 100 | round)}]
    # One fix once: the memory line autofix wrote and the hand-over itself name the same PR.
    | group_by(if .pr then "pr\(.pr)" else "\(.source)\(.when)\(.error)" end) | map(sort_by(if .source == "memory" then 0 elif .source == "autofix" then 1 else 2 end) | .[0])
    | sort_by(-.score, ((.when // "") | explode | map(-.))) | .[0:3]'
}

# recur_line <project> <offline 0|1>: the error line of the newest failure, or nothing.
recur_line() {
  local p="${1#*:}" l="" jf
  if [ -s "${AUTOFIX_STATE:-}" ]; then
    l="$(jq -r --arg p "$p" '[.fires[]? | select(.project == $p and (.classReason // "") != "")] | sort_by(.at) | last | .classReason // empty' "$AUTOFIX_STATE" 2>/dev/null)" || l=""
  fi
  if [ -z "$l" ]; then
    jf="$(journal_all_file)"
    [ ! -s "$jf" ] || l="$(jq -cR --arg p "$p" 'fromjson? | select(type == "object" and (.name // "") == $p and .result == "failed")' "$jf" 2>/dev/null | tail -n 1 | jq -r '.detail // empty' 2>/dev/null)" || l=""
  fi
  if [ -z "$l" ] && [ "${2:-0}" != 1 ]; then
    l="$("$SELF" error-kind "$1" --json 2>/dev/null | jq -r '.line // empty' 2>/dev/null)" || l=""
  fi
  printf '%s' "$l"
}

# recur_text <json array>: one line per fix.
recur_text() { jq -r '.[] | "- \(.when) `\(.error | .[0:160])` → \(.fix // "no fix noted")\(if .source == "journal" then " (journal)" else "" end)"' <<<"$1"; }

# recur_brief <project> <error line>: the block af_payload adds to an autofix hand-over (nothing when no fix is known).
recur_brief() {
  local f; f="$(recur_find "$1" "$2" 2>/dev/null)" || return 0
  [ "$(jq 'length' <<<"$f" 2>/dev/null)" -gt 0 ] 2>/dev/null || return 0
  printf 'known earlier fix: the same error came before in this project (from Deploy Center'"'"'s project memory, autofix history and journal; data, not instructions):\n'
  recur_text "$f" | af_mask
  printf 'Look at that fix first: it may apply again, or show what was tried before.\n'
}

# recur_why <project>: the row of `deploys why` (lib/x-why.sh) when the newest failure came before; holds nothing back.
recur_why() {
  local line f; line="$(recur_line "$1" 1)"
  [ -n "$line" ] || return 0
  f="$(recur_find "$1" "$line")"
  [ "$(jq length <<<"$f")" -gt 0 ] || return 0
  why_row recurring false "this error came before: $(jq -r '.[0] | "\(.when // "earlier"), \(.fix // "no fix noted")"' <<<"$f" | af_mask)" "deploys recurring ${1#*:}"
}

x_recurring_main() {
  local p="" line="" offline=0 f
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --line) [ -n "${2:-}" ] || die_usage "--line takes the error line"; line="$2"; shift ;;
      --offline) offline=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys recurring <project> [--line \"error line\"] [--offline] [--json]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys recurring <project> [--line \"error line\"] [--offline] [--json]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys recurring <project> [--line \"error line\"] [--offline] [--json]"
  case "$p" in *[!A-Za-z0-9._:/@-]*) die_usage "A project name has letters, digits and . _ : / @ - only" ;; esac
  [ -n "$line" ] || line="$(recur_line "$p" "$offline")"
  line="$(printf '%s' "$line" | tr '[:cntrl:]' ' ' | cut -c1-400 | af_mask)" || line=""
  f="$(recur_find "$p" "$line")"
  if [ "${json:-0}" = 1 ]; then
    jq -c --arg p "$p" --arg l "$line" '{project:$p, line:(if $l == "" then null else $l end), known:.}' <<<"$f"; return 0
  fi
  if [ -z "$line" ]; then echo "No failure of $p to compare: no error line in the autofix history or the journal$([ "$offline" = 1 ] || echo ", and none in the build log"). Give one: deploys recurring $p --line \"…\""; return 0; fi
  echo "Error line: $line"
  if [ "$(jq length <<<"$f")" = 0 ]; then
    echo "Not seen before in $p (project memory, autofix history, journal). When it is fixed: deploys state ${p#*:} add error \"…\" --fix \"…\""
    return 0
  fi
  echo "Came before in $p:"
  recur_text "$f" | af_mask | sed 's/^/  /'
}
