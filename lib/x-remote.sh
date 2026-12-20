# shellcheck shell=bash
# lib/x-remote.sh — `deploys remote`: what the iPhone app may ask this Mac to do, checked here before anything runs
# (docs/REMOTE.md). The phone signs a command with a key of its Secure Enclave and hands it over through the iCloud
# Keychain; the Mac app passes the item on to `deploys remote exec` on stdin. Nothing here trusts the transport.
#
#   deploys remote verbs [--json]                      every verb a phone may send: class, arguments, the command it becomes
#   deploys remote exec [--json] [--dry-run]           one envelope on stdin: {"c":"<canonical command>","s":"<base64 DER signature>"}
#   deploys remote fingerprint                         a public key (PEM) on stdin → its fingerprint (SHA-256 of the DER, hex, groups of 4)
#   deploys remote pair <device> --name <name> --fingerprint <fp>   the public key (PEM) on stdin; only with the fingerprint the user confirmed
#   deploys remote devices [--json] | unpair <device>  the paired phones (key kept on this Mac only), remove one
#   deploys remote classes [--json] | set <class> on|off   read, session, ops (default on); live, shell, screen, control (default off)
#   deploys remote screen grant|revoke|status|note     the Mac screen on the iPhone: a 60 s request (class screen), end it, a journal line
#   deploys remote journal [--last N] [--json]         what was asked and what happened
#
# The command (one JSON object, keys sorted, no spaces, never a secret): {v:1, id, dev, seq, iat, exp, verb, args, pin}.
# Checked in this order: the signature over the exact bytes of "c", the device, version, time (exp at most 5 minutes
# after iat, not past, iat not in the future), seq above the last of that device, an id not seen, the class switched on,
# the verb, its arguments (fixed shapes, no free argument), and for `live` a pin {project, sha} that matches the arguments,
# an open deploy window and no secret in the waiting lines. Then a fixed argv for `deploys` runs (no shell). Never over the
# channel, whatever is sent: `speed set deploy on`, `autoship on`, `readonly off`, anything not in `verbs`.
# The exit code is 0 whenever a result was printed (the state says the rest), so a caller reads the JSON, not the code.
# Result (JSON): {id, state: done|failed|rejected|dry-run, reason, exit, argv, output} — output masked and cut at 4000 characters (24000 for `diagnose`, the bundle of harmless reads).
# Tests (DEPLOYS_TESTING=1 only): DEPLOYS_REMOTE_NOW (epoch), DEPLOYS_REMOTE_SELF (a stand-in for deploys).
# Sourced by deploys; uses SELF, CONFIG_DIR, die, die_usage, atomic_write, err_mask, file_lock, file_unlock, json.
# x-command: remote | what the iPhone app may ask this Mac to do: signed commands, fixed verbs, classes you switch on or off | deploys remote verbs|exec [--dry-run]|pair|devices|unpair|classes|journal [--json]

RM_CLASSES="read session start ops dev build live shell screen control"
RM_MAX_AGE=300
RM_SKEW=60
RM_JOBS="prs prs-cloud autofix autofix-persist guard loadguard tasks nightly morning evening"

rm_dir() { echo "$CONFIG_DIR/remote"; }
rm_testing() { [ "${DEPLOYS_TESTING:-}" = 1 ]; }
rm_now() { if rm_testing && [ -n "${DEPLOYS_REMOTE_NOW:-}" ]; then echo "$DEPLOYS_REMOTE_NOW"; else date +%s; fi; }
rm_self() { if rm_testing && [ -n "${DEPLOYS_REMOTE_SELF:-}" ]; then echo "$DEPLOYS_REMOTE_SELF"; else echo "$SELF"; fi; }

# --- the verbs ---------------------------------------------------------------------------------------------------------
# rm_verb_info <verb>: "<class> <argument names, comma separated or ->" or nothing for an unknown verb.
rm_verb_info() {
  case "$1" in
    status|list|changed|prs|speed.status|freeze.status|phone-feed|jobs) echo "read -" ;;
    doctor|perf.status|failing|sim.status|local-sessions|remote.journal|diagnose) echo "read -" ;;
    why|explain|error-kind) echo "read project" ;;
    logs) echo "read project,lines" ;;
    session.list) echo "session -" ;;
    session.show|session.stop) echo "session session" ;;
    session.send) echo "session session,text" ;;
    session.new) echo "start repo,place,model,text" ;;
    session.counts|session.waiting|session.today|docker.ps|dev.list) echo "read -" ;;
    git.status) echo "read project" ;;
    docker.logs) echo "read container,lines" ;;
    pr.show) echo "read slug,number" ;;
    session.archive) echo "session session" ;;
    pr.merge) echo "ops slug,number" ;;
    git.pull|git.stash) echo "dev project,sha" ;;
    git.switch) echo "dev project,sha,branch" ;;
    docker.start|docker.stop) echo "dev container" ;;
    dev.start) echo "dev project,port" ;;
    dev.stop) echo "dev project" ;;
    build.testflight|build.install-mac) echo "build project,sha" ;;
    prs.run|speed.on|speed.off|sim.test|feed.refresh) echo "ops -" ;;
    control.abort) echo "ops session" ;;
    autofix.dismiss) echo "ops platform,project" ;;
    jobs.set) echo "ops name,state" ;;
    shell.run) echo "shell command" ;;
    screen.open|screen.close) echo "screen -" ;;
    deploy) echo "live project,sha" ;;
    rollback) echo "live project,id" ;;
    *) return 1 ;;
  esac
}
RM_VERBS="status list changed prs speed.status freeze.status phone-feed jobs doctor perf.status failing sim.status local-sessions remote.journal diagnose why explain error-kind logs session.list session.show session.send session.new session.stop session.counts session.waiting session.today session.archive git.status git.pull git.switch git.stash docker.ps docker.logs docker.start docker.stop dev.start dev.stop dev.list pr.show pr.merge build.testflight build.install-mac prs.run speed.on speed.off sim.test feed.refresh control.abort autofix.dismiss jobs.set shell.run screen.open screen.close deploy rollback"

