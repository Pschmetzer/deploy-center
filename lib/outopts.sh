# shellcheck shell=bash
# lib/outopts.sh - options every command takes for its output, handled around the command itself:
#   --jq <filter>          the JSON answer through jq (text without quotes, as gh --jq prints it)
#   --fields <a,b>         only these fields of the JSON answer, of each entry when it is a list
#   --output-file <path>   the JSON answer into a file instead of the screen: complete or not at all, readable for you only
#                          (a host that could not be read leaves the old file, too: all_json marks it in DEPLOYS_OUT_PARTIAL)
# They ask for --json by themselves and are applied in this order: fields, jq, file.
# Sourced by deploys; uses die, die_usage, SELF and VALUE_FLAGS from there, and
# deploys' own table() calls table_fit.

# out_opts <the arguments of deploys>: returns when none of the options is there. Otherwise it runs deploys again
# without them, prints what is left and ends with that run's exit code.
out_opts() {
  local a filter="" fields="" file="" hit="" own="" skip="" rest=()
  for a in "$@"; do   # the command: the first word that is no option and no value of one
    if [ -n "$skip" ]; then skip=""; case "$a" in -*) ;; *) continue ;; esac; fi
    case "$a" in
      --force|--ticket|--one|--jq|--fields|--output-file) skip=1 ;;
      -*) case " ${VALUE_FLAGS:-} " in *" $a "*) skip=1 ;; esac ;;
      # A note is text: `deploys note web "--plain"`, also after options (`deploys --json note ...`).
      note|ack|lock) return 0 ;;
      # list and changed have a --fields of their own (lib/insights.sh): it goes on to them.
      list|changed) own=1; break ;;
      *) break ;;
    esac
  done
  while [ $# -gt 0 ]; do
    a="$1"
    if [ -n "$own" ]; then
      case "$a" in
        --fields) rest+=("$a"); [ $# -lt 2 ] || { shift; rest+=("$1"); }; shift; continue ;;
        --fields=*) rest+=(--fields "${a#*=}"); hit=1; shift; continue ;;
      esac
    fi
    case "$a" in
      --) rest+=("$@"); break ;;
      --jq|--fields|--output-file)
        [ $# -ge 2 ] && [ -n "$2" ] || die_usage "$a needs a value: --jq '.[].name', --fields name,phase or --output-file list.json"
        case "$a" in --jq) filter="$2" ;; --fields) fields="$2" ;; *) file="$2" ;; esac
        hit=1; shift ;;
      --jq=*) filter="${a#*=}"; hit=1 ;;
      --fields=*) fields="${a#*=}"; hit=1 ;;
      --output-file=*) file="${a#*=}"; hit=1 ;;
      --json) ;;   # added below, once
      *) rest+=("$a"); case " ${VALUE_FLAGS:-} " in *" $a "*) [ $# -lt 2 ] || { shift; rest+=("$1"); } ;; esac ;;
    esac
    shift
  done
  [ -n "$hit" ] || return 0
  [ -z "${PLAIN_OUT:-}" ] || die_usage "--plain is for tables; --jq, --fields and --output-file are for the JSON answer. Use one or the other"
  [ "${#rest[@]}" -gt 0 ] || die_usage "Which command? For example: deploys list --jq '.[].name'"
  out_json "$filter" "$fields" "$file" "${rest[@]}"
}

