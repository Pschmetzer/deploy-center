# shellcheck shell=bash
# lib/taskshare.sh — share a Daily Task with someone: `deploys tasks export` and `deploys tasks import`.
#
#   deploys tasks export <task> [--with-repo] [--out <file>]   the task and the blocks it uses, as one JSON file
#   deploys tasks export --blocks [<id>...] [--out <file>]     blocks only (all without ids)
#   deploys tasks import <file>|- [--repo <owner/repo>] [--on] [--dry-run]
#
# The file is {kind:"deploy-center-tasks", version:1, blocks:[{id, name, text}], task:{name, blocks, schedule, model,
# repo?}}. It never holds an account, a routine, a token or the on/off switch; the repo only with --with-repo. A block
# whose text looks like it holds a secret (a key, token or password) is not exported, and not imported. On import a
# block with the same id and text is used as it is; one with the same id and another text comes in under a new id.
# The task comes in off (--on switches it on; it still goes out only once `tasks schedule on`), checked like every
# tasks.json. Sourced by lib/x-tasks.sh; uses tasks_conf, tasks_write, require_write, af_mask, atomic_write, die.

TASKSHARE_KIND="deploy-center-tasks"
# The tasks in a file: the one task of a share file, or every task of a whole tasks.json (the app's "Export tasks").
TASKSHARE_JQ="def taskshare_tasks(\$f): (if (\$f.task // null) != null then [\$f.task] else [] end) + (if (\$f.kind // \"\") == \"\" then (\$f.tasks // []) else [] end);"

# taskshare_secret <text>: true when the text looks like it holds a secret.
taskshare_secret() {
  local m
  declare -F af_mask >/dev/null || return 1
  m="$(printf '%s\n' "$1" | af_mask 2>/dev/null)" || return 0
  [ "$m" != "$1" ]
}

# taskshare_export <conf> <task id or ""> <block ids JSON or null> <with repo 0|1>: the share file. Pure but for the
# secret check.
taskshare_export() {
  local conf="$1" tid="$2" ids="$3" withrepo="$4" t bl out id text ok="[]"
  if [ -n "$tid" ]; then
    t="$(jq -c --arg id "$tid" '.tasks[] | select(.id == $id)' <<<"$conf")"
    [ -n "$t" ] || die "No task \"$tid\". The list: deploys tasks list"
    ids="$(jq -c '.blocks' <<<"$t")"
  fi
  if [ -z "$tid" ] && [ "$ids" != "null" ]; then
    local unknown
    unknown="$(jq -r --argjson ids "$ids" '[.blocks[].id] as $have | [$ids[] | select(. as $i | $have | index($i) | not)] | join(", ")' <<<"$conf")"
    [ -z "$unknown" ] || die "No such block: $unknown. The list: deploys tasks blocks"
  fi
  bl="$(jq -c --argjson ids "$ids" '[.blocks[] | select($ids == null or (.id as $i | $ids | index($i))) | {id, name, text}]' <<<"$conf")"
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    text="$(jq -r --arg id "$id" '.[] | select(.id == $id) | .text' <<<"$bl")"
    if taskshare_secret "$text"; then echo "Block $id looks like it holds a secret (a key, token or password): it was left out." >&2; continue; fi
    ok="$(jq -c --arg id "$id" '. + [$id]' <<<"$ok")"
  done < <(jq -r '.[].id' <<<"$bl")
  bl="$(jq -c --argjson ok "$ok" 'map(select(.id as $i | $ok | index($i)))' <<<"$bl")"
  if [ -n "$tid" ]; then
    [ "$(jq length <<<"$bl")" -gt 0 ] || die "Task $tid has no block that can be shared."
    out="$(jq -c --arg k "$TASKSHARE_KIND" --argjson b "$bl" --argjson t "$t" --arg wr "$withrepo" --argjson ok "$ok" \
      '{kind:$k, version:1, blocks:$b, task:({name:($t.name // $t.id), blocks:($t.blocks | map(select(. as $i | $ok | index($i)))), schedule:$t.schedule, model:($t.model // "sonnet")}
        + (if $wr == "1" then {repo:$t.repo} else {} end))}' <<<"{}")"
  else
    out="$(jq -c --arg k "$TASKSHARE_KIND" --argjson b "$bl" '{kind:$k, version:1, blocks:$b}' <<<"{}")"
  fi
  echo "$out"
}

