# shellcheck shell=bash
# lib/x-checklist.sh — `deploys checklist`: your own "before you deploy" list per project (checklists.json).
#
#   deploys checklist [<project>] [--json]          the points for a project (and the "*" points for all), or every list
#   deploys checklist add <project|*> "text"        add a point (200 characters; a text that looks like a secret is refused)
#   deploys checklist remove <project|*> <n>        take away point n (the numbers the list shows)
#   deploys checklist <project> --after             the points for after a deploy (IDEEN-4 #122): added as after:<project>
#                                                   or after:* ("look at the error rate", "tell support")
#   deploys checklist kind [<task text>] [--file <path>]... [--git [<base>]] [--stdin]
#                                                   the kind of a task (migration, auth, ui, build-fix, api, docs or small)
#                                                   from its text and the files it changes, and the checklist for that kind
#   deploys checklist kinds                         every kind: its title, how many points, built in or your own
#
# The lists by kind are Markdown files: lib/checklists/<kind>.md next to deploys, replaced by your own
# <config>/checklists/<kind>.md (an empty file switches one off). Small tasks get none. Their points go at the end of
# the briefs Deploy Center writes (the autofix prompt, `deploys dispatch`): help for the session, never a gate.
#
# It is a reminder, never a gate: nothing waits for a tick and no deploy command reads it, so it cannot hold anything back
# or let anything through. checklists.json is {"<project>": ["point", ...], "*": ["point for every project"]}.
# `add` and `remove` change that file (refused in observer mode). Sourced by deploys; uses CONFIG_DIR, atomic_write,
# note_text (lib/notes.sh), require_write and die.
# x-command: checklist | your own list of points to look at before deploying a project, and after it; a checklist by kind of task for briefs (a reminder, never a gate) | deploys checklist [<project>] [--after] [--json] | add <project|*> "text" | remove <project|*> <n> | kind [<text>] [--file <path>]... [--git [<base>]] | kinds

checklist_file() { printf '%s' "$CONFIG_DIR/checklists.json"; }