# out_json <jq filter> <fields> <file> <command...>
out_json() {
  local filter="$1" fields="$2" file="$3" d rc=0 dir; shift 3
  case "$fields" in *[!A-Za-z0-9_,]*|,*|*,|*,,*) die_usage "--fields takes names with commas between them: --fields name,phase" ;; esac
  if [ -n "$file" ]; then
    [ ! -d "$file" ] || die_usage "--output-file takes a file, and $file is a folder"
    dir="$(dirname "$file")"; [ -d "$dir" ] && [ -w "$dir" ] || die_usage "--output-file: there is no folder $dir that can be written to"
  fi
  d="$(mktemp -d)"; ! declare -F trap_fn >/dev/null || trap_fn exit_rmrf "$d"
  # --json before the command's own "--": what comes after that is a name, not an option.
  local cmd=() seen="" a
  for a in "$@"; do [ -n "$seen" ] || [ "$a" != -- ] || { cmd+=(--json); seen=1; }; cmd+=("$a"); done
  [ -n "$seen" ] || cmd+=(--json)
  DEPLOYS_OUT_PARTIAL="$d/partial" "$SELF" "${cmd[@]}" > "$d/out" || rc=$?
  # A command that failed before it had an answer has said why; one that answers {"error": ...} too.
  if [ ! -s "$d/out" ]; then
    [ "$rc" != 0 ] || die "deploys $1 printed nothing, so there is nothing to select from"
    exit "$rc"
  fi
  jq empty "$d/out" >/dev/null 2>&1 || die_usage "deploys $1 has no JSON answer, so --jq, --fields and --output-file do not work with it"
  if [ "$rc" != 0 ] && jq -se 'length == 1 and (.[0] | type == "object" and (.error | type) == "object" and (.error | has("code")))' "$d/out" >/dev/null 2>&1; then
    cat "$d/out"; [ -z "$file" ] || echo "$file was not written: the command failed." >&2
    exit "$rc"
  fi
  # An exit code alone does not say it: `failing` answers 1 with a whole list. A host that was not read does.
  if [ "$rc" != 0 ] && [ -n "$file" ] && [ -e "$d/partial" ]; then
    echo "$file was not written: not everything could be read." >&2; exit "$rc"
  fi
  if [ -n "$fields" ]; then
    local miss
    miss="$(jq -rs --arg f "$fields" '($f | split(",")) as $w | [.[] | if type == "array" then .[] else . end | objects] as $r
      | ($r | map(keys_unsorted) | add // [] | unique) as $k | ($w - $k) as $m
      | if ($r | length) == 0 or ($m | length) == 0 then empty else "\($m | join(", ")); there are: \($k | join(", "))" end' "$d/out")" || miss=""
    [ -z "$miss" ] || die_usage "deploys $1 has no field $miss"
    jq --arg f "$fields" '($f | split(",")) as $w | def pick_: if type == "object" then . as $o | reduce $w[] as $k ({}; .[$k] = $o[$k]) else . end;
      if type == "array" then map(pick_) else pick_ end' "$d/out" > "$d/f" && mv -f "$d/f" "$d/out" || die "--fields could not be applied"
  fi
  if [ -n "$filter" ]; then
    jq -r "$filter" "$d/out" > "$d/f" 2> "$d/err" || die_usage "--jq: $(sed 's/^jq: //' "$d/err" | sed 's| (at [^)]*)||' | head -n 1 | cut -c1-200)"
    mv -f "$d/f" "$d/out"
  fi
  if [ -z "$file" ]; then cat "$d/out"; exit "$rc"; fi
  # Next to the target first, then moved into place: a reader never sees half a file, and a full disk leaves the old one.
  local t; t="$(umask 077; mktemp "$dir/.deploys-out.XXXXXX")" || die "could not write in $dir"
  if ! { cat "$d/out" > "$t" && chmod 600 "$t" && mv -f "$t" "$file"; }; then rm -f "$t"; die "could not write $file"; fi
  exit "$rc"
}

# table_width [tty]: the columns of the terminal the table goes to, or nothing (a pipe, a file: nothing is cut there). The
# caller says tty: inside its $( ) the output is a pipe.
table_width() {
  local w="${COLUMNS:-}"
  [ "${1:-}" = tty ] || [ "${DEPLOYS_TABLE_FIT:-}" = 1 ] || return 0
  [ -n "$w" ] || { w="$( { stty size </dev/tty; } 2>/dev/null)" && w="${w#* }"; } || w=""
  case "$w" in ''|*[!0-9]*) return 0 ;; esac
  [ "$w" -lt 40 ] || printf '%s' "$w"
}

