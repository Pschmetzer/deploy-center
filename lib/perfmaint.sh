# shellcheck shell=bash
# lib/perfmaint.sh — `deploys perf maint [--yes] [--json]`: the routine upkeep a cleaner app would do, run by the perf
# agent once a week at the lowest priority, so no other app is needed for it. Only what comes back by itself:
#
#   logs        Deploy Center's own logs (*.log in the config folder, ~/Library/Logs/DeployCenter-*.log,
#               ~/.local/state/deploys-*.log) over 1 MB become <name>.log.1 (the one before goes)
#   docker      only while Docker or OrbStack already runs (never started for this; `docker context` decides which
#               engine, orbstack included): build cache older than 7 days, dangling images, and images that no
#               container uses, also no stopped one, older than dockerImageDays (30). Never containers or volumes.
#   xcode       DerivedData folders unchanged for 7 days, `xcrun simctl delete unavailable` (not while Xcode,
#               xcodebuild or the Simulator runs)
#   pnpm        `pnpm store prune` (packages no project links to)
#   npm         `npm cache verify` (garbage-collects the cache, keeps what is valid; not a full clean)
#   uv          `uv cache prune` (cache entries nothing uses any more; not a full clean)
#   brew        `brew cleanup --prune=30` (old versions and downloads; no update)
#   git         core.untrackedCache and index version 4 for repos over 200 MB that lack them (lib/x-gittune.sh)
#   claude      Claude Code's own leftovers older than 30 days (claudeDays): ~/.claude/debug logs, shell-snapshots,
#               todos and file-history (the /rewind checkpoints) of sessions that ended long ago. Nothing whose name
#               holds the id of a running session; shell snapshots only from before the oldest running session.
#               Transcripts stay with Claude Code's own cleanupPeriodDays and `deploys disk`.
#   backup      Time Machine leaves out what comes back by itself: node_modules, .next, .turbo and .build in the
#               clean roots (clean.json) and the repos of the running Claude Code sessions, Xcode DerivedData,
#               simulator caches, ~/.npm, the pnpm store and ~/.cache (`tmutil addexclusion`, sticky, no admin; the
#               folders stay on disk, only the backup skips them)
#
# The perf agent (lib/perfclean.sh perf_tick) starts it detached every maintenance.everyDays (7) days while the Mac is
# green, under taskpolicy -b (efficiency cores, low disk priority) or nice 19. perf.json
# "maintenance": {"enabled": false} turns it off. Without --yes only the plan is shown. The result goes to
# perf/maint.json and perf/maint.log. Larger cleanups stay with `deploys disk free` (lib/disk.sh). Bash 3.2.

