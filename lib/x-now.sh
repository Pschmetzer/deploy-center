# shellcheck shell=bash
# lib/x-now.sh — why a project waits (`deploys changed --why`), `deploys now`, the waiting list for tab completion,
# `--only-green-risk`, `deploy --ref` and `watch --notify/--then`. Sourced by deploys.
# x-command: now | one look: what waits, what fails, speed mode and the disk in five lines | deploys now [--json]

# changed_why: stdin is the list of `deploys changed`; each project gets why {code, text, fix}: the first thing that
# stands between it and production. Reads only.
changed_why() {
  local list obs=false win='{}' sp=false
  list="$(cat)"
  [ ! -e "$CONFIG_DIR/readonly" ] || obs=true
  win="$(window_json 2>/dev/null)" || win='{}'
  [ -n "$win" ] || win='{}'
  ! declare -F speed_conf >/dev/null || ! speed_conf 2>/dev/null | jq -e '.on == true and .deploy == true' >/dev/null 2>&1 || sp=true
  ! declare -F rules_on >/dev/null || ! rules_on || list="$(with_rules "$list")"
  ! declare -F af_rule >/dev/null || af_rule
  jq -c --argjson obs "$obs" --argjson w "$win" --argjson sp "$sp" "
    map(. + {why: (
      if \$obs then {code:\"observer\", text:\"this Mac only watches (observer mode)\", fix:\"deploys readonly off\"}
      elif \$w.denied == true then {code:\"window\", text:(\"deploys are closed: \" + (\$w.reason // \"deploy window\")), fix:\"deploys window next\"}
      elif .rule.then == \"hold\" then {code:\"rule\", text:(\"held by the rule \" + ((.rule.name // \"\") | tostring)), fix:\"deploys rules\"}
      elif ((.phase // \"\") | IN(\"building\", \"queued\")) then {code:\"building\", text:\"a build runs right now\", fix:\"deploys watch \(.name)\"}
      elif (($AUTOFIX_FAILED or $AUTOFIX_REPORT_ONLY) and ((.latestSha // null) == null or .latestSha == .headSha)) then
        {code:\"failed\", text:\"its last build failed at this commit, automatic runs skip it\", fix:\"deploys logs \(.name)\"}
      elif \$sp then {code:\"speed\", text:\"speed mode ships it after the next round that merges something\", fix:\"deploys speed deploy-now --yes\"}
      else {code:\"click\", text:\"waits for you\", fix:\"deploys deploy \(.name)\"} end)})" <<<"$list"
}

changed_why_print() {  # stdin: the rows of changed_why
  jq -r '.[] | [.name, "\(.pendingCommits // "?")", .why.text, .why.fix] | @tsv' | (printf 'PROJECT\tCOMMITS\tWHY\tNEXT\n'; cat) | table
}

# waiting_remember: stdin is the changed list; "name<TAB>commits" per line for `deploys deploy <TAB>`. Only plain
# names (the completion scripts read the file, see remember_names).
waiting_remember() {
  local t="$CONFIG_DIR/waiting.$$"
  jq -r '.[] | select(.name | test("^[A-Za-z0-9._@+=-]+$")) | "\(.name)\t\(.pendingCommits // "?")"' > "$t" 2>/dev/null \
    && mv -f "$t" "$CONFIG_DIR/waiting" 2>/dev/null || rm -f "$t"
  return 0
}

# only_green: for deploy-changed and plan with --only-green-risk: keeps what compares as green; the rest goes to
# $failskip as left out. A pure selection: a single `deploys deploy` is not affected.
only_green() {  # works on the caller's $list and $failskip
  local out
  out="$(jq -c '[.[] | select(.risk.level != "green")]' <<<"$list" | jq -c "map(.risk.level // \"unknown\") as \$l | ($PREVIEW_ROWS)"' | [to_entries[] | .key as $k
      | .value + {action:"would-skip", reason:"risk is \($l[$k]), --only-green-risk takes green only"}]')"
  failskip="$(jq -c --argjson a "$out" '. + $a' <<<"$failskip")"
  list="$(jq -c '[.[] | select(.risk.level == "green")]' <<<"$list")"
}

# ref_sha <platform> <name> <id> <branch>: the newest commit of that branch in the project's repo.
ref_sha() {
  local repo sha
  repo="$(DEPLOYS_ONLY="$2" DEPLOYS_ONLY_ID="$3" "$SELF" "$1" json 2>/dev/null | jq -r --arg p "$2" --arg id "$3" '[.[] | select(.id == $id or .name == $p)][0].repo // empty')"
  [ -n "$repo" ] || die "$2 has no known repo, so --ref cannot find the commit. Give it with --sha."
  [ "$(githost_of "$repo")" = github ] || die "--ref reads branches from GitHub only. For $repo give the commit with --sha."
  sha="$(gh api "repos/$repo/commits/$4" --jq .sha 2>/dev/null)" || sha=""
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || die "No branch or commit \"$4\" in $repo (or GitHub could not be asked). Nothing was started."
  echo "$sha"
}

# watch_then <watch arguments…>: `watch` with --notify (a macOS notification at the end) and --then <command> (run
# after the deploy is live, with DEPLOYS_PROJECT set).
watch_then() {
  local args=() notify="" then_="" rc=0 p="${1:-}" msg
  while [ $# -gt 0 ]; do
    case "$1" in
      --notify) notify=1 ;;
      --then) [ -n "${2:-}" ] || die_usage "--then takes a command"; then_="$2"; shift ;;
      *) args+=("$1") ;;
    esac
    shift
  done
  if [ "${json:-0}" = 1 ]; then "$SELF" --json watch ${args[@]+"${args[@]}"} || rc=$?
  else "$SELF" watch ${args[@]+"${args[@]}"} || rc=$?; fi
  if [ -n "$notify" ]; then
    case "$rc" in 0) msg="$p is live." ;; 1) msg="$p: the deploy failed." ;; 4) msg="$p: still not finished, watch gave up." ;; *) msg="$p: the deploy could not be followed." ;; esac
    af_notify "$msg" >/dev/null 2>&1 || true
  fi
  if [ -n "$then_" ] && [ "$rc" = 0 ]; then DEPLOYS_PROJECT="$p" bash -c "$then_" || rc=$?; fi
  return "$rc"
}

# `deploys now [--json]`: waiting, failing, speed, disk and what to do next.
x_now_main() {
  local list rc=0 fail speed='{}' free days="" fok=true
  [ $# = 0 ] || die "Usage: deploys now [--json]"
  list="$(changed_json 2>/dev/null)" || rc=$?
  nonblank "$list" || list="[]"
  fail="$("$SELF" failing --json 2>/dev/null)" || true
  # No readable answer from `failing` is not "0 failing": it is said as unknown.
  jq -e '(.failing | type) == "number"' <<<"${fail:-}" >/dev/null 2>&1 || { fok=false; fail='{"failing":0,"projects":[]}'; }
  ! declare -F speed_conf >/dev/null || speed="$(speed_conf 2>/dev/null | jq -c '{on:(.on == true), deploy:(.deploy == true)}' 2>/dev/null)" || speed='{}'
  [ -n "$speed" ] || speed='{}'
  free="$(disk_free_kb 2>/dev/null)" || free=0
  ! declare -F disk_history_json >/dev/null || days="$(disk_history_json 2>/dev/null | jq -r '.daysUntilFull // empty' 2>/dev/null)" || days=""
  local out
  out="$(jq -nc --argjson l "$list" --argjson f "$fail" --argjson s "$speed" --argjson free "${free:-0}" --arg days "$days" --argjson fok "$fok" --argjson ok "$([ "$rc" = 0 ] && echo true || echo false)" '
    # Projects of one repo and branch share their waiting commits: counted once, as the app does.
    def repokey: ascii_downcase | sub("^(https://)?(http://)?(git@github\\.com:)?(github\\.com/)?"; "") | sub("/+$"; "") | sub("\\.git$"; "");
    def commits: [to_entries[] | .key as $n | .value | {c: (.pendingCommits // 0),
        k: (if .repo then (.repo | repokey) + "#" + ((.ref // "") | sub("^refs/heads/"; "") | if . == "" then "main" else . end) else "row \($n)" end)}]
      | group_by(.k) | map(map(.c) | max) | add // 0;
    {complete:$ok,
     waiting:{projects:($l | length), commits:($l | commits), names:($l | sort_by(.oldestPendingAt // 9999999999999) | map(.name))},
     failing:{projects:($f.failing // 0), known:$fok, names:[($f.projects // [])[] | .name]},
     speed:$s, disk:{freeKB:$free, daysUntilFull:($days | tonumber? // null)}}')"
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  jq -r 'def names: if length == 0 then "" else " (" + (.[0:3] | join(", ")) + (if length > 3 then ", …" else "" end) + ")" end;
    "Waiting: \(.waiting.projects) project\(if .waiting.projects == 1 then "" else "s" end), \(.waiting.commits) commit\(if .waiting.commits == 1 then "" else "s" end)\(.waiting.names | names)\(if .complete then "" else " – not everything could be read" end)",
    "Failing: \(if .failing.known then "\(.failing.projects)\(.failing.names | names)" else "unknown (deploys doctor)" end)",
    "Speed:   \(if .speed.on == true then "on" + (if .speed.deploy == true then ", ships after merges" else ", merges only" end) else "off" end)",
    "Disk:    \(.disk.freeKB / 1048576 | floor) GB free\(if .disk.daysUntilFull != null then ", full in about \(.disk.daysUntilFull) day\(if .disk.daysUntilFull == 1 then "" else "s" end)" else "" end)",
    "Next:    \(if .failing.known and .failing.projects > 0 then "deploys logs \(.failing.names[0])" elif (.complete | not) or (.failing.known | not) then "deploys doctor" elif .waiting.projects > 0 then "deploys changed --why" else "nothing to do" end)"' <<<"$out"
}

# `deploys changed --watch [--interval 5m] [filters]`: `changed` again and again until Ctrl-C. The first round lists what
# waits; after that only what is new (a project, or a newer commit on its branch) is printed and sent as a notification.
# Every round asks the platforms and GitHub once. Reads only: nothing is ever started.
changed_watch() {
  local every=300 args=() a list rc seen=$'\n' first=1 round=0 new names max=0
  while [ $# -gt 0 ]; do
    a="$1"
    case "$a" in
      --watch) ;;
      --interval) every="$(duration_s "${2:-}")" && [ "$every" -gt 0 ] || die_usage "--interval takes a time like 90s, 5m or 1h"; shift ;;
      --why) die_usage "--why is not part of --watch: run deploys changed --why" ;;
      *) args+=("$a") ;;
    esac
    shift
  done
  [ "${json:-0}" != 1 ] || die_usage "--watch prints lines for a person; for JSON, call deploys changed --json again each time"
  [ "${DEPLOYS_TESTING:-}" != 1 ] || max="${DEPLOYS_WATCH_ROUNDS:-0}"
  while :; do
    rc=0; list="$("$SELF" changed --json ${args[@]+"${args[@]}"})" || rc=$?
    [ "$rc" != 2 ] || exit 2   # a wrong option: said once, not every five minutes
    if ! jq -e 'type == "array"' <<<"${list:-null}" >/dev/null 2>&1; then
      echo "$(date '+%H:%M') could not read what has changes; asked again in a while." >&2
    else
      # One line per waiting project: key (platform, name, head commit), then what to say about it.
      new="$(jq -r '.[] | ["\(.platform):\(.name)@\(.headSha // .pendingCommits // "")",
          "\(.name) (\(.platform)): \(.pendingCommits // "?") commit\(if .pendingCommits == 1 then "" else "s" end) waiting\(if (.headMsg // "") == "" then "" else ", newest: \(.headMsg | split("\n")[0] | .[0:60])" end)", .name] | @tsv' <<<"$list" \
        | while IFS=$'\t' read -r key line name; do case "$seen" in *$'\n'"$key"$'\n'*) ;; *) printf '%s\t%s\t%s\n' "$key" "$line" "$name" ;; esac; done)"
      if [ -n "$new" ]; then
        printf '%s\n' "$new" | cut -f2 | sed "s/^/$(date '+%H:%M') /"
        seen="$seen$(printf '%s\n' "$new" | cut -f1)"$'\n'
        if [ "$first" = 0 ]; then
          names="$(printf '%s\n' "$new" | cut -f3 | paste -sd, - | sed 's/,/, /g')"
          af_notify "New changes waiting: $names" >/dev/null 2>&1 || true
        fi
      elif [ "$first" = 1 ]; then echo "Nothing waits now."
      fi
      first=0
    fi
    round=$((round + 1)); [ "$max" = 0 ] || [ "$round" -lt "$max" ] || return 0
    sleep "$every"
  done
}
