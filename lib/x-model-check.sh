# shellcheck shell=bash
# lib/x-model-check.sh — `deploys model-check`: Claude Code sessions whose model does not fit their task, by your rule:
# Haiku for small things (looking up, formatting, a status, a simple fix), Sonnet for normal implementation, Opus for
# architecture and hard or repeated errors. Only a hint with a suggestion: no session is switched, stopped or blocked.
#
# Read from each session's transcript (~/.claude/projects/<folder>/<session>.jsonl, DEPLOYS_CLAUDE_PROJECTS; subagents
# are left out, they choose their own model): the model most of its answers came from, the first prompt (only matched
# against the rule's words, never shown or kept), how many answers, which tools it used, how many files it edited and how
# many tool calls failed. A session is sorted into one of four sizes:
#   hard    the first prompt has a word of hardWords (architecture, migration, security …) or hardMinErrors failed tool calls
#   large   largeMinFiles edited files or largeMinAnswers answers
#   small   at most smallMaxFiles edited files and smallMaxAnswers answers, and a word of smallWords or no edit at all
#   normal  anything else
# Then: Opus (or Fable) on small, normal or large work → Sonnet or Haiku; Haiku on large or hard work → Sonnet or Opus;
# Sonnet on small work → Haiku and Sonnet on hard work → Opus are only notes ("info").
# The rule: <config>/model-rule.json, any of the keys of `deploys model-check rule` (the rest keeps its default).
# Tests: DEPLOYS_CLAUDE_PROJECTS and DEPLOYS_CLAUDE_USAGE_NOW (lib/x-claude-usage.sh). Bash 3.2.
# x-command: model-check | Claude Code sessions whose model does not fit the task (Opus for small things, Haiku for big ones): a hint, never a switch | deploys model-check [--days 1] [--all] [--json] | rule

MC_RULE_DEFAULT='{
  "small": "haiku", "normal": "sonnet", "large": "sonnet", "hard": "opus",
  "smallWords": ["look up", "lookup", "nachschlagen", "format", "formatier", "status", "typo", "tippfehler", "rename", "umbenenn", "what is", "was ist", "which version", "welche version", "explain", "erklär", "list ", "zeig", "show me", "check whether", "prüfe ob", "simple fix", "kleiner fix", "einfache"],
  "hardWords": ["architect", "architektur", "migration", "migrier", "security", "sicherheit", "race condition", "deadlock", "root cause", "ursache", "design the", "entwirf", "konzept", "refactor the whole", "again failing", "schon wieder", "immer noch"],
  "smallMaxFiles": 2, "smallMaxAnswers": 25, "largeMinFiles": 8, "largeMinAnswers": 80, "hardMinErrors": 6
}'

mc_rule_file() { echo "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/model-rule.json"; }
# The rule in force: the defaults with model-rule.json on top (an unreadable file is said once and left out).
mc_rule() {
  local f own='{}'; f="$(mc_rule_file)"
  if [ -f "$f" ]; then
    own="$(jq -c 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" || { echo "Note: $f could not be read; the default rule applies." >&2; own='{}'; }
  fi
  jq -nc --argjson a "$MC_RULE_DEFAULT" --argjson b "$own" '$a + $b'
}

