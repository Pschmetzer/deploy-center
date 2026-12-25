# shellcheck shell=bash
# lib/vercelextra.sh — the optional functions of the Vercel provider for `deploys prune` and `deploys env`
# (docs/PROVIDERS.md). Sourced by providers/vercel.sh; uses vercel_call, vercel_api_write, with_team, vercel_project_ok.

# vercel_previews <project id>: [{id, createdAt, url, branch, protected}] of the finished preview deployments, for
# `deploys prune` (never production or a custom environment). Optional function of the contract.
vercel_previews() {
  vercel_project_ok "${1:-}"
  local page next="" prev="" n=0 all=""
  while :; do
    page="$(vercel_call "/v6/deployments?projectId=$1&limit=100${next:+&until=$next}")" || return 1
    printf '%s' "$page" | jq -e '.deployments | type == "array"' >/dev/null 2>&1 || { echo "Vercel: no deployment list in the answer" >&2; return 1; }
    all="$all$(printf '%s' "$page" | jq -c '.deployments[] | select(.target == null and .customEnvironment == null
        and ((.state // .readyState // "") | IN("READY", "ERROR", "CANCELED")))
      | {id:.uid, createdAt:(((.created // .createdAt // 0) / 1000) | floor), url:(.url // null), branch:(.meta.githubCommitRef // .meta.gitlabCommitRef // null), protected:false}')"$'\n'
    prev="$next"; next="$(printf '%s' "$page" | jq -r '.pagination.next // empty')"; n=$((n + 1))
    [ -n "$next" ] && [ "$next" != "$prev" ] && [ "$n" -lt 30 ] || break
  done
  [ -z "$next" ] || echo "Vercel: only the newest $n pages of deployments were read" >&2
  printf '%s' "$all" | jq -sc .
}

# vercel_preview_delete <project id> <deployment id>: 0 deleted, 3 left alone (an alias of your own points at it), 1 failed.
vercel_preview_delete() {
  case "${2:-}" in ''|*[!A-Za-z0-9_-]*) echo "Vercel: \"${2:-}\" is not a deployment id" >&2; return 1 ;; esac
  local a u
  a="$(vercel_call "/v2/deployments/$2/aliases")" || return 1
  printf '%s' "$a" | jq -e '.aliases | type == "array"' >/dev/null 2>&1 || { echo "Vercel: the aliases of $2 could not be read" >&2; return 1; }
  # Only Vercel's own *.vercel.app names go with the deployment; a domain of yours would stop working.
  printf '%s' "$a" | jq -e 'all(.aliases[]; .alias | endswith(".vercel.app"))' >/dev/null || return 3
  u="$(with_team "/v13/deployments/$2")" || return 1
  vercel_api_write "$u" --method DELETE --dangerously-skip-permissions >/dev/null || return 1
}

# vercel_env_values <project id> <production|preview>: {vars:[{key, value}], unreadable:[key]} for `deploys env pull`.
# One read per variable (only that one answers decrypted). Sensitive values cannot be read back; variables of one
# git branch are left out. Values go from pipe to pipe, never into an argument. Optional function of the contract.
vercel_env_values() {
  vercel_project_ok "${1:-}"
  local list id key type one out=""
  list="$(vercel_call "/v10/projects/$1/env" | jq -r --arg t "$2" '(.envs | if type == "array" then . else error("no envs") end) | .[]
      | select((.type // "") != "system" and (.gitBranch // "") == "" and ((.target // []) | if type == "array" then . else [.] end | index($t)) != null)
      | [.id, .key, (.type // "")] | @tsv')" || return 1
  while IFS=$'\t' read -r id key type; do
    [ -n "$key" ] || continue
    case "$id" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
    if [ "$type" = sensitive ]; then out="$out$(jq -nc --arg k "$key" '{unreadable:$k}')"$'\n'; continue; fi
    one="$(vercel_call "/v1/projects/$1/env/$id" | jq -c 'select(.value | type == "string") | {key, value}')" || return 1
    [ -n "$one" ] || one="$(jq -nc --arg k "$key" '{unreadable:$k}')"
    out="$out$one"$'\n'
  done <<< "$list"
  printf '%s' "$out" | jq -sc '{vars: map(select(has("value"))), unreadable: map(.unreadable // empty)}'
}

# vercel_env_targets <project id>: [{key, targets, type, branch}] of the variables, for `deploys env push` (no values).
vercel_env_targets() {
  vercel_project_ok "${1:-}"
  vercel_call "/v10/projects/$1/env" | jq -ce '(.envs | if type == "array" then . else error("no envs") end)
    | [.[] | {key, type:(.type // "encrypted"), branch:(.gitBranch // ""), targets:((.target // []) | if type == "array" then . else [.] end)}]'
}

# vercel_env_set <project id> <file>: the file holds [{key, value, type, target}]; created, or updated (upsert).
vercel_env_set() {
  vercel_project_ok "${1:-}"
  local u out; u="$(with_team "/v10/projects/$1/env?upsert=true")" || return 1
  out="$(vercel_api_write "$u" --method POST --input "$2")" || return 1
  printf '%s' "$out" | jq -e '((.failed // []) | length) == 0' >/dev/null 2>&1 \
    || { echo "Vercel did not take: $(printf '%s' "$out" | jq -r '[.failed[].error | "\(.envVarKey // .key // "?") (\(.code // "error"))"] | join(", ")' 2>/dev/null)" >&2; return 1; }
}