# table_fit <width>: tab-separated rows whose widest cells are cut (with "…") until a line fits. The first column, the
# name, is cut last; no column goes below 8. A cell with colours stays as it is.
table_fit() {
  jq -Rrs --argjson max "$1" 'def len: gsub("\u001b\\[[0-9;]*m"; "") | length;
    (split("\n") | if .[-1] == "" then .[:-1] else . end | map(split("\t"))) as $r
    | ([$r[] | length] | max // 0) as $n
    | [range($n) as $i | [$r[] | .[$i] // "" | len] | max] as $w
    | def total: add + 2 * ($n - 1);
      (if $n == 0 then $w else $w | until(total <= $max or (.[1:] | all(. <= 8)) ;
          (.[1:] | max) as $m | (.[1:] | index($m) + 1) as $i | (total - $max) as $over | .[$i] = ([$m - $over, 8] | max))
        | if total > $max then .[0] = ([.[0] - (total - $max), 8] | max) else . end end) as $c
    | $r[] | [to_entries[] | .key as $i | .value | if contains("\u001b") or length <= $c[$i] then . else .[:($c[$i] - 1)] + "…" end] | join("\t")'
}

# day_range <since> <until>: "<now> <days>" for a report over whole UTC days, from --since to the end of --until (today
# without one). <since> is a date or a number of days back (30d); without it the report starts 7 days before --until.
# <now> is half a second before the midnight that ends the last day: the reports count up to and including <now>, and the
# journal has whole seconds, so that midnight is the next day's and the first one is still in.
day_range() {
  jq -rn --arg s "$1" --arg u "$2" --argjson n "$(date +%s)" '
    def day: if test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$") then (try ((. + "T00:00:00Z" | fromdateiso8601) as $t | if ($t | todate[0:10]) == . then $t else null end) catch null) else null end;
    ($n / 86400 | floor * 86400) as $today
    | (if $u == "" then $today else ($u | day) end) as $last
    | (if $s == "" then ($last // 0) - 6 * 86400 elif ($s | test("^[1-9][0-9]{0,3}d$")) then ($last // 0) - (($s[:-1] | tonumber) - 1) * 86400 else ($s | day) end) as $first
    | if $last == null or $first == null then "bad" elif $first > $last then "order" else "\($last + 86399.5) \(($last - $first) / 86400 + 1)" end' 2>/dev/null || echo bad
}
# day_range_v <since> <until>: sets now and days of the caller, or ends with what is wrong.
day_range_v() {
  local r; r="$(day_range "$1" "$2")"
  case "$r" in
    bad) die_usage "--since takes a date (2026-12-01) or a number of days (30d), --until a date" ;;
    order) die_usage "--since is after --until" ;;
  esac
  now="${r% *}" days="${r#* }"
  : "$now" "$days"   # read by the caller
}

# screen_over <text>: over what is on the terminal, from its top; the rest of each line and of the screen is cleared after it.
screen_over() { printf '\033[H'; printf '%s\n' "$1" | awk '{ printf "%s\033[K\n", $0 }'; printf '\033[J'; }

# The lines of <new> after the last line of <old> (all of <new> when that line is gone): a log that is read again
# and again (logs --follow) shows only what is new.
log_new_lines() {  # log_new_lines <old file> <new file>
  local last; last="$(grep -v '^[[:space:]]*$' "$1" 2>/dev/null | tail -n 1)"
  if [ -z "$last" ]; then cat "$2"; return 0; fi
  # Not one line but the last five of the old log, matched as a block: a repeated line ("npm warn ...",
  # "#5 DONE") no longer makes the match jump to its last repeat and swallow what is new. The longest
  # block that is found wins, at its first place; nothing found: all of <new>.
  awk 'FNR == NR { if ($0 !~ /^[ \t]*$/) { n++; o[n] = $0 } next }
    { a[++m] = $0 }
    END {
      kmax = n < 5 ? n : 5; idx = 0
      for (k = kmax; k >= 1 && !idx; k--)
        for (i = k; i <= m && !idx; i++) {
          ok = 1
          for (j = 0; j < k; j++) if (a[i - j] != o[n - j]) { ok = 0; break }
          if (ok) idx = i
        }
      if (!idx && m) print "… none of the lines shown before came again: some lines may be missing here" | "cat 1>&2"
      for (i = idx + 1; i <= m; i++) print a[i]
    }' "$1" "$2"
}

# log_json <platform> <project> <deploy id or --runtime or empty> <text to search or empty>: the masked log on stdin as JSON.
log_json() {
  jq -Rsc --arg p "$1" --arg n "$2" --arg d "$3" --arg g "$4" '(sub("\n$"; "") | if . == "" then [] else split("\n") end) as $l
    | {project:$n, platform:$p, deploy:(if $d == "" or $d == "--runtime" then null else $d end), runtime:($d == "--runtime"),
       lines:[$l[] | select($g == "" or (ascii_downcase | contains($g | ascii_downcase)))]}'
}