# rm_argv <verb> <args JSON>: the fixed argv (one word a line, after "deploys"); the text of a message is not in it (stdin).
rm_argv() {
  local a="$2" s p x
  s="$(jq -r '.session // empty' <<<"$a")"; p="$(jq -r '.project // empty' <<<"$a")"
  case "$1" in
    status) printf '%s\n' status --json --no-github ;;
    list) printf '%s\n' list --json ;;
    changed) printf '%s\n' changed --json ;;
    prs) printf '%s\n' prs --json ;;
    speed.status) printf '%s\n' speed status --json ;;
    freeze.status) printf '%s\n' freeze status --json ;;
    phone-feed) printf '%s\n' phone-feed --json ;;
    jobs) printf '%s\n' jobs --json ;;
    doctor) printf '%s\n' doctor ;;
    perf.status) printf '%s\n' perf status --json ;;
    failing) printf '%s\n' failing ;;
    sim.status) printf '%s\n' sim status --json ;;
    local-sessions) printf '%s\n' local-sessions --json ;;
    remote.journal) printf '%s\n' remote journal --last 30 --json ;;
    diagnose) printf '%s\n' diagnose ;;
    why) printf '%s\n' why "$p" --json ;;
    explain) printf '%s\n' explain "$p" ;;
    error-kind) printf '%s\n' error-kind "$p" --json ;;
    logs) printf '%s\n' logs "$p" "$(jq -r '.lines' <<<"$a")" ;;
    control.abort) printf '%s\n' control abort "$s" --yes ;;
    feed.refresh) printf '%s\n' phone-feed --refresh-all --json ;;
    session.list) printf '%s\n' control list --json ;;
    session.show) printf '%s\n' control show "$s" --json ;;
    session.send) printf '%s\n' control send "$s" --stdin ;;
    session.new) printf '%s\n' dispatch start "$(jq -r '.repo' <<<"$a")" --place "$(jq -r '.place' <<<"$a")" --model "$(jq -r '.model' <<<"$a")" --stdin --yes ;;
    session.counts) printf '%s\n' control count --json ;;
    session.waiting) printf '%s\n' waiting-sessions --json ;;
    session.today) printf '%s\n' desktop-sessions today --json ;;
    session.archive) printf '%s\n' desktop-sessions archive "$s" ;;
    git.status|git.pull|git.stash|dev.stop) printf '%s\n' remote tool "${1//./-}" "$p" ;;
    git.switch) printf '%s\n' remote tool git-switch "$p" "$(jq -r '.sha' <<<"$a")" "$(jq -r '.branch' <<<"$a")" ;;
    docker.ps|dev.list) printf '%s\n' remote tool "${1//./-}" ;;
    docker.logs) printf '%s\n' remote tool docker-logs "$(jq -r '.container' <<<"$a")" "$(jq -r '.lines' <<<"$a")" ;;
    docker.start|docker.stop) printf '%s\n' remote tool "${1//./-}" "$(jq -r '.container' <<<"$a")" ;;
    dev.start) printf '%s\n' remote tool dev-start "$p" "$(jq -r '.port' <<<"$a")" ;;
    pr.show|pr.merge) printf '%s\n' remote tool "${1//./-}" "$(jq -r '.slug' <<<"$a")" "$(jq -r '.number' <<<"$a")" ;;
    build.testflight|build.install-mac) printf '%s\n' remote tool "${1//./-}" "$(jq -r '.sha' <<<"$a")" ;;
    session.stop) printf '%s\n' control send "$s" --stop --stdin ;;
    prs.run) printf '%s\n' prs run --yes ;;
    speed.on) printf '%s\n' speed on ;;
    speed.off) printf '%s\n' speed off ;;
    sim.test) printf '%s\n' sim test --yes ;;
    autofix.dismiss) printf '%s\n' autofix dismiss "$(jq -r '.platform' <<<"$a")" "$p" ;;
    jobs.set) printf '%s\n' jobs "$(jq -r '.name' <<<"$a")" "$(jq -r '.state' <<<"$a")" ;;
    screen.open) printf '%s\n' remote screen grant ;;
    screen.close) printf '%s\n' remote screen revoke ;;
    shell.run) printf '%s\n' /bin/bash -c "$(jq -r '.command' <<<"$a")" ;;
    deploy) printf '%s\n' deploy "$p" --sha "$(jq -r '.sha' <<<"$a")" --yes ;;
    rollback) x="$(jq -r '.id' <<<"$a")"; printf '%s\n' rollback "$p" "$x" --yes ;;
  esac
}

# rm_arg_ok <name> <value>: the shape of each argument; none starts with "-" or holds a space, a quote or a shell character.
rm_arg_ok() {
  case "$1" in
    session) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$ ]] ;;
    project|platform) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._:@/-]{0,99}$ ]] ;;
    sha) [[ "$2" =~ ^[0-9a-f]{7,40}$ ]] ;;
    id) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$ ]] ;;
    name) case " $RM_JOBS " in *" $2 "*) true ;; *) false ;; esac ;;
    lines) [ "$2" = 50 ] || [ "$2" = 100 ] || [ "$2" = 200 ] ;;
    branch) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]{0,99}$ ]] && [[ "$2" != *..* ]] && [[ "$2" != */ ]] ;;
    container) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$ ]] ;;
    number) [[ "$2" =~ ^[0-9]{1,6}$ ]] ;;
    port) [[ "$2" =~ ^[3-5][0-9]{3}$ ]] ;;
    slug) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,38}/[A-Za-z0-9._-]{1,100}$ ]] ;;
    repo) [[ "$2" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,79}$ ]] ;;
    place) [ "$2" = local ] || [ "$2" = cloud ] ;;
    model) [ "$2" = haiku ] || [ "$2" = sonnet ] || [ "$2" = opus ] ;;
    state) [ "$2" = on ] || [ "$2" = off ] ;;
    command) [ -n "$2" ] && [ "$(jq -rn --arg t "$2" '$t | length')" -le 500 ] ;;
    text) [ -n "$2" ] && [ "$(jq -rn --arg t "$2" '$t | length')" -le 2000 ] ;;
    *) false ;;
  esac
}

