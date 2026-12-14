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
  if "$cpb" -c -R "$1/node_modules" "$tmp" 2>/dev/null && mv "$tmp" "$2/node_modules"; then return 0; fi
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
  if [ "${json:-0}" = 1 ]; then jq -nc --arg w "$wt" --arg a "${r%%	*}" --arg t "${r#*	}" '{worktree:$w, action:$a, text:$t}'
  elif [ "$hook" = 0 ] || [ "${r%%	*}" != skipped ]; then printf 'worktree-deps: %s\n' "${r#*	}"; fi
  # A hook never fails the session; a direct call says when the clone failed.
  [ "$hook" = 1 ] || [ "${r%%	*}" != failed ]
}
