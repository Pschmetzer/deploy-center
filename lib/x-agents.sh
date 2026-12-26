# shellcheck shell=bash
# lib/x-agents.sh — `deploys agents`: the Claude Code subagents of every repo, and pull requests that add, update or remove one.
#
#   deploys agents [--json]                              per repo: the agents in .claude/agents on origin's default branch
#   deploys agents diff <repo> <name>                    the repo's file against the template
#   deploys agents install <repo>|--all <name> [--yes]   a PR per repo that adds the template (a repo's own file stays)
#   deploys agents update <repo>|--all <name> [--yes]    a PR per repo that replaces the file with the template
#   deploys agents remove <repo> <name> [--yes]          a PR that deletes the file
#   deploys agents templates [--json]                    the templates and where each comes from
#   deploys agents health [--json]                       per repo: agents that differ from their template, recorded ones missing
#   deploys agents sync [--yes]                          one PR per repo that brings them all back to the templates
#   deploys agents learn <repo>|--all [--days 30] [--yes]   a PR with .claude/rules/build-lessons.md: what broke the builds, from the merged autofix PRs
#   deploys agents eval [<name>] [--live] [--json]       checks each template (front matter, model, read-only tools); --live runs its cases
#                                                        (lib/agent-evals/<name>/*.json, yours in agent-evals/) through claude -p on a made-up repo
#   deploys agents runs [--days 7] [--json]              the subagent runs the plugin recorded: repo, agent, model, tokens, cost (estimate)
#   deploys agents suggest [<repo>] [--json]             the templates a repo's files call for (schema, translations, routes, types)
#   deploys agents setup [<repo>] [--json]               per repo: CLAUDE.md, rules, hooks, skills, MCP servers and permissions side
#                                                        by side (names and counts only, read from origin's default branch)
#
# An agent is the standard Claude Code file .claude/agents/<name>.md in the repo, so every session uses it without
# Deploy Center. Templates: agents/<name>.md in the config folder (your own) before lib/agent-templates/<name>.md (shipped).
# The repos are those of `deploys repos` (repos.json); <repo> is owner/name or the folder name. The list reads origin's
# default branch as of the last fetch (`deploys repos sync` fetches); install, update and remove fetch first.
# Without --yes nothing changes: it says what each PR would do. With --yes each repo gets a branch claude/agents-...,
# one commit (git hooks off), a push and `gh pr create`; nothing is pushed to the default branch, nothing is merged.
# agents.json in the config folder records what you installed: {"<owner/repo>": {"agents": ["<name>", ...]}}; the list
# shows a recorded agent that is missing from the repo. The Claude Code plugin's SubagentStop hook calls
# `deploys agents record-run` after every subagent run (off: DEPLOYS_AGENT_RUNS=off or the plugin option agent_runs);
# it appends repo, agent, model, tokens, the API-price estimate and the first 160 characters of the answer to
# agent-runs.jsonl in the config folder. Nothing leaves this Mac. Running an agent is a session's job (`deploys control send`).
# Sourced by deploys; uses die, die_usage, require_write, repos_list, repos_default, repos_fetch, CONFIG_DIR, LIB_DIR.
# x-command: agents | the Claude Code subagents of every repo (.claude/agents), and PRs that add, update or remove one | deploys agents [setup|diff|install|update|remove|templates] [<repo>|--all] [<name>] [--yes]

declare -F repos_list >/dev/null || . "$LIB_DIR/repos.sh"
declare -F cu_prices >/dev/null || . "$LIB_DIR/x-claude-usage.sh"
declare -F cperm_read >/dev/null || . "$LIB_DIR/x-claude-perms.sh"

agents_usage="Usage: deploys agents [--json] | health | eval [<name>] [--live] | learn <repo>|--all [--days 30] [--yes] | runs [--days N] | suggest [<repo>] | setup [<repo>] | sync [--yes] | diff <repo> <name> | install|update <repo>|--all <name> [--yes] | remove <repo> <name> [--yes] | templates"

agents_tpl() {  # agents_tpl <name>: the template's path, your own first
  local f
  for f in "$CONFIG_DIR/agents/$1.md" "$LIB_DIR/agent-templates/$1.md"; do [ -f "$f" ] && { echo "$f"; return 0; }; done
  return 1
}