# --- classes, devices, journal -------------------------------------------------------------------------------------
rm_class_on() {  # rm_class_on <class>
  local v; v="$(jq -r --arg c "$1" '.[$c] | if . == null then empty else tostring end' "$(rm_dir)/classes.json" 2>/dev/null)"
  if [ -n "$v" ]; then [ "$v" = true ]; else [ "$1" != live ] && [ "$1" != start ] && [ "$1" != dev ] && [ "$1" != build ] && [ "$1" != shell ] && [ "$1" != screen ] && [ "$1" != control ]; fi
}
rm_classes_json() {
  local c o="{}"
  for c in $RM_CLASSES; do if rm_class_on "$c"; then o="$(jq -c --arg c "$c" '. + {($c): true}' <<<"$o")"; else o="$(jq -c --arg c "$c" '. + {($c): false}' <<<"$o")"; fi; done
  echo "$o"
}
rm_fp() {  # the fingerprint of a public key on stdin
  local der h
  der="$(mktemp)" || return 1
  if openssl pkey -pubin -outform DER > "$der" 2>/dev/null && [ -s "$der" ]; then
    h="$(openssl dgst -sha256 "$der" | sed 's/^.*= *//')"; rm -f "$der"
    printf '%s\n' "$h" | sed 's/\(....\)/\1 /g; s/ $//'
  else rm -f "$der"; return 1; fi
}
rm_dev_ok() { [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,63}$ ]]; }
rm_dev_file() { echo "$(rm_dir)/devices/$1.json"; }
rm_seq_set() {  # rm_seq_set <device> <seq>
  local f t; f="$(rm_dev_file "$1")"
  t="$(jq -c --argjson s "$2" '.seq = $s' "$f")" && printf '%s\n' "$t" | atomic_write "$f"
}
rm_journal() {  # rm_journal <id> <dev> <verb> <state> <reason>
  local f; f="$(rm_dir)/journal.jsonl"
  ( umask 077; mkdir -p "$(rm_dir)"; jq -cn --argjson at "$(rm_now)" --arg id "$1" --arg dev "$2" --arg verb "$3" --arg st "$4" --arg why "$5" \
      '{at: $at, id: $id, dev: $dev, verb: $verb, state: $st, reason: $why}' >> "$f"
    if [ "$(wc -l < "$f")" -gt 1200 ]; then tail -n 1000 "$f" | atomic_write "$f"; fi ) 2>/dev/null || true
}
rm_seen() { [ -f "$(rm_dir)/journal.jsonl" ] && jq -e --arg id "$1" 'select(.id == $id)' "$(rm_dir)/journal.jsonl" >/dev/null 2>&1; }

# --- exec ------------------------------------------------------------------------------------------------------------------
# rm_result <id> <state> <reason> [<exit>] [<argv JSON>] [<output>]: prints the result JSON.
rm_result() {
  local out="${6:-}"
  # af_mask over the whole output: err_mask stops at 2000 characters, shorter than what a verb may show
  [ -z "$out" ] || { out="${out:0:${RM_OUT_MAX:-4000}}"
    if declare -F af_mask >/dev/null; then out="$(AF_MASK_SCAN=1 af_mask 2>/dev/null <<<"$out")" || out="(output withheld: it could not be masked)"
    else out="$(err_mask "$out" 2>/dev/null)" || out="(output withheld: it could not be masked)"; fi; }
  jq -cn --arg id "$1" --arg st "$2" --arg why "$3" --argjson ex "${4:-null}" --argjson argv "${5:-null}" --arg out "$out" \
    '{id: $id, state: $st, reason: (if $why == "" then null else $why end), exit: $ex, argv: $argv, output: (if $out == "" then null else $out end)}'
}

# rm_live_checks <verb> <args JSON>: the window and the secrets are asked again here, never taken from the phone.
rm_live_checks() {
  local self o p; self="$(rm_self)"; p="$(jq -r '.project' <<<"$2")"
  o="$("$self" freeze status --json </dev/null 2>/dev/null)" || { echo "the deploy window could not be read"; return 1; }
  if [ "$(jq -r '.closedNow // false' <<<"$o" 2>/dev/null)" = true ]; then echo "the deploy window is closed now"; return 1; fi
  if [ "$1" = deploy ]; then "$self" secrets "$p" --json </dev/null >/dev/null 2>&1 || { echo "the waiting lines of $p look like a secret"; return 1; }; fi
  return 0
}

# rm_bundle: the diagnostic bundle: a fixed list of harmless reads, each cut to 3000 characters (the whole is masked once more by rm_result).
rm_bundle() {
  local line r words
  while IFS= read -r line; do
    printf '== deploys %s\n' "$line"
    read -r -a words <<<"$line"   # the fixed words below, one argument each
    r="$(DEPLOYS_CALLER=remote "$(rm_self)" "${words[@]}" </dev/null 2>&1)" || r="$r
(exit $?)"
    printf '%s\n' "${r:0:3000}"
  done <<'EOF_B'
doctor
perf status --json
failing
status --json --no-github
local-sessions --json
sim status --json
remote journal --last 30 --json
EOF_B
}