perf_maint_conf() {
  perf_conf | jq -c '(.maintenance // {}) as $m | {enabled: ($m.enabled != false), everyDays: (($m.everyDays // 7) | if type == "number" and . >= 1 then . else 7 end),
    dockerImageDays: (($m.dockerImageDays // 30) | if type == "number" and . >= 1 then floor else 30 end),
    claudeDays: (($m.claudeDays // 30) | if type == "number" and . >= 7 then floor else 30 end)}'
}
perf_maint_has() { command -v "$1" >/dev/null 2>&1; }
# Every docker call goes through disk_limit (lib/diskbound.sh): docker ignores the SIGALRM of `alarm` and `exec`, so a
# hung engine held the upkeep and its lock, and no later upkeep started.
declare -F disk_docker_last >/dev/null || . "${BASH_SOURCE[0]%/*}/diskbound.sh"

# Docker or OrbStack is up when its engine process runs: a docker call alone could start OrbStack.
perf_maint_engine() {
  local p; p="$(perf_src ps ps -axwwo args=)" || p=""
  if grep -Eq 'OrbStack Helper|/OrbStack\.app/Contents/|(^|/)orbstack( |$)' <<<"$p"; then echo orbstack
  elif grep -Eq 'com\.docker\.backend|com\.docker\.vmnetd|/Docker\.app/Contents/MacOS/|(^|/)dockerd( |$)|(^|/)colima( |$)' <<<"$p"; then echo docker
  fi
}

perf_maint_logs() {  # the logs over 1 MB, one path a line
  local max="${DEPLOYS_LOG_MAX_BYTES:-1048576}" cfg; cfg="$(dirname "$PERF_DIR")"
  { find "$cfg" -maxdepth 3 -type f -name '*.log' 2>/dev/null
    find "$HOME/Library/Logs" -maxdepth 1 -type f -name 'DeployCenter*.log' 2>/dev/null
    find "$HOME/.local/state" -maxdepth 1 -type f -name 'deploys-*.log' 2>/dev/null
  } | while IFS= read -r f; do
    [ "$(wc -c < "$f" 2>/dev/null | tr -d ' ')" -gt "$max" ] 2>/dev/null && printf '%s\n' "$f"
  done
}

# Claude Code's leftovers older than claudeDays, one path a line (files, or file-history folders).
perf_maint_claude_old() {
  local c="${CLAUDE_CONFIG_DIR:-$HOME/.claude}" days sd="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}" live oldest
  days="$(perf_maint_conf | jq -r .claudeDays)"
  [ -d "$c" ] || return 0
  live="$(jq -r '.sessionId // empty' "$sd"/*.json 2>/dev/null | grep -E '^[A-Za-z0-9-]+$' | tr '\n' '|')"; live="${live%|}"
  # epoch seconds of the oldest running session (0: none)
  oldest="$(jq -r '(.startedAt // 0) / 1000 | floor' "$sd"/*.json 2>/dev/null | sort -n | awk '$1 > 0 {print; exit}')"
  {
    find "$c/debug" "$c/todos" -maxdepth 1 -type f -mtime +"$days" 2>/dev/null
    find "$c/file-history" -mindepth 1 -maxdepth 1 -type d -mtime +"$days" 2>/dev/null | while IFS= read -r d; do
      disk_recent "$days" "$d" || printf '%s\n' "$d"; done
    find "$c/shell-snapshots" -maxdepth 1 -type f -mtime +"$days" 2>/dev/null | while IFS= read -r f; do
      [ -z "$oldest" ] || [ "$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null || echo 0)" -lt $(( oldest - 86400 )) ] && printf '%s\n' "$f"; done
  } | { if [ -n "$live" ]; then grep -Ev "$live"; else cat; fi; } | head -n 20000
}

# Unused images older than <days> that came from a registry and so can be pulled again, one a line (tags, else the id).
# One built on this Mac has no RepoDigest and stays. Docker's containerd image store gives built images a digest too:
# there none is named.
perf_maint_pulled() {  # perf_maint_pulled <docker> <days>
  local d="$1" store used ids cut l a=()
  # No answer: it cannot be told which store it is, so no image is named.
  store="$(disk_limit 20 "$d" info --format '{{json .DriverStatus}}' 2>/dev/null)" || return 1
  case "$store" in *containerd.snapshotter*) return 0 ;; esac
  used="$(disk_limit 60 "$d" ps -aq 2>/dev/null)" || return 1
  if [ -n "$used" ]; then
    while IFS= read -r l; do a+=("$l"); done <<<"$used"
    used="$(disk_limit 60 "$d" inspect --format '{{.Image}}' "${a[@]}" 2>/dev/null)" || return 1
  fi
  ids="$(disk_limit 60 "$d" image ls -q --no-trunc --filter dangling=false 2>/dev/null | sort -u)" || return 1
  [ -n "$ids" ] || return 0
  cut="$(date -u -v-"$2"d '+%Y-%m-%dT%H:%M:%S' 2>/dev/null || date -u -d "$2 days ago" '+%Y-%m-%dT%H:%M:%S')"
  a=(); while IFS= read -r l; do a+=("$l"); done <<<"$ids"
  disk_limit 120 "$d" image inspect --format '{{.Id}}|{{.Created}}|{{len .RepoDigests}}|{{join .RepoTags " "}}' "${a[@]}" 2>/dev/null |
    USED="$used" awk -F'|' -v cut="$cut" 'BEGIN { n = split(ENVIRON["USED"], u, "\n"); for (i = 1; i <= n; i++) x[u[i]] = 1 }
      $3 > 0 && substr($2, 1, 19) < cut && !($1 in x) { print ($4 == "" ? $1 : $4) }'
}

# The plan: lines "id<TAB>what" of the steps that apply on this Mac now.
perf_maint_plan() {
  local c n eng d; c="$(perf_maint_conf)"
  n="$(perf_maint_logs | wc -l | tr -d ' ')"
  [ "$n" = 0 ] || printf 'logs\t%s log(s) over 1 MB rotated\n' "$n"
  d="${DEPLOYS_DOCKER_BIN:-docker}"; eng="$(perf_maint_engine)"
  if [ -n "$eng" ] && perf_maint_has "$d"; then
    printf 'docker\t%s: build cache older than 7 days, dangling images, unused images from a registry older than %s days\n' \
      "$([ "$eng" = orbstack ] && echo OrbStack || echo Docker)" "$(jq -r .dockerImageDays <<<"$c")"
  fi
  if perf_maint_has xcrun || [ -d "$HOME/Library/Developer/Xcode/DerivedData" ]; then
    printf 'xcode\tXcode DerivedData unchanged for 7 days, unavailable simulators\n'
  fi
  n="$(perf_maint_claude_old | wc -l | tr -d ' ')"
  [ "$n" = 0 ] || printf 'claude\t%s Claude Code debug logs, shell snapshots, todos and rewind checkpoints older than %s days\n' "$n" "$(jq -r .claudeDays <<<"$c")"
  ! perf_maint_has pnpm || printf 'pnpm\tpnpm store prune\n'
  ! perf_maint_has npm || printf 'npm\tnpm cache verify\n'
  ! perf_maint_has uv || printf 'uv\tuv cache prune\n'
  ! perf_maint_has brew || printf 'brew\tbrew cleanup --prune=30\n'
  ! declare -F gittune_list >/dev/null || [ -z "$(gittune_list)" ] || printf 'git\tfaster git status in big repos (core.untrackedCache, index version 4)\n'
  ! perf_maint_has tmutil || printf 'backup\tTime Machine leaves out node_modules, build folders and caches\n'
  return 0
}

perf_maint_step() {  # perf_maint_step <id>
  local c d f l e rc=0 refs=()
  case "$1" in
    logs) while IFS= read -r f; do mv -f "$f" "$f.1" || rc=1; done < <(perf_maint_logs) ;;
    docker)
      c="$(perf_maint_conf)"; d="${DEPLOYS_DOCKER_BIN:-docker}"
      disk_limit 20 "$d" info >/dev/null 2>&1 || { echo "the engine does not answer: left alone"; return 0; }
      echo "context: $(disk_limit 10 "$d" context show 2>/dev/null || echo default)"
      disk_docker_last "$d" builder prune -f --filter until=168h || rc=1
      disk_docker_last "$d" image prune -f || rc=1
      l="$(perf_maint_pulled "$d" "$(jq -r .dockerImageDays <<<"$c")")" || rc=1
      while read -r -a refs; do
        [ "${#refs[@]}" = 0 ] || disk_limit 600 "$d" rmi "${refs[@]}" >/dev/null 2>&1 || echo "kept: ${refs[*]}"
      done <<<"$l" ;;
    xcode)
      if { declare -F disk_xcode_busy >/dev/null && disk_xcode_busy; } || { declare -F perf_xcode_up >/dev/null && perf_xcode_up; }; then
        echo "Xcode, a build or the Simulator runs: left alone"; return 0; fi
      if declare -F disk_xcode_old >/dev/null; then
        l="$(disk_xcode_old)"
        [ -z "$l" ] || while IFS= read -r e; do rm -rf -- "$e" || rc=1; done <<<"$l"
      fi
      ! perf_maint_has xcrun || xcrun simctl delete unavailable || rc=1 ;;
    claude) while IFS= read -r f; do rm -rf -- "$f" || rc=1; done < <(perf_maint_claude_old) ;;
    pnpm) pnpm store prune || rc=1 ;;
    npm) npm cache verify >/dev/null || rc=1 ;;
    uv) disk_limit 600 uv cache prune || rc=1 ;;  # it waits for a running uv's lock on the cache
    git) gittune_apply <<<"$(gittune_list)" || rc=1 ;;
    backup) perf_maint_backup ;;
    brew) HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_INSTALL_CLEANUP=1 brew cleanup --prune=30 >/dev/null || rc=1 ;;
    *) return 2 ;;
  esac
  return "$rc"
}