agents_slug() {  # agents_slug <repo dir>: owner/name of a GitHub origin
  local u; u="$(git -C "$1" config --get remote.origin.url)" || return 1
  u="${u%.git}"
  case "$u" in *github.com[:/]*/*) u="${u#*github.com}"; echo "${u#[:/]}"; return 0 ;; esac
  # An SSH host alias (~/.ssh/config) that stands for github.com. ssh -G only reads the config.
  local h p
  case "$u" in
    ssh://*) h="${u#ssh://}"; p="${h#*/}"; h="${h%%/*}"; h="${h##*@}"; h="${h%%:*}" ;;
    *://*) return 1 ;;
    *:*) h="${u%%:*}"; p="${u#*:}"; h="${h##*@}" ;;
    *) return 1 ;;
  esac
  case "$h" in ''|-*|*/*) return 1 ;; esac
  ssh -G "$h" 2>/dev/null | grep -qxE 'hostname (ssh\.)?github\.com' || return 1
  case "$p" in */*) echo "$p" ;; *) return 1 ;; esac
}

agents_front() {  # stdin: an agent file; out: {name, model, tools, description} of its front matter
  awk 'NR==1 { if ($0 != "---") exit; next } $0 == "---" { exit } { i = index($0, ":"); if (i > 1) printf "%s\t%s\n", substr($0, 1, i - 1), substr($0, i + 1) }' \
    | jq -Rn '[inputs | split("\t") | {key: .[0], value: (.[1:] | join("\t") | sub("^ +"; ""))}] | from_entries | {name, model, tools, description}'
}

agents_repos() {  # one "slug<TAB>dir" per GitHub repo of `deploys repos`
  local d s
  repos_list | while IFS= read -r d; do s="$(agents_slug "$d")" && printf '%s\t%s\n' "$s" "$d"; done | awk -F '\t' '!seen[tolower($1)]++'   # two checkouts of one repo: the first
}

agents_find() {  # agents_find <owner/name or folder name>: "slug<TAB>dir"
  local hit
  hit="$(agents_repos | awk -F '\t' -v a="$1" '{ n = split($2, p, "/") } tolower($1) == tolower(a) || p[n] == a')"
  [ -n "$hit" ] || die "No repo $1 among those of deploys repos (repos.json)"
  [ "$(wc -l <<<"$hit")" -eq 1 ] || die "$1 names more than one repo; use owner/name"
  echo "$hit"
}

agents_wanted() {  # agents_wanted <slug>: the names agents.json records for it
  [ -f "$CONFIG_DIR/agents.json" ] || return 0
  jq -r --arg s "$1" '.[$s].agents[]? // empty' "$CONFIG_DIR/agents.json" 2>/dev/null || true
}

agents_record() {  # agents_record <slug> <name> add|del
  local f="$CONFIG_DIR/agents.json" t
  mkdir -p "$CONFIG_DIR"; [ -s "$f" ] || echo '{}' > "$f"
  t="$(mktemp "$f.XXXXXX")"
  jq --arg s "$1" --arg n "$2" --arg op "$3" \
    'if $op == "add" then .[$s].agents = ((.[$s].agents // []) + [$n] | unique) else (if has($s) then .[$s].agents -= [$n] else . end) end' \
    "$f" > "$t" && mv "$t" "$f" || { rm -f "$t"; return 1; }
}

agents_one() {  # agents_one <slug> <dir>: the repo's row as JSON
  local slug="$1" d="$2" ref f c name tpl state rows="[]" have=() w missing="[]"
  ref="origin/$(repos_default "$d")"
  while IFS= read -r f; do
    case "$f" in *.md) ;; *) continue ;; esac
    c="$(git -C "$d" show "$ref:$f" 2>/dev/null)" || continue
    name="${f##*/}"; name="${name%.md}"; have+=("$name")
    if tpl="$(agents_tpl "$name")"; then
      if [ "$c" = "$(cat "$tpl")" ]; then state=same; else state=changed; fi
    else state=own; fi
    rows="$(jq -c --arg n "$name" --arg s "$state" --argjson fm "$(agents_front <<<"$c")" '. + [{name: $n, model: $fm.model, tools: $fm.tools, state: $s}]' <<<"$rows")"
  done < <(git -C "$d" ls-tree --name-only "$ref" .claude/agents/ 2>/dev/null)
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    case " ${have[*]-} " in *" $w "*) ;; *) missing="$(jq -c --arg n "$w" '. + [$n]' <<<"$missing")" ;; esac
  done < <(agents_wanted "$slug")
  jq -nc --arg r "$slug" --arg p "$d" --arg b "${ref#origin/}" --argjson a "$rows" --argjson m "$missing" '{repo: $r, path: $p, branch: $b, agents: $a, missing: $m}'
}

agents_list() {
  local slug d out="[]"
  while IFS=$'\t' read -r slug d; do out="$(jq -c --argjson r "$(agents_one "$slug" "$d")" '. + [$r]' <<<"$out")"; done < <(agents_repos)
  if [ "${json:-0}" = 1 ]; then echo "$out"; return; fi
  jq -r 'if length == 0 then "No GitHub repos found (deploys repos: repos.json)" else .[] |
    "\(.repo): " + (if (.agents | length) == 0 then "no agents" else (.agents | map("\(.name) (\(.model // "-"), \(.state))") | join(", ")) end)
    + (if (.missing | length) > 0 then "; missing: " + (.missing | join(", ")) else "" end) end' <<<"$out"
  [ "$out" = "[]" ] || echo "(As of each repo's last git fetch.)"
}

