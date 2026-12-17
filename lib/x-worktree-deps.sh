# shellcheck shell=bash
# lib/x-worktree-deps.sh — `deploys worktree-deps <worktree>`: a new git worktree gets the main checkout's node_modules as
# an APFS clone (cp -c -R: instant, no extra space until a file changes) instead of a fresh install, when its lockfile is
# byte for byte the main checkout's.
#
#   deploys worktree-deps <worktree> [--json]   clone node_modules from the main checkout (macOS); prints what it did
#   deploys worktree-deps --hook [--json]       the same for the folder in the hook's JSON on stdin (.cwd); for a Claude
#                                               Code SessionStart hook (docs/CLAUDE-CODE.md). Quiet unless it cloned
#                                               or failed; never fails the hook.
#
# Lockfiles: package-lock.json, pnpm-lock.yaml, yarn.lock, bun.lockb. Every one the worktree has must equal the main
# checkout's, and there must be at least one. Nothing happens when the worktree has node_modules already, the main
# checkout has none, or this is not macOS (APFS clones). The clone goes to a temp name first, then is moved in place.
# `disk free` does the same for existing Claude worktrees whose node_modules is a real copy (lib/diskapps.sh).
# The perf agent (`deploys perf tick`, lib/perfclean.sh) runs wtdeps_tick every minute: new worktrees of the running
# Claude Code sessions get the clone before their first install (perf.json "worktreeDeps": false turns it off).
# TypeScript's incremental cache too (*.tsbuildinfo, so a targeted type check takes seconds): cloned with its times when
# the worktree is at most 50 commits from the main checkout, the lockfiles and that tsconfig are the same, the config
# has "noEmit": true (else tsc would trust outputs the worktree does not have) and git ignores the file.
# perf.json "worktreeTsCache": false turns it off.
# Sourced by deploys; uses die, json.
# x-command: worktree-deps | a worktree gets the main checkout's node_modules as an APFS clone when the lockfiles match (macOS) | deploys worktree-deps <worktree>|--hook [--json]

WTDEPS_LOCKS="package-lock.json pnpm-lock.yaml yarn.lock bun.lockb"
wtdeps_os() { if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_WTDEPS_OS:-}" ]; then printf '%s' "$DEPLOYS_WTDEPS_OS"; else uname -s; fi; }

# The main checkout of a linked worktree (the folder that holds the common .git), empty for a main checkout or no repo.
wtdeps_main_of() {
  local wt="$1" common top
  common="$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  top="$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)" || return 0
  case "$common" in */.git) ;; *) return 0 ;; esac
  [ "$(cd "${common%/.git}" 2>/dev/null && pwd -P)" != "$(cd "$top" && pwd -P)" ] || return 0
  printf '%s' "${common%/.git}"
}

# The lockfile names the worktree has, when each equals the main checkout's: "<names>" (status 0), else a reason
# on stdout (status 1).
wtdeps_locks_match() {  # wtdeps_locks_match <worktree> <main>
  local l found=""
  for l in $WTDEPS_LOCKS; do
    [ -f "$1/$l" ] || continue
    cmp -s "$1/$l" "$2/$l" || { printf 'lockfile %s differs from the main checkout' "$l"; return 1; }
    found="$found${found:+ }$l"
  done
  [ -n "$found" ] || { printf 'no lockfile'; return 1; }
  printf '%s' "$found"
}

# Clones <main>/node_modules to <worktree>/node_modules (it must not be there). Temp name first; nothing half made stays.
wtdeps_clone() (  # wtdeps_clone <main> <worktree>; its own shell, so a stop removes the half-made copy
  local tmp="$2/.node_modules.dc-clone.$$"
  trap 'rm -rf -- "$tmp"' EXIT; trap 'exit 130' INT TERM HUP
  rm -rf -- "$tmp"
  # DEPLOYS_WTDEPS_CP (tests only) stands in for cp: never a program named from outside a test.
  local cpb=cp; if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_WTDEPS_CP:-}" ]; then cpb="$DEPLOYS_WTDEPS_CP"; fi
  # An install that made node_modules meanwhile wins: the clone is not moved into it.
  if "$cpb" -c -R "$1/node_modules" "$tmp" 2>/dev/null && [ ! -e "$2/node_modules" ] && [ ! -L "$2/node_modules" ] \
     && mv "$tmp" "$2/node_modules"; then
    rm -rf -- "$2/node_modules/${tmp##*/}"   # mv put it inside a node_modules that appeared in the last instant
    return 0
  fi
  return 1
)

