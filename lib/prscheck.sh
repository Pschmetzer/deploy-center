# shellcheck shell=bash
# lib/prscheck.sh — the local check of `deploys prs`: for repos that run no CI (GitHub Actions off to save money),
# this Mac checks each pull request before it is merged, so no unchecked pull request reaches the base.
#
#   deploys prs check <owner/name> "<command>" [--install "<command>"] [--batch <1-200>]   turn it on for a repo
#   deploys prs check <owner/name> off                                                    turn it off
#   deploys prs check auto [--yes]           every repo with open pull requests, its check read from package.json
#
# Settings in prs.json: "localCheck": {"owner/name": {"run": "...", "install": "...", "batch": 50, "batchSet": true}}.
# A pass (part of `deploys prs run --yes`, so it runs every 5 minutes with the schedule) takes the waiting pull
# requests of such a repo per base (each base on its own: a red feature branch holds only the pull requests stacked on
# it), oldest first, up to `batch` (50, at most 200). In a clone kept in the config folder (its node_modules and build
# caches stay, so a check is incremental) it merges them one after another onto the newest base and runs `run` once
# (`install` first, only when a lockfile changed): one build for the group. Green: each gets the commit status
# deploy-center/verify = success and is merged, in that order. Red: the group is bisected to the first pull request
# that turns it red (about log2(n) more builds); those before it are merged, that one gets failure and stays open (a
# new push is a new try). When the base alone already fails, no pull request is blamed: waiting ones not tried yet,
# Deploy Center's fix and the newest first, are tried alone as fixes in this and the next passes. The statuses API is free, and a ruleset on the base that requires
# deploy-center/verify keeps anyone (a session, a person) from merging around the check.
# The load brake holds a run when memory or swap is tight. Nothing here deploys.

PRSCHECK_CONTEXT="deploy-center/verify"
PRSCHECK_DIR="${CONFIG_DIR:-$HOME/.config/deploys}/prscheck"

prscheck_set() {  # prscheck_set <owner/name> <command|off> [--install <cmd>] [--batch <1-200>]
  local repo="${1:-}" run="${2:-}" install="" batch=""
  # auto changes many repos (a local check each, a ruleset on GitHub): only with --yes; without it, what it would do.
  if [ "$repo" = auto ]; then
    if [ "${2:-}" = --yes ]; then require_write "prs check auto --yes"; prscheck_auto
    else
      [ -z "${2:-}" ] || [ "${2:-}" = --dry-run ] || die_usage "deploys prs check auto [--dry-run|--yes]"
      prscheck_auto 1
      echo "Nothing was changed. deploys prs check auto --yes sets these checks and adds the rule on GitHub."
    fi
    return
  fi
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [ -n "$run" ] \
    || die_usage "deploys prs check <owner/name> \"<command>\" [--install \"<command>\"] [--batch <1-200>] | <owner/name> off"
  shift 2
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --install) [ $# -ge 2 ] || die_usage "deploys prs check <owner/name> \"<command>\" --install \"<command>\""; install="$2"; shift ;;
      --batch) [ $# -ge 2 ] || die_usage "--batch takes 1 to 200"; [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] && [ "$2" -le 200 ] || die_usage "--batch takes 1 to 200 (default $PRSCHECK_BATCH)"; batch="$2"; shift ;;
      *) die_usage "deploys prs check <owner/name> \"<command>\" [--install \"<command>\"] [--batch <1-200>]" ;;
    esac
    shift
  done
  if [ "$run" = off ]; then
    require_write "prs check off"   # removes the rule on GitHub
    { cat "$PRS_FILE" 2>/dev/null || echo '{}'; } | jq --arg r "$repo" '.localCheck = ((.localCheck // {}) | with_entries(select(.key | ascii_downcase != ($r | ascii_downcase))))' | prs_save
    echo "$repo: no local check any more."
    prscheck_ruleset_off "$repo"; return
  fi
  { cat "$PRS_FILE" 2>/dev/null || echo '{}'; } \
    | jq --arg r "$repo" --arg run "$run" --arg i "$install" --arg b "$batch" \
      '.localCheck = ((.localCheck // {}) + {($r): ({run: $run, install: $i} + (if $b == "" then {} else {batch: ($b | tonumber), batchSet: true} end))})' | prs_save
  echo "$repo: each pull request is checked on this Mac (\"$run\"), up to ${batch:-$PRSCHECK_BATCH} together, then merged."
  echo "  Needs: deploys prs set autoMerge on, deploys prs schedule on. To stop merges around the check, require the"
  echo "  status $PRSCHECK_CONTEXT on the base (GitHub > Settings > Rules)."
}

# The status on a commit: success, failure or pending, with a short text (at most 140 characters on GitHub).
prscheck_status() {  # <repo> <sha> <state> <text>
  [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_PRSCHECK_STATUS_LOG:-}" ] && { echo "$2 $3" >> "$DEPLOYS_PRSCHECK_STATUS_LOG"; return 0; }
  gh api -X POST "repos/$1/statuses/$2" -f state="$3" -f context="$PRSCHECK_CONTEXT" -f description="$(printf '%s' "$4" | cut -c1-140)" \
    </dev/null >/dev/null 2>&1 || prscheck_status_down "$1"
}
# A status GitHub does not take (a token without the right) would block every merge behind a rule on it, silently.
prscheck_status_down() {  # <repo>
  local now; now="$(prs_now)"
  echo "  check $1: could not set the status $PRSCHECK_CONTEXT on GitHub (may the gh token write statuses? gh auth refresh -s repo)"
  if ! jq -e --argjson now "$now" '(.statusDownNotified // 0) > $now - 21600' <<<"$PRS_RUN_STATE" >/dev/null 2>&1; then
    prs_put --argjson now "$now" '.statusDownNotified = $now'
    af_notify "PR check: GitHub did not take the status for $1; merges may stay blocked. / PR-Prüfung: GitHub nahm den Status für $1 nicht an; Merges bleiben evtl. gesperrt." >/dev/null
  fi
}

# The scan's clone of a repo when it can lend its objects: a full (not partial, not shallow) clone. Prints the folder.
prscheck_share_src() {  # <repo>
  local d; d="${SCAN_DIR:-${CONFIG_DIR:-$HOME/.config/deploys}/scan}/repos/$(sc_slug "$1")"
  [ -d "$d/.git/objects" ] && [ ! -f "$d/.git/shallow" ] || return 1
  [ -z "$(git -C "$d" config --get remote.origin.promisor 2>/dev/null)" ] && [ -z "$(git -C "$d" config --get remote.origin.partialclonefilter 2>/dev/null)" ] || return 1
  printf '%s\n' "$d"
}
# Whether every folder a clone borrows objects from is still there.
prscheck_alt_ok() {  # <dir>
  local a="$1/.git/objects/info/alternates" l
  [ -f "$a" ] || return 0
  while IFS= read -r l; do [ -z "$l" ] || [ -d "$l" ] || return 1; done < "$a"
  return 0
}

