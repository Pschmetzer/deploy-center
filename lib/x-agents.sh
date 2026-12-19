# shellcheck shell=bash
# lib/x-agents.sh — `deploys agents`: the Claude Code subagents of every repo, and pull requests that add, update or remove one.
#
#   deploys agents [--json]                              per repo: the agents in .claude/agents on origin's default branch
#   deploys agents diff <repo> <name>                    the repo's file against the template
#   deploys agents install <repo>|--all <name> [--yes]   a PR per repo that adds the template (a repo's own file stays)
#   deploys agents update <repo>|--all <name> [--yes]    a PR per repo that replaces the file with the template
#   deploys agents remove <repo> <name> [--yes]          a PR that deletes the file
#   deploys agents templates [--json]                    the templates and where each comes from
#
# An agent is the standard Claude Code file .claude/agents/<name>.md in the repo, so every session uses it without
# Deploy Center. Templates: agents/<name>.md in the config folder (your own) before lib/agent-templates/<name>.md (shipped).
# The repos are those of `deploys repos` (repos.json); <repo> is owner/name or the folder name. The list reads origin's
# default branch as of the last fetch (`deploys repos sync` fetches); install, update and remove fetch first.
# Without --yes nothing changes: it says what each PR would do. With --yes each repo gets a branch claude/agents-...,
# one commit (git hooks off), a push and `gh pr create`; nothing is pushed to the default branch, nothing is merged.
# agents.json in the config folder records what you installed: {"<owner/repo>": {"agents": ["<name>", ...]}}; the list
# shows a recorded agent that is missing from the repo. Running an agent is a session's job (`deploys control send`).
# Sourced by deploys; uses die, die_usage, require_write, repos_list, repos_default, repos_fetch, CONFIG_DIR, LIB_DIR.
# x-command: agents | the Claude Code subagents of every repo (.claude/agents), and PRs that add, update or remove one | deploys agents [diff|install|update|remove|templates] [<repo>|--all] [<name>] [--yes]

declare -F repos_list >/dev/null || . "$LIB_DIR/repos.sh"

agents_usage="Usage: deploys agents [--json] | diff <repo> <name> | install|update <repo>|--all <name> [--yes] | remove <repo> <name> [--yes] | templates"

agents_tpl() {  # agents_tpl <name>: the template's path, your own first
  local f
  for f in "$CONFIG_DIR/agents/$1.md" "$LIB_DIR/agent-templates/$1.md"; do [ -f "$f" ] && { echo "$f"; return 0; }; done
  return 1
}

agents_slug() {  # agents_slug <repo dir>: owner/name of a GitHub origin
  local u; u="$(git -C "$1" config --get remote.origin.url)" || return 1
  u="${u%.git}"
  case "$u" in *github.com[:/]*/*) u="${u#*github.com}"; echo "${u#[:/]}" ;; *) return 1 ;; esac
}

agents_front() {  # stdin: an agent file; out: {name, model, tools, description} of its front matter
  awk 'NR==1 { if ($0 != "---") exit; next } $0 == "---" { exit } { i = index($0, ":"); if (i > 1) printf "%s\t%s\n", substr($0, 1, i - 1), substr($0, i + 1) }' \
    | jq -Rn '[inputs | split("\t") | {key: .[0], value: (.[1:] | join("\t") | sub("^ +"; ""))}] | from_entries | {name, model, tools, description}'
}

agents_repos() {  # one "slug<TAB>dir" per GitHub repo of `deploys repos`
  local d s
  repos_list | while IFS= read -r d; do s="$(agents_slug "$d")" && printf '%s\t%s\n' "$s" "$d"; done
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

agents_pr() {  # agents_pr <slug> <dir> <add|update|remove> <name> <template>: prints the PR's address
  local slug="$1" d="$2" act="$3" name="$4" tpl="$5" base wt br f=".claude/agents/$4.md" url
  base="$(repos_default "$d")"
  br="claude/agents-$act-$name-$(date +%Y%m%d%H%M%S)"
  wt="$(mktemp -d)"; rmdir "$wt"
  repos_git -C "$d" worktree add -q -b "$br" "$wt" "origin/$base" >/dev/null 2>&1 || { echo "could not make a worktree" >&2; return 1; }
  if [ "$act" = remove ]; then repos_git -C "$wt" rm -q "$f"
  else mkdir -p "$wt/.claude/agents" && cp "$tpl" "$wt/$f" && repos_git -C "$wt" add "$f"; fi
  if repos_git -C "$wt" commit -q -m "agents: $act $name" && repos_git -C "$wt" push -q -u origin "$br" >/dev/null 2>&1; then
    url="$(cd "$wt" && gh pr create --repo "$slug" --base "$base" --head "$br" --title "agents: $act $name" \
      --body "$act \`$f\` (a Claude Code subagent). Opened by \`deploys agents $act\`; nothing is merged or deployed by it." 2>&1 | tail -1)"
  else url="commit or push failed"; fi
  repos_git -C "$d" worktree remove --force "$wt" >/dev/null 2>&1; repos_git -C "$d" branch -q -D "$br" >/dev/null 2>&1
  echo "$url"
  case "$url" in https://*) return 0 ;; *) return 1 ;; esac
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
    [ -z "$yes" ] || repos_fetch "$d" >/dev/null || { echo "$slug: fetch failed, skipped"; rc=1; continue; }
    c="$(git -C "$d" show "origin/$(repos_default "$d"):.claude/agents/$name.md" 2>/dev/null)" && have=1 || have=""
    case "$act" in
      install) if [ -n "$have" ]; then echo "$slug: $name is there already (update replaces it)"; continue; fi; set -- add ;;
      update)  if [ -z "$have" ]; then echo "$slug: no $name (install adds it)"; continue; fi
               if [ "$c" = "$(cat "$tpl")" ]; then echo "$slug: $name is the same as the template"; continue; fi; set -- update ;;
      remove)  if [ -z "$have" ]; then echo "$slug: no $name, nothing to remove"; agents_record "$slug" "$name" del; continue; fi; set -- remove ;;
    esac
    if [ -z "$yes" ]; then echo "$slug: would open a PR that does: $1 .claude/agents/$name.md"; continue; fi
    if c="$(agents_pr "$slug" "$d" "$1" "$name" "$tpl")"; then
      echo "$slug: $c"
      if [ "$1" = remove ]; then agents_record "$slug" "$name" del; else agents_record "$slug" "$name" add; fi
    else echo "$slug: $c"; rc=1; fi
  done <<<"$targets"
  [ -n "$yes" ] || echo "Nothing changed. Add --yes to open these pull requests."
  return "$rc"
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
      diff -u --label "template/$3.md" --label "${hit%%$'\t'*}/.claude/agents/$3.md" "$tpl" \
        <(git -C "$d" show "origin/$(repos_default "$d"):.claude/agents/$3.md" 2>/dev/null) && echo "Same as the template." ;;
    install|update|remove) agents_change "$@" ;;
    -h|--help|help) echo "$agents_usage" ;;
    *) die_usage "$agents_usage" ;;
  esac
}