# cs_facts <days>: one line per session whose transcript changed in the last <days> days (1 = since local midnight):
# {session, project, file, model, models, answers, outTokens, tokens, toolCalls, tools, files, edits, errors,
#  started, last, prompt (the first prompt, lower case, first 600 characters: for matching only, never printed),
#  prompts (prompts typed, not tool results), context (the last answer's input, cache read and write: the context in
#  use), compactions, branches (git branches it ran on), prs ([{repo, number, t}] it linked), gaps (seconds of quiet before
#  each later prompt of 40 characters or more), waits ([{t, s}]: each later prompt and the seconds it came after the
#  step before it: how long the session waited for you)}. lib/x-long-sessions.sh and lib/x-claude-report.sh read it too.
cs_facts() {
  local root days="${1:-1}" since f
  root="$(cu_projects)"; [ -d "$root" ] || return 0
  since="$(cu_since "$days")" || return 0
  # Each transcript is read once: its line is kept until the file grows or changes (or this file does).
  local cache c size row
  cache="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/cache/model-check/$(cksum < "$LIB_DIR/x-model-check.sh" | tr ' ' -)"
  ( umask 077; mkdir -p "$cache" ) 2>/dev/null || cache=""
  [ -z "$cache" ] || find "${cache%/*}" -type f -mtime +40 -delete 2>/dev/null || true
  find "$root" -name '*.jsonl' -type f -mtime "-$((days + 1))" ! -path '*/subagents/*' 2>/dev/null | while IFS= read -r f; do
    size=$(($(wc -c < "$f"))); c=""; row=""
    [ -z "$cache" ] || c="$cache/$(printf '%s' "$f" | cksum | tr ' ' -)"
    if [ -n "$c" ] && [ -f "$c" ] && [ ! "$f" -nt "$c" ] && [ "$(head -n 1 "$c")" = "$size" ]; then
      row="$(tail -n +2 "$c")"
    else
    row="$(jq -Rsc --arg f "$f" '
      [split("\n")[] | fromjson? | objects] as $l
      | ($l | map(select(.type == "assistant" and ((.message.model // "") != "<synthetic>")))) as $a
      | ($a | group_by(.message.id // .uuid) | map(last)) as $ans
      | ($ans | map(.message.model // "unknown")) as $ms
      | ([$l[] | .timestamp // empty | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch empty)]) as $ts
      | ([$a[] | .message.content[]? | objects | select(.type == "tool_use")] | unique_by(.id)) as $tu
      | ([$l[] | select(.type == "user") | .message.content[]? | objects | select(.type == "tool_result" and .is_error == true)]) as $err
      | ([$l[] | select(.type == "user" and (.isMeta != true)) | .message.content
          | if type == "string" then . elif type == "array" then ([.[] | objects | select(.type == "text") | .text] | join(" ")) else "" end
          | select(. != "" and (startswith("<") | not))][0] // "") as $prompt
      | ([$l[] | select(.type == "user" and (.isMeta != true) and (.isCompactSummary != true)) | (.timestamp // "") as $pt
          | (.message.content | if type == "string" then . elif type == "array" and (map(objects | select(.type == "tool_result")) | length) == 0
              then ([.[] | objects | select(.type == "text") | .text] | join(" ")) else "" end)
          | select(. != "" and (startswith("<") | not)) | {t: ($pt | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null)), n: length}]) as $prompts
      | ([$l[] | {t: ((.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null))} | select(.t != null) | .t]) as $times
      | select(($ts | length) > 0 and ($ans | length) > 0)
      | {session: ([$l[] | .sessionId // empty][0] // ($f | split("/") | last | sub("\\.jsonl$"; ""))),
         project: ([$l[] | .cwd // empty] | last // "" | sub("/+$"; "") | split("/") | last // ""),
         file: $f,
         model: ($ms | group_by(.) | max_by(length) | .[0]),
         models: ($ms | group_by(.) | map({key: .[0], value: length}) | from_entries),
         answers: ($ans | length),
         outTokens: ([$ans[] | .message.usage.output_tokens // 0] | add // 0),
         tokens: ([$ans[] | .message.usage | ((.input_tokens // 0) + (.output_tokens // 0) + (.cache_creation_input_tokens // 0) + (.cache_read_input_tokens // 0))] | add // 0),
         toolCalls: ($tu | length),
         tools: ($tu | group_by(.name) | map({key: .[0].name, value: length}) | from_entries),
         files: ([$tu[] | select(.name == "Edit" or .name == "Write" or .name == "MultiEdit" or .name == "NotebookEdit") | .input.file_path // .input.notebook_path // empty] | unique | length),
         edits: ([$tu[] | select(.name == "Edit" or .name == "Write" or .name == "MultiEdit" or .name == "NotebookEdit")] | length),
         errors: ($err | length),
         started: (($ts | min) | todate), last: (($ts | max) | todate),
         prompt: ($prompt | ascii_downcase | .[:600]),
         prompts: ($prompts | length),
         context: ($ans[-1].message.usage | ((.input_tokens // 0) + (.cache_read_input_tokens // 0) + (.cache_creation_input_tokens // 0))),
         compactions: ([$l[] | select(.isCompactSummary == true or .type == "summary")] | length),
         branches: ([$l[] | .gitBranch // empty | select(. != "" and . != "HEAD")] | unique),
         prs: ([$l[] | select(.type == "pr-link") | {repo: (.prRepository // ""), number: (.prNumber // null),
                 t: ((.timestamp // "") | sub("\\.[0-9]+"; "") | (try fromdateiso8601 catch null))}] | unique_by([.repo, .number])),
         waits: [$prompts[1:][] | select(.t != null) | .t as $t | {t: $t, s: ($t - ([$times[] | select(. < $t)] | max // $t))}],
         gaps: [$prompts[1:][] | select(.t != null and .n >= 40) | .t as $t | ($t - ([$times[] | select(. < $t)] | max // $t))]}' "$f" 2>/dev/null)" || continue
      [ -z "$c" ] || ( umask 077; printf '%s\n%s\n' "$size" "$row" > "$c" ) 2>/dev/null || true
    fi
    [ -z "$row" ] || jq -c --argjson since "$since" 'select((.last | fromdateiso8601) >= $since)' <<<"$row" || true   # a half-written cache line is read anew next time
  done
}

# mc_judge: cs_facts lines on stdin → the JSON of `model-check --json` ({rule, sessions: [...]}, each with size, why,
# family, verdict ok|hint|info and suggest).
mc_judge() {
  jq -sc --argjson r "$(mc_rule)" --argjson all "${1:-0}" '
    def fam: if test("opus") then "opus" elif test("sonnet") then "sonnet" elif test("haiku") then "haiku"
             elif test("fable|mythos") then "opus" else "other" end;
    def hit($words): . as $t | [$words[] | select(. as $w | $t | contains($w))] | .[0];
    def rank: {"haiku": 1, "sonnet": 2, "opus": 3}[.] // 0;
    map(. as $s
      | ($s.prompt | hit($r.hardWords)) as $hw | ($s.prompt | hit($r.smallWords)) as $sw
      | (if $hw != null then {size: "hard", why: "the task names \"\($hw | ltrimstr(" ") | rtrimstr(" "))\""}
         elif $s.errors >= $r.hardMinErrors then {size: "hard", why: "\($s.errors) failed tool calls"}
         elif $s.files >= $r.largeMinFiles then {size: "large", why: "\($s.files) files edited"}
         elif $s.answers >= $r.largeMinAnswers then {size: "large", why: "\($s.answers) answers"}
         elif $s.files <= $r.smallMaxFiles and $s.answers <= $r.smallMaxAnswers and ($sw != null or $s.edits == 0)
           then {size: "small", why: ((if $sw != null then "the task names \"\($sw | ltrimstr(" ") | rtrimstr(" "))\"" else "no file edited" end) + ", \($s.answers) answers")}
         else {size: "normal", why: "\($s.files) files edited, \($s.answers) answers"} end) as $c
      | ($s.model | fam) as $f | ($r[$c.size] // "sonnet") as $want
      | (if $f == "other" or $f == $want then "ok"
         elif $f == "opus" then "hint"
         elif $f == "haiku" and ($want | rank) > 1 and ($c.size == "large" or $c.size == "hard") then "hint"
         elif $f == "haiku" then "ok"
         else "info" end) as $v
      | ($s | del(.prompt, .file, .gaps, .waits)) + $c + {family: $f, verdict: $v, suggest: (if $v == "ok" then null else $want end)})
    | map(select($all == 1 or .verdict != "ok"))
    | {rule: ($r | del(.smallWords, .hardWords)), hints: map(select(.verdict == "hint")) | length,
       sessions: sort_by(if .verdict == "hint" then 0 elif .verdict == "info" then 1 else 2 end, .last) }'
}

mc_say() {  # mc_say <family>: the model's name in a sentence
  case "$1" in opus) echo Opus ;; sonnet) echo Sonnet ;; haiku) echo Haiku ;; *) echo "$1" ;; esac
}

x_model_check_main() {
  local days=1 all=0 j=0 out
  [ "${json:-0}" = 1 ] && j=1
  if [ "${1:-}" = rule ]; then
    shift; [ "${1:-}" != --json ] || j=1
    if [ "$j" = 1 ]; then mc_rule; return 0; fi
    echo "The rule ($(mc_rule_file); missing keys keep their default):"
    mc_rule | jq -r 'to_entries[] | "  \(.key): \(.value | if type == "array" then join(", ") else tostring end)"'
    return 0
  fi
  while [ $# -gt 0 ]; do
    case "$1" in
      --today) days=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes a number of days, 1 to 999"; days="$2"; shift ;;
      --all) all=1 ;;
      --json) j=1 ;;
      -h|--help) echo "Usage: deploys model-check [--days 1] [--all] [--json] | rule [--json]"; return 0 ;;
      *) die_usage "Usage: deploys model-check [--days 1] [--all] [--json] | rule [--json]" ;;
    esac
    shift
  done
  out="$(cs_facts "$days" | mc_judge "$all")" || die "Could not read the Claude Code transcripts."
  if [ "$j" = 1 ]; then echo "$out"; return 0; fi
  local when="today"; [ "$days" = 1 ] || when="in the last $days days"
  if [ "$(jq '.sessions | length' <<<"$out")" = 0 ]; then echo "Every Claude Code session $when fits its model (rule: deploys model-check rule)."; return 0; fi
  { printf 'SESSION\tPROJECT\tMODEL\tTASK\tWHY\tSUGGESTION\n'
    jq -r '.sessions[] | [.session[:8], (if .project == "" then "-" else .project end), .model, .size, .why,
      (if .verdict == "ok" then "fits" elif .verdict == "hint" then "use " + .suggest else "maybe " + .suggest end)] | @tsv' <<<"$out"; } | table
  echo
  echo "Only a hint: nothing was switched. A session changes its model with /model; your rule: deploys model-check rule."
}
