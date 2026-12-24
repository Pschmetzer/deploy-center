# shellcheck shell=bash
# lib/x-main-check.sh — `deploys main-check`: is the new main of a repo still type-correct after the merges?
#
#   deploys main-check [run] [--repo <owner/name>]... [--force] [--json]   check the newest origin/main of each configured repo
#   deploys main-check status [--json]                                     the last results, without checking anything
#   deploys main-check prompt <owner/name>                                 the brief for a Claude session that fixes a red main
#
# A warning and a job for a fix, never a gate: nothing is held back before a merge and nothing is merged or reverted.
# Configuration, only on this Mac, in $CONFIG_DIR/main-check.json (nothing of it belongs in the repository):
#   {"repos": {"owner/name": {"dir": "/path/to/a/clone", "cmd": "./build.sh --typecheck"}}}
# "cmd" is any shell command that is green with exit 0 (the typecheck of that project; "./build.sh --typecheck" when
# left out). It runs in a temporary detached worktree of the newest origin/main, so the clone and its branch stay as they
# are. The newest main is checked once: the same commit again is skipped (--force checks it again). The fresh worktree
# has no installed packages, so "cmd" installs them itself (npm ci && npm run typecheck). A command that is not found or
# cannot start (exit 127, 126), or runs longer than 20 minutes (DEPLOYS_MAIN_CHECK_SECS), proves nothing: not checked, not red.
# A check is a heavy run, so it waits while `deploys perf status` is not green (it says so and checks nothing; --force
# overrides). When main turns red, the pull requests merged since the last green main (or the last 8) are named as
# suspects, a notification goes out, and `main-check prompt` gives the job for a fix. Last results: main-check.json.
# Sourced by deploys; uses CONFIG_DIR, SELF, die, die_usage, json, atomic_write, af_notify.
# x-command: main-check | after merges: is the new main still type-correct? Red main: suspects (merged PRs) and a fix job; a warning, never a gate | deploys main-check [run|status|prompt <owner/name>] [--repo <owner/name>]... [--force] [--json]
# shellcheck source=lib/netbound.sh
declare -F git_net >/dev/null || . "${BASH_SOURCE[0]%/*}/netbound.sh"   # git with a time limit for fetch, push, clone

