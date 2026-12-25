# shellcheck shell=bash
# shellcheck disable=SC2154 # only, excl, platf and maxn (narrow_list and its neighbours) are the caller's: deploy-changed, plan
# lib/names.sh: the names for tab completion and lookups (remember_names), sourced by deploys.

# Names for tab completion and lookups, kept up to date by every list read: `names` (one per
# line, read by the completion scripts already in people's shell profiles, and by `ignore`), names-shared (platform:name of
# the names two hosts share, for completion) and
# names.json ([{name, platform, id, repo when known}], read by lookup). A project with a root folder also keeps
# rootDir and rootAt (when it was read), for roots_cached in lib/risk.sh.
remember_names() {  # remember_names <p>, the list on stdin
  # In names.json this provider's entries are replaced by the fresh list, so a deleted project
  # goes with the next read; `names` is made from names.json (it used to keep every name for ever).
  # Two providers' lists are read at the same time: each writes its own temp file, and a lost
  # race only costs a name until the next read, never the list itself.
  # Two jq that write straight to the temp file (it was 3 jq, grep, sort and 2 mktemp).
  local p="$1" t="$CONFIG_DIR/names.$$.$RANDOM" n="$CONFIG_DIR/names.json" nj="$CONFIG_DIR/names.json" locked=""
  # Read, change and write under a short lock: two providers read in parallel no longer overwrite each other's entries
  # (without the lock, as before, a lost race only costs a name until the next read).
  ! file_lock "$nj" 10 || locked=1
  [ -f "$n" ] || n=/dev/null
  # Both are read raw, so a broken one counts as [] and cannot spoil the other.
  jq -cn --arg p "$p" --rawfile l /dev/stdin --rawfile n "$n" '
    def arr: (try fromjson catch []) | if type == "array" then . else [] end;
    ($l | arr) as $l | $n | arr
    | map(select(.platform != $p)) + ($l | map({name, platform:$p, id:(.id // .name)} + (if (.repo | type) == "string" then {repo} else {} end)
        + (if (.rootDir | type) == "string" and .rootDir != "" then {rootDir, rootAt:(now | floor)} else {} end)))' \
    > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names.json" 2>/dev/null
  # Only plain names: the completion scripts read `names`, and a name like $(cmd) from a platform
  # list must never reach a shell. Each character is looked up in $ok (A-Z a-z 0-9 ._:@ +,=-):
  # test() with a regex for every name is many times slower. A name with a line break fails whole.
  jq -r '([range(128)] | map(false)) as $f
    | (reduce ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:@ +,=-" | explode[]) as $c ($f; .[$c] = true)) as $ok
    | [.[]? | .name | strings | select(length > 0 and all(explode[]; $ok[.] == true) and any(explode[]; ($ok[.] == true) and (. == 46 or . == 95 or . == 45 or . == 58 or . == 64 or . == 32 or . == 43 or . == 44 or . == 61 | not)))] | unique | .[]' \
    "$CONFIG_DIR/names.json" > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names" 2>/dev/null
  # A name two hosts share, also as platform:name. A file of its own, for the completion only: `names` is a list of
  # projects to `owners`, `snooze` and `ignore`.
  jq -r 'def plain: strings | select(length > 0 and (explode | all(. < 128)) and test("^[A-Za-z0-9._:@ +,=-]+$") and test("[A-Za-z0-9]"));
    [[.[]? | select(.name | plain) | {name, platform}] | group_by(.name)[] | select((map(.platform) | unique | length) > 1) | .[] | "\(.platform):\(.name)"] | unique | .[]' \
    "$CONFIG_DIR/names.json" > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names-shared" 2>/dev/null
  [ ! -e "$t" ] || rm -f "$t"
  [ -z "$locked" ] || file_unlock "$nj"
  return 0
}

# narrow_check <changed list JSON>: a name of --only or --exclude that no list ever had is a typo: said, never ignored
# (a mistyped --exclude would deploy the project). Uses the arrays only and excl, and names.json.
narrow_check() {
  local n known nf="$CONFIG_DIR/names.json"
  # Without names.json (a first run) the list read now is all there is to check against.
  [ -s "$nf" ] || nf=/dev/null
  # The list comes on stdin: a long one does not fit in one argument. When it cannot be read, that is said.
  known="$(printf '%s' "$1" | jq -r --slurpfile s "$nf" '(($s[0] // []) + .) | .[] | .name, "\(.platform):\(.name)"' 2>/dev/null)" \
    || { echo "Warning: the names of --only and --exclude could not be checked for typos (names.json unreadable)" >&2; return 0; }
  [ -n "$known" ] || return 0
  for n in ${only[@]+"${only[@]}"} ${excl[@]+"${excl[@]}"}; do
    grep -qxF -- "$n" <<<"$known" || die "No project named \"$n\" was seen (--only and --exclude take names as deploys changed shows them). Nothing was started."
  done
}
# narrow_list <changed list JSON>: what --only, --exclude, --platform and --max leave (only, excl, platf, maxn).
narrow_list() {
  jq -c \
    --argjson only "$(printf '%s\n' ${only[@]+"${only[@]}"} | jq -R . | jq -sc 'map(select(. != ""))')" \
    --argjson ex "$(printf '%s\n' ${excl[@]+"${excl[@]}"} | jq -R . | jq -sc 'map(select(. != ""))')" \
    --arg plat "$platf" --argjson max "$maxn" \
    'def named($l): [.name, "\(.platform):\(.name)"] as $k | any($k[]; . as $x | $l | index($x) != null);
     [.[] | select((($only | length) == 0 or named($only)) and (named($ex) | not) and ($plat == "" or .platform == $plat))]
     # --max keeps the projects that have waited longest (oldest first), not the first ones by name.
     | if $max > 0 then (sort_by(.oldestPendingAt // 9999999999999) | .[0:$max]) else . end' <<<"$1"
}

# The integrations pass a project's display name, but Koyeb, Railway, Northflank and others take ids: the
# name is looked up here (<p>_has) and SVC_ID set. An unknown or ambiguous name ends the command.
# Verbs that take no service, and options or nothing in its place, pass as they are.
resolve_service() {  # resolve_service <provider> <verb> <name or id>
  local rc=0 said err
  SVC_ID="$3"
  case "$2:$3" in
    *:|*:-*) return 0 ;;
    deploy:*|deploy_json:*|rollback:*|cancel:*|status:*|latest:*|logs:*|url:*|history:*) ;;
    *) return 0 ;;
  esac
  case "$1" in
    koyeb) [[ "$3" =~ ^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$ ]] && return 0 ;;
    railway) railway_ids "$3" && return 0 ;;
    northflank) northflank_valid "$3" && return 0 ;;
    azureswa) azureswa_id "$3" && return 0 ;;
    cloudrun) cloudrun_id "$3" && return 0 ;;
    clevercloud) [[ "$3" =~ ^app_[A-Za-z0-9-]+$ ]] && return 0 ;;
    platformsh) [[ "$3" =~ ^[a-z0-9]{13}$ ]] && return 0 ;;
    *) return 0 ;;
  esac
  err="$(mktemp)"
  SVC_ID="$("${1}_has" "$3" 2>"$err")" || rc=$?
  said="$(cat "$err")"; rm -f "$err"
  [ "$rc" != 2 ] || die "$(meta_str "$1" label) could not be asked about \"$3\" (network or login); try again${said:+: $said}"
  [ "$rc" = 0 ] && [ -n "$SVC_ID" ] || die "${said:-No $(meta_str "$1" label) $(meta_str "$1" noun) named \"$3\"}"
}

