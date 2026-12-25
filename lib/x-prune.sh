# shellcheck shell=bash
# lib/x-prune.sh — `deploys prune`: delete old preview deployments.
#
#   deploys prune <project> [--older-than 90d] [--keep 20] [--max 100] [--yes] [--json]
#
# Without --yes it only lists what would go. A preview goes only when it is older than --older-than AND not among the
# newest --keep previews. Never production, never one still building, never one the host marks as in use (an alias
# of a branch or a domain of yours). With --yes at most --max are deleted in one run (oldest first); three failures
# in a row stop it. A deleted deployment cannot be brought back. Hosts: those with <p>_previews and
# <p>_preview_delete (Vercel, Netlify, Cloudflare Pages). Sourced by deploys.
# x-command: prune | delete preview deployments older than --older-than beyond the newest --keep; lists only without --yes | deploys prune <project> [--older-than 90d] [--keep 20] [--max 100] [--yes] [--json]

PRUNE_USAGE="Usage: deploys prune <project> [--older-than 90d] [--keep 20] [--max 100] [--yes] [--json]"

# prune_pick <previews json> <now> <days> <keep>: {total, delete:[…oldest first], protected:n}. Pure. One without
# a date is never deleted.
prune_pick() {
  jq -c --argjson now "$2" --argjson d "$3" --argjson k "$4" '
    (map(select(.createdAt != null and .createdAt > 0)) | sort_by(-.createdAt)) as $all
    | [$all[$k:][] | select(.createdAt < $now - $d * 86400)] as $old
    | {total: ($all | length), protected: ([$old[] | select(.protected)] | length), delete: ([$old[] | select(.protected | not)] | reverse)}' <<<"$1"
}

x_prune_main() {
  local name="" days=90 keep=20 max=100 yes=0 list now pick n done_=0 kept=0 bad=0 row=0 id when url rc gone="" fn
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --older-than) [[ "${2:-}" =~ ^([0-9]{1,5})d?$ ]] || die_usage "--older-than takes days, like 90d"; days=$((10#${BASH_REMATCH[1]})); shift ;;
      --keep) [[ "${2:-}" =~ ^[0-9]{1,6}$ ]] || die_usage "--keep takes a number"; keep=$((10#$2)); shift ;;
      --max) [[ "${2:-}" =~ ^[1-9][0-9]{0,4}$ ]] || die_usage "--max takes a number, 1 or more"; max="$2"; shift ;;
      --yes|-y) yes=1 ;;
      -h|--help) echo "$PRUNE_USAGE"; return 0 ;;
      -*) die_usage "Unknown option $1. $PRUNE_USAGE" ;;
      *) [ -z "$name" ] || die_usage "$PRUNE_USAGE"; name="$1" ;;
    esac
    shift
  done
  [ -n "$name" ] || die_usage "$PRUNE_USAGE"
  [ "$days" -ge 1 ] || die_usage "--older-than is at least 1 day"
  [ "$yes" != 1 ] || require_write "prune --yes"
  resolve "$name"
  fn="$PLAT"
  declare -F "${fn}_previews" >/dev/null && declare -F "${fn}_preview_delete" >/dev/null \
    || die "$(meta_str "$PLAT" label): old previews cannot be deleted from here"
  list="$("${fn}_previews" "$PID")" || die "Could not read the deployments of $PNAME; nothing was deleted"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  pick="$(prune_pick "$list" "$now" "$days" "$keep")"
  n="$(jq '.delete | length' <<<"$pick")"
  if [ "$yes" != 1 ]; then
    if [ "${json:-0}" = 1 ]; then jq -c --arg p "$PNAME" '{project:$p, dryRun:true} + .' <<<"$pick"; return 0; fi
    jq -r '.delete[] | "  \(.createdAt | strftime("%Y-%m-%d"))  \(.id)  \(.branch // "-")  \(.url // "")"' <<<"$pick"
    echo "$PNAME: $n of $(jq .total <<<"$pick") preview deployment(s) are older than $days days and not among the newest $keep."
    [ "$(jq .protected <<<"$pick")" = 0 ] || echo "$(jq .protected <<<"$pick") more are old but in use (an alias) and stay."
    [ "$n" = 0 ] || echo "Nothing was deleted. To delete them for good: the same command with --yes."
    return 0
  fi
  while IFS=$'\t' read -r id when url; do
    [ -n "$id" ] || continue
    rc=0; "${fn}_preview_delete" "$PID" "$id" || rc=$?
    case "$rc" in
      0) done_=$((done_ + 1)); row=0; gone="$gone${gone:+ }$id"; [ "${json:-0}" = 1 ] || echo "  deleted $when  $id  $url" ;;
      3) kept=$((kept + 1)); row=0; [ "${json:-0}" = 1 ] || echo "  kept    $when  $id  (a domain of yours points at it)" ;;
      *) bad=$((bad + 1)); row=$((row + 1)); echo "  failed  $id" >&2
         [ "$row" -lt 3 ] || { echo "Three in a row failed: stopped." >&2; break; } ;;
    esac
  done < <(jq -r --argjson m "$max" '.delete[:$m][] | [.id, (.createdAt | strftime("%Y-%m-%d")), (.url // "")] | @tsv' <<<"$pick")
  [ "$done_" = 0 ] || journal_cli "$PLAT" "$PNAME" other "Deleted $done_ old preview deployment(s), older than $days days, the newest $keep kept: $(printf '%s' "$gone" | cut -c1-600)"
  if [ "${json:-0}" = 1 ]; then jq -nc --arg p "$PNAME" --argjson d "$done_" --argjson k "$kept" --argjson f "$bad" --argjson l "$((n > max ? n - max : 0))" '{project:$p, dryRun:false, deleted:$d, kept:$k, failed:$f, left:$l}'
  else
    echo "$PNAME: $done_ deleted, $kept kept, $bad failed."
    [ "$n" -le "$max" ] || echo "$((n - max)) more are left (--max $max): run it again."
  fi
  [ "$bad" = 0 ]
}
