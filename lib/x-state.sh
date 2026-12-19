# shellcheck shell=bash
# lib/x-state.sh — `deploys state`: the memory of a project, one Markdown file per project on this Mac.
#
#   deploys state [list] [--json]                                   the projects that have a memory
#   deploys state <project> [show] [--lines N] [--compact] [--json] the memory (--compact: only sections with entries, the last 5 log lines)
#   deploys state <project> add decision|error|rule|log "text" [--fix "text"] [--pr N] [--commit sha]
#   deploys state <project> edit                                    open it in $VISUAL or $EDITOR (made from the template first)
#   deploys state <project> path                                    where the file is
#   deploys state --repo <owner/name|folder> [--lines 40] [--compact] [--json]   the memory of the projects of a repository
#
# The file is <config>/state/<project>.md (~/.config/deploys/state), never in a repository: a folder inside a git work
# tree is refused for writing. Four sections: Decisions, Known errors and fixes, Rules, Log. People edit it freely;
# `add` appends one line (`- YYYY-MM-DD text`) at the end of its section. German headings (Entscheidungen, Bekannte
# Fehler, Regeln, Verlauf) are read as the same sections. The Log keeps its newest 20 lines.
# Written by itself, in a few words: a deploy started from the terminal (what, when, commit) and a merged autofix PR (the
# error line and the fix with PR and commit). DEPLOYS_STATE_AUTO=off stops these automatic lines; nothing else changes.
# It is information, never a gate: nothing reads it to allow or refuse anything. A text that looks like a secret is
# refused (the mask of `deploys autofix`), as `deploys note` does. Sourced by deploys; uses CONFIG_DIR, REPOS, af_mask,
# atomic_write, file_lock, file_unlock, die, die_usage and json.
# x-command: state | the memory of a project on this Mac: decisions, known errors and their fix, rules, a short log (autofix and deploy add to it) | deploys state [<project> [show|add <section> "text"|edit|path]] [--repo <owner/name|folder>] [--json]

STATE_LOG_KEEP=20

state_dir() { echo "$CONFIG_DIR/state"; }

# state_name <project>: the bare name (without "vercel:"), or fail when it cannot be a file name.
state_name() {
  local n="${1#*:}"
  case "$n" in ''|.*|*[!A-Za-z0-9._-]*) return 1 ;; esac
  [ "${#n}" -le 100 ] || return 1
  printf '%s' "$n"
}
state_file() { printf '%s/%s.md' "$(state_dir)" "$1"; }

# state_now: seconds (DEPLOYS_NOW in a test run).
state_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }
state_stamp() { jq -nr --argjson t "$(state_now)" --arg f "${1:-%Y-%m-%d}" '$t | strftime($f)'; }

# state_dir_ok: the folder may be written (it is not inside a git work tree: the memory never goes into a repository).
state_dir_ok() {
  local d; d="$(state_dir)"
  mkdir -p "$d" 2>/dev/null || return 1
  chmod 700 "$d" 2>/dev/null || true
  if command -v git >/dev/null 2>&1 && git -C "$d" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Error: $d is inside a git repository; the memory of a project stays out of repositories (set DEPLOYS_CONFIG elsewhere)" >&2
    return 1
  fi
}

# state_repo_of <project>: owner/name of the project in vercel-repos.json, or nothing.
state_repo_of() {
  [ -s "${REPOS:-}" ] || return 0
  jq -r --arg p "$1" '.[$p] // empty | select(type == "object" and (.org // "") != "" and (.repo // "") != "") | "\(.org)/\(.repo)"' "$REPOS" 2>/dev/null || true
}

state_template() {  # state_template <project>
  local r; r="$(state_repo_of "$1")"
  printf '# %s\n\n' "$1"
  printf 'The memory of this project (deploys state): kept on this Mac only, never in a repository. Edit it freely.\n'
  printf 'Lines are added with: deploys state %s add decision|error|rule|log "text"\n' "$1"
  [ -z "$r" ] || printf '\nRepo: %s\n' "$r"
  printf '\n## Decisions\n\n## Known errors and fixes\n\n## Rules\n\n## Log\n'
}

