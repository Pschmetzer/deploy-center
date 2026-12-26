# shellcheck shell=bash
# Sourced by the providers. What `deploys` defines stands; the fallbacks here are for a provider file
# sourced on its own (the provider tests do that). Also the helpers several providers share.

# GNU stat first in mtime: on Linux `stat -f` means the file system and "succeeds" with the wrong answer.
# A wrong call (Usage, an unknown option) is exit 2, as in deploys; anything else 1.
declare -F die >/dev/null || die() { echo "Error: $*" >&2; case "$*" in Usage:*|Unknown\ option*) exit 2 ;; esac; exit 1; }
declare -F die_usage >/dev/null || die_usage() { echo "Error: $*" >&2; exit 2; }
declare -F tmp_base >/dev/null || tmp_base() { printf "%s" "${TMPDIR:-/tmp}"; }
declare -F key_shape_ok >/dev/null || key_shape_ok() { local k="$1"; case "$k" in "FlyV1 "*) k="${k#FlyV1 }" ;; esac; case "$k" in ''|*[[:space:]]*|*\'*|*\"*|*\\*|*[[:cntrl:]]*|*\;*|*\#*) return 1 ;; esac; return 0; }
# `history` prints its rows through this: tab-separated lines as aligned columns.
declare -F table >/dev/null || table() {
  awk -F'\t' '{ n[NR] = NF; for (i = 1; i <= NF; i++) { c[NR, i] = $i; if (length($i) > w[i]) w[i] = length($i) } }
    END { for (r = 1; r <= NR; r++) { l = ""; for (i = 1; i <= n[r]; i++) l = l (i < n[r] ? sprintf("%-" w[i] "s  ", c[r, i]) : c[r, i]); print l } }'
}
declare -F mtime >/dev/null || mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
declare -F file_lock >/dev/null || file_lock() {
  local i=0
  if [ -e "$1.lock" ] && [ "${2:-10}" != 0 ] && [ $(( $(date +%s) - $(mtime "$1.lock" 2>/dev/null || date +%s) )) -ge "${2:-10}" ]; then rm -rf "$1.lock"; fi
  while [ "$i" -lt 50 ]; do ( set -C; : > "$1.lock" ) 2>/dev/null && return 0; i=$((i + 1)); sleep 0.1; done
  return 1
}
declare -F file_unlock >/dev/null || file_unlock() { rm -rf "$1.lock" 2>/dev/null || true; }
declare -F b64d >/dev/null || b64d() { base64 -D 2>/dev/null || base64 -d; }

# jq: `t`, a host's ISO timestamp as seconds since 1970 (null when it is none).
JQ_T='def t: (. // null) | if . then ((try (capture("^(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(\\.[0-9]+)?(?<z>Z|[+-][0-9]{2}:?[0-9]{2})?$") | (.d + "Z" | fromdateiso8601) - (if (.z // "Z") == "Z" then 0 else (.z | (if startswith("-") then -1 else 1 end) * ((.[1:3] | tonumber) * 3600 + (.[-2:] | tonumber) * 60)) end)) catch null) // null) else null end;'
: "$JQ_T"  # read by the providers

# jq: `repo_slug`, a git address as the rest of deploys names a repository: "owner/repo" on GitHub, else
# "host/path". Null for anything else, and for an address with a user or token in it.
JQ_REPO='def repo_slug: if type == "string" then (sub("^https?://";"") | sub("/$";"") | sub("\\.git$";"") | sub("^github\\.com/";"")
  | if test("^[A-Za-z0-9_.-]+(/[A-Za-z0-9_.-]+)+$") then . else null end) else null end;'
: "$JQ_REPO"  # read by the providers

# log_page <platform> <id>: where to look when deploys cannot read a host's log: <p>_log_url when the provider
# has one, else its dashboard. Nothing when no address can be had: the refusal stands on its own.
log_page() {
  local u what=Dashboard
  if declare -F "${1}_log_url" >/dev/null; then what="Log page"; u="$( ("${1}_log_url" "$2") 2>/dev/null </dev/null )" || u=""
  else u="$( ("${1}_url" "$2" --dashboard) 2>/dev/null </dev/null )" || u=""; fi
  case "$u" in https://*) printf '. %s: %s' "$what" "$u" ;; esac
}

# start_post <call...>: a start, rollback or restart request. When it fails without a definite "no" (no answer,
# a time-out, a server error), say that it may have gone through: a second try would start it twice.
start_note() {
  case "$1" in *"HTTP 000"*|*"HTTP 5"[0-9][0-9]*|*"timed out"*|*"no answer"*)
    echo "It may have started anyway: look at the list before starting another" ;; esac
}
start_post() {
  local e rc=0; e="$(mktemp)"
  ( "$@" ) 2>"$e" || rc=$?
  cat "$e" >&2
  if [ "$rc" != 0 ]; then
    start_note "$(cat "$e")" >&2
    # Unclear: the lock stays (start_unlock) until it ages out, so a second click cannot start it twice.
    [ -z "$(start_note "$(cat "$e")")" ] || : > "${TMPDIR:-/tmp}/deploys-unclear.$$"
  fi
  rm -f "$e"; return "$rc"
}
# start_unlock <lock>: drop the lock of a failed start, unless start_post could not tell whether it started.
start_unlock() {
  local f="${TMPDIR:-/tmp}/deploys-unclear.$$"
  if [ -e "$f" ]; then rm -f "$f"; return 0; fi
  rm -f "${1:-}"
}

# par_tmp <variable>: a temp folder for the answers of parallel reads, its path in the variable. It also goes when
# the command ends early (an error, Ctrl-C). par_tmp_rm <folder> removes it once the answers are read.
par_tmp() {
  local _pt; _pt="$(mktemp -d)" || return 1
  printf -v "$1" '%s' "$_pt"
  ! declare -F trap_fn >/dev/null 2>&1 || trap_fn exit_rmrf "$_pt"
}
par_tmp_rm() {
  [ -z "${1:-}" ] || rm -rf "$1"
  ! declare -F trap_pop >/dev/null 2>&1 || trap_pop
}

# par_room <limit>: wait until fewer than <limit> of the caller's `pids` run. A sliding window: one slow
# item holds its own slot only, not the whole next block.
par_room() {
  local p alive
  while [ "${#pids[@]}" -ge "$1" ]; do
    alive=()
    for p in "${pids[@]}"; do ! kill -0 "$p" 2>/dev/null || alive+=("$p"); done
    pids=(${alive[@]+"${alive[@]}"})
    [ "${#pids[@]}" -lt "$1" ] || sleep 0.1
  done
}
