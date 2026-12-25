# shellcheck shell=bash
# lib/fixes.sh — `deploys doctor --fix`: what to do about each problem doctor finds, as text.
#
# It only shows. It runs nothing and changes nothing: every suggestion is a command for you to read and
# type yourself. Sourced by deploys; uses CONFIG_DIR, WINDOW, WINDOW_LINT and json from there.

# On Apple silicon: a tool built only for Intel runs through Rosetta, and macOS 27 is the last to have it. `file`, not
# lipo (that needs the Command Line Tools); a script is not a Mach-O file and is left out.
intel_doctor_lines() {
  [ "$(uname -s)" = Darwin ] && [ "$(uname -m)" = arm64 ] || return 0
  local t p k
  for t in bash jq gh node git curl perl claude; do
    p="$(command -v "$t" 2>/dev/null)" || continue
    k="$(file -bL "$p" 2>/dev/null)" || continue
    case "$k" in *arm64*) ;; *Mach-O*x86_64*) echo "NOTE $t is built for Intel only ($p)  -> reinstall it: brew reinstall $t" ;; esac
  done
}

# A host whose key is rejected or whose check failed, as {problem, command}, else null: doctor --fix and doctor --text.
# Only an answer about the key leads to set-key; a network error must not suggest a new one.
FIXES_HOST_JQ='def hostfix($p; $v): ($v.error // "" | tostring) as $e
  | if $v.tokenOk == false or $e != "" then
      {problem:"\($p): \(if $e != "" then $e[0:100] else "the key does not work" end)",
       command:(if $e == "" or (($e | test("no answer|HTTP (000|429|5[0-9][0-9])") | not) and ($e | test("\\b40[13]\\b|[Uu]nauthori[sz]ed|forbidden|token|key|credential|log ?in"; "i"))) then "deploys \($p) set-key" else "deploys doctor   (no key problem: check the network, then run it again)" end)}
    else null end;'

# fixes_from <doctor json>: [{problem, command}] from what doctor knows (the same facts as doctor --text).
fixes_from() {
  jq -c "$FIXES_HOST_JQ"'
    [ (if .jq != true then {problem:"jq is missing", command:"brew install jq"} else empty end),
      (if .githubCli != true then {problem:"gh (GitHub CLI) is missing", command:"brew install gh"} else empty end),
      (if .githubCli == true and .githubLoggedIn != true then {problem:"gh is not logged in", command:"gh auth login"} else empty end),
      (if .perl != true then {problem:"perl is missing (masking and time limits need it)", command:"install perl"} else empty end),
      (if .curl != true then {problem:"curl is missing", command:"install curl"} else empty end),
      (if .configWritable != true then {problem:"the settings folder is not writable", command:"chmod u+w the folder in DEPLOYS_CONFIG (default ~/.config/deploys)"} else empty end),
      ((.jobsMissing // [])[] | {problem:"the scheduled job \"\(.)\" lost a tool on its PATH", command:"deploys \(split(":")[0]) schedule on"}),
      ((.providers // {}) | to_entries[] | hostfix(.key; .value) // empty),
      (if .readonly == true then {problem:"observer mode is on: commands that change something are refused", command:"deploys readonly off"} else empty end)
    ]' 2>/dev/null <<<"$1" || echo '[]'
}

# fixes_window: lines of window.json that would not do what they say, as fixes.
fixes_window() {
  [ -f "$WINDOW" ] || { echo '[]'; return 0; }
  jq -R -s -c 'split("\n") | map(select(. != "")) | map({problem:("window.json: " + .), command:"deploys freeze   (shows the rules; deploys freeze remove <n> or edit the file)"})' \
    < <(jq -r "$WINDOW_LINT" "$WINDOW" 2>/dev/null || true) 2>/dev/null || echo '[]'
}

# fixes_locks: lock files a crashed run left in the settings folder (<file>.lock, <file>.stale.*) older than an hour, as
# fixes. Named before they are touched: the command is for you to read and type (the project locks of `deploys lock` are
# in locks.json and are not these).
fixes_locks() {
  [ -d "${CONFIG_DIR:-}" ] || { echo '[]'; return 0; }
  find "$CONFIG_DIR" -maxdepth 2 \( -name '*.lock' -o -name '*.stale.*' \) -mmin +60 2>/dev/null | sort | while IFS= read -r f; do
    # A job's lock folder (with a pid file) is left over only when its process is gone: a job may run for hours.
    if [ -d "$f" ] && [ -f "$f/pid" ]; then
      if declare -F job_locked >/dev/null; then job_locked "$f" && continue
      else pid="$(cat "$f/pid" 2>/dev/null || true)"; case "$pid" in ''|*[!0-9]*) ;; *) kill -0 "$pid" 2>/dev/null && continue ;; esac; fi
    fi
    printf '%s\n' "$f"
  done | jq -R -s -c --arg c "$CONFIG_DIR" 'split("\n") | map(select(. != "")) | map({problem:("a lock file is left over from a run that did not end: " + (.[($c | length + 1):])), command:("rm -rf " + ("\u0027" + (gsub("\u0027"; "\u0027\\\u0027\u0027")) + "\u0027"))})' 2>/dev/null || echo '[]'
}

# fixes_print: stdin [{problem, command}]; text for a person. With --json the object {changed:false, fixes:[...]}.
fixes_print() {
  jq -r 'if length == 0 then "Nothing to fix."
    else "Suggestions (shown only: nothing was run or changed):",
         (to_entries[] | "  \(.key + 1). \(.value.problem)\n     try: \(.value.command)") end'
}

fixes_main() {  # fixes_main <doctor json>
  local all; all="$(jq -c -s 'add' <(fixes_from "$1") <(fixes_window) <(fixes_locks))" || all='[]'
  if [ "${json:-0}" = 1 ]; then jq -c '{changed:false, fixes:.}' <<<"$all" | jq .; else fixes_print <<<"$all"; fi
}