# The node_modules of workspace folders: those whose package.json the worktree has unchanged. Prints how many.
wtdeps_nested() {  # wtdeps_nested <main> <worktree>
  local d rel n=0
  while IFS= read -r d; do
    [ "$d" != "$1/node_modules" ] || continue
    rel="${d#"$1"/}"; rel="${rel%/node_modules}"
    [ -f "$1/$rel/package.json" ] && cmp -s "$1/$rel/package.json" "$2/$rel/package.json" || continue
    [ ! -e "$2/$rel/node_modules" ] && [ ! -L "$2/$rel/node_modules" ] || continue
    ! wtdeps_clone "$1/$rel" "$2/$rel" || n=$((n + 1))
  done < <(find "$1" -maxdepth 4 \( ! -path "$1" -name '.*' -prune \) -o \( -name node_modules -type d -prune -print \) 2>/dev/null)
  echo "$n"
}

# The *.tsbuildinfo files of the main checkout the worktree does not have yet. Prints how many were cloned.
wtdeps_tsbuild() {  # wtdeps_tsbuild <main> <worktree>
  local main="$1" wt="$2" f rel cfg a b d n=0
  [ "$(wtdeps_os)" = Darwin ] || { echo 0; return 0; }
  wtdeps_locks_match "$wt" "$main" >/dev/null || { echo 0; return 0; }
  a="$(git -C "$main" rev-parse HEAD 2>/dev/null)" && b="$(git -C "$wt" rev-parse HEAD 2>/dev/null)" || { echo 0; return 0; }
  d="$(git -C "$main" rev-list --count "$a...$b" 2>/dev/null)" || d=""
  [[ "$d" =~ ^[0-9]+$ ]] && [ "$d" -le 50 ] || { echo 0; return 0; }
  while IFS= read -r f; do
    rel="${f#"$main"/}"
    [ ! -e "$wt/$rel" ] && [ -d "$(dirname "$wt/$rel")" ] || continue
    cfg="${rel%.tsbuildinfo}.json"
    [ -f "$main/$cfg" ] && cmp -s "$main/$cfg" "$wt/$cfg" || continue
    grep -qE '"noEmit"[[:space:]]*:[[:space:]]*true' "$wt/$cfg" || continue
    git -C "$wt" check-ignore -q "$rel" 2>/dev/null || continue
    ! cp -c -p "$f" "$wt/$rel" 2>/dev/null || n=$((n + 1))
  done < <(find "$main" -maxdepth 3 \( ! -path "$main" \( -name '.*' -o -name node_modules -o -name dist -o -name build \) -prune \) -o \( -name '*.tsbuildinfo' -type f -print \) 2>/dev/null)
  echo "$n"
}

# One worktree: "<action>\t<text>" with action cloned, skipped or failed.
wtdeps_one() {
  local wt="$1" main locks
  [ -d "$wt" ] || { printf 'skipped\tnot a folder: %s\n' "$wt"; return 0; }
  wt="$(cd "$wt" && pwd -P)"
  main="$(wtdeps_main_of "$wt")"
  [ -n "$main" ] || { printf 'skipped\tnot a linked git worktree (a main checkout installs its own)\n'; return 0; }
  if [ -e "$wt/node_modules" ] || [ -L "$wt/node_modules" ]; then printf 'skipped\tnode_modules is there already\n'; return 0; fi
  [ -d "$main/node_modules" ] && [ ! -L "$main/node_modules" ] || { printf 'skipped\tthe main checkout has no node_modules\n'; return 0; }
  locks="$(wtdeps_locks_match "$wt" "$main")" || { printf 'skipped\t%s\n' "$locks"; return 0; }
  [ "$(wtdeps_os)" = Darwin ] || { printf 'skipped\tAPFS clones need macOS: nothing done, install as usual\n'; return 0; }
  if wtdeps_clone "$main" "$wt"; then
    local more; more="$(wtdeps_nested "$main" "$wt")"
    [ "$more" = 0 ] && more="" || more="; also $more workspace folder(s)"
    printf 'cloned\tnode_modules cloned from %s (%s matches; APFS clone, no extra space%s)\n' "$main" "$locks" "$more"
  else printf 'failed\tcp -c failed (not APFS?): install as usual\n'; fi
}