# Why a project is ignored and until when (`deploys ignore --for/--until`): {name: {reason?, since, until?}}.
# ignored.json stays the list everything reads; this file only adds to it.
ignore_notes_file() { echo "$CONFIG_DIR/ignore-notes.json"; }
ignore_now() { case "${DEPLOYS_TESTING:-}:${DEPLOYS_NOW:-}" in 1:*[!0-9]*|1:) date +%s ;; 1:*) echo "$DEPLOYS_NOW" ;; *) date +%s ;; esac; }
ignore_notes() {
  local n; n="$(ignore_notes_file)"
  { [ -s "$n" ] && jq -ce 'select(type == "object") | with_entries(select(.value | type == "object"))' "$n" 2>/dev/null; } || echo '{}'
}
# ignore_note <name> <JSON object | null>: sets or drops one note. The caller holds the lock of ignored.json.
ignore_note() {
  [ "$2" != null ] || [ -s "$(ignore_notes_file)" ] || return 0  # nothing to drop: no file for it
  local all; all="$(ignore_notes | jq -c --arg n "$1" --argjson v "$2" 'if $v == null then del(.[$n]) else .[$n] = $v end')" || return 1
  printf '%s\n' "$all" | atomic_write "$(ignore_notes_file)"
}
# ignore_expire: takes the names whose time is over out of ignored.json. Run at every start, so that whatever
# reads that file (team mode, the nightly job, the integrations) sees them counted again. Busy: the next run does it.
ignore_expire() {
  local f="$CONFIG_DIR/ignored.json" gone rest now
  [ -s "$(ignore_notes_file)" ] && command -v jq >/dev/null 2>&1 || return 0
  now="$(ignore_now)"
  gone="$(ignore_notes | jq -c --argjson now "$now" '[to_entries[] | select((.value.until | type) == "number" and .value.until <= $now) | .key]')" || return 0
  [ "$gone" != "[]" ] || return 0
  file_lock "$f" 10 || return 0
  if rest="$(jq -c --argjson g "$gone" 'if type == "array" then . - $g else error("no list") end' "$f" 2>/dev/null)" && printf '%s\n' "$rest" | atomic_write "$f"; then
    rest="$(ignore_notes | jq -c --argjson g "$gone" 'reduce $g[] as $k (.; del(.[$k]))')" && printf '%s\n' "$rest" | atomic_write "$(ignore_notes_file)"
    ! declare -F team_eff_forget >/dev/null || team_eff_forget
  fi
  file_unlock "$f"
  return 0
}