# The kept clone of a repo, on the newest base: prints its folder, or nothing when it could not be made.
prscheck_clone() {  # <repo> <base>
  local dir src ref=(); dir="$PRSCHECK_DIR/$(sc_slug "$1")"; mkdir -p "$PRSCHECK_DIR"
  # A clone whose borrowed objects are gone (the scan's clone was deleted) cannot be repaired: clone it again.
  if [ -d "$dir/.git" ] && ! prscheck_alt_ok "$dir"; then rm -rf "$dir"; fi
  if [ ! -d "$dir/.git" ]; then
    rm -rf "$dir" "$dir.lock"
    # The scan keeps a full clone of the same repo: borrow its objects (git alternates), so history is stored once.
    src="$(prscheck_share_src "$1")" && ref=(--reference-if-able "$src")
    prs_git clone -q --no-tags ${ref[@]+"${ref[@]}"} "$(prs_remote_url "$1")" "$dir" </dev/null >/dev/null 2>&1 || { rm -rf "$dir"; return 1; }
  fi
  if ! prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$2:refs/remotes/origin/$2" </dev/null >/dev/null 2>&1; then
    # A clone that lost objects (the borrowed ones were collected) is made again, with objects of its own.
    git -C "$dir" fsck --connectivity-only >/dev/null 2>&1 && return 1
    rm -rf "$dir" "$dir.lock"
    prs_git clone -q --no-tags "$(prs_remote_url "$1")" "$dir" </dev/null >/dev/null 2>&1 || { rm -rf "$dir"; return 1; }
    prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$2:refs/remotes/origin/$2" </dev/null >/dev/null 2>&1 || return 1
  fi
  prs_union_attrs "$dir/.git"
  echo "$dir"
}

# Puts the clone on the base with the first <k> pull requests merged in. Prints how many merged without a conflict.
prscheck_tree() {  # <dir> <base> <rows json array> <k>
  local dir="$1" base="$2" rows="$3" k="$4" i=0 head oid
  git -C "$dir" merge --abort >/dev/null 2>&1 || true
  prs_git -C "$dir" checkout -q -f --detach "refs/remotes/origin/$base" </dev/null >/dev/null 2>&1 || { echo 0; return; }
  git -C "$dir" clean -qfd >/dev/null 2>&1 || true   # untracked files go, ignored ones (node_modules, caches) stay
  while [ "$i" -lt "$k" ]; do
    head="$(jq -r ".[$i].head" <<<"$rows")"; oid="$(jq -r ".[$i].headOid" <<<"$rows")"
    # A bisection builds the same group again: a head fetched already at the read commit is not fetched again.
    if [ "$(git -C "$dir" rev-parse -q --verify "refs/prscheck/$i" 2>/dev/null)" != "$oid" ]; then
      prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$head:refs/prscheck/$i" </dev/null >/dev/null 2>&1 || break
      [ "$(git -C "$dir" rev-parse "refs/prscheck/$i" 2>/dev/null)" = "$oid" ] || break   # moved since GitHub was read
    fi
    prs_git -c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com" -C "$dir" \
      merge -q --no-ff --no-edit "refs/prscheck/$i" </dev/null >/dev/null 2>&1 || { git -C "$dir" merge --abort >/dev/null 2>&1; break; }
    i=$((i + 1))
  done
  echo "$i"
}