# taskshare_merge <conf> <share file JSON> <repo or ""> <on true|false>: {conf, added:[block ids], renamed:{old:new},
# tasks:[new task ids]}. --repo counts for every task of the file. An account never comes along. Pure but for the secret check (done before).
taskshare_merge() {
  jq -c --argjson f "$2" --arg repo "$3" --argjson on "$4" "$TASKSHARE_JQ"'
    . as $c
    | reduce ($f.blocks // [])[] as $b ({conf: $c, added: [], renamed: {}};
        (.conf.blocks | map(select(.id == $b.id)) | .[0]) as $have
        | if $have != null and $have.text == $b.text then .
          elif $have == null then .conf.blocks += [{id: $b.id, name: $b.name, text: $b.text}] | .added += [$b.id]
          else (first(range(2; 100) as $k | "\($b.id | .[0:36])-\($k)" as $n | select([.conf.blocks[].id] | index($n) | not) | $n) // "\($b.id | .[0:36])-x") as $new
               | .conf.blocks += [{id: $new, name: $b.name, text: $b.text}] | .added += [$new] | .renamed[$b.id] = $new end)
    | reduce taskshare_tasks($f)[] as $t (. + {tasks: []};
        . as $r
        | (if $repo == "" then ($t.repo // "") else $repo end) as $rp
        | ($rp | split("/") | .[1] // "task" | ascii_downcase | gsub("[^a-z0-9-]"; "-") | sub("^-+"; "") | .[0:32] | if . == "" then "task" else . end) as $base
        | (first(($base, (range(2; 100) | "\($base)-\(.)")) as $id | select([$r.conf.tasks[].id] | index($id) | not) | $id)) as $tid
        | .conf.tasks += [{id: $tid, name: ($t.name // $tid), repo: $rp, blocks: (($t.blocks // []) | map(. as $b | $r.renamed[$b] // $b)),
                           schedule: $t.schedule, model: ($t.model // "sonnet"), on: $on}]
        | .tasks += [$tid])' <<<"$1"
}

taskshare_export_cmd() {
  local tid="" ids="null" blocks=0 withrepo=0 out="" f usage="Usage: deploys tasks export <task> [--with-repo] [--out <file>] | --blocks [<id>...] [--out <file>]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --blocks) blocks=1 ;;
      --with-repo) withrepo=1 ;;
      --out) out="${2:-}"; [ -n "$out" ] || die "$usage"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die "Unknown option $1. $usage" ;;
      *) if [ "$blocks" = 1 ]; then ids="$(jq -c --arg i "$1" '(. // []) + [$i]' <<<"$ids")"
         else [ -z "$tid" ] || die "$usage"; tid="$1"; fi ;;
    esac
    shift
  done
  [ "$blocks" = 1 ] || [ -n "$tid" ] || die "$usage"
  [ "$blocks" = 0 ] || [ -z "$tid" ] || die "$usage"
  f="$(taskshare_export "$(tasks_conf)" "$tid" "$ids" "$withrepo")" || exit 1
  if [ -n "$out" ]; then
    printf '%s\n' "$f" | jq . | atomic_write "$out" || die "Could not write $out"
    echo "Written to $out: $(jq '.blocks | length' <<<"$f") blocks$(jq -r 'if .task then ", the task \"\(.task.name)\"" else "" end' <<<"$f"). It holds no account, routine or token$( [ "$withrepo" = 1 ] || echo ", and no repo")."
  else
    jq . <<<"$f"
  fi
}

taskshare_import_cmd() {
  local src="" repo="" on=false dry=0 f c r id text usage="Usage: deploys tasks import <file>|- [--repo <owner/repo>] [--on] [--dry-run]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) repo="${2:-}"; [[ "$repo" =~ $TASKS_REPO_RE ]] || die_usage "--repo takes owner/repo"; shift ;;
      --on) on=true ;;
      --dry-run) dry=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -) [ -z "$src" ] || die "$usage"; src="-" ;;
      -*) die "Unknown option $1. $usage" ;;
      *) [ -z "$src" ] || die "$usage"; src="$1" ;;
    esac
    shift
  done
  [ -n "$src" ] || die "$usage"
  if [ "$src" = - ]; then f="$(cat)"; else [ -r "$src" ] || die "Cannot read $src"; f="$(cat "$src")"; fi
  f="$(jq -c 'select(type == "object")' <<<"$f" 2>/dev/null)" || f=""
  if [ -z "$f" ] || ! jq -e --arg k "$TASKSHARE_KIND" '.kind == $k or (.kind == null and (.blocks | type) == "array" and (.tasks | type) == "array")' <<<"$f" >/dev/null; then
    die "Not a Deploy Center tasks file (a shared task, or a tasks.json)."
  fi
  jq -e '(.blocks // []) | type == "array"' <<<"$f" >/dev/null || die "The file's blocks are not a list."
  while IFS= read -r id; do
    text="$(jq -r --arg id "$id" '.blocks[] | select(.id == $id) | .text // ""' <<<"$f")"
    ! taskshare_secret "$text" || die "Block $id looks like it holds a secret (a key, token or password): nothing was imported."
  done < <(jq -r '.blocks[]?.id // empty' <<<"$f")
  if [ -z "$repo" ]; then
    while IFS= read -r r; do
      [ -n "$r" ] || die "Which repo is the task for? Add --repo owner/repo."
      [[ "$r" =~ $TASKS_REPO_RE ]] || die "The repo is owner/repo, not \"$r\"."
    done < <(jq -r "$TASKSHARE_JQ"' taskshare_tasks(.)[] | .repo // ""' <<<"$f")
  fi
  c="$(tasks_conf)"
  r="$(taskshare_merge "$c" "$f" "$repo" "$on")" || die "The file could not be read."
  if [ "$dry" = 1 ]; then
    jq -r '"Would add \(.added | length) block(s)\(if (.added | length) > 0 then ": \(.added | join(", "))" else "" end)\(if (.tasks | length) > 0 then " and the task(s) \(.tasks | join(", "))" else "" end). Nothing was written."' <<<"$r"
    return 0
  fi
  require_write "tasks import"
  jq -c .conf <<<"$r" | tasks_write
  jq -r --arg on "$on" '"Imported \(.added | length) block(s)\(if (.added | length) > 0 then ": \(.added | join(", "))" else "" end)\(if (.renamed | length) > 0 then " (renamed: \(.renamed | to_entries | map("\(.key) → \(.value)") | join(", ")))" else "" end)\(if (.tasks | length) > 0 then ", and the task(s) \(.tasks | join(", ")) (\(if $on == "true" then "on" else "off: deploys tasks enable \(.tasks[0])" end))" else "" end)."' <<<"$r"
}