agents_templates() {
  local f n src out="[]"
  for f in "$CONFIG_DIR"/agents/*.md "$LIB_DIR"/agent-templates/*.md; do
    [ -f "$f" ] || continue
    n="${f##*/}"; n="${n%.md}"
    [ "$(agents_tpl "$n")" = "$f" ] || continue
    case "$f" in "$CONFIG_DIR"/*) src=own ;; *) src=shipped ;; esac
    out="$(jq -c --arg n "$n" --arg s "$src" --argjson fm "$(agents_front < "$f")" '. + [{name: $n, source: $s, model: $fm.model, description: $fm.description}]' <<<"$out")"
  done
  if [ "${json:-0}" = 1 ]; then echo "$out"; else jq -r '.[] | "\(.name) (\(.source), \(.model // "-")): \(.description // "")"' <<<"$out"; fi
}

agents_pr() {  # agents_pr <slug> <dir> <branch tag> <title> <op>...: one PR; an op is put:<path>:<source file> or rm:<path>. Prints its address
  local slug="$1" d="$2" tag="$3" title="$4" base wt br url op path src files=""
  shift 4
  base="$(repos_default "$d")"
  br="claude/agents-$tag-$(date +%Y%m%d%H%M%S)"
  wt="$(mktemp -d)"; rmdir "$wt"
  repos_git -C "$d" worktree add -q -b "$br" "$wt" "origin/$base" >/dev/null 2>&1 || { echo "could not make a worktree"; return 1; }
  for op in "$@"; do
    path="${op#*:}"; path="${path%%:*}"; src="${op#*:*:}"
    case "$op" in
      # --sparse: the path may lie outside a sparse checkout's cone; -f: the repo may ignore .claude/rules or .claude/agents.
      rm:*) repos_git -C "$wt" rm -q --sparse "$path" >/dev/null 2>&1 || true ;;
      put:*) { mkdir -p "$wt/$(dirname "$path")" && cp "$src" "$wt/$path" && repos_git -C "$wt" add -f --sparse "$path"; } >/dev/null 2>&1 || true ;;
    esac
    files+="- \`$path\`"$'\n'
  done
  if repos_git -C "$wt" diff --cached --quiet; then url="nothing to commit: git did not take $(printf '%s' "$files" | tr -d '`' | sed 's/^- //' | paste -sd, -) (see git check-ignore -v in the repo)"
  elif repos_git -C "$wt" commit -q -m "$title" && repos_git -C "$wt" push -q -u origin "$br" >/dev/null 2>&1; then
    url="$(cd "$wt" && gh pr create --repo "$slug" --base "$base" --head "$br" --title "$title" \
      --body "$title"$'\n\n'"$files"$'\n'"Opened by \`deploys agents\` (Claude Code subagents). Nothing is merged or deployed by it." 2>&1 | tail -1)"
  else url="commit or push failed"; fi
  repos_git -C "$d" worktree remove --force "$wt" >/dev/null 2>&1; repos_git -C "$d" branch -q -D "$br" >/dev/null 2>&1
  echo "$url"
  case "$url" in https://*) return 0 ;; *) return 1 ;; esac
}

agents_pending() {  # agents_pending <slug> <file>: 0 = an open agents PR touches <file>, 1 = none, 2 = gh could not say
  local out
  out="$(gh pr list --repo "$1" --state open --limit 500 --json headRefName,body 2>/dev/null)" || return 2
  jq -e 'type == "array"' <<<"$out" >/dev/null 2>&1 || return 2
  jq -e --arg f "\`$2\`" 'any(.[]; ((.headRefName // "") | startswith("claude/agents-")) and ((.body // "") | contains($f)))' <<<"$out" >/dev/null
}

agents_change() {  # agents_change install|update|remove <args>
  local act="$1" all="" yes="" repo="" name="" tpl="" slug d have c rc=0 targets
  shift
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      --yes) yes=1 ;;
      -*) die_usage "Unknown option $1. $agents_usage" ;;
      *) if [ -z "$all" ] && [ -z "$repo" ]; then repo="$1"; elif [ -z "$name" ]; then name="$1"; else die_usage "$agents_usage"; fi ;;
    esac
    shift
  done
  case "$name" in ''|*[!a-z0-9-]*) die_usage "An agent name has a-z, 0-9 and - only. $agents_usage" ;; esac
  [ -n "$all" ] || [ -n "$repo" ] || die_usage "$agents_usage"
  [ "$act" != remove ] || [ -z "$all" ] || die_usage "remove takes one repo, not --all"
  [ "$act" = remove ] || tpl="$(agents_tpl "$name")" || die "No template $name (deploys agents templates)"
  [ -z "$yes" ] || require_write "agents $act"
  if [ -n "$all" ]; then targets="$(agents_repos)"; else targets="$(agents_find "$repo")"; fi
  while IFS=$'\t' read -r slug d; do
    [ -n "$slug" ] || continue
    if ! repos_fetch "$d" >/dev/null; then
      [ -z "$yes" ] || { echo "$slug: fetch failed, skipped"; rc=1; continue; }
      echo "$slug: fetch failed, shown as of the last fetch"
    fi
    c="$(git -C "$d" show "origin/$(repos_default "$d"):.claude/agents/$name.md" 2>/dev/null)" && have=1 || have=""
    case "$act" in
      install) if [ -n "$have" ]; then echo "$slug: $name is there already (update replaces it)"; continue; fi; set -- add ;;
      update)  if [ -z "$have" ]; then echo "$slug: no $name (install adds it)"; continue; fi
               if [ "$c" = "$(cat "$tpl")" ]; then echo "$slug: $name is the same as the template"; continue; fi; set -- update ;;
      remove)  if [ -z "$have" ]; then echo "$slug: no $name, nothing to remove"; agents_record "$slug" "$name" del; continue; fi; set -- remove ;;
    esac
    if [ -z "$yes" ]; then echo "$slug: would open a PR that does: $1 .claude/agents/$name.md"; continue; fi
    if [ "$1" = add ]; then
      local p=0; agents_pending "$slug" ".claude/agents/$name.md" || p=$?
      [ "$p" != 0 ] || { echo "$slug: a PR for $name is open already"; continue; }
      [ "$p" = 1 ] || { echo "$slug: could not read the open pull requests (gh auth status), skipped"; rc=1; continue; }
    fi
    if [ "$1" = remove ]; then set -- remove "rm:.claude/agents/$name.md"; else set -- "$1" "put:.claude/agents/$name.md:$tpl"; fi
    if c="$(agents_pr "$slug" "$d" "$1-$name" "agents: $1 $name" "$2")"; then
      echo "$slug: $c"
      if [ "$1" = remove ]; then agents_record "$slug" "$name" del; else agents_record "$slug" "$name" add; fi
    else echo "$slug: $c"; rc=1; fi
  done <<<"$targets"
  [ -n "$yes" ] || echo "Nothing changed. Add --yes to open these pull requests."
  return "$rc"
}

agents_health() {  # per repo: agents that differ from their template, recorded agents missing on the default branch
  local slug d out="[]"
  while IFS=$'\t' read -r slug d; do out="$(jq -c --argjson r "$(agents_one "$slug" "$d")" '. + [$r]' <<<"$out")"; done < <(agents_repos)
  local i=0 n row m pend p
  while IFS= read -r row; do
    m="$(jq -c .missing <<<"$row")"; pend='[]'
    if [ "$m" != "[]" ]; then
      while IFS= read -r n; do
        [ -n "$n" ] || continue
        p=0; agents_pending "$(jq -r .repo <<<"$row")" ".claude/agents/$n.md" </dev/null || p=$?
        [ "$p" != 0 ] || pend="$(jq -c --arg n "$n" '. + [$n]' <<<"$pend")"
      done < <(jq -r '.[]' <<<"$m")
    fi
    out="$(jq -c --argjson i "$i" --argjson pe "$pend" '.[$i].pending = $pe | .[$i].missing -= $pe' <<<"$out")"
    i=$((i + 1))
  done < <(jq -c '.[]' <<<"$out")
  out="$(jq -c 'map({repo, outdated: [.agents[] | select(.state == "changed") | .name], missing, pending: (.pending // []), own: [.agents[] | select(.state == "own") | .name]}
    | .ok = ((.outdated | length) == 0 and (.missing | length) == 0))' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return; fi
  jq -r '.[] | select((.outdated + .missing + .pending + .own | length) > 0) | "\(.repo): " + ([
      (if (.outdated | length) > 0 then "differ from template: " + (.outdated | join(", ")) else empty end),
      (if (.missing | length) > 0 then "missing: " + (.missing | join(", ")) else empty end),
      (if (.pending | length) > 0 then "waiting for merge (PR): " + (.pending | join(", ")) else empty end),
      (if (.own | length) > 0 then "own (no template): " + (.own | join(", ")) else empty end)] | join("; "))' <<<"$out"
  jq -r 'if all(.ok) then "All recorded agents are there and match their templates." else "\(map(select(.ok | not)) | length) repos to match: deploys agents sync --yes" end' <<<"$out"
}

agents_sync() {  # one PR per repo that brings every changed agent back to its template and adds recorded missing ones
  local yes="" slug d row ops name tpl rc=0
  case "${1:-}" in --yes) yes=1 ;; "") ;; *) die_usage "Usage: deploys agents sync [--yes]" ;; esac
  [ -z "$yes" ] || require_write "agents sync"
  while IFS=$'\t' read -r slug d; do
    if ! repos_fetch "$d" >/dev/null; then
      [ -z "$yes" ] || { echo "$slug: fetch failed, skipped"; rc=1; continue; }
      echo "$slug: fetch failed, shown as of the last fetch"
    fi
    row="$(agents_one "$slug" "$d")"; ops=()
    while IFS= read -r name; do
      [ -n "$name" ] && tpl="$(agents_tpl "$name")" || continue
      if [ -n "$yes" ]; then
        local p=0; agents_pending "$slug" ".claude/agents/$name.md" </dev/null || p=$?
        [ "$p" != 0 ] || { echo "$slug: a PR for $name is open already"; continue; }
        [ "$p" = 1 ] || { echo "$slug: could not read the open pull requests (gh auth status), $name skipped"; rc=1; continue; }
      fi
      ops+=("put:.claude/agents/$name.md:$tpl")
    done < <(jq -r '(.agents[] | select(.state == "changed") | .name), .missing[]' <<<"$row")
    [ "${#ops[@]}" -gt 0 ] || continue
    if [ -z "$yes" ]; then printf '%s: would open one PR for: %s\n' "$slug" "$(printf '%s\n' "${ops[@]}" | sed 's/^put:\.claude\/agents\/\([^:]*\)\.md:.*/\1/' | paste -sd, - | sed 's/,/, /g')"; continue; fi
    if row="$(agents_pr "$slug" "$d" "sync" "agents: match the templates" "${ops[@]}")"; then echo "$slug: $row"; else echo "$slug: $row"; rc=1; fi
  done < <(agents_repos)
  [ -n "$yes" ] || echo "Nothing changed. Add --yes to open these pull requests."
  return "$rc"
}