# state_section <word>: the section a word names (decision, error, rule, log; English or German), or fail.
state_section() {
  case "$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')" in
    decision|decisions|entscheidung|entscheidungen) echo decisions ;;
    error|errors|fix|fixes|fehler|known-error|known-errors) echo errors ;;
    rule|rules|regel|regeln) echo rules ;;
    log|verlauf) echo log ;;
    *) return 1 ;;
  esac
}
state_title() { case "$1" in decisions) echo "Decisions" ;; errors) echo "Known errors and fixes" ;; rules) echo "Rules" ;; log) echo "Log" ;; esac; }

# The awk function that names the section of a "## " heading (shared by every reader below).
STATE_AWK_SEC='function sec(l,  s) { s = tolower(l)
  if (s ~ /decision|entscheidung/) return "decisions"
  if (s ~ /error|fehler/) return "errors"
  if (s ~ /rule|regel/) return "rules"
  if (s ~ /(^|[^a-z])log|verlauf|history/) return "log"
  return "" }'

# state_clean <max> <text...>: one clean line (control characters to spaces), at most <max> characters, no secret; or fail.
state_clean() {
  local max="$1" t masked; shift
  t="$(printf '%s' "$*" | tr '[:cntrl:]' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  [ -n "$t" ] || { echo "Error: the text is empty" >&2; return 1; }
  [ "${#t}" -le "$max" ] || { echo "Error: a line is $max characters at most (this one has ${#t})" >&2; return 1; }
  masked="$(printf '%s\n' "$t" | af_mask)" || return 1
  [ "$masked" = "$t" ] || { echo "Error: the text looks like it holds a secret (a key, token or password); it was not written" >&2; return 1; }
  printf '%s' "$t"
}