mc_file() { echo "$CONFIG_DIR/main-check.json"; }
mc_conf_file() { echo "$CONFIG_DIR/main-check-config.json"; }
mc_state() { [ -s "$(mc_file)" ] && jq -c 'if type == "object" then . else {} end' "$(mc_file)" 2>/dev/null || echo '{}'; }
mc_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# mc_suspects: stdin is `git log --first-parent --format='%H<TAB>%s'`; the merged pull requests in it, newest first. Pure.
mc_suspects() {
  jq -Rn '[inputs | split("\t") as $f | ($f[1] // "") as $s
    | ($s | (capture("^Merge pull request #(?<pr>[0-9]+) from [^/ ]+/(?<t>[^ ]+)$") // capture("^(?<t>.*) \\(#(?<pr>[0-9]+)\\)$") // null)) as $m
    | select($m != null) | {sha: $f[0], pr: ($m.pr | tonumber), title: $m.t}]'
}

mc_prompt() {  # <repo> <entry json>
  jq -r --arg r "$1" '
    "Main of \($r) does not pass its typecheck since \(.sha[0:9]). Fix it on a branch from the newest origin/main and open a pull request; do not revert merged work.",
    "",
    (if (.suspects | length) > 0 then "Pull requests merged since the last green main (suspects, newest first):", (.suspects[] | "- #\(.pr) \(.title)") else "No merged pull request could be named." end),
    "",
    "The end of the typecheck output:",
    (.tail | join("\n"))' <<<"$2"
}

# mc_check_one <repo> <dir> <cmd> <force>: prints the new entry as JSON, or nothing when it was skipped (said on stderr).
mc_check_one() {
  local repo="$1" dir="$2" cmd="$3" force="$4" old sha base wt log rc=0 ok last prev suspects tailj secs
  [ -d "$dir/.git" ] || [ -f "$dir/.git" ] || { echo "main-check: $repo: $dir is not a git clone" >&2; return 1; }
  git_net -C "$dir" fetch -q origin 2>/dev/null || { echo "main-check: $repo: git fetch failed" >&2; return 1; }
  base="$(git -C "$dir" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || echo origin/main)"
  sha="$(git -C "$dir" rev-parse "$base" 2>/dev/null)" || { echo "main-check: $repo: no $base" >&2; return 1; }
  old="$(mc_state | jq -c --arg r "$repo" '.[$r] // {}')"
  if [ "$force" != 1 ] && [ "$(jq -r '.sha // ""' <<<"$old")" = "$sha" ]; then echo "main-check: $repo: $sha already checked" >&2; return 2; fi
  wt="$(mktemp -d)" || return 1
  log="$wt.log"
  git -C "$dir" worktree add -q --detach "$wt/tree" "$sha" 2>/dev/null || { rm -rf "$wt"; echo "main-check: $repo: could not make a worktree" >&2; return 1; }
  secs="${DEPLOYS_MAIN_CHECK_SECS:-1200}"; case "$secs" in ''|*[!0-9]*) secs=1200 ;; esac
  ( cd "$wt/tree" && with_timeout "$secs" bash -c "$cmd" ) >"$log" 2>&1 || rc=$?
  tailj="$(tail -n 15 "$log" 2>/dev/null | jq -Rsc 'split("\n") | map(select(. != ""))')"
  git -C "$dir" worktree remove --force "$wt/tree" >/dev/null 2>&1; rm -rf "$wt" "$log"
  case "$rc" in
    124|126|127) echo "main-check: $repo: could not be checked (exit $rc: $([ "$rc" = 124 ] && echo "over ${secs}s" || echo "the command did not start; cmd has to install the packages itself")) $(jq -r 'last // ""' <<<"$tailj")" >&2; return 1 ;;
  esac
  [ "$rc" = 0 ] && ok=true || ok=false
  last="$(jq -r '.lastGreen // ""' <<<"$old")"
  if [ "$ok" = true ]; then suspects='[]'; last="$sha"
  else
    prev="$last"; [ -n "$prev" ] && git -C "$dir" cat-file -e "$prev^{commit}" 2>/dev/null || prev=""
    if [ -n "$prev" ]; then suspects="$(git -C "$dir" log --first-parent --format='%H%x09%s' "$prev..$sha" 2>/dev/null | mc_suspects)"
    else suspects="$(git -C "$dir" log --first-parent -n 40 --format='%H%x09%s' "$sha" 2>/dev/null | mc_suspects | jq -c '.[0:8]')"; fi
  fi
  jq -nc --arg sha "$sha" --argjson ok "$ok" --argjson at "$(mc_now)" --arg last "$last" --argjson s "${suspects:-[]}" --argjson t "${tailj:-[]}" \
    '{sha: $sha, ok: $ok, at: $at, lastGreen: (if $last == "" then null else $last end), suspects: $s, tail: (if $ok then [] else $t end)}'
}

