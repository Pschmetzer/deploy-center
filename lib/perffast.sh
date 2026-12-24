# shellcheck shell=bash
# lib/perffast.sh — `deploys perf status --json` from its cache, before deploys reads its other 400 files: the load guard asks
# it before every command of every Claude session. Sourced by deploys for exactly that call. With an answer it prints it and
# ends deploys; without one it returns, and lib/perf.sh (perf_status_main) works a new one out.
# Older than DEPLOYS_PERF_CACHE_SECS (10): one caller renews it, the others get the last answer (up to a minute old) meanwhile,
# instead of all of them measuring at once.
pf_file="$CONFIG_DIR/perf/status-json.cache"; pf_lock="$CONFIG_DIR/perf/status-json.lock"
pf_ttl="${DEPLOYS_PERF_CACHE_SECS:-$([ -n "${DEPLOYS_TESTING:-}" ] && echo 0 || echo 10)}"
pf_age() { echo $(( $(date +%s) - $(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null || echo 0) )); }
if [[ "$pf_ttl" =~ ^[1-9][0-9]*$ ]] && [ -s "$pf_file" ]; then
  pf_old="$(pf_age "$pf_file")"
  if [ "$pf_old" -ge "$pf_ttl" ]; then
    # A lock older than 30 s is left over from a caller that was ended.
    [ ! -d "$pf_lock" ] || [ "$(pf_age "$pf_lock")" -lt 30 ] || rmdir "$pf_lock" 2>/dev/null || true
    if mkdir "$pf_lock" 2>/dev/null; then pf_old=""; elif [ "$pf_old" -ge 60 ]; then pf_old=""; fi
  fi
  if [ -n "$pf_old" ] && cat "$pf_file" 2>/dev/null; then exit 0; fi
fi
