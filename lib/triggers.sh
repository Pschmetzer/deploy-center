# shellcheck shell=bash
# lib/triggers.sh — the reads of `deploys triggers` that are not the platforms' own: the workflows that deploy by
# themselves, and what a run shows when reads fail. Sourced by deploys; uses gh, jq, cache_name, b64d and par_fn.

# A workflow that deploys by itself defeats turning auto-deploy off: WORKFLOW_DEPLOY_RE (lib/risk.sh) lists the commands.
workflow_hits() {
  local repo="$1" out="$2" n files f body bad="" errf
  n="$(cache_name "$repo")"; errf="${out:?}/${n:?}.err"
  # 404 is "no workflows"; any other failure is "not checkable", never "no hits".
  if ! files="$(gh api "repos/$repo/contents/.github/workflows" --jq '.[] | select(.type=="file") | .path' 2>"$errf")"; then
    grep -q 'HTTP 404' "$errf" || bad="the workflow folder could not be read"
    files=""
  fi
  { while IFS= read -r f; do
      [ -n "$f" ] || continue
      body="$(gh api "repos/$repo/contents/$f" --jq '.content' 2>/dev/null </dev/null)" || { bad="$f could not be read"; continue; }
      printf '%s' "$body" | b64d 2>/dev/null | grep -vE '^[[:space:]]*#' | grep -ciE "$WORKFLOW_DEPLOY_RE" >/dev/null \
        && jq -nc --arg w "$repo" --arg d "$f" '{kind:"workflow", where:$w, detail:$d}'
    done <<<"$files"
    [ -z "$bad" ] || jq -nc --arg w "$repo" --arg d "not checkable: $bad" '{kind:"unchecked", where:$w, detail:$d}'
  } > "$out/$n.jsonl" || true
}
par_fn workflow_hits b64d

# The same for a GitLab repo (slug with its host): .gitlab-ci.yml on the default branch. Files it includes are not
# followed. Anything that cannot be read is "not checkable", never "no hits".
gitlab_ci_hits() {
  local repo="$1" out="$2" n host id body bad="" meta errf
  n="$(cache_name "$repo")"; errf="${out:?}/${n:?}.err"
  read -r host id < <(gitlab_project "$repo")
  { if body="$(gitlab_api "$host" "projects/$id/repository/files/.gitlab-ci.yml/raw?ref=HEAD" 2>"$errf")"; then
      printf '%s\n' "$body" | grep -vE '^[[:space:]]*#' | grep -ciE "$WORKFLOW_DEPLOY_RE" >/dev/null \
        && jq -nc --arg w "$repo" '{kind:"workflow", where:$w, detail:".gitlab-ci.yml"}'
    # 404 also answers a project this token may not see: "no file" only when the project itself can be read.
    elif grep -q 'HTTP 404' "$errf" && meta="$(gitlab_api "$host" "projects/$id" 2>/dev/null)"; then
      bad="$(printf '%s' "$meta" | jq -r 'if (.ci_config_path // "") | IN("", ".gitlab-ci.yml") then empty else "the CI file is elsewhere (\(.ci_config_path))" end')" || bad="the project could not be read"
    else bad=".gitlab-ci.yml could not be read"
    fi
    [ -z "$bad" ] || jq -nc --arg w "$repo" --arg d "not checkable: $bad" '{kind:"unchecked", where:$w, detail:$d}'
  } > "$out/$n.jsonl" || true
}

# Every repo in <list> (one slug a line): GitHub workflows side by side, GitLab CI files one after another.
repo_hits() {
  local list="$1" out="$2" r
  if type -P gh >/dev/null 2>&1; then
    while IFS= read -r r; do [ "$(githost_of "$r")" != github ] || echo "$r"; done < "$list" \
      | tr '\n' '\000' | xargs_par -0 -r -P "$(parallel_limit 8)" -n 1 bash -c 'workflow_hits "$1" "$0"' "$out"
  fi
  while IFS= read -r r; do [ "$(githost_of "$r")" != gitlab ] || gitlab_ci_hits "$r" "$out" </dev/null; done < "$list"
}

# trig_outage <rows> <reads>: three in four reads or more failed (network down, Mac busy), not one repo.
trig_outage() {
  jq -e --argjson n "$2" '(map(select(.kind == "unchecked")) | length) as $u | $u >= 3 and $u * 4 >= $n * 3' <<<"$1" >/dev/null
}
# trig_shown <rows> <reads> <unchecked keys of the run before>: an outage is one "retry" row instead
# of a row per repo; a single "unchecked" row only when the same one failed on the run before too.
trig_shown() {
  if trig_outage "$1" "$2"; then
    jq '(map(select(.kind == "unchecked")) | length) as $u
      | map(select(.kind != "unchecked")) + [{kind:"retry", where:"all", detail:"\($u) reads failed; next try on the next refresh"}]' <<<"$1"
  else
    jq --argjson p "$3" 'map(select(.kind != "unchecked" or ((.where + " " + .detail) as $k | $p | any(.[]; . == $k))))' <<<"$1"
  fi
}