# The class shell: a free command of the person, as the person, in the home folder, with a time limit (60 s), no input.
# The rule of this repository that deploy and autoship are never remote-controllable is kept as far as a text can keep it:
# the line is first resolved the way the shell reads it (quotes and backslashes gone, $'…' and $"…" opened, $IFS as a blank,
# lower case), so auto''ship, "auto"ship and auto\ship are all autoship. Then a line is refused when it names those
# settings, or when it builds words at run time in a way the check cannot see: eval, source, a shell reading a pipe or -c,
# xargs, base64/xxd decoding, rev, escapes in $'…' or printf/echo -e, brace lists, ${…} operations, and an expansion glued
# to letters (${a}ship, auto$(…)). This is a best effort, not a wall: a person who switches the class on trusts the phone.
RM_SHELL_TIMEOUT=60
RM_SHELL_MAX=8000
if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_REMOTE_SHELL_TIMEOUT:-}" ]; then RM_SHELL_TIMEOUT="$DEPLOYS_REMOTE_SHELL_TIMEOUT"; fi
rm_shell_norm() {  # rm_shell_norm <command>: the words as the shell would see them, lower case, one blank between them
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]' \
    | sed -e "s/\\\$'/'/g" -e 's/\$"/"/g' -e 's/\${ifs}/ /g' -e 's/\$ifs\([^a-z0-9_]\)/ \1/g' -e 's/\$ifs$/ /' \
    | tr -d "'\"\\\\" | tr -s '[:space:]' ' '
}
rm_shell_check() {  # rm_shell_check <command>: prints why and fails when it is refused
  local lc n r cmd='(^|[;&|({] *|(then|do|else|env|nohup|command|builtin|exec|time|nice|sudo|doas) +)'
  lc="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"; n="$(rm_shell_norm "$1")"
  case "$n" in
    *autoship*|*"speed set deploy"*|*deploy-every*|*deploy-daily*|*"schedule every"*|*"schedule daily"*) echo "a command that turns on automatic deploys is never sent over this channel"; return 1 ;;
  esac
  # A command for deploys itself is written out plainly: no $ expansion, no backtick, no wildcard in it.
  case "$n" in *deploys*|*deploy-center*|*"deploy center"*)
    case "$n" in *'$'*|*'`'*|*'*'*|*'?'*|*'['*) echo "a command for deploys is written out plainly here (no \$, backtick or wildcard)"; return 1 ;; esac ;;
  esac
  # Words built while the line runs, which the check above cannot see. Each rule is one pattern on the resolved line.
  for r in \
    '(^|[^a-z0-9_.-])(eval|source|xargs|rev|base64|base32|xxd|uudecode)([^a-z0-9_-]|$)' \
    '(^|[^a-z0-9_.-])openssl +(base64|enc)' \
    '\| *(ba|z|k|da|c|tc|fi)?sh( |$|[;&|)])' \
    '(^|[^a-z0-9_.-])(ba|z|k|da|c|tc|fi)?sh +(-[a-z]*c|-s|<)' \
    "${cmd}(\\\$|\`)" \
    "${cmd}[^ ;&|]*[*?[]" \
    '(^|[;&|(] *)\. ' \
    '`' \
    '[a-z0-9_]\$' '\$[a-z_][a-z0-9_]*\$' '[})]\$' '[})][a-z0-9_]' \
    '\$\{[^}]*[^a-z0-9_}][^}]*\}' \
    '\{[^ }$][^}]*(,|\.\.)[^}]*\}'; do
    [[ "$n" =~ $r ]] || continue
    echo "the command builds words while it runs (eval, a decoder, a shell reading a pipe, glued expansions ...): write it out plainly"; return 1
  done
  # escapes that become letters: $'\x61', printf '\141', echo -e '\u0061'
  local ansi="[\$]'[^']*[\\]" pf='(printf|echo +-[a-z]*e)[^;&|]*[\\](x[0-9a-f]|[0-7]|u[0-9a-f])'
  if [[ "$lc" =~ $ansi ]] || [[ "$lc" =~ $pf ]]; then
    echo "the command builds words while it runs (eval, a decoder, a shell reading a pipe, glued expansions ...): write it out plainly"; return 1
  fi
  return 0
}
rm_shell_run() {  # rm_shell_run <command>: output cut at RM_SHELL_MAX while it is read; the time limit ends the whole process group
  local d f rcf tf pid hp wd rc=0 m="" cut=""; d="$(mktemp -d)" || return 1
  f="$d/out"; rcf="$d/rc"; tf="$d/timeout"; mkfifo "$d/pipe" || { rm -rf "$d"; return 1; }
  # set -m: each job below gets a process group of its own. The command's group is ended as a whole at the time limit
  # (a `sleep` behind `bash -c`, a pipeline, a child it left behind); the reader is in another group and keeps what it
  # read. Background jobs only, so no job takes a terminal. This runs inside $( ), so the setting does not leak.
  case "$-" in *m*) m=1 ;; esac; set -m
  ( cd "$HOME" 2>/dev/null || cd /
    env -i HOME="$HOME" PATH="$PATH" USER="${USER:-}" LANG="${LANG:-C}" TERM=dumb /bin/bash -c "$1" </dev/null >"$d/pipe" 2>&1
    echo "$?" > "$rcf" ) >/dev/null 2>&1 &
  pid=$!
  # The reader stops at RM_SHELL_MAX + 1 characters: `yes` fills nothing but this much.
  head -c "$((RM_SHELL_MAX + 1))" < "$d/pipe" > "$f" 2>/dev/null &
  hp=$!
  ( sleep "$RM_SHELL_TIMEOUT"; : > "$tf"; kill -TERM -- "-$pid" 2>/dev/null; sleep 2; kill -KILL -- "-$pid" 2>/dev/null ) >/dev/null 2>&1 &
  wd=$!
  wait "$hp" 2>/dev/null
  # Enough output: the rest of the command is not waited for. Otherwise it may still run without output, up to the limit.
  if [ "$(wc -c < "$f" | tr -d ' ')" -gt "$RM_SHELL_MAX" ]; then cut=1; kill -TERM -- "-$pid" 2>/dev/null; fi
  wait "$pid" 2>/dev/null
  kill -TERM -- "-$pid" 2>/dev/null; kill -TERM -- "-$wd" 2>/dev/null; wait "$wd" 2>/dev/null
  [ -n "$m" ] || set +m
  rc="$(cat "$rcf" 2>/dev/null)"; [[ "$rc" =~ ^[0-9]+$ ]] || rc=143
  if [ -n "$cut" ]; then
    head -c "$RM_SHELL_MAX" "$f"; printf '\n(output cut at %s characters)\n' "$RM_SHELL_MAX"
    # ended by SIGPIPE or our TERM because the reader had enough: not a failure of the command
    [ ! -e "$tf" ] && { [ "$rc" = 141 ] || [ "$rc" = 143 ]; } && rc=0
  else cat "$f"; fi
  [ ! -e "$tf" ] || { printf '(ended after %s seconds)\n' "$RM_SHELL_TIMEOUT"; [ "$rc" -ge 128 ] || rc=124; }
  rm -rf "$d"
  return "$rc"
}