x_worktree_deps_main() {
  local wt="" hook=0 a r
  for a in "$@"; do
    case "$a" in
      --hook) hook=1 ;; --json) json=1 ;;
      -*) die "Usage: deploys worktree-deps <worktree> | --hook [--json]" ;;
      *) wt="$a" ;;
    esac
  done
  if [ "$hook" = 1 ]; then wt="$(jq -r '.cwd // empty' 2>/dev/null || true)"; [ -n "$wt" ] || wt="$PWD"; fi
  [ -n "$wt" ] || die "Usage: deploys worktree-deps <worktree> | --hook [--json]"
  r="$(wtdeps_one "$wt")"
  local tsn=0 full
  if [ -d "$wt" ]; then full="$(cd "$wt" && pwd -P)"; local m; m="$(wtdeps_main_of "$full")"
    [ -z "$m" ] || tsn="$(wtdeps_tsbuild "$m" "$full")"; fi
  [ "$tsn" = 0 ] || { case "${r%%	*}" in skipped) r="cloned	${r#*	}" ;; esac; r="$r; $tsn TypeScript cache file(s) cloned"; }
  if [ "${json:-0}" = 1 ]; then jq -nc --arg w "$wt" --arg a "${r%%	*}" --arg t "${r#*	}" '{worktree:$w, action:$a, text:$t}'
  elif [ "$hook" = 0 ] || [ "${r%%	*}" != skipped ]; then printf 'worktree-deps: %s\n' "${r#*	}"; fi
  # A hook never fails the session; a direct call says when the clone failed.
  [ "$hook" = 1 ] || [ "${r%%	*}" != failed ]
}

# The TypeScript cache of the same new worktrees, also of those that have node_modules already. Its own "seen" list.
wtdeps_ts_pass() {  # wtdeps_ts_pass <perf dir> <worktrees, one per line>
  local pd="$1" seen="$1/wtdeps-ts-seen" wt m n now
  [ "$(jq -r 'if .worktreeTsCache == false then "off" else "on" end' "${PERF_CONF:-/dev/null}" 2>/dev/null || echo on)" != off ] || return 0
  touch "$seen" 2>/dev/null || return 0
  now="$(date +%s)"
  while IFS= read -r wt; do
    [ -n "$wt" ] && [ -d "$wt" ] && ! grep -qxF "$wt" "$seen" || continue
    m="$(wtdeps_main_of "$wt")"
    if [ -n "$m" ] && [ $(( now - $(stat -c %Y "$wt" 2>/dev/null || stat -f %m "$wt" 2>/dev/null || echo 0) )) -le 86400 ]; then
      n="$(wtdeps_tsbuild "$m" "$wt")"
      [ "$n" = 0 ] || printf '%s worktree-deps %s: %s TypeScript cache file(s) cloned\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$wt" "$n" >> "$pd/clean.log" 2>/dev/null
    fi
    printf '%s\n' "$wt" >> "$seen"
  done <<<"$2"
  if [ "$(wc -l < "$seen" | tr -d ' ')" -gt 600 ]; then tail -n 400 "$seen" > "$seen.$$" && mv -f "$seen.$$" "$seen"; fi
  return 0
}