# left_out_names: the projects `changed` leaves out, as a JSON list: ignored (deploys ignore, or the shared team files)
# and snoozed. A damaged ignored.json is said and fails.
left_out_names() {
  local ign="$CONFIG_DIR/ignored.json" ignl=""  # a read writes no file: without one nothing is left out
  if [ -s "$ign" ] && ! jq -e 'type == "array"' "$ign" >/dev/null 2>&1; then
    echo "Error: $ign is damaged (no JSON list): fix it or move it away (deploys ignore --list)." >&2; return 1
  fi
  # With team mode: what the shared files leave out too, unless this Mac counts it again.
  if team_on; then ignl="$(team_ignored 2>/dev/null)" || ignl=""; fi
  [ -n "$ignl" ] || ignl="$(jq -c . "$ign" 2>/dev/null || echo '[]')"; ! declare -F snooze_names >/dev/null || ignl="$(snooze_names "$ignl")"  # + deploys snooze
  printf '%s\n' "$ignl"
}
# mark_left_out <names JSON>: stdin is the project list; a left-out one gets ignored:true and counts as unchanged.
mark_left_out() {
  jq --argjson ign "$1" 'map(if ((.name as $n | $ign | index($n)) or ("\(.platform):\(.name)" as $q | $ign | index($q))) then . + {ignored:true, changed:false} else . end)'
}
# status_counts <marked list JSON>: the closing line of `deploys status`; projects of unknown state are named, as `changed` does.
status_counts() {
  local unknown
  unknown="$(echo "$1" | jq -r 'map(select(.ignored | not))' | jq -r "$UNKNOWN_RULE"' | .[] | "  \(.platform) \(.name): state unknown"')"
  [ -z "$unknown" ] || echo "$unknown" >&2
  echo "$1" | jq -r --argjson u "$(grep -c . <<<"$unknown")" '"\(map(select(.building)) | length) building, \(map(select(.changed)) | length) with changes\(if $u > 0 then ", \($u) unknown" else "" end)."'
}

# status_watch <seconds> <no-github: 1 or empty>: `deploys status --watch`, until Ctrl-C.
status_watch() {
  local every="$1" nogh="$2" gat gsaid tty g out last
  # GitHub is asked at the start and then about every 100 s, whatever the interval; in between its last
  # "with changes" stays in the closing line, with its age. A terminal is drawn over in place (cursor home,
  # the rest of each line and of the screen cleared), not cleared first, which flickers.
  gat=""; gsaid=""; tty=""; [ -t 1 ] && [ "${TERM:-}" != dumb ] && tty=1
  [ -z "$tty" ] || printf '\033[H\033[2J'
  while :; do
    g="$nogh"; [ -n "$g" ] || [ -z "$gat" ] || [ $((SECONDS - gat)) -ge 100 ] || g=1
    out="$("$SELF" status ${g:+--no-github} 2>&1)" || true   # asked first, so the old table stays while it loads
    last="${out##*$'\n'}"
    if [ -z "$g" ]; then gat=$SECONDS; gsaid="$(printf '%s\n' "$last" | sed -n 's/^[0-9]* building, \(.*\)\.$/\1/p')"
    elif [ -z "$nogh" ] && [ -n "$gsaid" ]; then case "$last" in *" building.") out="${out%.}, $gsaid (GitHub $((SECONDS - gat)) s ago)." ;; esac
    fi
    if [ -n "$tty" ]; then printf '\033[H%s\033[K\n\033[J' "${out//$'\n'/$'\033[K\n'}"   # a pipe or file gets no control characters
    else printf '%s\n' "$out"; fi
    sleep "$every"
  done
}