x_remote_exec() {
  local dry="$1" env c s id dev seq iat exp ver verb args pin cls info names n now sig canon ok="" argv text="" rc=0 out why dfile last want x v
  env="$(cat)"
  c="$(jq -r 'if type == "object" and (.c | type) == "string" then .c else empty end' <<<"$env" 2>/dev/null)"
  s="$(jq -r 'if type == "object" and (.s | type) == "string" then .s else empty end' <<<"$env" 2>/dev/null)"
  [ -n "$c" ] && [ -n "$s" ] || { rm_result "" rejected "not an envelope {c, s}"; return 0; }
  id="$(jq -r '.id // empty' <<<"$c" 2>/dev/null)"; dev="$(jq -r '.dev // empty' <<<"$c" 2>/dev/null)"
  [[ "$id" =~ ^[A-Za-z0-9-]{8,64}$ ]] || { rm_result "" rejected "no valid id"; return 0; }
  rm_dev_ok "$dev" && [ -f "$(rm_dev_file "$dev")" ] || { rm_result "$id" rejected "unknown device"; return 0; }
  dfile="$(rm_dir)/devices/$dev.pem"
  canon="$(mktemp)"; sig="$(mktemp)"; [ -n "$canon" ] && [ -n "$sig" ] || { rm_result "$id" rejected "no temp file"; return 0; }
  printf '%s' "$c" > "$canon"
  if printf '%s' "$s" | openssl base64 -d -A > "$sig" 2>/dev/null && [ -s "$sig" ] \
     && openssl dgst -sha256 -verify "$dfile" -signature "$sig" "$canon" >/dev/null 2>&1; then ok=1; fi
  rm -f "$canon" "$sig"
  [ -n "$ok" ] || { [ "$dry" = 1 ] || rm_journal "$id" "$dev" "-" rejected "bad signature"; rm_result "$id" rejected "the signature does not fit"; return 0; }
  now="$(rm_now)"
  ver="$(jq -r '.v // empty' <<<"$c")"; seq="$(jq -r '.seq // empty' <<<"$c")"; iat="$(jq -r '.iat // empty' <<<"$c")"; exp="$(jq -r '.exp // empty' <<<"$c")"
  verb="$(jq -r '.verb // empty' <<<"$c")"; args="$(jq -c '.args // {}' <<<"$c")"; pin="$(jq -c '.pin // null' <<<"$c")"
  # one reject helper: the reason is journalled (a replay or a bad time leaves a line) unless this is a dry run
  rm_rej() { [ "$dry" = 1 ] || rm_journal "$id" "$dev" "${verb:-"-"}" rejected "$1"; rm_result "$id" rejected "$1"; return 0; }
  [ "$ver" = 1 ] || { rm_rej "unknown version"; return 0; }
  [[ "$seq" =~ ^[0-9]+$ ]] && [[ "$iat" =~ ^[0-9]+$ ]] && [[ "$exp" =~ ^[0-9]+$ ]] || { rm_rej "seq, iat or exp is not a number"; return 0; }
  [ "$exp" -gt "$now" ] || { rm_rej "the command has expired"; return 0; }
  [ $((exp - iat)) -le "$RM_MAX_AGE" ] && [ "$exp" -gt "$iat" ] || { rm_rej "exp is more than 5 minutes after iat"; return 0; }
  [ "$iat" -le $((now + RM_SKEW)) ] || { rm_rej "iat is in the future"; return 0; }
  last="$(jq -r '.seq // 0' "$(rm_dev_file "$dev")" 2>/dev/null)"; [[ "$last" =~ ^[0-9]+$ ]] || last=0
  [ "$seq" -gt "$last" ] || { rm_rej "seq is not above the last one of this device (replay)"; return 0; }
  ! rm_seen "$id" || { rm_rej "this id was seen before (replay)"; return 0; }
  info="$(rm_verb_info "$verb")" || { rm_rej "unknown verb"; return 0; }
  cls="${info%% *}"; names="${info#* }"
  # the command is fresh and genuine: from here on its seq and id are used up, whatever happens
  [ "$dry" = 1 ] || { rm_seq_set "$dev" "$seq" || { rm_rej "cannot keep the sequence number"; return 0; }; }
  rm_class_on "$cls" || { rm_rej "the class $cls is switched off on this Mac"; return 0; }
  # arguments: exactly the named ones, each of a fixed shape
  n="$(jq -r 'if type == "object" then keys | join(",") else "?" end' <<<"$args")"
  if [ "$names" = - ]; then want=""; else want="$(printf '%s' "$names" | tr ',' '\n' | LC_ALL=C sort | paste -sd, -)"; fi
  [ "$n" = "$want" ] || { rm_rej "the arguments do not fit the verb"; return 0; }
  if [ "$names" != - ]; then
    for x in $(printf '%s' "$names" | tr ',' ' '); do
      v="$(jq -r --arg k "$x" '.[$k] | if type == "string" then . else empty end' <<<"$args")"
      rm_arg_ok "$x" "$v" || { rm_rej "argument $x has no valid value"; return 0; }
    done
  fi
  if [ "$cls" = live ] || [[ ",$names," == *,sha,* ]]; then
    [ "$(jq -c --argjson a "$args" '(.project == $a.project) and (.sha == ($a.sha // $a.id))' <<<"$pin" 2>/dev/null)" = true ] \
      || { rm_rej "the pin (project and sha) does not match the command"; return 0; }
    if [ "$cls" = live ]; then why="$(rm_live_checks "$verb" "$args")" || { rm_rej "$why"; return 0; }; fi
  fi
  if [ "$verb" = shell.run ]; then
    why="$(rm_shell_check "$(jq -r '.command' <<<"$args")")" || { rm_rej "$why"; return 0; }
  fi
  argv="$(rm_argv "$verb" "$args" | jq -R . | jq -sc .)"
  [ "$verb" != shell.run ] || argv='["/bin/bash","-c","(the command)"]'
  if [ "$dry" = 1 ]; then rm_result "$id" dry-run "" null "$argv"; return 0; fi
  case "$verb" in session.send|session.new) text="$(jq -r '.text' <<<"$args")" ;; session.stop) text="Please stop and report." ;; esac
  if [ "$verb" = shell.run ]; then
    out="$(rm_shell_run "$(jq -r '.command' <<<"$args")")" || rc=$?
    # the journal of this class names the command (masked): that is the point of a journal here
    rm_journal "$id" "$dev" "shell.run: $(err_mask "$(jq -r '.command' <<<"$args")" 2>/dev/null | head -c 300)" "$([ "$rc" = 0 ] && echo "done" || echo failed)" "$([ "$rc" = 0 ] || echo "exit $rc")"
    # cut at RM_SHELL_MAX while read; room here for the note that says so
    if [ "$rc" = 0 ]; then RM_OUT_MAX=$((RM_SHELL_MAX + 100)) rm_result "$id" "done" "" 0 "$argv" "$out"; else RM_OUT_MAX=$((RM_SHELL_MAX + 100)) rm_result "$id" failed "exit $rc" "$rc" "$argv" "$out"; fi
    return 0
  fi
  local -a av=(); while IFS= read -r x; do av+=("$x"); done < <(rm_argv "$verb" "$args")
  if [ "$verb" = diagnose ]; then
    out="$(rm_bundle)"; rm_journal "$id" "$dev" "$verb" "done" ""; RM_OUT_MAX=24000 rm_result "$id" "done" "" 0 "$argv" "$out"; return 0
  fi
  out="$(printf '%s' "$text" | DEPLOYS_CALLER=remote DEPLOYS_REMOTE_DEV="$dev" "$(rm_self)" "${av[@]}" 2>&1)" || rc=$?
  if [ "$rc" = 0 ]; then rm_journal "$id" "$dev" "$verb" "done" ""; rm_result "$id" "done" "" 0 "$argv" "$out"
  else rm_journal "$id" "$dev" "$verb" failed "exit $rc"; rm_result "$id" failed "exit $rc" "$rc" "$argv" "$out"; return 0; fi
}