# What a repo's files say about which templates help it: <template> <extended regex on the file list> <why>.
AGENTS_SUGGEST_RULES='migration-check	(^|/)(prisma/schema\.prisma|drizzle\.config\.[a-z]+|migrations/[^/]+\.sql|supabase/migrations/|db/migrate/|alembic/)	schema and migrations
copy-check	(^|/)(locales?|i18n|messages|translations|lang)/[^/]+\.(json|ya?ml|po|ts|js)$	translation files
route-check	(^|/)(next\.config\.[a-z]+|svelte\.config\.[a-z]+|astro\.config\.[a-z]+|remix\.config\.[a-z]+|app/(.*/)?page\.(t|j)sx?|pages/[^/]+\.(t|j)sx?|src/routes/)	a web app with routes
prepush-coach	(^|/)(tsconfig\.json|Package\.swift|go\.mod|Cargo\.toml|pyproject\.toml)$	a type check that parallel merges break
build-learner	(^|/)(package\.json|Package\.swift|go\.mod|Cargo\.toml|pyproject\.toml|Gemfile|Dockerfile)$	builds whose failures repeat'

agents_suggest_one() {  # agents_suggest_one <slug> <dir>: {repo, suggest: [{name, why}]} for templates the repo lacks
  local slug="$1" d="$2" ref files have out="[]" name re why
  ref="origin/$(repos_default "$d")"
  files="$(git -C "$d" ls-tree -r --name-only "$ref" 2>/dev/null | grep -v -E '(^|/)(node_modules|vendor|\.git)/')" || files=""
  have=" $(git -C "$d" ls-tree --name-only "$ref" .claude/agents/ 2>/dev/null | sed 's|.*/||; s|\.md$||' | tr '\n' ' ') "
  while IFS=$'\t' read -r name re why; do
    case "$have" in *" $name "*) continue ;; esac
    agents_tpl "$name" >/dev/null || continue
    grep -q -E "$re" <<<"$files" || continue
    out="$(jq -c --arg n "$name" --arg w "$why" '. + [{name: $n, why: $w}]' <<<"$out")"
  done <<<"$AGENTS_SUGGEST_RULES"
  jq -nc --arg r "$slug" --argjson s "$out" '{repo: $r, suggest: $s}'
}

agents_suggest() {  # agents_suggest [<repo>]
  local slug d out="[]" targets
  if [ -n "${1:-}" ]; then targets="$(agents_find "$1")" || return 1; else targets="$(agents_repos)"; fi
  while IFS=$'\t' read -r slug d; do
    [ -n "$slug" ] || continue
    out="$(jq -c --argjson r "$(agents_suggest_one "$slug" "$d")" '. + [$r]' <<<"$out")"
  done <<<"$targets"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return; fi
  jq -r '.[] | select(.suggest | length > 0) | "\(.repo): " + (.suggest | map("\(.name) (\(.why))") | join(", "))' <<<"$out"
  jq -r 'if any(.[]; .suggest | length > 0) then "Add one: deploys agents install <repo> <name> --yes" else "Nothing to suggest: every repo has the templates its files call for." end' <<<"$out"
}