# The folders Time Machine need not back up, one a line: build and dependency folders in the clean roots and the
# repos of the running sessions (4 levels deep, not inside one another), and the big caches in the home folder.
perf_maint_backup_dirs() {
  local r sd="${DEPLOYS_LOCAL_SESSIONS_DIR:-$HOME/.claude/sessions}" m
  for r in "$HOME/Library/Developer/Xcode/DerivedData" "$HOME/Library/Developer/CoreSimulator/Caches" "$HOME/.npm" \
           "$HOME/Library/pnpm/store" "$HOME/.cache"; do [ ! -d "$r" ] || printf '%s\n' "$r"; done
  {
    ! declare -F clean_cfg >/dev/null || clean_cfg '.roots[]?' | sed "s|^~|$HOME|"
    if ls "$sd"/*.json >/dev/null 2>&1; then
      jq -r '.cwd // empty | select(type == "string" and startswith("/"))' "$sd"/*.json 2>/dev/null | sort -u | while IFS= read -r r; do
        [ -d "$r" ] || continue
        m="$(git -C "$r" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || continue
        case "$m" in */.git) printf '%s\n' "${m%/.git}" ;; esac
      done
    fi
  } | sort -u | while IFS= read -r r; do
    [ -n "$r" ] && [ -d "$r" ] || continue
    disk_find "$r" -maxdepth 4 \( -name node_modules -o -name .next -o -name .turbo -o -name .build \) -type d -prune -print || true
  done | head -n 2000
}
perf_maint_backup() {
  local d n=0 t=tmutil
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    # Already left out (sticky): nothing to do. isexcluded prints "[Excluded]" for those.
    "$t" isexcluded "$d" 2>/dev/null | grep -q '\[Excluded\]' && continue
    "$t" addexclusion "$d" 2>/dev/null && n=$((n + 1))
  done < <(perf_maint_backup_dirs)
  echo "$n folder(s) newly left out of Time Machine"
}

