# shellcheck shell=bash
# lib/prscheck.sh — the local check of `deploys prs`: for repos that run no CI (GitHub Actions off to save money),
# this Mac checks each pull request before it is merged, so no unchecked pull request reaches the base.
#
#   deploys prs check <owner/name> "<command>" [--install "<command>"] [--batch <n>]   turn it on for a repo
#   deploys prs check <owner/name> off                                                    turn it off
#
# Settings in prs.json: "localCheck": {"owner/name": {"run": "...", "install": "...", "batch": 5}}.
# A pass (part of `deploys prs run --yes`, so it runs every 5 minutes with the schedule) takes the waiting pull
# requests of such a repo, oldest first, up to `batch`, all into the same base. In a clone kept in the config folder
# (its node_modules and build caches stay, so a check is incremental) it merges them one after another onto the newest
# base and runs `run` once (`install` first, only when a lockfile changed). Green: each gets the commit status
# deploy-center/verify = success and is merged, in that order. Red: the first half is tried, then its half, until a
# run passes or one pull request is left; that one gets failure and stays open (a new push is a new try). When the base
# alone already fails, no pull request is blamed. The statuses API is free, and a ruleset on the base that requires
# deploy-center/verify keeps anyone (a session, a person) from merging around the check.
# The load brake holds a run when memory or swap is tight. Nothing here deploys.

PRSCHECK_CONTEXT="deploy-center/verify"
PRSCHECK_DIR="${CONFIG_DIR:-$HOME/.config/deploys}/prscheck"

prscheck_set() {  # prscheck_set <owner/name> <command|off> [--install <cmd>] [--batch <n>]
  local repo="${1:-}" run="${2:-}" install="" batch=5
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [ -n "$run" ] \
    || die_usage "deploys prs check <owner/name> \"<command>\" [--install \"<command>\"] [--batch <n>] | <owner/name> off"
  shift 2
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --install) install="${2:-}"; shift ;;
      --batch) [[ "${2:-}" =~ ^[1-9][0-9]?$ ]] || die "--batch takes 1 to 99"; batch="$2"; shift ;;
      *) die_usage "deploys prs check <owner/name> \"<command>\" [--install \"<command>\"] [--batch <n>]" ;;
    esac
    shift
  done
  if [ "$run" = off ]; then
    { cat "$PRS_FILE" 2>/dev/null || echo '{}'; } | jq --arg r "$repo" 'del(.localCheck[$r])' | prs_save
    echo "$repo: no local check any more."; return
  fi
  { cat "$PRS_FILE" 2>/dev/null || echo '{}'; } \
    | jq --arg r "$repo" --arg run "$run" --arg i "$install" --argjson b "$batch" \
      '.localCheck = ((.localCheck // {}) + {($r): {run: $run, install: $i, batch: $b}})' | prs_save
  echo "$repo: each pull request is checked on this Mac (\"$run\"), up to $batch together, then merged."
  echo "  Needs: deploys prs set autoMerge on, deploys prs schedule on. To stop merges around the check, require the"
  echo "  status $PRSCHECK_CONTEXT on the base (GitHub > Settings > Rules)."
}

# The status on a commit: success, failure or pending, with a short text (at most 140 characters on GitHub).
prscheck_status() {  # <repo> <sha> <state> <text>
  [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_PRSCHECK_STATUS_LOG:-}" ] && { echo "$2 $3" >> "$DEPLOYS_PRSCHECK_STATUS_LOG"; return 0; }
  gh api -X POST "repos/$1/statuses/$2" -f state="$3" -f context="$PRSCHECK_CONTEXT" -f description="$(printf '%s' "$4" | cut -c1-140)" \
    </dev/null >/dev/null 2>&1
}

# The kept clone of a repo, on the newest base: prints its folder, or nothing when it could not be made.
prscheck_clone() {  # <repo> <base>
  local dir; dir="$PRSCHECK_DIR/$(sc_slug "$1")"; mkdir -p "$PRSCHECK_DIR"
  if [ ! -d "$dir/.git" ]; then
    rm -rf "$dir"
    prs_git clone -q --no-tags "$(prs_remote_url "$1")" "$dir" </dev/null >/dev/null 2>&1 || { rm -rf "$dir"; return 1; }
  fi
  prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$2:refs/remotes/origin/$2" </dev/null >/dev/null 2>&1 || return 1
  echo "$dir"
}