# Of what an install depends on: the lockfiles, and what each package.json (workspaces too) asks for - a repo without
# a lockfile would otherwise keep its old node_modules.
prscheck_lockhash() {  # <dir>
  (cd "$1" && { cat package-lock.json pnpm-lock.yaml yarn.lock bun.lock */package-lock.json */pnpm-lock.yaml */yarn.lock 2>/dev/null
    for f in package.json */package.json */*/package.json; do
      case "$f" in node_modules/*|*/node_modules/*) continue ;; esac
      if [ -f "$f" ]; then jq -cS '{dependencies, devDependencies, peerDependencies, optionalDependencies, overrides, resolutions, workspaces, pnpm}' "$f" 2>/dev/null; fi
    done; } | shasum | cut -c1-12)
}

# Runs the check in the clone; 0 when it passed. The output is kept in <dir>.log.
prscheck_exec() {  # <dir> <cfg json>
  local dir="$1" run install lock_now lock_was
  run="$(jq -r .run <<<"$2")"; install="$(jq -r '.install // ""' <<<"$2")"
  lock_now="$(prscheck_lockhash "$dir")"
  lock_was="$(cat "$dir.lock" 2>/dev/null)"
  {
    echo "== $(date '+%F %T') $(git -C "$dir" log -1 --format=%h)"
    if [ -n "$install" ] && { [ "$lock_now" != "$lock_was" ] || { [ -f "$dir/package.json" ] && [ ! -d "$dir/node_modules" ]; }; }; then
      rm -f "$dir.lock"   # a failed install leaves a half-written node_modules: installed again next time
      prscheck_timed "$dir" "$install" || { echo "== install failed"; return 1; }
      echo "$lock_now" > "$dir.lock"
    fi
    prscheck_timed "$dir" "$run"
  } > "$dir.log" 2>&1
}
# The code under check is a pull request's: it gets the environment Claude gets (sc_secret_env_names in deploys), so no
# token or API key of this shell, plus the variables that only say where a toolchain is.
build_secret_env() {  # your secrets, without the variables of a toolchain; Claude's own login stays (dispatch needs it)
  declare -F sc_secret_env_names >/dev/null || return 0
  sc_secret_env_names | grep -vE '^(CI|NVM_DIR|PNPM_HOME|BUN_INSTALL|VOLTA_HOME|JAVA_HOME|ANDROID_HOME|ANDROID_SDK_ROOT|DEVELOPER_DIR|GOPATH|CARGO_HOME|RUSTUP_HOME)$' || true
}
prscheck_secret_env() {
  declare -F sc_secret_env_names >/dev/null || return 0
  build_secret_env
  env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | grep -E '^(ANTHROPIC_|CLAUDE_CODE_OAUTH)' || true
}
# A check that hangs (a test waiting on a server, a watcher) ends after PRSCHECK_TIMEOUT seconds (1200), with every
# process it started: it runs in its own process group, and the whole group gets TERM, then KILL. Exit 124 then.
prscheck_timed() {  # <dir> <command>
  local cleanenv=() v
  while IFS= read -r v; do [ -z "$v" ] || cleanenv+=(-u "$v"); done < <(prscheck_secret_env)
  (cd "$1" && env ${cleanenv[@]+"${cleanenv[@]}"} perl -e '
    my ($s, $c) = @ARGV; my $pid = fork() // exit 127;
    if (!$pid) { setpgrp(0, 0); exec "/bin/bash", "-c", $c or exit 127; }
    local $SIG{ALRM} = sub { kill "TERM", -$pid; for (1 .. 50) { waitpid($pid, 1); last unless kill 0, -$pid; select(undef, undef, undef, 0.1) } kill "KILL", -$pid; print "\n== timed out after ${s}s\n"; exit 124; };
    $SIG{INT} = $SIG{TERM} = sub { kill "TERM", -$pid; for (1 .. 20) { waitpid($pid, 1); last unless kill 0, -$pid; select(undef, undef, undef, 0.1) } kill "KILL", -$pid; exit 130; };
    alarm $s; waitpid($pid, 0); my $st = $?; alarm 0;
    if (kill 0, -$pid) { kill "TERM", -$pid; sleep 1; kill "KILL", -$pid; }   # a dev server the check left behind
    exit($st & 127 ? 128 + ($st & 127) : $st >> 8);' "${PRSCHECK_TIMEOUT:-1200}" "$2") </dev/null
}
# A line of a build log leaves this Mac (commit status, commit message, Claude's prompt): masked first. Without
# af_mask (deploys defines it) nothing is changed; when masking fails, nothing goes out.
prscheck_mask() { if declare -F af_mask >/dev/null 2>&1; then af_mask 2>/dev/null; else cat; fi; }
prscheck_why() {  # the error line of the last run, short: the last FAIL or Error line, else the first that says so
  local skip='(^|[^0-9])0 (errors?|failed|failures)|warn' l
  l="$(grep -E '(^|[^A-Za-z_])(FAIL(ED)?|Error:|ERR!|✗)|timed out after' "$1.log" 2>/dev/null | grep -viE "$skip" | tail -1)"
  [ -n "$l" ] || l="$(grep -iE 'error|failed|✗' "$1.log" 2>/dev/null | grep -viE "$skip" | head -1)"
  printf '%s' "$l" | prscheck_mask | sed -E 's/^[[:space:]]+//' | cut -c1-120
}

# A run takes up to this many pull requests: one build for a large group, bisected only when it fails. Entries
# written before there was a default kept batch 5 without batchSet: they get the default too.
PRSCHECK_BATCH=50
PRSCHECK_MERGE_RETRY="${DEPLOYS_PRSCHECK_MERGE_RETRY:-21600}"
prscheck_batch() {  # <cfg json>
  jq -r --argjson d "$PRSCHECK_BATCH" 'if .batchSet == true then (.batch // $d) elif ((.batch // 5) == 5) then $d else .batch end' <<<"$1"
}

prscheck_cfgid() {  # <cfg json>: what the check runs; a red base found with another command is not red for this one
  jq -c '[.run, (.install // "")]' <<<"$1" | shasum | cut -c1-12   # a JSON array: no two settings run together
}

prscheck_repo() {  # <dry> <repo> <report json>: each base on its own, the base of the oldest pull request first
  local dry="$1" repo="$2" report="$3" all b
  # Oldest first, no forks, no branch a session works on.
  all="$(jq -c --arg r "$repo" '[.prs[] | select(.state == "queued" and .repo == $r and (.cross | not))] | sort_by(.pr)' <<<"$report")"
  if [ -n "${PRS_BUSY:-}" ]; then
    all="$(jq -c --arg busy "$PRS_BUSY" '($busy | split("\n")) as $b | [.[] | select(("\(.repo | ascii_downcase)\t\(.head)") as $k | $b | index($k) | not)]' <<<"$all")"
  fi
  # One GitHub refused to merge (a review is required, a rule, a merge queue) is not built again and again: it waits
  # for a new push, or PRSCHECK_MERGE_RETRY seconds.
  local held row
  held="$(jq -c --argjson r "$(jq -c '.refused // {}' <<<"$PRS_RUN_STATE")" --argjson now "$(prs_now)" --argjson after "$PRSCHECK_MERGE_RETRY" '
    [.[] | . as $p | $r[$p.key] as $x | select($x != null and $x.n >= 2 and ($now - $x.at) < $after)
     | $p + {whyHeld: $x.why, retryMin: ((($x.at + $after - $now) / 60) | ceil)}]' <<<"$all")"
  while IFS= read -r row; do
    [ -z "$row" ] || prs_skip "$row" "not merged: $(jq -r .whyHeld <<<"$row") (tried again after a new push or in $(jq -r .retryMin <<<"$row") min)"
  done < <(jq -c '.[]' <<<"$held")
  all="$(jq -c --argjson h "$(jq -c '[.[].key]' <<<"$held")" '[.[] | select(.key as $k | $h | index($k) | not)]' <<<"$all")"
  # A red base (a feature branch a stacked pull request points at) holds only its own pull requests, not the repo.
  for b in $(jq -r 'reduce .[].base as $b ([]; if index($b) then . else . + [$b] end) | .[]' <<<"$all"); do
    prscheck_group "$dry" "$repo" "$b" "$(jq -c --arg b "$b" '[.[] | select(.base == $b)]' <<<"$all")"
  done
}

prscheck_group() {  # <dry> <repo> <base> <its waiting pull requests, oldest first>
  local dry="$1" repo="$2" base="$3" all="$4" cfg batch rows n dir base_sha tip passed c row
  cfg="$(prs_conf | jq -c --arg r "$repo" '[(.localCheck // {}) | to_entries[] | select(.key | ascii_downcase == ($r | ascii_downcase)) | .value][0]')"; batch="$(prscheck_batch "$cfg")"
  tip="$(prs_git ls-remote "$(prs_remote_url "$repo")" "refs/heads/$base" </dev/null 2>/dev/null | cut -f1)"
  # The base itself failed at this commit: no group is built again; waiting pull requests not tried yet, each alone,
  # may fix it (a new one too, wherever it is in the queue).
  if [ -n "$tip" ] && jq -e --arg k "$repo@$base" --arg t "$tip" --arg c "$(prscheck_cfgid "$cfg")" \
       '((.redBase // {})[$k] // {}) | .sha == $t and .red == true and .cfg == $c' <<<"$PRS_RUN_STATE" >/dev/null; then
    prscheck_redbase "$dry" "$repo" "$base" "$tip" "$all" "$cfg" ""; return 0
  fi
  # Red at this commit on this base: left until either moves (a new base may make it pass, or fix it by itself).
  # One whose fix is still owed (Claude did not answer) is checked again once Claude answers, though nothing moved.
  local owed up=false; owed="$(jq -c '.fixOwed // {}' <<<"$PRS_RUN_STATE")"
  if jq -e --argjson o "$owed" 'any(.[]; $o[.key])' <<<"$all" >/dev/null && ! prs_claude_down; then up=true; fi
  rows="$(jq -c --argjson red "$(jq -c '.redOn // {}' <<<"$PRS_RUN_STATE")" --argjson o "$owed" --argjson up "$up" --arg tip "$tip" --argjson n "$batch" \
    '[.[] | select(($red[.key] // "") != $tip or ($up and ($o[.key] // false)))] | .[0:$n]' <<<"$all")"; n="$(jq length <<<"$rows")"
  [ "$n" -gt 0 ] || return 0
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
  prscheck_bisect "$dir" "$base" "$rows" "$n" "$cfg"
  prs_put '.running = null'
  passed="$PRSCHECK_PASSED"; c="$PRSCHECK_CULPRIT"
  if [ "$PRSCHECK_GOT" -eq 0 ]; then prs_skip "$(jq -c '.[0]' <<<"$rows")" "could not merge it onto $base here (moved or conflict)"; return 0; fi
  # The first fails alone: is it the base that fails? Not asked again for a base that passed at this commit.
  local green; green="$base_sha $(prscheck_cfgid "$cfg")"
  if [ "$c" -eq 0 ] && ! jq -e --arg k "$repo@$base" --arg v "$green" '(.greenBase // {})[$k] == $v' <<<"$PRS_RUN_STATE" >/dev/null; then
    cp "$dir.log" "$dir.faillog" 2>/dev/null
    prscheck_tree "$dir" "$base" "[]" 0 >/dev/null
    # Run twice before the base is called red: a registry that is down or a timeout would hold every pull request.
    if ! prscheck_exec "$dir" "$cfg" && ! prscheck_exec "$dir" "$cfg"; then
      echo "  check $repo: $base itself fails the check: $(prscheck_why "$dir")"
      prs_put --arg k "$repo@$base" --arg b "$base_sha" --arg p "$(jq -r '.[0].key' <<<"$rows")" --arg c "$(prscheck_cfgid "$cfg")" \
        '.redBase = ((.redBase // {}) + {($k): {sha: $b, cfg: $c, tried: [$p], red: true}}) | .redBase |= (to_entries | .[-200:] | from_entries)'
      prscheck_redbase "" "$repo" "$base" "$base_sha" "$all" "$cfg" "$dir"
      return 0
    fi
    prs_put --arg k "$repo@$base" --arg v "$green" '.greenBase = ((.greenBase // {}) + {($k): $v}) | .greenBase |= (to_entries | .[-200:] | from_entries)'
    mv -f "$dir.faillog" "$dir.log" 2>/dev/null
  fi
  # A red result is confirmed once before a pull request is blamed: a flaky test would else mark it failed and start a
  # fix for nothing.
  if [ "$c" -ge 0 ] && [ "$(prscheck_tree "$dir" "$base" "$rows" "$((c + 1))")" = "$((c + 1))" ]; then
    cp "$dir.log" "$dir.faillog" 2>/dev/null
    if prscheck_exec "$dir" "$cfg"; then
      echo "  check $repo: #$(jq -r ".[$c].pr" <<<"$rows") passed on a second run (a flaky check)"
      passed=$((c + 1)); c=-1; rm -f "$dir.faillog"
    else mv -f "$dir.faillog" "$dir.log" 2>/dev/null; fi
  fi
  local fixable=1
  [ "$passed" -eq 0 ] || prscheck_merge "$repo" "$base" "$base_sha" "$(jq -c --argjson n "$passed" '.[0:$n]' <<<"$rows")" || fixable=""
  [ "$c" -lt 0 ] && return 0
  # The pull request that turned the group red: on the base with those before it (now merged) it fails. Its fix is
  # made on the base as it is now, with those merged in; when they did not all merge, or the base cannot be read
  # again, the fix waits for the next pass rather than start from a base that passes with it.
  row="$(jq -c ".[$c]" <<<"$rows")"
  if [ "$passed" -gt 0 ] && [ -n "$fixable" ]; then
    prs_git -C "$dir" fetch -q --no-tags origin "+refs/heads/$base:refs/remotes/origin/$base" </dev/null >/dev/null 2>&1 || fixable=""
  fi
  # Without an answer from `claude agents` a session may be on the branch: no fix is pushed, and the pull request is
  # not marked red either, so the next pass checks it again and fixes it then.
  if [ -n "$fixable" ] && grep -qxF '?' <<<"${PRS_BUSY:-}"; then prs_skip "$row" "failed the check; claude agents gave no answer, so its fix waits"; return 0; fi
  prscheck_status "$repo" "$(jq -r .headOid <<<"$row")" failure "Local check failed: $(prscheck_why "$dir")"
  prs_event check "$row" failed "$(prscheck_why "$dir")"
  prs_put --arg k "$(jq -r .key <<<"$row")" --arg b "$base_sha" '.redOn = ((.redOn // {}) + {($k): $b}) | .redOn |= (to_entries | .[-500:] | from_entries)'
  if [ -n "$fixable" ]; then prscheck_red "$repo" "$row" "$dir" "$cfg" "$c"
  else prs_skip "$row" "failed the check; its fix waits for the next pass (those before it did not all merge)"; fi
}

# One build for the whole group; when it fails, a bisection finds the first pull request that turns it red, in about
# log2(n) more builds (50: 6), not one per pull request. Sets PRSCHECK_GOT (merged cleanly), PRSCHECK_PASSED (the first
# that pass together) and PRSCHECK_CULPRIT (the index of the one after them that fails, -1 for none). The failing run's
# output is left in <dir>.log.
prscheck_bisect() {  # <dir> <base> <rows json array> <n> <cfg>
  local dir="$1" base="$2" rows="$3" n="$4" cfg="$5" lo=0 hi m got
  PRSCHECK_GOT=0; PRSCHECK_PASSED=0; PRSCHECK_CULPRIT=-1
  got="$(prscheck_tree "$dir" "$base" "$rows" "$n")"; PRSCHECK_GOT="$got"
  [ "$got" -gt 0 ] || return 0
  if prscheck_exec "$dir" "$cfg"; then PRSCHECK_PASSED="$got"; return 0; fi
  hi="$got"; cp "$dir.log" "$dir.faillog" 2>/dev/null
  # lo: passes (0 is the base, taken as green until the end), hi: fails.
  while [ $((hi - lo)) -gt 1 ]; do
    m=$(((lo + hi) / 2))
    [ "$(prscheck_tree "$dir" "$base" "$rows" "$m")" = "$m" ] || { lo=-1; break; }   # a branch moved meanwhile
    if prscheck_exec "$dir" "$cfg"; then lo="$m"; else hi="$m"; cp "$dir.log" "$dir.faillog" 2>/dev/null; fi
  done
  mv -f "$dir.faillog" "$dir.log" 2>/dev/null
  if [ "$lo" -lt 0 ]; then return 0; fi
  PRSCHECK_PASSED="$lo"; PRSCHECK_CULPRIT="$lo"
}

# Merge what passed, in the order it was checked, while the base is still where it was checked. 1 when it stopped.
prscheck_merge() {  # <repo> <base> <base sha> <rows json array>
  local repo="$1" base="$2" base_sha="$3" rows="$4" passed i=0 row oid now_sha m why
  passed="$(jq length <<<"$rows")"
  while [ "$i" -lt "$passed" ]; do
    row="$(jq -c ".[$i]" <<<"$rows")"; oid="$(jq -r .headOid <<<"$row")"
    ! prs_base_gone "$row" || return 1
    now_sha="$(prs_git ls-remote "$(prs_remote_url "$repo")" "refs/heads/$base" </dev/null 2>/dev/null | cut -f1)"
    # No answer is no proof that the base is still where it was checked (after a merge base_sha can be empty as well).
    if [ -z "$now_sha" ]; then prs_skip "$row" "GitHub did not say where $base is; the next pass checks again"; return 1; fi
    if [ "$now_sha" != "$base_sha" ]; then
      prs_skip "$row" "$base moved during the check; the next pass checks again"; return 1
    fi
    prscheck_status "$repo" "$oid" success "Checked on $base $( [ "$passed" -gt 1 ] && echo "with $((passed - 1)) other$( [ "$passed" = 2 ] || echo s)" || echo alone)"
    prs_event check "$row" passed "checked $( [ "$passed" -gt 1 ] && echo "with $((passed - 1)) other$( [ "$passed" = 2 ] || echo s)" || echo alone) on ${base_sha:0:7}"
    m="$(prs_merge_method "$row")"; [ -n "$m" ] || { prs_skip "$row" "the repo allows neither merge commits nor squash"; return 1; }
    if why="$(prs_gh_merge "$row" "$repo")"; then m="$why"
      prs_event merge "$row" merged "merged into $base after the local check ($m)"
      # The tip our own merge made: a merge by someone else after it must not count as checked.
      base_sha="$(prs_git ls-remote "$(prs_remote_url "$repo")" "refs/heads/$base" </dev/null 2>/dev/null | cut -f1)"
    else prscheck_refused "$repo" "$base" "$row" "$why"; return 1; fi
    i=$((i + 1))
  done
}

# A merge GitHub refused. A base that moved in that second, or a branch that has to be up to date first, is not a
# refusal: the next pass checks it again (after updating the branch). Another required check that still runs holds it
# for 15 minutes only. A rule that stays (a review, a merge queue)
# holds it at once; anything else gets one more try, then holds it too.
prscheck_refused() {  # <repo> <base> <row json> <what gh said>
  local why n=1; why="gh pr merge: $(printf '%s' "$4" | head -1 | cut -c1-160)"
  case "$4" in
    *"Base branch was modified"*) prs_skip "$3" "$2 moved while merging; the next pass checks again"; return 0 ;;
    "network: "*) prs_skip "$3" "$(prs_later "$4")"; return 0 ;;
    *"not up to date"*|*"out of date"*|*"out-of-date"*)
      if gh api -X PUT "repos/$1/pulls/$(jq -r .pr <<<"$3")/update-branch" -f expected_head_sha="$(jq -r .headOid <<<"$3")" </dev/null >/dev/null 2>&1; then
        prs_event update "$3" pushed "$2 had to be in the branch first; GitHub merged it in, checked again in the next pass"; return 0
      fi ;;
  esac
  local at; at="$(prs_now)"
  case "$4" in
    *"is expected"*|*"are expected"*|*"is pending"*|*"is in progress"*) n=2; at=$((at - PRSCHECK_MERGE_RETRY + 900)) ;;
    *) case "$4" in *[Rr]eview*|*[Rr]ule*|*[Pp]rotected*|*"merge queue"*|*"ot allowed"*|*[Pp]ermission*) n=2 ;; esac ;;
  esac
  prs_put --arg k "$(jq -r .key <<<"$3")" --arg w "$why" --argjson n "$n" --argjson now "$at" \
    '.refused = ((.refused // {}) + {($k): {n: (((.refused // {})[$k].n // 0) + $n), at: $now, why: $w}}) | .refused |= (to_entries | .[-500:] | from_entries)'
  prs_event merge "$3" failed "$why"
}

# A red base: the pull request that makes it green again is the one to merge, wherever it is in the queue. Deploy
# Center's own fix first, then the newest (a fix is usually opened after the base broke); each head is tried alone once
# per base commit and check, PRSCHECK_BASE_TRIES (3) per pass, so seventy waiting ones do not cost seventy checks every
# pass. A new push to a tried pull request is a new head and is tried again.
prscheck_redbase() {  # <dry> <repo> <base> <base sha> <its waiting pull requests> <cfg> <dir with the base's log, or "">
  local dry="$1" repo="$2" base="$3" sha="$4" all="$5" cfg="$6" dir="$7" key="$2@$3" tried cand left="${PRSCHECK_BASE_TRIES:-3}" row i=0 n cid
  cid="$(prscheck_cfgid "$cfg")"
  tried="$(jq -c --arg k "$key" --arg s "$sha" --arg c "$cid" '((.redBase // {})[$k] // {}) | if .sha == $s and .cfg == $c then (.tried // []) else [] end' <<<"$PRS_RUN_STATE")"
  cand="$(jq -c --argjson t "$tried" '[.[] | select(.key as $k | $t | index($k) | not)]
    | sort_by([(if (.head | startswith("deploy-center/fix-")) then 0 else 1 end), -.pr])' <<<"$all")"
  n="$(jq length <<<"$cand")"
  if [ -n "$dry" ]; then
    if [ "$n" -gt 0 ]; then echo "  would try $repo: $(jq -r --argjson n "$left" '[.[0:$n][] | "#\(.pr)"] | join(", ")' <<<"$cand") alone on $base, which fails the check"
    else echo "  $repo: $base fails the check at ${sha:0:7}; its pull requests wait for a fix"; fi
    return 0
  fi
  if [ "$n" -gt 0 ] && [ -z "$dir" ]; then
    dir="$(prscheck_redbase_dir "$repo" "$base" "$sha")" || return 0
  fi
  while [ "$i" -lt "$n" ] && [ "$left" -gt 0 ]; do
    row="$(jq -c ".[$i]" <<<"$cand")"; left=$((left - 1))
    tried="$(jq -c --arg p "$(jq -r .key <<<"$row")" '. + [$p]' <<<"$tried")"
    prs_put --arg k "$key" --arg b "$sha" --arg c "$cid" --argjson t "$tried" \
      '.redBase = ((.redBase // {}) + {($k): {sha: $b, cfg: $c, tried: $t, red: true}}) | .redBase |= (to_entries | .[-200:] | from_entries)'
    if [ "$(prscheck_tree "$dir" "$base" "[$row]" 1)" = 1 ] && prscheck_exec "$dir" "$cfg"; then
      echo "  check $repo: #$(jq -r .pr <<<"$row") makes $base pass again"
      if ! prscheck_merge "$repo" "$base" "$sha" "[$row]"; then
        # Not merged (GitHub refused, or the base moved): it stays a candidate for the next pass.
        tried="$(jq -c --arg p "$(jq -r .key <<<"$row")" '. - [$p]' <<<"$tried")"
        prs_put --arg k "$key" --argjson t "$tried" '.redBase[$k].tried = $t'
      fi
      return 0
    fi
    i=$((i + 1))
  done
  prs_skip "$(jq -c '.[0]' <<<"$all")" "$base itself fails the check and no waiting pull request fixes it yet; no pull request is blamed"
  # Claude fixes the base once per base commit (prscheck_basefix keeps count). Asked again in a later pass when it
  # could not start then (Claude signed out or at its limit), only when Claude is there now: the base's log costs a build.
  if jq -e --arg r "$repo" --arg s "$sha" '((.basefix // {})[$r] // []) | any(.sha == $s)' <<<"$PRS_RUN_STATE" >/dev/null; then return 0; fi
  if [ -z "$7" ]; then
    [ -n "$(sc_claude_bin 2>/dev/null)" ] && ! prs_claude_down || return 0
  fi
  [ -n "$dir" ] || dir="$(prscheck_redbase_dir "$repo" "$base" "$sha")" || return 0
  # Claude fixes only the default branch; a red feature branch is its author's to fix.
  local def; def="$(git -C "$dir" symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null)"; def="${def#origin/}"
  if [ -n "$def" ] && [ "$def" != "$base" ]; then
    [ -z "$7" ] || echo "  check $repo: $base is not the default branch; its pull requests wait until it passes again"
    return 0
  fi
  prscheck_tree "$dir" "$base" "[]" 0 >/dev/null
  if prscheck_exec "$dir" "$cfg"; then   # the base's own log; when it passes now, it was not the code
    echo "  check $repo: $base passes the check now; no fix is started"
    prs_put --arg k "$key" 'del(.redBase[$k])'; return 0
  fi
  prscheck_basefix "$repo" "$base" "$sha" "$dir" "$cfg"
}
prscheck_redbase_dir() {  # <repo> <base> <sha>: the clone on the base at <sha>, or nothing (held, failed, or moved)
  local brake dir; brake="$(prs_brake)"; [ -z "$brake" ] || { echo "  check $1: held, the Mac is busy ($brake)" >&2; return 1; }
  dir="$(prscheck_clone "$1" "$2")" || { echo "  check $1: could not clone or fetch" >&2; return 1; }
  [ "$(git -C "$dir" rev-parse "refs/remotes/origin/$2")" = "$3" ] || return 1   # moved: the next pass starts over
  echo "$dir"
}

prscheck_run() {  # <dry> <report json>: every repo with a local check and waiting pull requests
  local repo
  jq -e '.settings.localCheck | length > 0' <<<"$2" >/dev/null 2>&1 || return 0
  if [ -z "$1" ] && ! jq -e '.settings.autoMerge' <<<"$2" >/dev/null; then return 0; fi
  for repo in $(jq -r '[.prs[] | select(.state == "queued") | .repo] | unique | .[]' <<<"$2"); do
    [ -z "${lock:-}" ] || touch "$lock" 2>/dev/null || true  # this pass's own lock: job_lock gives up one a day old
    prscheck_repo "$1" "$repo" "$2"
  done
}

# The check of a repo, read from its files: what a person would run before merging. Prints {run, install}; run is
# "true" (with none: true) when there is nothing to run, so the pull request is merged once it merges cleanly.
# Node (package.json: typecheck, lint, test, build, in that order, those that exist; in the root or, without one, in
# up to four first-level folders), Swift (Package.swift), a Makefile with `test`, Python tests (pytest), all found.
prscheck_node() {  # <dir> <sub or ""> : two lines, the run and the install part, or nothing
  local d="$1/${2:-.}" pm=npm install run="" s cd=""
  [ -f "$d/package.json" ] || return 0
  [ -z "$2" ] || cd="cd $2 && "
  if [ -f "$d/pnpm-lock.yaml" ]; then pm=pnpm; install="pnpm install --frozen-lockfile"
  elif [ -f "$d/yarn.lock" ]; then pm=yarn; install="yarn install --frozen-lockfile"
  elif [ -f "$d/bun.lock" ] || [ -f "$d/bun.lockb" ]; then pm=bun; install="bun install --frozen-lockfile"
  elif [ -f "$d/package-lock.json" ]; then install="npm ci"
  else install="npm install"; fi
  for s in typecheck lint test build; do
    jq -e --arg s "$s" '.scripts[$s] | type == "string" and (test("echo .*no test"; "i") | not)' "$d/package.json" >/dev/null 2>&1 || continue
    # vitest/jest in watch mode would never end: run them once.
    case "$s" in test) run="$run${run:+ && }CI=1 $pm run test" ;; *) run="$run${run:+ && }$pm run $s" ;; esac
  done
  [ -n "$run" ] || return 0
  if [ -n "$2" ]; then printf '(%s%s)\n(%s%s)\n' "$cd" "$run" "$cd" "$install"; else printf '%s\n%s\n' "$run" "$install"; fi
}
prscheck_detect() {  # <dir>
  local d="$1" runs=() installs=() out sub n=0
  if [ -f "$d/package.json" ]; then
    out="$(prscheck_node "$d" "")"; [ -z "$out" ] || { runs+=("$(sed -n 1p <<<"$out")"); installs+=("$(sed -n 2p <<<"$out")"); }
  else
    for sub in "$d"/*/package.json; do
      [ -f "$sub" ] && [ "$n" -lt 4 ] || continue
      sub="$(basename "$(dirname "$sub")")"; case "$sub" in node_modules|docs|examples|fixtures|test|tests) continue ;; esac
      out="$(prscheck_node "$d" "$sub")"; [ -n "$out" ] || continue
      runs+=("$(sed -n 1p <<<"$out")"); installs+=("$(sed -n 2p <<<"$out")"); n=$((n + 1))
    done
  fi
  [ -f "$d/Package.swift" ] && runs+=("swift build && swift test")
  grep -qE '^test:' "$d/Makefile" 2>/dev/null && [ ! -f "$d/package.json" ] && runs+=("make test")
  if { [ -f "$d/pytest.ini" ] || [ -f "$d/pyproject.toml" ] || [ -f "$d/requirements.txt" ]; } \
     && { compgen -G "$d/tests/test_*.py" || compgen -G "$d/test_*.py" || compgen -G "$d/*/tests/test_*.py"; } >/dev/null 2>&1; then runs+=("python3 -m pytest -q -x"); fi
  if [ "${#runs[@]}" -eq 0 ]; then jq -nc '{run: "true", install: "", none: true}'; return 0; fi
  local run="" install="" x
  for x in "${runs[@]}"; do run="$run${run:+ && }$x"; done
  for x in ${installs[@]+"${installs[@]}"}; do install="$install${install:+ && }$x"; done
  # A newer Node than the repo names (engines) is fine for a check; npm must not refuse to install for it.
  jq -nc --arg r "export npm_config_engine_strict=false; $run" --arg i "${install:+npm_config_engine_strict=false; }$install" '{run: $r, install: $i}'
}

# deploys prs check auto [--yes]: every repo pushed to in the last 30 days (yours, and your organisations' by anyone)
# or with your open pull requests that has no local check yet gets one, read from its files. A repo whose check cannot be read is listed with the reason and left as it is.
prscheck_auto() {
  local dry="${1:-}" report repo base dir cfg
  # Your repos and your organisations' repos pushed to in the last 30 days, and any with your open pull requests.
  local since owner repos
  since="$(date -u -v-30d +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '30 days ago' +%Y-%m-%dT%H:%M:%SZ)"
  report="$(prs_report)"
  repos="$(jq -r '[.prs[] | select(.draft | not) | .repo] | unique | .[]' <<<"$report")"
  for owner in $(gh api user --jq .login </dev/null 2>/dev/null) $(gh api --paginate user/orgs --jq '.[].login' </dev/null 2>/dev/null); do
    repos="$repos
$(gh repo list "$owner" --limit 300 --no-archived --json nameWithOwner,pushedAt --jq ".[] | select(.pushedAt >= \"$since\") | .nameWithOwner" </dev/null 2>/dev/null)"
  done
  for repo in $(printf '%s\n' "$repos" | grep -E '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$' | sort -u \
      | jq -Rr --argjson have "$(prs_conf | jq -c '.localCheck | keys')" 'select(. as $r | $have | index($r) | not)'); do
    base="$(gh api "repos/$repo" --jq .default_branch </dev/null 2>/dev/null)" || { echo "  $repo: GitHub did not answer"; continue; }
    dir="$(prscheck_clone "$repo" "$base")" || { echo "  $repo: could not clone"; continue; }
    prs_git -C "$dir" checkout -q -f --detach "refs/remotes/origin/$base" </dev/null >/dev/null 2>&1
    if [ -n "$(ls "$dir/.github/workflows/"*.y*ml 2>/dev/null)" ] && [ "$(gh api "repos/$repo" --jq .private </dev/null 2>/dev/null)" = false ]; then
      echo "  $repo: public with its own CI (free there); merged when that is green"; continue
    fi
    cfg="$(prscheck_detect "$dir")"
    if jq -e '.none' <<<"$cfg" >/dev/null; then echo "  $repo: nothing to run; merged once it merges cleanly"
    else echo "  $repo: $(jq -r .run <<<"$cfg" | sed 's/^export npm_config_engine_strict=false; //')"; fi
    [ -n "$dry" ] || prscheck_set "$repo" "$(jq -r .run <<<"$cfg")" --install "$(jq -r .install <<<"$cfg")" >/dev/null
    [ -n "$dry" ] || prscheck_ruleset "$repo"
  done
}

# A fresh worktree has no installed packages, so Claude could not run the check in it. When its lockfiles are the
# clone's, the clone's node_modules are copied over as APFS clones (no extra disk); without that, nothing is copied
# and the install runs as usual.
prscheck_deps() {  # <kept clone> <worktree>
  local dir="$1" wt="$2" m rel got=""
  [ -f "$dir.lock" ] && [ "$(prscheck_lockhash "$wt")" = "$(cat "$dir.lock")" ] || return 0
  for m in "$dir/node_modules" "$dir"/*/node_modules; do
    [ -d "$m" ] || continue
    rel="${m#"$dir"/}"
    [ -d "$wt/$(dirname "$rel")" ] && [ ! -e "$wt/$rel" ] && git -C "$wt" check-ignore -q "$rel/x" || continue
    cp -cR "$m" "$wt/$rel" 2>/dev/null || { rm -rf "${wt:?}/$rel"; return 0; }
    got=1
  done
  [ -z "$got" ] || cp "$dir.lock" "$wt.lock"
}
# Claude with the check's own commands allowed too: each part of it, word for word (never a pattern). The command is
# the one set for the repo in prs.json, which this Mac runs anyway.
prscheck_claude() {  # <worktree> <prompt> <check command>
  local extra=() seg
  while IFS= read -r seg; do
    case "$seg" in ''|'cd '*|*'*'*|*'|'*|*'<'*|*'>'*|*'$'*|*'`'*) continue ;; esac
    extra+=("Bash($seg)")
  done < <(printf '%s\n' "$3" | awk '{ gsub(/&&|;/, "\n"); print }' | sed -E 's/^[[:space:](]+//; s/[[:space:])]+$//')
  local SCAN_TOOLS=(${SCAN_TOOLS[@]+"${SCAN_TOOLS[@]}"} ${extra[@]+"${extra[@]}"})
  local pm; pm="$(prs_conf | jq -r '.model // ""')"
  SCAN_MODEL="${pm:-$(claude_model checkfix "${DEPLOYS_SCAN_MODEL:-sonnet}")}" SCAN_TIMEOUT="${PRS_TIMEOUT:-1800}" sc_claude "$1" "$2"
}
# What Claude committed, checked here before it is pushed: no secret-like file or token in the files it changed, and
# the check passes. "RESULT: PASS" alone is only Claude's word. Prints why not.
prscheck_verified() {  # <worktree> <cfg json> <changed paths, one per line>
  local wt="$1" bad
  if declare -F stranded_check >/dev/null; then
    bad="$(stranded_check "$wt" "$3" | head -1)"
    [ -z "$bad" ] || { echo "$bad"; return 1; }
  fi
  [ "$(jq -r .run <<<"$2")" != true ] || return 0
  prscheck_exec "$wt" "$2" || { echo "the check still fails: $(prscheck_why "$wt")"; return 1; }
}

# A fix that could not be committed is not thrown away: its worktree is moved out of the way of the next one.
prscheck_keep() {  # <clone> <worktree> : prints where it is now
  local to; to="$2.kept-$(date +%s)"
  git -C "$1" worktree move "$2" "$to" >/dev/null 2>&1 || to="$2"
  echo "$to"
}

prscheck_owe() { prs_put --arg k "$1" '.fixOwed = ((.fixOwed // {}) + {($k): true}) | .fixOwed |= (to_entries | .[-500:] | from_entries)'; }
# No report, and Claude does not answer a probe either (signed out, or at its limit since this pass asked): the fix
# was never tried, so it does not count. A run that only timed out still answers the probe and counts.
prscheck_no_answer() { [ -z "$1" ] || return 1; PRS_CLAUDE=""; prs_claude_down; }

# A pull request the check failed: Claude on this Mac fixes it on its own branch with a new commit, so the next pass
# checks it again. Nothing is ever closed, deleted or force-pushed: the code stays. A fix that did not work is tried
# again when the base has moved (main changed, so the same error may now be fixable) and at most PRSCHECK_FIXES times
# a day per pull request, so a hopeless one does not burn the Mac or tokens all day.
PRSCHECK_FIXES="${DEPLOYS_PRSCHECK_FIXES:-3}"
prscheck_red() {  # <repo> <row json> <dir with the failed run's log> <cfg> [<its index in the checked group>]
  local repo="$1" row="$2" dir="$3" cfg="$4" idx="${5:-0}" pr head oid wt report sha base_sha day
  pr="$(jq -r .pr <<<"$row")"; head="$(jq -r .head <<<"$row")"; oid="$(jq -r .headOid <<<"$row")"
  local key; key="$(jq -r .key <<<"$row")"; prs_put --arg k "$key" 'if .fixOwed then del(.fixOwed[$k]) else . end'
  base_sha="$(git -C "$dir" rev-parse "refs/remotes/origin/$(jq -r .base <<<"$row")" 2>/dev/null)"
  day="$(jq -r --arg k "$repo#$pr" --argjson now "$(prs_now)" '[((.prfix // {})[$k] // [])[] | select(.at > $now - 86400)] | length' <<<"$PRS_RUN_STATE")"
  if [ "$day" -ge "$PRSCHECK_FIXES" ]; then prs_skip "$row" "fixed $day times today without success; tried again tomorrow"; return 0; fi
  if jq -e --arg k "$repo#$pr" --arg o "$oid" --arg b "$base_sha" '((.prfix // {})[$k] // []) | any(.head == $o and .base == $b)' <<<"$PRS_RUN_STATE" >/dev/null; then
    prs_skip "$row" "already tried at this commit on this base; tried again when either moves"; return 0
  fi
  # An attempt counts only when Claude can run now.
  if [ "$(jq -r .cross <<<"$row")" = true ]; then prs_skip "$row" "the check failed; the branch is in a fork"; return 0; fi
  if [ -z "$(sc_claude_bin 2>/dev/null)" ]; then prs_skip "$row" "the check failed and the Claude Code CLI is not installed to fix it"; return 0; fi
  if prs_claude_down; then prscheck_owe "$key"; prs_skip "$row" "$PRS_CLAUDE"; return 0; fi
  prs_put --arg k "$repo#$pr" --arg o "$oid" --arg b "$base_sha" --argjson now "$(prs_now)" \
    '.prfix = ((.prfix // {}) + {($k): ((((.prfix // {})[$k] // []) + [{at: $now, head: $o, base: $b}]) | .[-20:])})'
  wt="$dir.fix"; rm -rf "$wt"
  git -C "$dir" worktree prune >/dev/null 2>&1
  prs_git -C "$dir" worktree add -q --detach "$wt" "refs/prscheck/$idx" </dev/null >/dev/null 2>&1 || { prs_event fix "$row" failed "could not check out $head"; return 0; }
  [ "$(git -C "$wt" rev-parse HEAD)" = "$oid" ] || { git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1; return 0; }
  # The base merged in first: the fix is made against what will be merged, and the branch is up to date after it.
  if ! prs_git -c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com" -C "$wt" merge -q --no-edit "$base_sha" </dev/null >/dev/null 2>&1; then
    # Without the base the fix would be made on a tree that is not the one that failed: left for the next pass.
    git -C "$wt" merge --abort >/dev/null 2>&1; git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"
    prs_event fix "$row" failed "could not merge $(jq -r .base <<<"$row") into $head for the fix"; return 0
  fi
  prscheck_deps "$dir" "$wt"
  local before why; before="$(git -C "$wt" rev-parse HEAD)"
  report="$(prscheck_claude "$wt" "$(prscheck_prompt "$head" "$(jq -r .run <<<"$cfg")" "$(tail -60 "$dir.log" | prscheck_mask)")" "$(jq -r .run <<<"$cfg")" </dev/null 2>/dev/null)" || report=""
  if prscheck_no_answer "$report"; then
    prs_put --arg k "$repo#$pr" --arg o "$oid" --arg b "$base_sha" '.prfix[$k] |= map(select(.head != $o or .base != $b))'
    prscheck_owe "$key"
    prs_skip "$row" "$PRS_CLAUDE"
  elif printf '%s\n' "$report" | grep -qE '^RESULT: PASS[[:space:]]*$' && [ -n "$(git -C "$wt" status --porcelain)" ]; then
    if ! { prs_git -C "$wt" add -A && prs_git -c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com" -C "$wt" \
      commit -qm "fix: what the local check of Deploy Center found ($(prscheck_why "$dir" | cut -c1-60))"; } </dev/null >/dev/null 2>&1; then
      prs_event fix "$row" failed "the fix could not be committed; the fix is kept in $(prscheck_keep "$dir" "$wt")"; return 0
    fi
    sha="$(git -C "$wt" rev-parse HEAD)"
    # A normal push: if someone pushed in the meantime it is refused, and nothing of theirs is lost.
    if ! why="$(prscheck_verified "$wt" "$cfg" "$(git -c core.quotepath=off -C "$wt" diff --name-only --diff-filter=ACMR "$before" HEAD)")"; then prs_event fix "$row" failed "not pushed: $why"
    elif prs_git -C "$wt" push -q origin "HEAD:refs/heads/$head" </dev/null >/dev/null 2>&1; then prs_event fix "$row" pushed "Claude fixed it, pushed ${sha:0:7}"
    else prs_event fix "$row" failed "the push was refused (the branch moved?)"; fi
  else prs_event fix "$row" failed "Claude did not fix it: $(printf '%s\n' "$report" | grep -E '^RESULT:' | tail -1 | cut -c1-120)"; fi
  git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"; rm -f "$wt.log" "$wt.lock"
}
# A red base that no waiting pull request fixes: Claude fixes the base itself on a new branch, and Deploy Center opens
# the pull request, which the next pass tries first. Once per base commit, at most PRSCHECK_FIXES a day per repo.
prscheck_basefix() {  # <repo> <base> <base sha> <dir with the base's failed log> <cfg>
  local repo="$1" base="$2" sha="$3" dir="$4" cfg="$5" day wt report branch url
  if jq -e --arg r "$repo" --arg s "$sha" '((.basefix // {})[$r] // []) | any(.sha == $s)' <<<"$PRS_RUN_STATE" >/dev/null; then return 0; fi
  day="$(jq -r --arg r "$repo" --argjson now "$(prs_now)" '[((.basefix // {})[$r] // [])[] | select(.at > $now - 86400)] | length' <<<"$PRS_RUN_STATE")"
  [ "$day" -lt "$PRSCHECK_FIXES" ] || { echo "  check $repo: $base fixed $day times today without success; tried again tomorrow"; return 0; }
  if [ -n "$(sc_claude_bin 2>/dev/null)" ] && prs_claude_down; then echo "  check $repo: $base is red; $PRS_CLAUDE"; return 0; fi
  [ -n "$(sc_claude_bin 2>/dev/null)" ] || return 0
  prs_put --arg r "$repo" --arg s "$sha" --argjson now "$(prs_now)" \
    '.basefix = ((.basefix // {}) + {($r): ((((.basefix // {})[$r] // []) + [{at: $now, sha: $s}]) | .[-20:])})'
  branch="deploy-center/fix-$base-${sha:0:7}"; wt="$dir.fix"; rm -rf "$wt"
  git -C "$dir" worktree prune >/dev/null 2>&1
  prs_git -C "$dir" worktree add -q --detach "$wt" "$sha" </dev/null >/dev/null 2>&1 || { echo "  check $repo: could not check out $base for a fix"; return 0; }
  echo "  check $repo: Claude fixes $base itself"
  prscheck_deps "$dir" "$wt"
  local why
  report="$(prscheck_claude "$wt" "$(prscheck_prompt "$branch" "$(jq -r .run <<<"$cfg")" "$(tail -60 "$dir.log" | prscheck_mask)")" "$(jq -r .run <<<"$cfg")" </dev/null 2>/dev/null)" || report=""
  if prscheck_no_answer "$report"; then
    prs_put --arg r "$repo" --arg s "$sha" '.basefix[$r] |= map(select(.sha != $s))'
    echo "  check $repo: $base is red; $PRS_CLAUDE"
  elif printf '%s\n' "$report" | grep -qE '^RESULT: PASS[[:space:]]*$' && [ -n "$(git -C "$wt" status --porcelain)" ]; then
    if ! { prs_git -C "$wt" add -A && prs_git -c user.name="Deploy Center" -c user.email="deploy-center@users.noreply.github.com" -C "$wt" \
      commit -qm "fix: $base fails the local check of Deploy Center ($(prscheck_why "$dir" | cut -c1-60))"; } </dev/null >/dev/null 2>&1; then
      echo "  check $repo: the fix for $base could not be committed; the fix is kept in $(prscheck_keep "$dir" "$wt")"; return 0
    fi
    if ! why="$(prscheck_verified "$wt" "$cfg" "$(git -c core.quotepath=off -C "$wt" diff --name-only --diff-filter=ACMR "$sha" HEAD)")"; then echo "  check $repo: the fix for $base is not pushed: $why"
    elif prs_git -C "$wt" push -q origin "HEAD:refs/heads/$branch" </dev/null >/dev/null 2>&1 \
       && url="$(gh pr create --repo "$repo" --base "$base" --head "$branch" --title "fix: $base passes the local check again" \
            --body "$base failed the check of Deploy Center on ${sha:0:7} and no waiting pull request fixed it. Claude made this fix; Deploy Center checks it first and merges it, then the queue moves again." </dev/null 2>&1)"; then
      echo "  check $repo: opened $(printf '%s' "$url" | tail -1)"
    else echo "  check $repo: the fix for $base could not be pushed or opened"; fi
  else echo "  check $repo: Claude did not fix $base: $(printf '%s\n' "$report" | grep -E '^RESULT:' | tail -1 | cut -c1-120)"; fi
  git -C "$dir" worktree remove --force "$wt" >/dev/null 2>&1 || rm -rf "$wt"; rm -f "$wt.log" "$wt.lock"
}

prscheck_prompt() {  # <branch> <check command> <log tail>
  cat <<PROMPT
You are in a git worktree of the pull request branch "$1". The check that must pass before it is merged failed:

    $2

The end of its output:
$3

1. Fix the cause in the code of this branch so the check passes. Keep the change small and keep the pull request's intent.
2. Do not run git commands that change history or the index (no commit, add, merge, rebase, reset, checkout, push).
3. Run the check again (the command above) and fix until it passes. Run its parts one at a time, each as its own
   command exactly as written there (joined commands are not allowed).
4. End your answer with exactly one line: "RESULT: PASS" when the check passes, or "RESULT: FAIL <short reason>".
   Never paste tokens or environment values.
PROMPT
}

# Require deploy-center/verify on the default branch, so nothing merges around the check. Where GitHub does not allow
# rules (a private repo on a free plan) it says so; the check and the merges work there all the same.
# The rule `auto` added goes with the check: otherwise no deploy-center/verify ever comes and nothing can merge.
prscheck_ruleset_off() {  # <repo>
  local id ids
  # Every page: a repo can have up to 75 rulesets. A failed lookup says so instead of leaving the rule silently.
  if ! ids="$(gh api --paginate "repos/$1/rulesets?per_page=100" --jq '.[] | select(.name == "Deploy Center check") | .id' </dev/null 2>/dev/null)"; then
    echo "  Could not read the rules of $1 on GitHub: the rule \"Deploy Center check\" may stay. Run off again, or remove it in GitHub > Settings > Rules."
    return 0
  fi
  for id in $ids; do
    case "$id" in ''|*[!0-9]*) continue ;; esac
    if gh api -X DELETE "repos/$1/rulesets/$id" </dev/null >/dev/null 2>&1; then echo "  The rule \"Deploy Center check\" on GitHub is removed."
    else echo "  The rule \"Deploy Center check\" stays on GitHub (could not remove it): GitHub > Settings > Rules."; fi
  done
}

prscheck_ruleset() {  # <repo>
  local have
  # Every page: an existing rule on page 2 (inherited organization rulesets count too) is no reason to add another.
  have="$(gh api --paginate "repos/$1/rulesets?per_page=100" --jq '.[] | select(.name == "Deploy Center check") | .id' </dev/null 2>/dev/null)" && have="$(printf '%s' "$have" | grep -c . || true)" || have=""
  [ "$have" = 0 ] || { [ -n "$have" ] && return 0; echo "    (no rule: GitHub does not offer rulesets for this repo on its plan)"; return 0; }
  printf '%s' '{"name":"Deploy Center check","target":"branch","enforcement":"active","conditions":{"ref_name":{"include":["~DEFAULT_BRANCH"],"exclude":[]}},"rules":[{"type":"required_status_checks","parameters":{"strict_required_status_checks_policy":false,"do_not_enforce_on_create":false,"required_status_checks":[{"context":"deploy-center/verify"}]}}]}' \
    | gh api -X POST "repos/$1/rulesets" --input - >/dev/null 2>&1 && echo "    rule on: only pull requests with deploy-center/verify merge" \
    || echo "    (no rule: GitHub refused it for this repo, probably its plan)"
}