# state_append <project> <section> <entry line without "- ">: the line at the end of its section (the section is added when
# the file has none), the Log cut to its newest STATE_LOG_KEEP lines. Under a short lock, written whole (atomic_write).
state_append() {
  local p="$1" key="$2" entry="$3" f locked="" rc=0
  state_dir_ok || return 1
  f="$(state_file "$p")"
  file_lock "$f" 10 && locked=1
  [ -s "$f" ] || state_template "$p" > "$f" 2>/dev/null || { [ -z "$locked" ] || file_unlock "$f"; return 1; }
  awk -v key="$key" -v entry="- $entry" -v title="$(state_title "$key")" -v keep="$STATE_LOG_KEEP" "$STATE_AWK_SEC"'
    { line[NR] = $0 }
    END {
      # Pass 1: where the section is and where it ends; how many log lines there are.
      cur = ""; start = 0; stop = 0
      for (i = 1; i <= NR; i++) {
        if (line[i] ~ /^## /) { if (cur == key && !stop) stop = i; cur = sec(substr(line[i], 4)); if (cur == key && !start) start = i; continue }
      }
      if (start && !stop) stop = NR + 1
      out = 0
      if (!start) {
        for (i = 1; i <= NR; i++) o[++out] = line[i]
        if (out > 0 && o[out] != "") o[++out] = ""
        o[++out] = "## " title; o[++out] = ""; o[++out] = entry
      } else {
        last = start
        for (i = start + 1; i < stop; i++) if (line[i] !~ /^[ \t]*$/) last = i
        for (i = 1; i <= last; i++) o[++out] = line[i]
        if (last == start) o[++out] = ""
        o[++out] = entry
        if (stop <= NR) o[++out] = ""
        for (i = stop; i <= NR; i++) o[++out] = line[i]
      }
      # Pass 2: the Log keeps its newest lines.
      n = 0; cur = ""
      for (i = 1; i <= out; i++) { if (o[i] ~ /^## /) { cur = sec(substr(o[i], 4)); continue } if (cur == "log" && o[i] ~ /^- /) n++ }
      drop = n - keep; cur = ""
      for (i = 1; i <= out; i++) {
        if (o[i] ~ /^## /) cur = sec(substr(o[i], 4))
        else if (cur == "log" && o[i] ~ /^- / && drop > 0) { drop--; continue }
        print o[i]
      }
    }' "$f" | atomic_write "$f" || rc=1
  chmod 600 "$f" 2>/dev/null || true
  [ -z "$locked" ] || file_unlock "$f"
  return "$rc"
}

# state_json <project>: {project, path, exists, repo, decisions, errors, rules, log} (entries without "- ").
state_json() {
  local p="$1" f; f="$(state_file "$p")"
  if [ ! -f "$f" ]; then
    jq -nc --arg p "$p" --arg f "$f" '{project:$p, path:$f, exists:false, repo:null, decisions:[], errors:[], rules:[], log:[]}'; return 0
  fi
  awk "$STATE_AWK_SEC"'
    /^## / { cur = sec(substr($0, 4)); next }
    /^[Rr]epo: / && cur == "" { r = $0; sub(/^[Rr]epo: */, "", r); print "repo\t" r; next }
    /^- / && cur != "" { t = substr($0, 3); gsub(/\t/, " ", t); print cur "\t" t }' "$f" \
  | jq -Rsc --arg p "$p" --arg f "$f" '
      [split("\n")[] | select(. != "") | split("\t") | {k: .[0], v: (.[1:] | join(" "))}] as $r
      | {project:$p, path:$f, exists:true, repo:([$r[] | select(.k == "repo") | .v][0] // null)}
        + ({decisions:[], errors:[], rules:[], log:[]} as $e | reduce ($r[] | select(.k != "repo")) as $x ($e; .[$x.k] += [$x.v]))'
}

# state_compact <project>: only the sections with entries, the Log's last five lines, no intro.
state_compact() {
  local f; f="$(state_file "$1")"
  [ -f "$f" ] || return 0
  awk -v p="$1" "$STATE_AWK_SEC"'
    { line[NR] = $0 }
    END {
      print "# " p
      cur = ""
      for (i = 1; i <= NR; i++) { if (line[i] ~ /^## /) { cur = sec(substr(line[i], 4)); h[cur] = line[i]; continue } if (cur != "" && line[i] ~ /^- /) { n[cur]++; e[cur, n[cur]] = line[i] } }
      split("rules decisions errors log", order, " ")
      for (k = 1; k <= 4; k++) { s = order[k]; if (!n[s]) continue
        print ""; print h[s]
        from = (s == "log" && n[s] > 5) ? n[s] - 4 : 1
        for (j = from; j <= n[s]; j++) print e[s, j] }
    }' "$f"
}

# state_show <project> <lines or 0> <compact 0|1>
state_show() {
  local p="$1" max="$2" compact="$3" f text total
  f="$(state_file "$p")"
  if [ ! -f "$f" ]; then
    echo "No memory for $p yet. Start one: deploys state $p add decision \"…\" (or: deploys state $p edit)"; return 0
  fi
  if [ "$compact" = 1 ]; then text="$(state_compact "$p")"; else text="$(cat "$f")"; fi
  total="$(printf '%s\n' "$text" | wc -l | tr -d ' ')"
  if [ "$max" -gt 0 ] && [ "$total" -gt "$max" ]; then
    printf '%s\n' "$text" | head -n "$((max - 1))"
    echo "… $((total - max + 1)) more lines: deploys state $p"
  else printf '%s\n' "$text"; fi
}

# state_slug <owner/name | folder | git URL>: owner/name, lower case, or nothing.
state_slug() {
  local a="$1" u=""
  if [ -d "$a" ]; then u="$(git -C "$a" remote get-url origin 2>/dev/null)" || u=""; [ -n "$u" ] || return 0; a="$u"; fi
  a="${a%/}"; a="${a%.git}"
  case "$a" in *:*) a="${a##*:}" ;; esac   # git@host:owner/name, https://host/owner/name
  a="$(printf '%s' "$a" | awk -F/ 'NF >= 2 { print $(NF-1) "/" $NF }')"
  case "$a" in */*) printf '%s' "$a" | tr '[:upper:]' '[:lower:]' ;; esac
}

# state_for_repo <owner/name>: the projects with a memory for this repository, one per line: a file whose "Repo:" line
# names it, a project of vercel-repos.json that deploys from it, a file named like the repository.
state_for_repo() {
  local slug="$1" d f n
  d="$(state_dir)"; [ -d "$d" ] || return 0
  {
    for f in "$d"/*.md; do
      [ -f "$f" ] || continue
      n="${f##*/}"; n="${n%.md}"
      if awk -v s="$slug" 'tolower($0) ~ /^repo: / { r = tolower($0); sub(/^repo: */, "", r); sub(/[ \t]+$/, "", r); if (r == s) found = 1 } END { exit !found }' "$f"; then echo "$n"; fi
    done
    if [ -s "${REPOS:-}" ]; then
      jq -r --arg s "$slug" 'to_entries[] | select(.value | type == "object") | select(((.value.org // "") + "/" + (.value.repo // "") | ascii_downcase) == $s) | .key' "$REPOS" 2>/dev/null \
        | while IFS= read -r n; do [ ! -f "$d/$n.md" ] || echo "$n"; done
    fi
    n="${slug#*/}"; [ ! -f "$d/$n.md" ] || echo "$n"
  } | awk 'NF' | sort -u | head -n 5
}

state_list() {
  local d f n; d="$(state_dir)"
  {
    for f in "$d"/*.md; do
      [ -f "$f" ] || continue
      n="${f##*/}"; n="${n%.md}"
      state_json "$n" | jq -c --arg m "$(mtime "$f" 2>/dev/null || echo 0)" '{project, path, repo, entries:((.decisions + .errors + .rules + .log) | length),
        errors:(.errors | length), changed:(($m | tonumber? // 0) | if . > 0 then todate else null end)}'
    done
  } | jq -sc '.'
}

# state_auto <project> <section> <text>: an automatic line (deploy, autofix); quiet, never fails the caller.
state_auto() {
  case "${DEPLOYS_STATE_AUTO:-}" in off|0|false|no) return 0 ;; esac
  local n; n="$(state_name "$1")" || return 0
  state_append "$n" "$2" "$3" >/dev/null 2>&1 || true
  return 0
}
# state_note_deploy <platform> <project> <sha or ""> <deploy id or "">: "deploy started" in the Log.
state_note_deploy() {
  local sha="${3:-}" id="${4:-}"
  state_auto "$2" log "$(state_stamp '%Y-%m-%d %H:%M') UTC deploy started from the terminal on $1${sha:+ at ${sha:0:7}}${id:+ ($id)}"
}
# state_note_fix <project> <error line or ""> <pr number> <merge sha> [<engine>]: a merged autofix PR under "Known errors and
# fixes" (once per PR) and in the Log.
state_note_fix() {
  local p="$1" err="$2" pr="$3" sha="$4" n f e
  n="$(state_name "$p")" || return 0
  f="$(state_file "$n")"
  if [ -f "$f" ] && grep -q "autofix PR #$pr " "$f" 2>/dev/null; then return 0; fi
  e="$(printf '%s' "$err" | tr '[:cntrl:]`' '  ' | sed 's/  */ /g; s/^ //; s/ $//' | cut -c1-200)"
  [ -n "$e" ] || e="build failed"
  state_auto "$n" errors "$(state_stamp) \`$e\` → fixed by autofix PR #$pr (commit ${sha:0:7})"
  state_auto "$n" log "$(state_stamp '%Y-%m-%d %H:%M') UTC autofix PR #$pr merged (${sha:0:7})"
}

state_usage() { die_usage "Usage: deploys state [<project> [show|add <section> \"text\"|edit|path]] [--repo <owner/name|folder>] [--lines N] [--compact] [--json]"; }

x_state_main() {
  local p="" verb="" repo="" lines=0 compact=0 fix="" pr="" commit="" args=() n key text slug f out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ -n "${2:-}" ] || die_usage "--repo takes owner/name or a folder"; repo="$2"; shift ;;
      --lines) case "${2:-}" in ''|*[!0-9]*|0|?????*) die_usage "--lines takes a number, 1 to 9999" ;; esac; lines="$2"; shift ;;
      --compact) compact=1 ;;
      --fix) [ -n "${2:-}" ] || die_usage "--fix takes a text"; fix="$2"; shift ;;
      --pr) case "${2:-}" in ''|*[!0-9]*) die_usage "--pr takes a pull request number" ;; esac; pr="$2"; shift ;;
      --commit) case "${2:-}" in ''|*[!0-9a-fA-F]*) die_usage "--commit takes a commit hash" ;; esac; commit="$2"; shift ;;
      --) shift; args=(${args[@]+"${args[@]}"} "$@"); break ;;
      -*) state_usage ;;
      *) args=(${args[@]+"${args[@]}"} "$1") ;;
    esac
    shift
  done
  set -- ${args[@]+"${args[@]}"}

  if [ -n "$repo" ]; then
    [ "$#" = 0 ] || state_usage
    slug="$(state_slug "$repo")"
    [ -n "$slug" ] || { if [ "${json:-0}" = 1 ]; then echo '{"repo":null,"projects":[]}'; else echo "No repository found for $repo."; fi; return 0; }
    out="$(state_for_repo "$slug")"
    if [ "${json:-0}" = 1 ]; then
      { [ -z "$out" ] || while IFS= read -r n; do state_json "$n"; done <<< "$out"; } | jq -sc --arg r "$slug" '{repo:$r, projects:.}'
      return 0
    fi
    [ -n "$out" ] || { echo "No memory for $slug. Start one: deploys state <project> add rule \"…\""; return 0; }
    local first=1
    while IFS= read -r n; do [ "$first" = 1 ] || echo; first=0; state_show "$n" "$lines" "$compact"; done <<< "$out"
    return 0
  fi

  if [ "$#" = 0 ] || { [ "$#" = 1 ] && [ "$1" = list ]; }; then
    out="$(state_list)"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
    if [ "$(jq length <<<"$out")" = 0 ]; then echo "No project has a memory yet. Start one: deploys state <project> add decision \"…\""; return 0; fi
    echo "Projects with a memory ($(state_dir)):"
    jq -r '.[] | "  \(.project)\t\(.entries) entr\(if .entries == 1 then "y" else "ies" end)\(if .errors > 0 then ", \(.errors) known error\(if .errors == 1 then "" else "s" end)" else "" end)\t\(.changed // "" | .[0:10])"' <<<"$out" | table
    return 0
  fi

  n="$(state_name "$1")" || die_usage "A project name has letters, digits and . _ - only (and does not start with a dot)"
  verb="${2:-show}"
  case "$verb" in
    show)
      [ "$#" -le 2 ] || state_usage
      if [ "${json:-0}" = 1 ]; then state_json "$n"; return 0; fi
      state_show "$n" "$lines" "$compact" ;;
    path)
      [ "$#" -le 2 ] || state_usage
      f="$(state_file "$n")"
      if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$n" --arg f "$f" --argjson e "$([ -f "$f" ] && echo true || echo false)" '{project:$p, path:$f, exists:$e}'; else echo "$f"; fi ;;
    add)
      [ "$#" -ge 4 ] || die_usage "Usage: deploys state <project> add decision|error|rule|log \"text\" [--fix \"text\"] [--pr N] [--commit sha]"
      key="$(state_section "$3")" || die_usage "The section is decision, error, rule or log (or Entscheidung, Fehler, Regel, Verlauf)"
      shift 3
      text="$(state_clean 300 "$*")" || exit 1
      if [ "$key" = errors ]; then
        text="\`$(printf '%s' "$text" | tr '`' "'")\`"
        if [ -n "$fix" ]; then fix="$(state_clean 300 "$fix")" || exit 1; text="$text → $fix"; fi
        if [ -n "$pr" ] || [ -n "$commit" ]; then text="$text (${pr:+PR #$pr}${pr:+${commit:+, }}${commit:+commit ${commit:0:7}})"; fi
      elif [ -n "$fix$pr$commit" ]; then die_usage "--fix, --pr and --commit go with the section error"
      fi
      if [ "$key" = log ]; then text="$(state_stamp '%Y-%m-%d %H:%M') UTC $text"; else text="$(state_stamp) $text"; fi
      state_append "$n" "$key" "$text" || die "the memory of $n could not be written ($(state_file "$n"))"
      if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$n" --arg s "$key" --arg t "$text" --arg f "$(state_file "$n")" '{ok:true, project:$p, section:$s, entry:$t, path:$f}'
      else echo "Added to $(state_title "$key") of $n: $text"; fi ;;
    edit)
      [ "$#" -le 2 ] || state_usage
      state_dir_ok || exit 1
      f="$(state_file "$n")"
      [ -s "$f" ] || { state_template "$n" | atomic_write "$f" && chmod 600 "$f"; } || die "could not write $f"
      # The editor is the user's own choice ("code --wait" too): split at spaces, never eval'd.
      local ed=(); read -r -a ed <<< "${VISUAL:-${EDITOR:-vi}}"
      [ "${#ed[@]}" -gt 0 ] || ed=(vi)
      "${ed[@]}" "$f" ;;
    *) state_usage ;;
  esac
}