# --- the rest -------------------------------------------------------------------------------------------------------------
x_remote_verbs() {
  local v i rows="[]"
  for v in $RM_VERBS; do i="$(rm_verb_info "$v")"
    rows="$(jq -c --arg v "$v" --arg c "${i%% *}" --arg a "${i#* }" '. + [{verb: $v, class: $c, args: (if $a == "-" then [] else ($a | split(",")) end)}]' <<<"$rows")"
  done
  if [ "${json:-0}" = 1 ]; then echo "$rows"; else jq -r '.[] | "\(.class | (. + "        ")[0:9])\(.verb | (. + "                ")[0:18])\(.args | join(", "))"' <<<"$rows"; fi
}

x_remote_devices() {
  local f rows="[]"
  for f in "$(rm_dir)"/devices/*.json; do [ -f "$f" ] || continue
    rows="$(jq -c --slurpfile d "$f" '. + [$d[0] | {id, name, seq, fingerprint, pairedAt}]' <<<"$rows")"
  done
  if [ "${json:-0}" = 1 ]; then echo "$rows"; else jq -r 'if length == 0 then "No phone is paired." else .[] | "\(.id)  \(.name)  \(.fingerprint)  last seq \(.seq)" end' <<<"$rows"; fi
}

# The screen: `screen.open` (class screen, off by default) only leaves a request that holds 60 seconds; the Mac app then opens its
# listener for that phone, with a one-time token. `screen close` and a revoked device end it. Nothing here starts a listener.
x_remote_screen() {
  local f now; f="$(rm_dir)/screen.json"; now="$(rm_now)"
  case "$1" in
    grant)
      [ -n "${DEPLOYS_REMOTE_DEV:-}" ] && rm_dev_ok "$DEPLOYS_REMOTE_DEV" || die "The screen is opened from the iPhone (deploys remote exec)."
      rm_class_on screen || die "Sharing the screen is switched off on this Mac."
      ( umask 077; mkdir -p "$(rm_dir)" )
      jq -cn --arg d "$DEPLOYS_REMOTE_DEV" --argjson at "$now" --argjson c "$(rm_class_on control && echo true || echo false)" '{dev: $d, at: $at, exp: ($at + 60), control: $c}' | atomic_write "$f" || die "Cannot write the request."
      echo "Screen requested for $DEPLOYS_REMOTE_DEV; the Mac app opens it within 60 seconds." ;;
    revoke) rm -f "$f"; touch "$(rm_dir)/screen.stop" 2>/dev/null; echo "Screen sharing is to end." ;;
    status) if [ -f "$f" ]; then jq -c . "$f"; else echo '{}'; fi ;;
    note*) rm_journal "screen-$now" "${DEPLOYS_REMOTE_DEV:-mac}" "screen: $(err_mask "${1#note }" 2>/dev/null | head -c 200)" "done" ""; echo ok ;;
    *) die_usage "Usage: deploys remote screen grant|revoke|status|note <text>" ;;
  esac
}

# --- the tools of the classes dev and build: fixed actions, one word and fixed-shape arguments each (argv of rm_argv) -------------
rm_repo_dir() { local r; while IFS= read -r r; do [ "${r##*/}" = "$1" ] && { echo "$r"; return 0; }; done < <(repos_list); return 1; }
rm_sha_ok() { local h; h="$(git -C "$1" rev-parse HEAD 2>/dev/null)" || return 1; [ -n "$2" ] && [ "${h#"$2"}" != "$h" ]; }
rm_ip() { local l t; l="$(ipconfig getifaddr en0 2>/dev/null || true)"; t="$(tailscale ip -4 2>/dev/null | head -1 || true)"; [ -z "$l" ] || echo "LAN $l"; [ -z "$t" ] || echo "Tailscale $t"; }
x_remote_tool() {
  local t="${1:-}" d f pid dir log self rc=0
  [ -n "${DEPLOYS_REMOTE_DEV:-}" ] && rm_dev_ok "$DEPLOYS_REMOTE_DEV" || die "These tools run from the iPhone (deploys remote exec)."
  shift || true
  case "$t" in
    git-status|git-pull|git-switch|git-stash|dev-start|dev-stop)
      d="$(rm_repo_dir "${1:-}")" || die "No repo of that name in deploys repos." ;;
  esac
  case "$t" in
    git-status) git -C "$d" status -sb | head -40; git -C "$d" log --oneline -5; echo "HEAD $(git -C "$d" rev-parse HEAD)" ;;
    git-pull) rm_sha_ok "$d" "${2:-}" || die "HEAD is not the commit you saw; read git.status again."; git -C "$d" pull --ff-only 2>&1 | head -20 ;;
    git-switch) rm_sha_ok "$d" "${2:-}" || die "HEAD is not the commit you saw; read git.status again."
      [[ "${3:-}" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]{0,99}$ ]] || die "Not a branch name."; git -C "$d" switch -- "$3" 2>&1 | head -20 ;;
    git-stash) rm_sha_ok "$d" "${2:-}" || die "HEAD is not the commit you saw; read git.status again."
      git -C "$d" stash push -u -m "iphone $(rm_now)" 2>&1 | head -5 ;;
    docker-ps) command -v docker >/dev/null 2>&1 || die "Docker (OrbStack) is not installed."; docker ps -a --format '{{.Names}}  {{.Status}}  {{.Image}}' | head -60 ;;
    docker-logs) command -v docker >/dev/null 2>&1 || die "Docker (OrbStack) is not installed."; docker logs --tail "${2:-50}" -- "${1:-}" 2>&1 ;;
    docker-start|docker-stop) command -v docker >/dev/null 2>&1 || die "Docker (OrbStack) is not installed."; docker "${t#docker-}" -- "${1:-}" 2>&1 ;;
    dev-start)
      [ -f "$d/package.json" ] && jq -e '.scripts.dev' "$d/package.json" >/dev/null 2>&1 || die "$1 has no npm dev script."
      dir="$(rm_dir)/dev"; ( umask 077; mkdir -p "$dir" ); f="$dir/$1.pid"; log="$dir/$1.log"
      if [ -s "$f" ] && kill -0 "$(cat "$f")" 2>/dev/null; then die "The dev server of $1 runs already (deploys remote tool dev-list)."; fi
      ( cd "$d" && umask 077 && exec env PORT="$2" HOST=0.0.0.0 nohup perl -e 'setpgrp(0,0); exec @ARGV' npm run dev </dev/null >"$log" 2>&1 ) >/dev/null 2>&1 &
      echo "$!" > "$f"; sleep 1
      echo "Started $1 on port $2 (PORT and HOST=0.0.0.0 are set; a server that ignores them listens elsewhere: see dev-list)."
      rm_ip | while read -r n a; do echo "$n: http://$a:$2"; done ;;
    dev-stop) f="$(rm_dir)/dev/$1.pid"; [ -s "$f" ] || die "No dev server of $1 was started from the iPhone."
      pid="$(cat "$f")"; [[ "$pid" =~ ^[0-9]+$ ]] && [ "$pid" -gt 1 ] || die "Bad pid file."
      kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true; rm -f "$f"; echo "Stopped the dev server of $1." ;;
    dev-list) for f in "$(rm_dir)"/dev/*.pid; do [ -s "$f" ] || continue; pid="$(cat "$f")"
      if kill -0 "$pid" 2>/dev/null; then echo "${f##*/}  running  $pid"; tail -3 "${f%.pid}.log" 2>/dev/null | cut -c1-200; else echo "${f##*/}  ended"; fi; done; rm_ip ;;
    pr-show) command -v gh >/dev/null 2>&1 || die "gh is not installed."
      gh pr view "$2" --repo "$1" --json title,state,mergeable,headRefName,additions,deletions,changedFiles,statusCheckRollup --jq '"\(.title)\n\(.state) \(.mergeable) \(.headRefName) +\(.additions) -\(.deletions) in \(.changedFiles) files\nchecks: \([.statusCheckRollup[]? | .conclusion // .state] | group_by(.) | map("\(.[0]) \(length)") | join(", "))"' 2>&1 | head -10
      gh pr diff "$2" --repo "$1" 2>&1 | head -150 ;;
    pr-merge) command -v gh >/dev/null 2>&1 || die "gh is not installed."; gh pr merge "$2" --repo "$1" --squash 2>&1 | head -10 ;;
    testflight|install-mac|build-testflight|build-install-mac)
      self="$(cd "$(dirname "$SELF")" && git rev-parse --show-toplevel 2>/dev/null)" || die "deploys does not run from a checkout."
      rm_sha_ok "$self" "${1:-}" || die "The checkout of Deploy Center is not at that commit."
      mkdir -p "$(rm_dir)/build"; log="$(rm_dir)/build/$t.log"
      if [ "$t" = build-testflight ]; then ( cd "$self" && exec nohup bash -c 'ios/build.sh --archive && ios/build.sh --upload' </dev/null >"$log" 2>&1 ) >/dev/null 2>&1 &
      else ( cd "$self" && exec nohup ./build.sh --install </dev/null >"$log" 2>&1 ) >/dev/null 2>&1 &
      fi
      echo "Started ($t); the log is $log on the Mac." ;;
    *) die_usage "deploys remote tool git-status|git-pull|git-switch|git-stash|docker-ps|docker-logs|docker-start|docker-stop|dev-start|dev-stop|dev-list|pr-show|pr-merge|build-testflight|build-install-mac" ;;
  esac
}

