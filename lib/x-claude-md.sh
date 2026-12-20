# shellcheck shell=bash
# lib/x-claude-md.sh — `deploys claude-md`: what your CLAUDE.md rules cost, and which never come into play.
#
#   deploys claude-md [<folder>] [--days 14] [--json]
#
# ~/.claude/CLAUDE.md and the folder's CLAUDE.md, AGENTS.md and .claude/rules/*.md with their @imports: tokens (about 4
# characters each) per file and section, lines written twice, pairs of "always" and "never" about the same words, and
# sections whose `code` words no tool call of the last days used. All hints: a rule can matter without being visible.
# Reads only. Sourced by deploys; uses tx_files (lib/x-recall.sh), die, die_usage, json.
# x-command: claude-md | the cost of your CLAUDE.md rules, doubles, contradictions, sections never used | deploys claude-md [<folder>] [--days 14] [--json]

claude_md_files() {  # claude_md_files <folder>: the rule files that exist, imports followed once
  local f i p
  for f in "$HOME/.claude/CLAUDE.md" "$1/CLAUDE.md" "$1/AGENTS.md" "$1"/.claude/rules/*.md; do
    [ -f "$f" ] || continue
    echo "$f"
    while IFS= read -r i; do
      [ -n "$i" ] || continue
      case "$i" in \~/*) p="$HOME/${i#??}" ;; /*) p="$i" ;; *) p="$(dirname "$f")/$i" ;; esac
      [ ! -f "$p" ] || echo "$p"
    done < <(sed -n 's/^@\([^ ]*\.md\) *$/\1/p' "$f")
  done | awk '!seen[$0]++'
}

x_claude_md_main() {
  local usage="Usage: deploys claude-md [<folder>] [--days 14] [--json]" days=14 dir="" f docs="" used sessions=0 out files
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "$usage"; days="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$dir" ] && [ -d "$1" ] || die_usage "$usage"; dir="$1" ;;
    esac
    shift
  done
  [ -n "$dir" ] || dir="$PWD"
  files="$(claude_md_files "$dir")"
  [ -n "$files" ] || die "No CLAUDE.md, AGENTS.md or rule file for $dir"
  while IFS= read -r f; do
    docs+="$(jq -Rsc --arg f "$f" '{file: $f, text: .}' "$f")"$'\n'
  done <<<"$files"
  used=""
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    sessions=$((sessions + 1))
    used+="$(jq -Rr 'fromjson? | .message.content? | arrays | .[] | select(.type == "tool_use") | .input | .. | strings | .[0:500]' "$f" 2>/dev/null || true)"$'\n'
  done <<<"$(tx_files "$days")"
  out="$(printf '%s' "$docs" | jq -sc --rawfile used <(printf '%s' "$used") --argjson n "$sessions" --argjson days "$days" --arg home "$HOME" '
    def tok: length / 4 | floor;
    def short: if startswith($home + "/") then "~" + ltrimstr($home) else . end;
    def words: ascii_downcase | [scan("[a-zäöüß_-]{4,}")] | unique;
    . as $d
    | [$d[] | (.file | short) as $f | .text | split("\n(?=#{1,3} )"; "") [] | select(test("\\S"))
        | {file: $f, section: (split("\n")[0] | sub("^#+ *"; "") | .[0:80]), text: ., tokens: tok,
           terms: ([scan("`([^`\n]{3,60})`") | .[0]] | unique)}] as $s
    | [$d[] | (.file | short) as $f | .text | split("\n")[] | gsub("^\\s*[-*>]\\s*|\\s+$"; "") | {f: $f, l: .}] as $lines
    | ([$lines[] | select(.l | length >= 30)]) as $long
    | ([$long[] | select(.l | test("\\b(always|immer)\\b"; "i"))]) as $yes
    | ([$long[] | select(.l | test("\\b(never|nie|niemals)\\b|do not|don.t"; "i"))]) as $no
    | {tokens: ([$d[] | .text | tok] | add), sessions: $n, days: $days,
       files: [$d[] | {file: (.file | short), tokens: (.text | tok)}],
       biggest: ($s | sort_by(-.tokens)[:5] | map({file, section, tokens})),
       doubles: ([$long | group_by(.l)[] | select(length > 1) | {line: .[0].l[0:200], files: (map(.f) | unique)}][:10]),
       contradictions: ([$yes[] as $y | $no[] as $m | select($y.l != $m.l) | ($y.l | words) as $a | ($m.l | words) as $b
           | select(($a - ($a - $b) | length) >= 4) | {always: $y.l[0:200], never: $m.l[0:200]}][:10]),
       unused: ([$s[] | select(.terms != [] and $n > 0) | select(.terms | all(. as $t | $used | contains($t) | not)) | {file, section, tokens}] | sort_by(-.tokens)[:10])}')" || die "Could not read the rules"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '"About \(.tokens) tokens in \(.files | length) file(s), sent with every session (\(.sessions) in \(.days) days: \(.tokens * .sessions) tokens at least once each).",
      (.files[] | "  \(.tokens)  \(.file)"),
      "Biggest sections:", (.biggest[] | "  \(.tokens)  \(.section)  (\(.file))"),
      (if .doubles != [] then "Written twice:", (.doubles[] | "  \(.line)  (\(.files | join(", ")))") else empty end),
      (if .contradictions != [] then "Check for contradiction:", (.contradictions[] | "  always: \(.always)\n  never:  \(.never)") else empty end),
      (if .unused != [] then "No tool call used their `code` words:", (.unused[] | "  \(.tokens)  \(.section)  (\(.file))") else empty end)' <<<"$out"
  fi
}
