# shellcheck shell=bash
# lib/autocompact.sh — `deploys compact`: one auto-compact limit for every saved Claude account, so long sessions
# stop re-sending a huge history on every call.
#
#   deploys compact [status] [--json]   the limit set, and per account folder whether it matches
#   deploys compact set <tokens>        e.g. 400000: stored, then written to every account folder
#   deploys compact off                 stop managing it (the folders keep what they have)
#   deploys compact apply               write the stored limit again (new account, new model); quiet when all match
#
# Written as modelSettings.<model>.autoCompactWindow in settings.json of each folder: the CLI's own (~/.claude) and
# every saved account under claude-profiles/. Other keys stay. The limit is kept in compact.json in the config folder.
# Sourced by deploys; uses die, atomic_write and CONFIG_DIR from there and cp_dir from lib/claudeprofiles.sh.
COMPACT_MODELS="claude-fable-5-2 claude-opus-5-5 claude-sonnet-5-5 claude-haiku-5-5"
compact_file() { printf '%s' "$CONFIG_DIR/compact.json"; }
compact_window() { [ -s "$(compact_file)" ] && jq -r '.window // empty' "$(compact_file)" 2>/dev/null; return 0; }
compact_dirs() {  # one folder per line: the CLI's own, then each saved account
  printf '%s\n' "${DEPLOYS_CLAUDE_HOME:-$HOME/.claude}"
  local d; for d in "$(cp_dir)"/*/; do [ -d "$d" ] && printf '%s\n' "${d%/}"; done
}
# compact_has <folder> <tokens>: succeeds when every known model in that folder already has the limit.
compact_has() {
  jq -e --argjson w "$2" --arg m "$COMPACT_MODELS" \
    '[($m|split(" "))[] as $k | (.modelSettings[$k].autoCompactWindow // null) == $w] | all' "$1/settings.json" >/dev/null 2>&1
}
# compact_write <folder> <tokens>: merges the limit in; a settings.json that cannot be read is left alone.
compact_write() {
  local f="$1/settings.json" cur='{}'
  if [ -s "$f" ]; then cur="$(jq -c . "$f" 2>/dev/null)" || return 1; fi
  printf '%s' "$cur" | jq --argjson w "$2" --arg m "$COMPACT_MODELS" \
    'reduce ($m|split(" "))[] as $k (.; .modelSettings[$k].autoCompactWindow = $w)' | atomic_write "$f"
}
compact_apply() {  # compact_apply [-q]: returns 0 when every folder matches afterwards
  local w d bad=0; w="$(compact_window)"
  [[ "$w" =~ ^[0-9]+$ ]] || return 0
  while IFS= read -r d; do
    compact_has "$d" "$w" && continue
    if compact_write "$d" "$w"; then [ "${1:-}" = -q ] || echo "set $w: $d"; else echo "could not write $d/settings.json" >&2; bad=1; fi
  done < <(compact_dirs)
  return "$bad"
}
compact_tick() { compact_apply -q >/dev/null 2>&1 || true; }  # the perf agent calls it: cheap, writes only on a mismatch
compact_status() {
  local w d rows='[]' ok
  w="$(compact_window)"
  while IFS= read -r d; do
    if [[ "$w" =~ ^[0-9]+$ ]] && compact_has "$d" "$w"; then ok=true; else ok=false; fi
    rows="$(printf '%s' "$rows" | jq -c --arg n "$(basename "$d")" --arg p "$d" --argjson ok "$ok" '. + [{name:$n,path:$p,ok:$ok}]')"
  done < <(compact_dirs)
  if [ "${json:-0}" = 1 ] || [ "${1:-}" = --json ]; then
    jq -n --arg w "$w" --argjson r "$rows" '{window:(if $w=="" then null else ($w|tonumber) end),folders:$r}'; return 0
  fi
  if [ -z "$w" ]; then echo "Auto-compact: not managed. Set it with: deploys compact set 400000"; return 0; fi
  echo "Auto-compact limit: $w tokens"
  printf '%s' "$rows" | jq -r '.[] | "  \(if .ok then "ok     " else "differs" end)  \(.name)"'
}
compact_main() {
  case "${1:-status}" in
    status) compact_status "${2:-}" ;;
    --json) compact_status --json ;;
    set)
      [[ "${2:-}" =~ ^[0-9]+$ ]] && [ "$2" -ge 100000 ] || die "usage: deploys compact set <tokens>, at least 100000 (e.g. 400000)"
      jq -n --argjson w "$2" '{window:$w}' | atomic_write "$(compact_file)" || die "could not write $(compact_file)"
      compact_apply || exit 1 ;;
    off) rm -f "$(compact_file)"; echo "Auto-compact is no longer managed; the folders keep what they have." ;;
    apply) compact_apply ;;
    *) die "usage: deploys compact [status|set <tokens>|off|apply] [--json]" ;;
  esac
}