# agents_setup_one <slug> <dir>: the Claude Code setup of one repo on origin's default branch, as JSON. Names and counts
# only: never a hook's command, an MCP server's address or environment, or a narrow permission rule (they can hold keys).
agents_setup_one() {
  local slug="$1" d="$2" ref commit files f j settings='[]' mcp='[]' bad='[]'
  ref="origin/$(repos_default "$d")"
  # One commit for all reads: a fetch meanwhile must not mix two. A tree that cannot be listed is unread, not empty.
  local err why=""
  err="$(mktemp)"
  if ! commit="$(git -C "$d" rev-parse --verify "$ref^{commit}" 2>"$err")" \
    || ! files="$(git -C "$d" -c core.quotePath=false ls-tree -r --name-only "$commit" -- CLAUDE.md AGENTS.md .mcp.json .claude 2>"$err")"; then
    why="$(head -n 1 "$err")"; rm -f "$err"
    jq -nc --arg r "$slug" --arg e "${why:-git gave no reason}" '{repo: $r, unread: true, error: ($e | gsub("[[:cntrl:]]"; "?") | .[0:200])}'
    return 0
  fi
  rm -f "$err"
  for f in .claude/settings.json .claude/settings.local.json .mcp.json; do
    grep -qxF -- "$f" <<<"$files" || continue
    if ! j="$(git -C "$d" show "$commit:$f" 2>/dev/null | jq -cs 'if length == 1 and (.[0] | type) == "object" then .[0] else error("no object") end' 2>/dev/null)"; then
      bad="$(jq -c --arg f "$f" '. + [$f]' <<<"$bad")"
    elif [ "$f" = .mcp.json ]; then mcp="$(jq -c '.mcpServers | if type == "object" then keys else [] end' <<<"$j")"
    else settings="$(printf '%s\n%s\n' "$settings" "$j" | jq -sc '.[0] + [.[1]]')"; fi
  done
  # Through stdin: a long settings file is too big for an argument.
  printf '%s\n' "$settings" | jq -c --arg r "$slug" --arg b "${ref#origin/}" --rawfile files <(printf '%s' "$files") --slurpfile m <(printf '%s' "$mcp") --argjson bad "$bad" --arg broad "$CPERM_BROAD" '
    def clean: gsub("[[:cntrl:]]"; "?") | .[0:80];
    def rules: if type == "array" then [.[] | strings] else [] end;
    . as $s | ($files | split("\n")) as $f
    | ([$s[].permissions | objects | .allow | rules[]] | unique) as $allow
    | {repo: $r, branch: $b,
       instructions: [("CLAUDE.md", "AGENTS.md", ".claude/CLAUDE.md") as $n | select($f | index($n)) | $n],
       rules: ([$f[] | select(test("^\\.claude/rules/.+\\.md$"))] | length),
       hooks: ([$s[].hooks | objects | keys[] | clean] | unique),
       skills: [$f[] | capture("^\\.claude/skills/(?<n>[^/]+)/SKILL\\.md$") | .n | clean],
       agents: ([$f[] | select(test("^\\.claude/agents/[^/]+\\.md$"))] | length),
       mcp: ($m[0] | map(clean)),
       permissions: {allow: ($allow | length), deny: ([$s[].permissions | objects | .deny | rules[]] | unique | length),
         broad: ([$allow[] | select(test($broad)) | clean] + (if any($s[].permissions | objects; .defaultMode == "bypassPermissions") then ["bypassPermissions"] else [] end))},
       unreadable: $bad}'
}

agents_setup() {  # agents_setup [<repo>]
  local slug d out rows="" targets
  [ "$#" -le 1 ] || die_usage "Usage: deploys agents setup [<repo>] [--json]"
  case "${1:-}" in -*) die_usage "Usage: deploys agents setup [<repo>] [--json]" ;; esac
  if [ -n "${1:-}" ]; then targets="$(agents_find "$1")" || return 1; else targets="$(agents_repos)"; fi
  while IFS=$'\t' read -r slug d; do
    [ -n "$slug" ] || continue
    rows+="$(agents_setup_one "$slug" "$d")"$'\n'
  done <<<"$targets"
  out="$(printf '%s' "$rows" | jq -sc .)"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return; fi
  jq -r 'def list: if length == 0 then "none" else join(", ") end;
    if length == 0 then "No GitHub repos found (deploys repos: repos.json)" else
      (.[] | if .unread then "\(.repo): not read (\(.error); deploys repos sync may help)" else
         "\(.repo):",
         "  instructions: \(.instructions | list), \(.rules) rule file(s)",
         "  hooks: \(.hooks | list)",
         "  skills: \(.skills | list); agents: \(.agents)",
         "  MCP servers: \(.mcp | list)",
         "  permissions: \(.permissions.allow) allow, \(.permissions.deny) deny",
         (.permissions.broad[] | if . == "bypassPermissions" then "  ! asks for no permission by default (bypassPermissions)" else "  ! allows without asking: \(.)" end),
         (.unreadable[] | "  ! \(.) is not readable JSON")
       end),
      ([.[] | select(.unread | not) | select(.instructions == []) | .repo] | select(length > 0) | "Without CLAUDE.md or AGENTS.md: \(join(", "))"),
      "(As of each repo\u0027s last git fetch. Rule costs and contradictions: deploys claude-md <folder>.)"
    end' <<<"$out"
}

# The prices of `deploys claude-usage` (CU_PRICES with claude-prices.json on top); a run on a subscription is not billed
# this way, so the sum is an estimate of what it would cost on the API.
agents_price() {  # agents_price <model id>: "in write hit out", or nothing for an unknown model
  cu_prices | jq -r --arg m "$1" '. as $p | ([keys[] | select(. as $k | $m | startswith($k))] | sort_by(-length) | .[0]) as $k
    | if $k == null then empty else $p[$k] | "\(.in // 0) \(.cacheWrite // 0) \(.cacheRead // 0) \(.out // 0)" end'
}

