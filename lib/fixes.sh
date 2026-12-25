# shellcheck shell=bash
# lib/fixes.sh — `deploys doctor --fix`: what to do about each problem doctor finds, as text.
#
# By itself it only shows: every suggestion is a command for you to read and type. With --yes it runs the two harmless
# kinds, the ones that carry "run": take the write permission of the group and others away in the settings folder (chmod
# go-w), and put the pre-push check into the repo you are in (deploys hooks install). Nothing else, and no printed text is
# ever evaluated. Sourced by deploys; uses CONFIG_DIR, REPOS, WINDOW, WINDOW_LINT and json from there, and lib/hooks.sh.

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

# fixes_perms: the settings folder, hooks.d or a script in it that the group or others can write to (hook_run runs none of
# those). A link is left alone: chmod would change what it points at.
fixes_perms() {
  [ -d "${CONFIG_DIR:-}" ] || { echo '[]'; return 0; }
  { find -H "$CONFIG_DIR" -maxdepth 0 \( -perm -0020 -o -perm -0002 \)
    [ ! -d "$CONFIG_DIR/hooks.d" ] || [ -L "$CONFIG_DIR/hooks.d" ] || find -H "$CONFIG_DIR/hooks.d" -maxdepth 1 ! -type l \( -perm -0020 -o -perm -0002 \); } 2>/dev/null \
    | jq -R -s -c 'split("\n") | map(select(. != "")) | map({problem:("others can write to " + .), command:("chmod go-w " + ("\u0027" + (gsub("\u0027"; "\u0027\\\u0027\u0027")) + "\u0027")), run:{kind:"chmod", path:.}})' 2>/dev/null || echo '[]'
}

# fixes_hooks: the folder you are in is a repo deploys knows (remembered or a team repo), and nothing checks its pushes yet.
# A hook manager (Husky, lefthook, pre-commit) or a hooks folder set outside the repo is left alone.
fixes_hooks() {
  declare -F hooks_dir >/dev/null && declare -F hooks_source >/dev/null && hooks_source >/dev/null || { echo '[]'; return 0; }
  local top url repo d scope
  top="$(git rev-parse --show-toplevel 2>/dev/null)" && url="$(git -C "$top" config remote.origin.url 2>/dev/null)" || { echo '[]'; return 0; }
  repo="$(printf '%s' "$url" | sed -E 's#\.git$##; s#/+$##; s#^.*[:/]([^/:]+/[^/]+)$#\1#' | tr '[:upper:]' '[:lower:]')"
  { jq -r '.[] | select(.org and .repo) | "\(.org)/\(.repo)"' "${REPOS:-/dev/null}" 2>/dev/null || true; cat "$CONFIG_DIR/team-repos" 2>/dev/null || true; } \
    | tr '[:upper:]' '[:lower:]' | grep -qxF -- "$repo" || { echo '[]'; return 0; }
  d="$(hooks_dir "$top")" || { echo '[]'; return 0; }
  scope="$(hooks_path_scope "$top")"
  if [ -e "$d/pre-push" ] && hooks_ours "$d/pre-push"; then echo '[]'
  elif hooks_husky "$top" "$d" || [ -n "$(hooks_manager "$top")" ] || { [ -n "$scope" ] && [ "$scope" != local ]; }; then echo '[]'
  # A core.hooksPath of the repo may point at a folder other repos share: suggested, never run by --yes.
  else jq -nc --arg r "$top" --arg s "$scope" '[{problem:("no check before a push in " + $r), command:("deploys hooks install " + ("\u0027" + ($r | gsub("\u0027"; "\u0027\\\u0027\u0027")) + "\u0027")), run:{kind:"hooks", path:$r}} | if $s == "" then . else del(.run) end]'
  fi
}

# fixes_run <fixes JSON>: the ones that carry "run", in order; the list again with done:true|false on those. Says what it
# did on stderr, so --json stays clean.
fixes_run() {
  local all="$1" i n kind path ok
  n="$(jq 'length' <<<"$all")"
  for ((i = 0; i < n; i++)); do
    kind="$(jq -r ".[$i].run.kind // empty" <<<"$all")"; [ -n "$kind" ] || continue
    path="$(jq -r ".[$i].run.path" <<<"$all")"; ok=false
    case "$kind" in
      chmod) if [ ! -L "$path" ] || [ "$path" = "$CONFIG_DIR" ]; then chmod go-w "$path" && ok=true; fi ;;
      hooks) ( hooks_install "$path" pre-push ) >&2 && ok=true ;;
    esac
    if [ "$ok" = true ]; then echo "fixed: $(jq -r ".[$i].problem" <<<"$all")" >&2; else echo "not fixed: $(jq -r ".[$i].problem" <<<"$all")" >&2; fi
    all="$(jq -c --argjson i "$i" --argjson ok "$ok" '.[$i].done = $ok' <<<"$all")"
  done
  printf '%s' "$all"
}

# fixes_print: stdin [{problem, command}]; text for a person. With --json the object {changed:false, fixes:[...]}.
fixes_print() {
  jq -r 'if length == 0 then "Nothing to fix."
    else (if any(.[]; .done != null) then "Done with --yes; the rest is for you:" else "Suggestions (shown only: nothing was run or changed):" end),
         (to_entries[] | "  \(.key + 1). \(.value.problem)\(if .value.done == true then "  [fixed]" else "\n     try: \(.value.command)" end)"),
         (if any(.[]; .run != null and .done == null) then "deploys doctor --fix --yes runs the harmless ones (chmod go-w, hooks install)." else empty end) end'
}

fixes_main() {  # fixes_main <doctor json> [<1: run the harmless ones>]
  local all; all="$(jq -c -s 'add' <(fixes_from "$1") <(fixes_window) <(fixes_locks) <(fixes_perms) <(fixes_hooks))" || all='[]'
  [ -z "${2:-}" ] || all="$(fixes_run "$all")"
  if [ "${json:-0}" = 1 ]; then jq '{changed:any(.[]; .done == true), fixes:map(del(.run))}' <<<"$all"; else fixes_print <<<"$all"; fi
}