x_remote_main() {
  local sub="${1:-}" usage="Usage: deploys remote verbs|exec [--dry-run]|fingerprint|pair <device> --name <n> --fingerprint <fp>|devices|unpair <device>|classes [set <class> on|off]|screen grant|revoke|status|journal [--last N] [--json]"
  [ "$#" = 0 ] || shift
  local dry=0 name="" fp="" want="" a="" pem last=20 w yes=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --dry-run) dry=1 ;;
      --name) name="${2:-}"; shift ;;
      --fingerprint) want="${2:-}"; shift ;;
      --last) last="${2:-20}"; shift ;;
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) a="$a $1" ;;
    esac
    shift
  done
  a="${a# }"
  case "$sub" in
    verbs) x_remote_verbs ;;
    exec) x_remote_exec "$dry" ;;
    fingerprint) rm_fp || die "That is not a public key (PEM)." ;;
    pair)
      rm_dev_ok "$a" || die_usage "The device id takes letters, digits and dashes. $usage"
      [ -n "$name" ] && [ "${#name}" -le 60 ] || die_usage "--name takes a name up to 60 characters. $usage"
      pem="$(cat)"; fp="$(printf '%s\n' "$pem" | rm_fp)" || die "That is not a public key (PEM)."
      [ -n "$want" ] || die_usage "--fingerprint takes the fingerprint the Mac showed and you confirmed."
      [ "$(printf '%s' "$want" | tr -d ' ' | tr A-F a-f)" = "$(printf '%s' "$fp" | tr -d ' ')" ] || die "The fingerprint does not match this key; not paired."
      ( umask 077; mkdir -p "$(rm_dir)/devices" ) || die "Cannot write $(rm_dir)"
      printf '%s\n' "$pem" | atomic_write "$(rm_dir)/devices/$a.pem" || die "Cannot write the key."
      jq -cn --arg id "$a" --arg n "$name" --arg fp "$fp" --argjson at "$(rm_now)" '{id: $id, name: $n, fingerprint: $fp, seq: 0, pairedAt: $at}' | atomic_write "$(rm_dir)/devices/$a.json" || die "Cannot write the device."
      chmod 600 "$(rm_dir)/devices/$a.pem" "$(rm_dir)/devices/$a.json" 2>/dev/null || true
      echo "Paired $a ($name)." ;;
    devices) x_remote_devices ;;
    screen) x_remote_screen "$a" ;;
    tool) x_remote_tool $a ;;
    unpair)
      rm_dev_ok "$a" && [ -f "$(rm_dev_file "$a")" ] || die "No such device: $a"
      rm -f "$(rm_dev_file "$a")" "$(rm_dir)/devices/$a.pem"; echo "Removed $a." ;;
    classes)
      if [ "${a%% *}" = set ]; then
        read -r -a w <<<"$a"; [ "${#w[@]}" = 3 ] || die_usage "$usage"
        case " $RM_CLASSES " in *" ${w[1]} "*) ;; *) die_usage "The class is one of: $RM_CLASSES" ;; esac
        [ "${w[2]}" = on ] || [ "${w[2]}" = off ] || die_usage "$usage"
        [ "${w[1]}" != control ] || [ "${w[2]}" = off ] || rm_class_on screen || die "Control needs the screen on first: deploys remote classes set screen on"
        [ "${w[1]}" != shell ] || [ "${w[2]}" = off ] || [ "$yes" = 1 ] || die "Free commands from the iPhone run as you, with your rights. Switch them on with: deploys remote classes set shell on --yes"
        ( umask 077; mkdir -p "$(rm_dir)" )
        rm_classes_json | jq -c --arg c "${w[1]}" --argjson v "$([ "${w[2]}" = on ] && echo true || echo false)" '.[$c] = $v' | atomic_write "$(rm_dir)/classes.json" || die "Cannot write the classes."
      fi
      if [ "${json:-0}" = 1 ]; then rm_classes_json; else rm_classes_json | jq -r 'to_entries[] | "\(.key)  \(if .value then "on" else "off" end)"'; fi ;;
    journal)
      [[ "$last" =~ ^[0-9]+$ ]] || die_usage "--last takes a number."
      if [ ! -f "$(rm_dir)/journal.jsonl" ]; then if [ "${json:-0}" = 1 ]; then echo "[]"; else echo "Nothing was asked yet."; fi; return 0; fi
      if [ "${json:-0}" = 1 ]; then tail -n "$last" "$(rm_dir)/journal.jsonl" | jq -sc .; else tail -n "$last" "$(rm_dir)/journal.jsonl" | jq -r '"\(.at | todate)  \(.dev)  \(.verb)  \(.state)  \(.reason)"'; fi ;;
    *) die_usage "$usage" ;;
  esac
}