# checklist_for <project>: JSON {project, points:[{scope, n, text}]} from stdin (the file's JSON or {}).
checklist_for() {
  jq -c --arg p "$1" '
    (if type == "object" then . else {} end) as $c
    | { project: $p, points: ( [ ($c["*"] // []) | to_entries[] | {scope: "*", n: (.key + 1), text: (.value | tostring)} ]
                               + (if $p == "" or $p == "*" then [] else [ ($c[$p] // []) | to_entries[] | {scope: $p, n: (.key + 1), text: (.value | tostring)} ] end) ) }'
}

# checklist_points <project>: the texts of its points and the "*" ones, as a JSON array ([] without any). preview and
# deploy --dry-run show them (IDEEN-21-cli-b #6); nothing waits for them.
checklist_points() {
  local f; f="$(checklist_file)"
  [ -s "$f" ] || { echo '[]'; return 0; }
  checklist_for "$1" < "$f" 2>/dev/null | jq -c '[.points[].text]' 2>/dev/null || echo '[]'
}

# checklist_lines <project>: the points as lines for a person, nothing when there are none.
checklist_lines() {
  checklist_points "$1" | jq -r --arg p "$1" 'if length == 0 then empty else "Your checklist for \($p) (a reminder; nothing waits for it):", (.[] | "  [ ] \(.)") end'
}

# The kinds of task, in the order a tie is decided; "small" gets no checklist.
CHECKLIST_KINDS="migration auth build-fix api ui docs"

# checklist_kind_of: stdin {text, files: [...]}; out {kind, why, also: [...], scores: {...}}. Pure. A word in the text
# counts twice (up to three words a kind), each file once. Nothing found, or a small change ("typo", "rename") with no
# strong sign of another kind: small.
checklist_kind_of() {
  jq -c '
    def rx: {
      migration: {t: "\\b(migrat\\w*|schema|database|datenbank\\w*|db|sql|postgres\\w*|mysql|sqlite|prisma|alembic|drizzle|knex|sequelize|typeorm|backfill|columns?|spalten?|tabellen?|foreign key|fremdschlüssel)\\b",
                  f: "(^|/)(migrations?|migrate|db|database|alembic|prisma|drizzle)/|\\.sql$|(^|/)schema\\.(prisma|rb|sql)$"},
      auth: {t: "\\b(auth\\w*|log ?in|log ?out|sign ?(in|up|out)|oauth\\w*|sso|saml|jwt|passw(ord|ort)\\w*|2fa|mfa|totp|permissions?|roles?|berechtigung\\w*|rechte|anmeld\\w*|abmeld\\w*|csrf|cookies?|session tokens?)\\b",
             f: "(^|/)(auth|login|logout|signin|signup|session|sessions|permissions?|oauth|sso)([/._-]|$)|(^|/)middleware\\.(ts|js)$|passport"},
      "build-fix": {t: "(\\bbuild\\w* (fail\\w*|broken|error\\w*|red|kaputt)|\\bfailed (build|deploy)|fails to (build|compile)|\\bcompil\\w* (error|fehler)|\\btype ?(error|check\\w*)s?\\b|\\btsc\\b|\\bci (is )?(red|failing|broken|rot)|\\bred (ci|build|main)\\b|\\blint (error|fail\\w*)|build-fehler|kompiliert nicht|baut nicht|\\bfix (the )?build\\b|\\bbroken build\\b|typprüfung)",
                    f: "(^|/)(package\\.json|package-lock\\.json|pnpm-lock\\.yaml|yarn\\.lock|tsconfig[^/]*\\.json|dockerfile|makefile|build\\.sh|package\\.swift|(vite|next|webpack|rollup)\\.config\\.[a-z]+|\\.eslintrc[^/]*)$|^\\.github/workflows/"},
      api: {t: "\\b(api|apis|endpoints?|routes?|rest|graphql|grpc|webhooks?|openapi|swagger|requests?|responses?|status codes?|schnittstellen?|http (handler|client))\\b",
            f: "(^|/)(api|apis|routes?|controllers?|endpoints?|handlers?|graphql|webhooks?|server)/|openapi|swagger|\\.(graphql|proto)$"},
      ui: {t: "\\b(ui|ux|buttons?|knopf|knöpfe|pages?|seiten?|screens?|layout|css|styles?|styling|design|dark mode|responsive|components?|komponenten?|views?|ansicht\\w*|modal|dialogs?|forms?|formular\\w*|icons?|fonts?|colou?rs?|farben?|animation\\w*|swiftui|tooltips?|menus?|menü\\w*|sidebar|header|footer|oberfläche|frontend)\\b",
           f: "\\.(css|scss|sass|less|tsx|jsx|vue|svelte|html|storyboard|xib)$|(^|/)(components?|views?|pages|ui|styles?|screens?)/|View\\.swift$"},
      docs: {t: "\\b(docs?|documentation|dokumentation|doku|readme|guides?|anleitung\\w*|changelog|man ?page|tutorial|faq)\\b",
             f: "\\.(md|mdx|rst|adoc)$|(^|/)(docs?|man)/"}};
    def small: "\\b(typo|typos|tippfehler|rename|renames|umbenenn\\w*|wording|formulierung|bump|comments?|kommentar\\w*|tweak|kleinigkeit\\w*|cleanup|aufräumen|whitespace|spacing|lint warnings?)\\b";
    (.text // "" | tostring | ascii_downcase) as $t | [(.files // [])[] | strings] as $f
    | ($kinds | split(" ")) as $order
    | [ $order | to_entries[] | .key as $i | .value as $k | rx[$k] as $r
        | ([$t | match($r.t; "g") | .string] | unique) as $words
        | ([$f[] | select(ascii_downcase | test($r.f))]) as $files
        | {kind: $k, i: $i, words: $words, files: $files, score: (2 * ([$words | length, 3] | min) + ($files | length))} ] as $all
    | ($all | sort_by(-.score, .i)) as $ranked
    | ([$t | match(small; "g") | .string] | unique) as $sw
    | $ranked[0] as $best
    | (if $best.score == 0 then {kind: "small", why: (if ($sw | length) > 0 then "a small change: \($sw[0:3] | join(", "))" else "nothing in the text or the files points to a kind" end)}
       elif ($sw | length) > 0 and $best.score < 4 then {kind: "small", why: "a small change: \($sw[0:3] | join(", "))"}
       else {kind: $best.kind, why: ([ (if ($best.words | length) > 0 then "text: \($best.words[0:3] | join(", "))" else empty end),
                                       (if ($best.files | length) > 0 then "files: \($best.files[0:3] | join(", "))\(if ($best.files | length) > 3 then " and \(($best.files | length) - 3) more" else "" end)" else empty end) ] | join("; "))} end)
    | . + {also: [ $ranked[] | select(.kind != $best.kind and .score >= 4) | .kind ],
           scores: ($all | map({key: .kind, value: .score}) | from_entries)}' --arg kinds "$CHECKLIST_KINDS"
}

# checklist_kind_file <kind>: the Markdown file that holds its points: your own in <config>/checklists/, else the one of
# Deploy Center. Nothing for an unknown kind or "small".
checklist_kind_file() {
  case " $CHECKLIST_KINDS " in *" ${1:-} "*) ;; *) return 1 ;; esac
  if [ -f "$CONFIG_DIR/checklists/$1.md" ]; then printf '%s' "$CONFIG_DIR/checklists/$1.md"
  elif [ -f "$LIB_DIR/checklists/$1.md" ]; then printf '%s' "$LIB_DIR/checklists/$1.md"
  else return 1; fi
}

# checklist_kind_list <kind>: {kind, title, source: builtin|own|none, file, points: [...]} (points: the "- " lines, at
# most 12, 300 characters each).
checklist_kind_list() {
  local f src=none
  f="$(checklist_kind_file "$1")" || f=""
  case "$f" in "") ;; "$CONFIG_DIR"/*) src=own ;; *) src=builtin ;; esac
  { [ -z "$f" ] || cat "$f"; } | jq -Rsc --arg k "$1" --arg s "$src" --arg f "$f" '
    split("\n") as $l
    | {kind: $k, title: ([$l[] | select(test("^# ")) | sub("^# +"; "") | sub("\\s+$"; "")][0] // $k), source: $s, file: $f,
       points: ([$l[] | select(test("^\\s{0,3}[-*] +\\S")) | sub("^\\s*[-*] +(\\[[ xX]\\] +)?"; "") | sub("\\s+$"; "") | .[0:300] | select(length > 0)][0:12])}'
}

# checklist_brief <kind>: the block for the end of a brief, nothing for small or an empty list.
checklist_brief() {
  checklist_kind_list "$1" | jq -r 'if (.points | length) == 0 then empty else
    "Checklist for this kind of task (\(.title); help, not a gate: use what applies, skip what does not):", (.points[] | "- [ ] \(.)") end'
}

# The end of the autofix prompts (af_prompt in deploys, docs/AUTOFIX.md; with "local", af_local_prompt): the build-fix list.
checklist_af_prompt() {
  local b; b="$(checklist_brief build-fix)"
  [ -n "$b" ] || return 0
  printf '\n%s\n' "$b"
}

# checklist_git_files <base>: the files the branch in this folder changes against <base> (default: origin's default
# branch), and the ones changed but not committed. One a line.
checklist_git_files() {
  local base="${1:-}" b
  git rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "--git needs a git folder: cd into the repository first"
  if [ -z "$base" ]; then
    b="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)" || b=""
    for base in "$b" origin/main origin/master main master; do [ -n "$base" ] && git rev-parse -q --verify "$base^{commit}" >/dev/null 2>&1 && break; base=""; done
  fi
  { [ -z "$base" ] || git diff --name-only "$base...HEAD" -- 2>/dev/null; git diff --name-only HEAD -- 2>/dev/null; git ls-files --others --exclude-standard 2>/dev/null; } | awk 'NF && !seen[$0]++'
}

# checklist_kind_main <args>: `deploys checklist kind`.
checklist_kind_main() {
  local text="" files='[]' fromin=0 git=0 base="" out list f usage='Usage: deploys checklist kind [<task text>|--task <text>] [--file <path>]... [--git [<base>]] [--stdin] [--json]'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --file) [ -n "${2:-}" ] || die_usage "--file takes a path"; files="$(jq -c --arg f "$2" '. + [$f]' <<<"$files")"; shift ;;
      --task) [ -n "${2:-}" ] || die_usage "--task takes the text of the task"; text="${text:+$text }$2"; shift ;;   # a text that starts with - (the MCP tool)
      --git) git=1; case "${2:-}" in ""|-*) ;; *) base="$2"; shift ;; esac ;;
      --stdin|-) fromin=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) text="${text:+$text }$1" ;;
    esac
    shift
  done
  [ "$fromin" = 0 ] || text="${text:+$text$'\n'}$(head -c 20000)"
  if [ "$git" = 1 ]; then
    files="$(checklist_git_files "$base" | head -n 500 | jq -Rnc --argjson f "$files" '$f + [inputs]')" || die "Could not list the changed files"
  fi
  [ -n "$text" ] || [ "$files" != '[]' ] || die_usage "Say what the task is (text, --stdin) or which files it changes (--file, --git). $usage"
  out="$(jq -n --arg t "$text" --argjson f "$files" '{text: $t, files: $f}' | checklist_kind_of)" || die "The task could not be read."
  list='null'; [ "$(jq -r .kind <<<"$out")" = small ] || list="$(checklist_kind_list "$(jq -r .kind <<<"$out")")"
  out="$(jq -c --argjson l "$list" --argjson n "$(jq length <<<"$files")" '. + {files: $n, checklist: $l}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r '"Kind: \(.kind)\(if .why != "" then " (\(.why))" else "" end)",
    (if (.also | length) > 0 then "Also looks like: \(.also | join(", "))" else empty end),
    (if .checklist == null then "No checklist: small tasks need none."
     elif (.checklist.points | length) == 0 then "No checklist for \(.kind)\(if .checklist.source == "own" then " (your file \(.checklist.file) is empty)" else "" end)."
     else "\(.checklist.title) (help, not a gate\(if .checklist.source == "own" then "; your own list" else "" end)):", (.checklist.points[] | "  [ ] \(.)") end)' <<<"$out"
}

# checklist_kinds_main: `deploys checklist kinds`.
checklist_kinds_main() {
  [ "$#" -eq 0 ] || die_usage "Usage: deploys checklist kinds [--json]"
  local k out='[]'
  for k in $CHECKLIST_KINDS; do out="$(jq -c --argjson l "$(checklist_kind_list "$k")" '. + [$l | {kind, title, source, file, points: (.points | length)}]' <<<"$out")"; done
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; return 0; fi
  jq -r '.[] | "\(.kind)\t\(.title)\t\(.points) points\t\(if .source == "own" then "your own: \(.file)" elif .source == "builtin" then "built in" else "none" end)"' <<<"$out" | table
  echo "small: no checklist. Your own list replaces a built-in one: $CONFIG_DIR/checklists/<kind>.md (an empty file switches it off)."
}

x_checklist_main() {
  local f; f="$(checklist_file)"
  case "${1:-}" in
    kind) shift; checklist_kind_main "$@"; return ;;
    kinds) shift; checklist_kinds_main "$@"; return ;;
    add)
      [ "$#" -ge 3 ] || die_usage "Usage: deploys checklist add <project|*> \"text\""
      local p="$2" t cur='{}'; shift 2
      case "$p" in *[!A-Za-z0-9._:/@*-]*|'') die_usage "A project name has letters, digits and . _ : / @ - only (or * for every project)" ;; esac
      declare -F note_text >/dev/null || die "lib/notes.sh is not next to deploys."
      t="$(note_text "$*")" || exit 1
      require_write "checklist add"
      mkdir -p "$(dirname "$f")"; file_lock "$f" || die "The checklist is being written by another run: try again."
      if [ -s "$f" ]; then cur="$(jq -c 'if type == "object" then . else error("not an object") end' "$f" 2>/dev/null)" || die "$f is not a JSON object; deploys lint says what is wrong"; fi
      [ "$(jq --arg p "$p" '(.[$p] // []) | length' <<<"$cur")" -lt 30 ] || { file_unlock "$f"; die "30 points for $p are enough"; }
      jq --arg p "$p" --arg t "$t" '.[$p] = ((.[$p] // []) + [$t])' <<<"$cur" | atomic_write "$f" || { file_unlock "$f"; die "Could not write $f"; }
      file_unlock "$f"
      echo "Added to the checklist for $p: $t"; return 0 ;;
    remove)
      [ "$#" -eq 3 ] || die_usage "Usage: deploys checklist remove <project|*> <n>"
      case "$3" in ''|*[!0-9]*|0) die_usage "<n> is a point number, 1 or more" ;; esac
      [ -s "$f" ] || die "There is no checklist yet."
      require_write "checklist remove"
      file_lock "$f" || die "The checklist is being written by another run: try again."
      [ "$(jq --arg p "$2" --argjson n "$3" '(.[$p] // []) | length >= $n' "$f" 2>/dev/null)" = true ] || { file_unlock "$f"; die "No point $3 for $2: deploys checklist $2"; }
      jq --arg p "$2" --argjson n "$3" '.[$p] |= (to_entries | map(select(.key != ($n - 1)) | .value)) | if (.[$p] | length) == 0 then del(.[$p]) else . end' "$f" | atomic_write "$f" || { file_unlock "$f"; die "Could not write $f"; }
      file_unlock "$f"; echo "Removed point $3 of $2."; return 0 ;;
  esac
  local p="" src=/dev/null out after=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --after) after=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys checklist [<project>] [--json] | add <project|*> \"text\" | remove <project|*> <n>" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys checklist [<project>] [--json]"; p="$1" ;;
    esac
    shift
  done
  if [ -s "$f" ]; then jq -e . "$f" >/dev/null 2>&1 || die "$f is not valid JSON; deploys lint says what is wrong"; src="$f"; fi
  if [ -z "$p" ]; then
    if [ "${json:-0}" = 1 ]; then if [ "$src" = /dev/null ]; then echo '{}'; else jq . "$src"; fi; return 0; fi
    [ "$src" != /dev/null ] || { echo "No checklists. Add a point: deploys checklist add <project|*> \"text\""; return 0; }
    jq -r 'to_entries[] | "\(.key):", (.value | to_entries[] | "  \(.key + 1). \(.value)")' "$src"; return 0
  fi
  if [ "$after" = 1 ]; then
    # the after: points as their own list: the same reading, with the prefix taken off
    out="$(jq -c 'if type == "object" then . else {} end | with_entries(select(.key | startswith("after:")) | .key |= ltrimstr("after:"))' "$src" 2>/dev/null)" || out='{}'
    out="$(checklist_for "$p" <<<"$([ -n "$out" ] && printf '%s' "$out" || echo '{}')")"
    if [ "${json:-0}" = 1 ]; then jq '. + {after:true}' <<<"$out"
    elif [ "$(jq '.points | length' <<<"$out")" = 0 ]; then echo "No points for after a deploy of $p. Add one: deploys checklist add after:$p \"text\""
    else
      echo "After you deploy $p (a reminder):"
      jq -r '.points[] | "  [ ] \(.text)\(if .scope == "*" then "   (all projects)" else "" end)"' <<<"$out"
    fi
    return 0
  fi
  if [ "$src" = /dev/null ]; then out="$(echo '{}' | checklist_for "$p")"; else out="$(checklist_for "$p" < "$src")"; fi
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"
  elif [ "$(jq '.points | length' <<<"$out")" = 0 ]; then echo "No points for $p. Add one: deploys checklist add $p \"text\""
  else
    echo "Before you deploy $p (a reminder; nothing waits for it):"
    jq -r '.points[] | "  [ ] \(.text)\(if .scope == "*" then "   (all projects)" else "" end)"' <<<"$out"
  fi
}