# Puts the clone on the base with the first <k> pull requests merged in. Prints how many merged without a conflict.
prscheck_tree() {  # <dir> <base> <rows json array> <k>
  local dir="$1" base="$2" rows="$3" k="$4" i=0 head oid
  git -C "$dir" merge --abort >/dev/null 2>&1 || true
  git -C "$dir" checkout -q -f --detach "refs/remotes/origin/$base" </dev/null >/dev/null 2>&1 || { echo 0; return; }
  git -C "$dir" clean -qfd >/dev/null 2>&1 || true   # untracked files go, ignored ones (node_modules, caches) stay
  while [ "$i" -lt "$k" ]; do
    head="$(jq -r ".[$i].head" <<<"$rows")"; oid="$(jq -r ".[$i].headOid" <<<"$rows")"
    prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$head:refs/prscheck/$i" </dev/null >/dev/null 2>&1 || break
    [ "$(git -C "$dir" rev-parse "refs/prscheck/$i" 2>/dev/null)" = "$oid" ] || break   # moved since GitHub was read
    git -c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com" -C "$dir" \
      merge -q --no-ff --no-edit "refs/prscheck/$i" </dev/null >/dev/null 2>&1 || { git -C "$dir" merge --abort >/dev/null 2>&1; break; }
    i=$((i + 1))
  done
  echo "$i"
}

# Runs the check in the clone; 0 when it passed. The output is kept in <dir>.log.
prscheck_exec() {  # <dir> <cfg json>
  local dir="$1" run install lock_now lock_was
  run="$(jq -r .run <<<"$2")"; install="$(jq -r '.install // ""' <<<"$2")"
  lock_now="$(cd "$dir" && cat package-lock.json pnpm-lock.yaml yarn.lock bun.lock 2>/dev/null | shasum | cut -c1-12)"
  lock_was="$(cat "$dir.lock" 2>/dev/null)"
  {
    echo "== $(date '+%F %T') $(git -C "$dir" log -1 --format=%h)"
    if [ -n "$install" ] && [ "$lock_now" != "$lock_was" ]; then
      (cd "$dir" && /bin/bash -c "$install") </dev/null || { echo "== install failed"; return 1; }
      echo "$lock_now" > "$dir.lock"
    fi
    (cd "$dir" && /bin/bash -c "$run") </dev/null
  } > "$dir.log" 2>&1
}
prscheck_why() {  # the first error line of the last run, short
  grep -m1 -iE 'error|failed|✗' "$1.log" 2>/dev/null | sed -E 's/^[[:space:]]+//' | cut -c1-120
}