agents_record_run() {  # stdin: the SubagentStop hook JSON; appends one line to agent-runs.jsonl
  local in tp agent cwd top slug="" sum price row
  in="$(cat)"
  agent="$(jq -r '.agent_type // .subagent_type // empty' <<<"$in" 2>/dev/null)"
  tp="$(jq -r '.agent_transcript_path // empty' <<<"$in" 2>/dev/null)"
  cwd="$(jq -r '.cwd // empty' <<<"$in" 2>/dev/null)"
  [ -n "$agent" ] || agent=unknown
  top="$(git -C "${cwd:-.}" rev-parse --show-toplevel 2>/dev/null)" && slug="$(agents_slug "$top")" || slug=""
  [ -n "$slug" ] || slug="${top##*/}"
  sum='{}'
  if [ -n "$tp" ] && [ -r "$tp" ]; then
    # A message is written once per content block with the same usage: the last line of each message id counts.
    sum="$(jq -cs '. as $all | [.[] | select(.type == "assistant" and .message.usage != null)] | group_by(.message.id) | map(last) as $m
      | {model: ($m | last | .message.model // null),
         in: ($m | map(.message.usage.input_tokens // 0) | add // 0),
         write: ($m | map(.message.usage.cache_creation_input_tokens // 0) | add // 0),
         hit: ($m | map(.message.usage.cache_read_input_tokens // 0) | add // 0),
         out: ($m | map(.message.usage.output_tokens // 0) | add // 0),
         result: ([$all[] | select(.type == "assistant") | .message.content[]? | select(.type == "text") | .text] | last // "" | gsub("\\s+"; " ") | .[0:160])}' "$tp" 2>/dev/null)" || sum='{}'
  fi
  price="$(agents_price "$(jq -r '.model // ""' <<<"$sum")")"
  row="$(jq -nc --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg r "$slug" --arg a "$agent" --arg p "$price" --argjson s "$sum" '
    ($p | split(" ") | map(tonumber? // empty)) as $pr
    | {at: $at, repo: $r, agent: $a, model: $s.model, in: $s.in, write: $s.write, hit: $s.hit, out: $s.out, result: $s.result,
       usd: (if ($pr | length) == 4 and $s.in != null then ((($s.in * $pr[0]) + ($s.write * $pr[1]) + ($s.hit * $pr[2]) + ($s.out * $pr[3])) / 1000000 * 10000 | round / 10000) else null end)}')" || return 0
  local f="$CONFIG_DIR/agent-runs.jsonl"
  mkdir -p "$CONFIG_DIR" && printf '%s\n' "$row" >> "$f" || return 0
  # Bounded: past 5000 runs the newest 4000 stay.
  [ "$(wc -l < "$f")" -le 5000 ] || tail -n 4000 "$f" | atomic_write "$f" || true
}

agents_runs() {  # agents_runs [--days N]
  local days=7 since f="$CONFIG_DIR/agent-runs.jsonl" out
  while [ "$#" -gt 0 ]; do
    case "$1" in --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;; *) die_usage "Usage: deploys agents runs [--days N] [--json]" ;; esac; shift
  done
  case "$days" in ''|*[!0-9]*) die_usage "--days takes a number" ;; esac
  since="$(date -u -r $(( $(date +%s) - days * 86400 )) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$(( $(date +%s) - days * 86400 ))" +%Y-%m-%dT%H:%M:%SZ)"
  [ -s "$f" ] || f=/dev/null
  out="$(jq -cs --arg s "$since" --argjson d "$days" '[.[] | select(.at >= $s)] as $r
    | {days: $d, runs: ($r | reverse | .[0:50]), count: ($r | length), usd: ($r | map(.usd // 0) | add // 0 | . * 10000 | round / 10000),
       byAgent: ($r | group_by(.agent) | map({agent: .[0].agent, runs: length, usd: (map(.usd // 0) | add | . * 10000 | round / 10000)}) | sort_by(-.runs))}' "$f")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return; fi
  jq -r '"\(.count) agent runs in \(.days) days, about $\(.usd) at API prices (an estimate).",
    (.byAgent[] | "  \(.agent): \(.runs) runs, $\(.usd)"),
    (if .count > 0 then "Newest:" else empty end),
    (.runs[0:10][] | "  \(.at[0:16] | sub("T"; " ")) \(.repo) \(.agent) (\(.model // "-"), $\(.usd // "-")): \(.result // "")")' <<<"$out"
}

agents_kind_of() {  # stdin: text; out: the first kind of ERROR_KIND_RULES (lib/x-error-kind.sh) that matches, or nothing
  local t kind re fix
  t="$(cat)"
  while IFS=$'\t' read -r kind re fix; do
    [ -n "$re" ] && grep -q -i -E -- "$re" <<<"$t" 2>/dev/null && { echo "$kind"; return 0; }
  done <<<"${ERROR_KIND_RULES:-}"
}

agents_lessons() {  # agents_lessons <slug> <days>: the Markdown of .claude/rules/build-lessons.md, or nothing when there is nothing to learn
  local slug="$1" days="$2" since prs kinds="" n k fix hot
  since="$(date -u -r $(( $(date +%s) - days * 86400 )) +%Y-%m-%d 2>/dev/null || date -u -d "@$(( $(date +%s) - days * 86400 ))" +%Y-%m-%d)"
  prs="$(gh pr list --repo "$slug" --state merged --search "merged:>=$since" --limit 200 --json number,title,body,headRefName,files 2>/dev/null \
    | jq -c '[.[] | select((.headRefName | startswith("claude/autofix-")) or ((.title // "") | test("^autofix\\(|typecheck|type[- ]?check|type error|build (fail|break|is red)|broke the build|failed the (build|web|type)|reds? (that|on main)"; "i")))]')" || return 0
  n="$(jq length <<<"$prs")"
  [ "${n:-0}" -ge 2 ] || return 0
  while IFS= read -r k; do kinds+="$k"$'\n'; done < <(jq -c '.[] | ((.title // "") + "\n" + ((.body // "")[0:4000]))' <<<"$prs" | while IFS= read -r t; do jq -r . <<<"$t" | agents_kind_of || echo unclassified; done)
  hot="$(jq -r '[.[].files[]?.path] | map(select(test("(^|/)(package-lock\\.json|pnpm-lock\\.yaml|yarn\\.lock|bun\\.lockb?|Package\\.resolved)$") | not))
    | group_by(.) | map({f: .[0], n: length}) | map(select(.n >= 2)) | sort_by(-.n, .f) | .[0:8][] | "- `\(.f)`: fixed \(.n) times"' <<<"$prs")"
  echo "# Build lessons"
  echo
  echo "Written by \`deploys agents learn\` from the $n build fixes (autofix and fix pull requests) merged in this repo in the last $days days. Read it before"
  echo "you push; it is rewritten by the next run, so add your own rules elsewhere."
  echo
  echo "## What broke the build"
  echo
  sort <<<"$kinds" | grep -v '^$' | uniq -c | sort -rn | while read -r c k; do
    fix="$(awk -F '\t' -v k="$k" '$1 == k { print $3; exit }' <<<"${ERROR_KIND_RULES:-}")"
    echo "- **$k** ($c time$([ "$c" = 1 ] || echo s))${fix:+: $fix}"
  done
  if [ -n "$hot" ]; then
    echo
    echo "## Files the fixes touched most"
    echo
    echo "$hot"
  fi
  echo
  echo "## Before you push"
  echo
  echo "- Rebase on the default branch first; pull requests merged meanwhile are the usual cause of a broken build."
  grep -q '^types$' <<<"$kinds" && echo "- Run the project's type check after the rebase, also for files you did not touch."
  grep -q '^lockfile$' <<<"$kinds" && echo "- Changed package.json? Run the install and commit the lockfile with it."
  grep -q '^module$' <<<"$kinds" && echo "- A new import needs its package in package.json, and a path with the right case."
  grep -q '^env$' <<<"$kinds" && echo "- A new environment variable must be set on the platform before the merge."
  grep -q '^lint$' <<<"$kinds" && echo "- Run the linter on the changed files."
  [ -z "$hot" ] || echo "- Touched a file listed above? Run its tests."
  return 0
}

agents_learn() {  # agents_learn [<repo>|--all] [--days N] [--yes]
  local all="" yes="" repo="" days=30 targets slug d f cur rc=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;; --yes) yes=1 ;;
      --days) [ "$#" -ge 2 ] || die_usage "$1 needs a value"; days="$2"; shift ;;
      -*) die_usage "Usage: deploys agents learn <repo>|--all [--days 30] [--yes]" ;;
      *) repo="$1" ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*) die_usage "--days takes a number" ;; esac
  [ -n "$all" ] || [ -n "$repo" ] || die_usage "Usage: deploys agents learn <repo>|--all [--days 30] [--yes]"
  [ -z "$yes" ] || require_write "agents learn"
  if [ -n "$all" ]; then targets="$(agents_repos)"; else targets="$(agents_find "$repo")"; fi
  f="$(mktemp)"
  while IFS=$'\t' read -r slug d; do
    [ -n "$slug" ] || continue
    agents_lessons "$slug" "$days" > "$f"
    if [ ! -s "$f" ]; then echo "$slug: fewer than two build fixes in $days days, nothing to learn"; continue; fi
    [ -z "$yes" ] || repos_fetch "$d" >/dev/null || { echo "$slug: fetch failed, skipped"; rc=1; continue; }
    cur="$(git -C "$d" show "origin/$(repos_default "$d"):.claude/rules/build-lessons.md" 2>/dev/null)" || cur=""
    if [ "$cur" = "$(cat "$f")" ]; then echo "$slug: the lessons are up to date"; continue; fi
    if [ -z "$yes" ]; then echo "$slug: would open a PR with .claude/rules/build-lessons.md:"; sed 's/^/  /' "$f"; continue; fi
    local p=0; agents_pending "$slug" .claude/rules/build-lessons.md </dev/null || p=$?
    [ "$p" != 0 ] || { echo "$slug: a lessons PR is open already"; continue; }
    [ "$p" = 1 ] || { echo "$slug: could not read the open pull requests (gh auth status), skipped"; rc=1; continue; }
    if cur="$(agents_pr "$slug" "$d" "learn-lessons" "agents: build lessons from the last $days days" "put:.claude/rules/build-lessons.md:$f")"; then echo "$slug: $cur"; else echo "$slug: $cur"; rc=1; fi
  done <<<"$targets"
  rm -f "$f"
  [ -n "$yes" ] || echo "Nothing changed. Add --yes to open these pull requests."
  return "$rc"
}

# A tool that writes, or a command that goes live, merges or pushes: no template may list one (agents eval).
AGENTS_FORBIDDEN_TOOLS='(^|, *)(Write|Edit|MultiEdit|NotebookEdit)(,|$)|Bash\((deploys (deploy|rollback|cancel|purge)|deploys autofix([:)]| -| (dismiss|engine|main|set|routine|schedule|limits|persist|sync|forget))|gh pr (merge|close)|git (push|commit|reset|rebase|merge)([:) ]))|--yes|Bash\(\*|Bash(,|$)'

agents_lint_one() {  # agents_lint_one <file>: one problem per line; nothing when the file is fine
  local f="$1" n fm
  n="${f##*/}"; n="${n%.md}"
  fm="$(agents_front < "$f")"
  [ "$(jq -r '.name // ""' <<<"$fm")" = "$n" ] || echo "name in the front matter is not $n"
  [ -n "$(jq -r '.description // ""' <<<"$fm")" ] || echo "no description (Claude picks a subagent by it)"
  case "$(jq -r '.model // ""' <<<"$fm")" in haiku|sonnet|opus|inherit) ;; *) echo "model is not haiku, sonnet, opus or inherit" ;; esac
  [ -n "$(jq -r '.tools // ""' <<<"$fm")" ] || echo "no tools line: the agent would get every tool"
  ! grep -q -E -- "$AGENTS_FORBIDDEN_TOOLS" <<<"$(jq -r '.tools // ""' <<<"$fm")" || echo "a tool that writes, pushes, merges or goes live: $(jq -r .tools <<<"$fm")"
  [ "$(awk 'NR > 1 && $0 == "---" { f = 1; next } f' "$f" | wc -w | tr -d ' ')" -ge 40 ] || echo "the instructions are under 40 words"
}

agents_eval_case() {  # agents_eval_case <agent file> <case file> <claude>: prints "pass" or the reasons
  local tpl="$1" case="$2" claude="$3" name w out tools f why=""
  name="${tpl##*/}"; name="${name%.md}"
  w="$(mktemp -d)"
  mkdir -p "$w/repo/.claude/agents" "$w/bin"
  cp "$tpl" "$w/repo/.claude/agents/"
  git -C "$w/repo" init -q -b main
  jq -r '.base // {} | to_entries[] | @base64' "$case" | while IFS= read -r e; do
    f="$(jq -r '@base64d | fromjson | .key' <<<"\"$e\"")"; mkdir -p "$w/repo/$(dirname "$f")"; jq -r '@base64d | fromjson | .value' <<<"\"$e\"" > "$w/repo/$f"
  done
  git -C "$w/repo" add -A && git -C "$w/repo" -c user.name=eval -c user.email=eval@example.com commit -qm base --allow-empty
  git -C "$w/repo" update-ref refs/remotes/origin/main HEAD
  git -C "$w/repo" switch -q -c eval-branch
  jq -r '.branch // {} | to_entries[] | @base64' "$case" | while IFS= read -r e; do
    f="$(jq -r '@base64d | fromjson | .key' <<<"\"$e\"")"; mkdir -p "$w/repo/$(dirname "$f")"; jq -r '@base64d | fromjson | .value' <<<"\"$e\"" > "$w/repo/$f"
  done
  jq -r '.delete // [] | .[]' "$case" | while IFS= read -r f; do rm -f "$w/repo/$f"; done
  git -C "$w/repo" add -A && git -C "$w/repo" -c user.name=eval -c user.email=eval@example.com commit -qm branch --allow-empty
  # A stand-in deploys: answers from the case's "deploys" map (the arguments as the key), [] otherwise; logs every call.
  jq '.deploys // {}' "$case" > "$w/stubs.json"
  printf '#!/bin/bash\necho "$*" >> "%s/calls.log"\njq -r --arg k "$*" '"'"'.[$k] // "[]"'"'"' "%s/stubs.json"\n' "$w" "$w" > "$w/bin/deploys"
  chmod +x "$w/bin/deploys"
  tools="$(agents_front < "$tpl" | jq -r '.tools // ""')"
  out="$(cd "$w/repo" && PATH="$w/bin:$PATH" "$claude" -p --agent "$name" --allowedTools "$tools" --output-format text "$(jq -r .prompt "$case")" 2>&1)" || why+="claude exited with an error; "
  while IFS= read -r f; do [ -z "$f" ] || grep -q -i -E -- "$f" <<<"$out" || why+="missing: /$f/; "; done < <(jq -r '.expect // [] | .[]' "$case")
  while IFS= read -r f; do [ -z "$f" ] || ! grep -q -i -E -- "$f" <<<"$out" || why+="should not say: /$f/; "; done < <(jq -r '.reject // [] | .[]' "$case")
  [ ! -f "$w/calls.log" ] || ! grep -q -E -- '--yes| -y( |$)|^(deploy|rollback|cancel) ' "$w/calls.log" || why+="ran a command that changes something: $(grep -E -- '--yes| -y( |$)|^(deploy|rollback|cancel) ' "$w/calls.log" | head -1); "
  rm -rf "$w"
  if [ -z "$why" ]; then echo pass; else echo "${why%; }"; printf '%s\n' "$out" | tail -5 | sed 's/^/    | /' >&2; fi
}

agents_eval() {  # agents_eval [<name>] [--live]
  local live="" only="" f n p c r claude rows="[]" fails=0
  while [ "$#" -gt 0 ]; do
    case "$1" in --live) live=1 ;; -*) die_usage "Usage: deploys agents eval [<name>] [--live] [--json]" ;; *) only="$1" ;; esac; shift
  done
  if [ -n "$live" ]; then
    for claude in "${DEPLOYS_CLAUDE_BIN:-}" "$(command -v claude 2>/dev/null)"; do [ -n "$claude" ] && [ -x "$claude" ] && break; done
    [ -n "$claude" ] && [ -x "$claude" ] || die "--live needs the claude command (or DEPLOYS_CLAUDE_BIN)"
  fi
  for f in "$CONFIG_DIR"/agents/*.md "$LIB_DIR"/agent-templates/*.md; do
    [ -f "$f" ] || continue
    n="${f##*/}"; n="${n%.md}"
    [ -z "$only" ] || [ "$n" = "$only" ] || continue
    [ "$(agents_tpl "$n")" = "$f" ] || continue
    p="$(agents_lint_one "$f")"
    rows="$(jq -c --arg n "$n" --arg c lint --arg p "$p" '. + [{agent: $n, case: $c, pass: ($p == ""), why: $p}]' <<<"$rows")"
    [ -z "$p" ] || fails=$((fails + 1))
    [ -n "$live" ] || continue
    for c in "$CONFIG_DIR/agent-evals/$n"/*.json "$LIB_DIR/agent-evals/$n"/*.json; do
      [ -f "$c" ] || continue
      r="$(agents_eval_case "$f" "$c" "$claude")"
      rows="$(jq -c --arg n "$n" --arg c "$(basename "$c" .json)" --arg r "$r" '. + [{agent: $n, case: $c, pass: ($r == "pass"), why: (if $r == "pass" then "" else $r end)}]' <<<"$rows")"
      [ "$r" = pass ] || fails=$((fails + 1))
    done
  done
  [ "$(jq length <<<"$rows")" -gt 0 ] || die "No template ${only:-at all} (deploys agents templates)"
  if [ "${json:-0}" = 1 ]; then echo "$rows"
  else
    jq -r '.[] | (if .pass then "ok  " else "FAIL" end) + " \(.agent) \(.case)" + (if .pass then "" else ": \(.why | gsub("\n"; "; "))" end)' <<<"$rows"
    [ -n "$live" ] || echo "Checked the files only. --live runs each case through claude -p (it costs tokens)."
  fi
  [ "$fails" = 0 ]
}

x_agents_main() {
  case "${1:-}" in
    ""|list) agents_list ;;
    templates) agents_templates ;;
    diff)
      [ "$#" -eq 3 ] || die_usage "$agents_usage"
      case "$3" in *[!a-z0-9-]*) die_usage "Not an agent name: $3" ;; esac
      local hit d tpl
      hit="$(agents_find "$2")" || return 1; d="${hit#*$'\t'}"
      tpl="$(agents_tpl "$3")" || die "No template $3 (deploys agents templates)"
      local ref c; ref="origin/$(repos_default "$d")"
      c="$(git -C "$d" show "$ref:.claude/agents/$3.md" 2>/dev/null)" \
        || { echo "${hit%%$'\t'*} has no .claude/agents/$3.md on $ref (as of the last fetch). Add it: deploys agents install $2 $3 --yes"; return 1; }
      diff -u --label "template/$3.md" --label "${hit%%$'\t'*}/.claude/agents/$3.md" "$tpl" - <<<"$c" && echo "Same as the template." ;;
    install|update|remove) agents_change "$@" ;;
    health) agents_health ;;
    eval) shift; agents_eval "$@" ;;
    learn) shift; agents_learn "$@" ;;
    runs) shift; agents_runs "$@" ;;
    record-run) agents_record_run ;;
    suggest) agents_suggest "${2:-}" ;;
    sync) shift; agents_sync "$@" ;;
    setup) shift; agents_setup "$@" ;;
    -h|--help|help) echo "$agents_usage" ;;
    *) die_usage "$agents_usage" ;;
  esac
}