# wtdeps_tick: for the perf agent. The worktrees of the repos the running Claude Code sessions are in (their cwd in
# ~/.claude/sessions/*.json, then `git worktree list` of the main checkout; only after a session file changed, or
# every 30 minutes), made in the last day and not looked at
# before (perf/wtdeps-seen), each go through wtdeps_one once; at most 5 a run, not while the Mac is red. What it
# cloned or failed goes to perf/clean.log. Never fails.
wtdeps_tick() {
  local pd="${PERF_DIR:-${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/perf}" sd seen cwds mains m wt r n=0 now
  sd="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}"
  [ "$(jq -r 'if .worktreeDeps == false then "off" else "on" end' "${PERF_CONF:-/dev/null}" 2>/dev/null || echo on)" != off ] || return 0
  [ "$(jq -r '.level // ""' "$pd/status.json" 2>/dev/null)" != red ] || return 0
  [ "$(wtdeps_os)" = Darwin ] || return 0
  ls "$sd"/*.json >/dev/null 2>&1 || return 0
  mkdir -p "$pd" 2>/dev/null || return 0
  # Only when a session started or changed folder since the last look (a session file newer than perf/wtdeps-last),
  # and every 30 minutes anyway (a main checkout that got its node_modules later): no git calls every minute.
  if [ -f "$pd/wtdeps-last" ] && [ -z "$(find "$sd" -newer "$pd/wtdeps-last" -print -quit 2>/dev/null)" ] \
     && [ -z "$(find "$pd/wtdeps-last" -mmin +30 2>/dev/null)" ]; then return 0; fi
  touch "$pd/wtdeps-last" 2>/dev/null || return 0
  seen="$pd/wtdeps-seen"; touch "$seen" 2>/dev/null || return 0
  cwds="$(jq -r '.cwd // empty | select(type == "string" and startswith("/"))' "$sd"/*.json 2>/dev/null | sort -u)"
  mains="$(printf '%s\n' "$cwds" | while IFS= read -r wt; do
      [ -d "$wt" ] || continue
      m="$(wtdeps_main_of "$wt")"; [ -n "$m" ] || m="$(git -C "$wt" rev-parse --show-toplevel 2>/dev/null)"
      [ -z "$m" ] || printf '%s\n' "$m"
    done | sort -u)"
  local list; list="$(printf '%s\n' "$mains" | while IFS= read -r m; do
      [ -n "$m" ] || continue
      git -C "$m" worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p'
    done)"
  wtdeps_ts_pass "$pd" "$list"
  now="$(date +%s)"
  while IFS= read -r wt; do
    [ -n "$wt" ] && [ -d "$wt" ] && ! grep -qxF "$wt" "$seen" || continue
    [ ! -e "$wt/node_modules" ] && [ ! -L "$wt/node_modules" ] || { printf '%s\n' "$wt" >> "$seen"; continue; }
    [ $(( now - $(stat -c %Y "$wt" 2>/dev/null || stat -f %m "$wt" 2>/dev/null || echo 0) )) -le 86400 ] || { printf '%s\n' "$wt" >> "$seen"; continue; }
    r="$(wtdeps_one "$wt")"
    case "${r%%	*}" in
      # the main checkout has no node_modules yet: try again on a later run
      skipped) case "$r" in *"has no node_modules"*) ;; *) printf '%s\n' "$wt" >> "$seen" ;; esac ;;
      *) printf '%s\n' "$wt" >> "$seen"
         # The clone takes no space here, but a backup would copy it in full: Time Machine leaves it out.
         [ "${r%%	*}" != cloned ] || [ ! -d "$wt/node_modules" ] || tmutil addexclusion "$wt/node_modules" >/dev/null 2>&1 || true
         printf '%s worktree-deps %s: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$wt" "${r#*	}" >> "$pd/clean.log" 2>/dev/null ;;
    esac
    n=$((n + 1)); [ "$n" -lt 5 ] || break
  done <<<"$list"
  if [ "$(wc -l < "$seen" | tr -d ' ')" -gt 600 ]; then tail -n 400 "$seen" > "$seen.$$" && mv -f "$seen.$$" "$seen"; fi
  return 0
}