prscheck_repo() {  # <dry> <repo> <report json>
  local dry="$1" repo="$2" report="$3" cfg batch rows n base dir k got=0 passed=0 i row oid m base_sha now_sha why
  cfg="$(prs_conf | jq -c --arg r "$repo" '.localCheck[$r]')"; batch="$(jq -r '.batch // 5' <<<"$cfg")"
  # Oldest first, into the base of the oldest, not tried at this commit, no forks, no branch a session works on.
  rows="$(jq -c --arg r "$repo" '[.prs[] | select(.state == "queued" and .repo == $r and (.cross | not))] | sort_by(.pr)
    | (.[0].base // "") as $b | [.[] | select(.base == $b)]' <<<"$report")"
  rows="$(jq -c --argjson att "$(jq -c '.attempts // {}' <<<"$PRS_RUN_STATE")" \
    '[.[] | select(($att["check:\(.key)"].result // "") != "failed")]' <<<"$rows")"
  if [ -n "${PRS_BUSY:-}" ]; then
    rows="$(jq -c --arg busy "$PRS_BUSY" '($busy | split("\n")) as $b | [.[] | select(("\(.repo)\t\(.head)") as $k | $b | index($k) | not)]' <<<"$rows")"
  fi
  rows="$(jq -c --argjson n "$batch" '.[0:$n]' <<<"$rows")"; n="$(jq length <<<"$rows")"
  [ "$n" -gt 0 ] || return 0
  base="$(jq -r '.[0].base' <<<"$rows")"
  if [ -n "$dry" ]; then
    echo "  would check $repo: $(jq -r '[.[] | "#\(.pr)"] | join(", ")' <<<"$rows") on $base, then merge what passes"; return 0
  fi
  local brake; brake="$(prs_brake)"; [ -z "$brake" ] || { echo "  check $repo: held, the Mac is busy ($brake)"; return 0; }
  dir="$(prscheck_clone "$repo" "$base")" || { echo "  check $repo: could not clone or fetch"; return 0; }
  base_sha="$(git -C "$dir" rev-parse "refs/remotes/origin/$base")"
  prs_put --arg r "$repo" --argjson now "$(prs_now)" '.running = {repo: $r, pr: null, at: $now, check: true}'
  # One that does not merge onto the base (a conflict GitHub has not seen yet, or it moved) is left for this pass.
  while [ "$n" -gt 0 ] && [ "$(prscheck_tree "$dir" "$base" "$(jq -c '.[0:1]' <<<"$rows")" 1)" = 0 ]; do
    prs_skip "$(jq -c '.[0]' <<<"$rows")" "does not merge onto $base here (conflict, or the branch moved)"
    rows="$(jq -c '.[1:]' <<<"$rows")"; n=$((n - 1))
  done
  [ "$n" -gt 0 ] || { prs_put '.running = null'; return 0; }
  k="$n"
  while [ "$k" -gt 0 ]; do
    got="$(prscheck_tree "$dir" "$base" "$rows" "$k")"
    [ "$got" -gt 0 ] || break
    k="$got"
    if prscheck_exec "$dir" "$cfg"; then passed="$k"; break; fi
    [ "$k" -gt 1 ] || break
    k=$((k / 2))
  done
  prs_put '.running = null'
  if [ "$passed" -eq 0 ]; then
    row="$(jq -c '.[0]' <<<"$rows")"
    if [ "${got:-0}" -eq 0 ]; then prs_skip "$row" "could not merge it onto $base here (moved or conflict)"; return 0; fi
    # One pull request is left and fails: is it the base that fails?
    prscheck_tree "$dir" "$base" "[]" 0 >/dev/null
    if ! prscheck_exec "$dir" "$cfg"; then
      echo "  check $repo: $base itself fails the check: $(prscheck_why "$dir")"
      # A red base: the pull request that makes it green again is the one to merge, wherever it is in the queue.
      i=1
      while [ "$i" -lt "$n" ]; do
        row="$(jq -c ".[$i]" <<<"$rows")"
        if [ "$(prscheck_tree "$dir" "$base" "[$row]" 1)" = 1 ] && prscheck_exec "$dir" "$cfg"; then
          rows="[$row]"; passed=1; echo "  check $repo: #$(jq -r .pr <<<"$row") makes $base pass again"; break
        fi
        i=$((i + 1))
      done
      if [ "$passed" -eq 0 ]; then
        prs_skip "$(jq -c '.[0]' <<<"$rows")" "$base itself fails the check and no waiting pull request fixes it; no pull request is blamed"
        return 0
      fi
    else
    prscheck_tree "$dir" "$base" "$rows" 1 >/dev/null; prscheck_exec "$dir" "$cfg" || true   # its own log, for the reason
    prscheck_status "$repo" "$(jq -r .headOid <<<"$row")" failure "Local check failed: $(prscheck_why "$dir")"
    prs_event check "$row" failed "$(prscheck_why "$dir")"; return 0
    fi
  fi
  # Merge what passed, in the order it was checked, while the base is still where it was checked.
  i=0
  while [ "$i" -lt "$passed" ]; do
    row="$(jq -c ".[$i]" <<<"$rows")"; oid="$(jq -r .headOid <<<"$row")"
    now_sha="$(prs_git ls-remote "$(prs_remote_url "$repo")" "refs/heads/$base" </dev/null 2>/dev/null | cut -f1)"
    if [ "$i" -eq 0 ] && [ "$now_sha" != "$base_sha" ]; then
      prs_skip "$row" "$base moved during the check; the next pass checks again"; return 0
    fi
    prscheck_status "$repo" "$oid" success "Checked on $base with $((passed - 1)) others"
    prs_event check "$row" passed "checked with $((passed - 1)) others on ${base_sha:0:7}"
    m="$(prs_merge_method "$row")"; [ -n "$m" ] || { prs_skip "$row" "the repo allows neither merge commits nor squash"; return 0; }
    if why="$(gh pr merge "$(jq -r .pr <<<"$row")" --repo "$repo" "--$m" --match-head-commit "$oid" </dev/null 2>&1)"; then
      prs_event merge "$row" merged "merged into $base after the local check ($m)"
    else prs_event merge "$row" failed "gh pr merge: $(printf '%s' "$why" | head -1 | cut -c1-160)"; return 0; fi
    i=$((i + 1))
  done
}

prscheck_run() {  # <dry> <report json>: every repo with a local check and waiting pull requests
  local repo
  jq -e '.settings.localCheck | length > 0' <<<"$2" >/dev/null 2>&1 || return 0
  if [ -z "$1" ] && ! jq -e '.settings.autoMerge' <<<"$2" >/dev/null; then return 0; fi
  for repo in $(jq -r '[.prs[] | select(.state == "queued") | .repo] | unique | .[]' <<<"$2"); do
    prscheck_repo "$1" "$repo" "$2"
  done
}