x_main_check_main() {
  local sub="run" force="${forced:-0}" repos=() usage="Usage: deploys main-check [run|status|prompt <owner/name>] [--repo <owner/name>]... [--force] [--json]"
  local cf names r dir cmd entry rc level state out="[]" prev_ok pr_list missed=0
  case "${1:-}" in run|status|prompt) sub="$1"; shift ;; esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo|-r) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos+=("$2"); shift ;;
      --force) force=1 ;;   # a call of this function; `deploys` itself reads --force before the command (forced)
      -h|--help) echo "$usage"; return 0 ;;
      *) if [ "$sub" = prompt ] && [ "${#repos[@]}" = 0 ] && [[ "$1" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then repos+=("$1"); else die_usage "Unknown option $1. $usage"; fi ;;
    esac
    shift
  done
  state="$(mc_state)"
  case "$sub" in
    status)
      if [ "${json:-0}" = 1 ]; then echo "$state"; return 0; fi
      if [ "$(jq length <<<"$state")" = 0 ]; then echo "No main was checked yet. Configure it in $(mc_conf_file), then: deploys main-check"; return 0; fi
      jq -r 'to_entries[] | "\(.key): \(if .value.ok then "main is green" else "main is RED" end) at \(.value.sha[0:9])" + (if .value.ok then "" else "  suspects: " + ((.value.suspects // []) | map("#\(.pr)") | join(", ")) end)' <<<"$state"
      return 0 ;;
    prompt)
      [ "${#repos[@]}" = 1 ] || die_usage "prompt takes one owner/name. $usage"
      entry="$(jq -c --arg r "${repos[0]}" '.[$r] // empty' <<<"$state")"
      [ -n "$entry" ] || die "No result for ${repos[0]}: run deploys main-check first."
      [ "$(jq -r .ok <<<"$entry")" = false ] || die "Main of ${repos[0]} is green: nothing to fix."
      mc_prompt "${repos[0]}" "$entry"; return 0 ;;
  esac
  cf="$(mc_conf_file)"
  names="$(jq -r '(.repos // {}) | keys[]' "$cf" 2>/dev/null)" || true   # no file yet: said below
  [ -n "$names" ] || { echo "main-check: nothing configured. Put {\"repos\": {\"owner/name\": {\"dir\": \"/path/to/clone\", \"cmd\": \"./build.sh --typecheck\"}}} into $cf"; return 0; }
  if [ "$force" != 1 ]; then
    level="$({ "$SELF" perf status --json 2>/dev/null || true; } | jq -r '.level // ""' 2>/dev/null)" || level=""
    if [ "$level" != green ]; then echo "main-check: the Mac is not green (${level:-unknown}), nothing was checked. deploys main-check --force runs it anyway."; return 0; fi
  fi
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if [ "${#repos[@]}" -gt 0 ]; then case " ${repos[*]} " in *" $r "*) ;; *) continue ;; esac; fi
    dir="$(jq -r --arg r "$r" '.repos[$r].dir // ""' "$cf")"; cmd="$(jq -r --arg r "$r" '.repos[$r].cmd // "./build.sh --typecheck"' "$cf")"
    [ -n "$dir" ] || { echo "main-check: $r has no dir in $cf" >&2; missed=$((missed + 1)); continue; }
    rc=0; entry="$(mc_check_one "$r" "$dir" "$cmd" "$force")" || rc=$?   # 2 (already checked) must not end the run (set -e)
    [ "$rc" = 0 ] || [ "$rc" = 2 ] || missed=$((missed + 1))
    [ "$rc" = 0 ] && [ -n "$entry" ] || continue
    prev_ok="$(jq -r --arg r "$r" '.[$r] | if . == null then "none" else "\(.ok)@\(.sha)" end' <<<"$(mc_state)")"
    mkdir -p "$CONFIG_DIR" && jq -c --arg r "$r" --argjson e "$entry" '. + {($r): $e}' <<<"$(mc_state)" | atomic_write "$(mc_file)"
    out="$(jq -c --arg r "$r" --argjson e "$entry" '. + [$e + {repo: $r}]' <<<"$out")"
    if [ "$(jq -r .ok <<<"$entry")" = false ] && [ "$prev_ok" != "false@$(jq -r .sha <<<"$entry")" ]; then
      pr_list="$(jq -r '(.suspects // []) | map("#\(.pr)") | join(", ")' <<<"$entry")"
      af_notify "Main of $r is red since $(jq -r '.sha[0:9]' <<<"$entry")${pr_list:+ (suspects: $pr_list)}. A fix job: deploys main-check prompt $r" >/dev/null
    fi
  done <<<"$names"
  # A repo that could not be checked is an error (exit 1), so nobody reads the run as "checked".
  if [ "${json:-0}" = 1 ]; then echo "$out"; [ "$missed" = 0 ]; return; fi
  if [ "$(jq length <<<"$out")" = 0 ]; then
    [ "$missed" = 0 ] || { echo "main-check: $missed repo(s) could not be checked (see above)." >&2; return 1; }
    echo "main-check: nothing new to check."; return 0
  fi
  jq -r '.[] | "\(.repo): " + (if .ok then "main is green at \(.sha[0:9])" else "main is RED at \(.sha[0:9]); suspects: " + ((.suspects | map("#\(.pr) \(.title)") | join(", ")) | if . == "" then "none named" else . end) + "\nA fix job: deploys main-check prompt \(.repo)" end)' <<<"$out"
  echo "A warning only: nothing is held back or reverted."
  [ "$missed" = 0 ] || { echo "main-check: $missed repo(s) could not be checked (see above)." >&2; return 1; }
}