perf_maint_kb() { df -k "$HOME" 2>/dev/null | awk 'NR==2{print $4+0}'; }

# perf_maint_main [--yes] [--auto] [--json]
perf_maint_main() {
  local yes=0 auto=0 a plan id what ok before after steps='[]' lock="$PERF_DIR/maint.lock" out
  for a in "$@"; do case "$a" in --yes) yes=1 ;; --auto) auto=1 ;; --json) json=1 ;; *) echo "Usage: deploys perf maint [--yes] [--json]" >&2; return 2 ;; esac; done
  plan="$(perf_maint_plan)"
  if [ "$yes" = 0 ]; then
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$plan" | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t") | {id: .[0], what: .[1]}) | {plan: .}'
    else
      echo "Routine upkeep (the perf agent runs it once a week; --yes now):"
      if [ -z "$plan" ]; then echo "  nothing to do on this Mac"; else printf '%s\n' "$plan" | sed 's/^[^	]*	/  /'; fi
    fi
    return 0
  fi
  mkdir -p "$PERF_DIR" || return 1
  # job_lock (lib/x-joblock.sh): the lock of a run that died is taken over by rename (one of two runs wins), and a living run
  # keeps it. It was rm -rf and mkdir: two runs could delete each other's lock and both go on.
  declare -F job_lock >/dev/null || . "${BASH_SOURCE[0]%/*}/x-joblock.sh"
  if ! job_lock "$lock"; then
    a="$(cat "$lock/pid" 2>/dev/null)"; echo "perf maint runs already${a:+ (pid $a)}." >&2; return 1
  fi
  before="$(perf_maint_kb)"
  { printf '%s perf maint%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$([ "$auto" = 1 ] && echo " (agent)")"; } >> "$PERF_DIR/maint.log"
  while IFS="$(printf '\t')" read -r id what; do
    [ -n "$id" ] || continue
    if perf_maint_step "$id" </dev/null >> "$PERF_DIR/maint.log" 2>&1; then ok=true; else ok=false; fi
    echo "  $id $([ "$ok" = true ] && echo ok || echo failed)" >> "$PERF_DIR/maint.log"
    steps="$(jq -c --arg i "$id" --arg w "$what" --argjson o "$ok" '. + [{id: $i, what: $w, ok: $o}]' <<<"$steps")"
  done <<<"$plan"
  after="$(perf_maint_kb)"
  out="$(jq -nc --argjson t "$(perf_now)" --argjson s "$steps" --argjson b "${before:-0}" --argjson a "${after:-0}" \
    '{time: $t, steps: $s, freedKB: (if $a > $b then $a - $b else 0 end)}')"
  echo "$out" > "$PERF_DIR/maint.json.$$" && mv -f "$PERF_DIR/maint.json.$$" "$PERF_DIR/maint.json"
  job_unlock "$lock"
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r '"Routine upkeep done: " + ([.steps[] | "\(.id) \(if .ok then "ok" else "failed" end)"] | join(", ")) + ", about \(.freedKB / 1048576 * 10 | round / 10) GB freed. Log: ~/.config/deploys/perf/maint.log"' <<<"$out"; fi
}

# For the perf agent: due every everyDays while green and enabled; detached at the lowest priority.
perf_maint_due() {
  local c last now
  c="$(perf_maint_conf)"; [ "$(jq -r .enabled <<<"$c")" = true ] || return 1
  [ "$(jq -r '.level // ""' "$PERF_DIR/status.json" 2>/dev/null)" = green ] || return 1
  # The lock of a run that died (a restart) does not count: `perf maint` takes it over, but nothing started it any more.
  ! job_locked "$PERF_DIR/maint.lock" || return 1
  now="$(perf_now)"; last="$(jq -r '.time // 0' "$PERF_DIR/maint.json" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  # Once checked per hour, so a missing or broken maint.json does not start it every minute.
  [ $(( now - $(perf_stamp last-maint-check) )) -ge 3600 ] || return 1
  echo "$now" > "$PERF_DIR/last-maint-check"
  [ $(( now - last )) -ge "$(jq -r '.everyDays * 86400 | floor' <<<"$c")" ]
}
perf_maint_tick() {
  perf_maint_due || return 0
  [ -n "${SELF:-}" ] || return 0
  disk_detach /dev/null perf maint --yes --auto
  return 0
}
