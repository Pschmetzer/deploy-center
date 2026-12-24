# shellcheck shell=bash
# lib/x-worklog.sh — `deploys worklog`: what a session checked on a pull request (or a branch), kept on this Mac.
#
#   deploys worklog [list] [--repo <owner/name>] [--json]          every pull request and branch with entries, newest first
#   deploys worklog <pr|branch> [show] [--repo <owner/name>] [--json]
#   deploys worklog <pr|branch> add <check> [ok|failed] ["text"] [--repo <owner/name>] [--model <m>] [--session <id>] [--base <ref>]
#   deploys worklog <pr> post [--yes] [--repo <owner/name>]        the log as one comment on the pull request (gh); without --yes it only shows it
#
# A check is rebased (set up on the newest origin/main), typecheck, tests, lint, build, precheck, or note. `rebased` is
# measured where it can be: in a checkout of the repository, the commit of origin/main (or --base) and whether HEAD
# contains it. Every entry has the time, and the model and session when given (--model, else ANTHROPIC_MODEL).
# Kept in <config>/worklog/<owner>__<name>.jsonl, one JSON line an entry (mode 600). The repository is --repo, else the
# origin of the folder it runs in.
# Information only, never a gate: nothing reads it to allow or refuse a merge or a deploy. `show` and the app only say,
# quietly, when no "typecheck ok" entry is there. A text that looks like a secret is refused. Sourced by deploys; uses
# CONFIG_DIR, af_mask, file_lock, file_unlock, die, die_usage and json.
# x-command: worklog | what sessions checked on a pull request: rebased on origin/main, type check, tests, model, time; optionally as a PR comment | deploys worklog [<pr|branch> [show|add <check> [ok|failed] "text"|post [--yes]]] [--repo <owner/name>] [--json]

WORKLOG_CHECKS="rebased typecheck tests lint build precheck note"

worklog_dir() { echo "$CONFIG_DIR/worklog"; }
worklog_now() { if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi; }

# worklog_slug <owner/name | folder | git URL>: owner/name in lower case, or nothing.
worklog_slug() {
  local a="$1"
  if [ -d "$a" ]; then a="$(git -C "$a" remote get-url origin 2>/dev/null)" || a=""; [ -n "$a" ] || return 0; fi
  a="${a%/}"; a="${a%.git}"
  case "$a" in *:*) a="${a##*:}" ;; esac
  a="$(printf '%s' "$a" | awk -F/ 'NF >= 2 { print $(NF-1) "/" $NF }')"
  case "$a" in [A-Za-z0-9_.-]*/[A-Za-z0-9_.-]*) ;; *) return 0 ;; esac
  case "$a" in *[!A-Za-z0-9_./-]*|*/*/*) return 0 ;; esac
  printf '%s' "$a" | tr '[:upper:]' '[:lower:]'
}
worklog_file() { printf '%s/%s.jsonl' "$(worklog_dir)" "${1/\//__}"; }

# worklog_target <pr|branch>: "pr\t<n>" or "branch\t<name>", or fail.
worklog_target() {
  local t="${1#\#}"
  case "$t" in
    ''|*[!0-9]*) ;;
    *) [ "${#t}" -le 9 ] || return 1; printf 'pr\t%s' "$t"; return 0 ;;
  esac
  t="$1"
  case "$t" in ''|-*|*..*|*[!A-Za-z0-9._/-]*) return 1 ;; esac
  [ "${#t}" -le 200 ] || return 1
  printf 'branch\t%s' "$t"
}

# worklog_clean <text...>: one clean line (300 characters at most) without a secret, or fail.
worklog_clean() {
  local t masked
  t="$(printf '%s' "$*" | tr '[:cntrl:]' ' ' | sed 's/  */ /g; s/^ //; s/ $//')"
  [ -n "$t" ] || { printf ''; return 0; }
  [ "${#t}" -le 300 ] || { echo "Error: a worklog text is 300 characters at most (this one has ${#t})" >&2; return 1; }
  masked="$(printf '%s\n' "$t" | af_mask)" || return 1
  [ "$masked" = "$t" ] || { echo "Error: the text looks like it holds a secret (a key, token or password); it was not written" >&2; return 1; }
  printf '%s' "$t"
}

# worklog_rows <repo> <kind> <value>: the entries of one pull request or branch, oldest first, as a JSON array. An entry
# counts for a pull request when it names its number (or names no number and the branch of one that does), for a branch
# when it names the branch (an entry written with both counts for both).
worklog_rows() {
  local f; f="$(worklog_file "$1")"
  [ -s "$f" ] || { echo '[]'; return 0; }
  # A pull request also takes the entries written on its branch before it had a number.
  jq -cs --arg k "$2" --arg v "$3" '[.[] | select(type == "object")] as $a
    | ([$a[] | select(((.pr // "") | tostring) == $v) | .branch // empty] | unique) as $b
    | [$a[] | select(if $k == "pr" then (((.pr // "") | tostring) == $v) or (.pr == null and ((.branch // "") as $x | $b | index($x)))
                     else (.branch // "") == $v end)] | sort_by(.at)' "$f" 2>/dev/null || echo '[]'
}

# WORKLOG_SUM: the summary of an array of entries: the newest entry of each check, and the quiet hint.
WORKLOG_SUM='def last($c): ([.[] | select(.check == $c)] | last) // null;
  {entries: length, last: ((last // {}).at // null),
   checks: {rebased: last("rebased"), typecheck: last("typecheck"), tests: last("tests"), lint: last("lint"), build: last("build"), precheck: last("precheck")},
   models: ([.[] | .model // empty] | unique),
   typecheckOk: ((last("typecheck") // {}).ok == true)}
  | . + {hint: (if .typecheckOk then null elif .checks.typecheck == null then "no \"typecheck ok\" entry yet"
                else "the newest type check says failed" end)}'

worklog_json() {  # worklog_json <repo> <kind> <value>
  worklog_rows "$1" "$2" "$3" | jq -c --arg r "$1" --arg k "$2" --arg v "$3" '. as $e | ('"$WORKLOG_SUM"') as $s
    | {repo:$r, pr:(if $k == "pr" then ($v | tonumber) else ([$e[] | .pr // empty] | last // null) end),
       branch:(if $k == "branch" then $v else ([$e[] | .branch // empty] | last // null) end)} + $s + {log:$e}'
}

worklog_when() { jq -r 'if type == "number" then (strftime("%Y-%m-%d %H:%M") + " UTC") else "" end'; }

# worklog_lines <json of worklog_json>: the entries as text lines.
worklog_lines() {
  jq -r '.log[] | "  " + (.at | strftime("%Y-%m-%d %H:%M")) + "  " + (if .ok == true then "✓" elif .ok == false then "✗" else "·" end)
    + " " + .check + (if (.text // "") != "" then ": " + .text else "" end)
    + (if .base then " (origin/main \(.base[0:7])\(if .head then ", HEAD \(.head[0:7])" else "" end))" else "" end)
    + (if .model then " — " + .model else "" end)' <<<"$1"
}

worklog_show() {  # worklog_show <repo> <kind> <value>
  local j what; j="$(worklog_json "$1" "$2" "$3")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$j"; return 0; fi
  if [ "$2" = pr ]; then what="$1#$3"; else what="$1 branch $3"; fi
  if [ "$(jq -r .entries <<<"$j")" = 0 ]; then
    echo "No worklog for $what yet. A session adds one: deploys worklog ${3} add typecheck ok \"./build.sh --typecheck\""; return 0
  fi
  echo "Worklog of $what:"
  worklog_lines "$j"
  jq -r 'if .hint then "  (\(.hint); a note, nothing waits for it)" else empty end' <<<"$j"
}

# worklog_comment <json of worklog_json>: the Markdown of a PR comment.
worklog_comment() {
  jq -r '"**Worklog** (Deploy Center, `deploys worklog`): what the sessions checked on this pull request.\n",
    "| When (UTC) | Check | Result | Details | Model |", "| --- | --- | --- | --- | --- |",
    (.log[] | "| \(.at | strftime("%Y-%m-%d %H:%M")) | \(.check) | \(if .ok == true then "ok" elif .ok == false then "failed" else "" end) | \((.text // "") + (if .base then " (origin/main \(.base[0:7]))" else "" end) | gsub("\\|"; "\\\\|")) | \(.model // "" | gsub("\\|"; "\\\\|")) |"),
    (if .hint then "\n_\(.hint)._" else empty end)' <<<"$1"
}

worklog_add() {  # worklog_add <repo> <kind> <value> <check> [ok|failed] [text...]  (options set by the caller: model, session, base)
  local repo="$1" kind="$2" val="$3" check="$4" ok="" text="" f br="" basesha="" headsha="" here=0 line locked=""
  shift 4
  case " $WORKLOG_CHECKS " in *" $check "*) ;; *) die_usage "A check is one of: $WORKLOG_CHECKS" ;; esac
  case "${1:-}" in ok|pass|passed|green) ok=true; shift ;; failed|fail|red) ok=false; shift ;; esac
  text="$(worklog_clean "$*")" || exit 1
  # In a checkout of this repository: the branch and, for "rebased", whether HEAD holds the newest base.
  if [ "$(worklog_slug "$PWD")" = "$repo" ]; then
    here=1
    br="$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" || br=""
    [ "$br" != HEAD ] || br=""
    headsha="$(git rev-parse HEAD 2>/dev/null)" || headsha=""
  fi
  [ "$kind" != branch ] || br="$val"
  if [ "$check" = rebased ]; then
    if [ "$here" = 1 ] && basesha="$(git rev-parse --verify -q "${wl_base:-origin/main}^{commit}" 2>/dev/null)"; then
      local measured=false; ! git merge-base --is-ancestor "$basesha" HEAD 2>/dev/null || measured=true
      [ -n "$ok" ] && [ "$ok" != "$measured" ] && echo "Note: HEAD $([ "$measured" = true ] && echo holds || echo "does not hold") ${wl_base:-origin/main} (${basesha:0:7}); the entry says what was measured." >&2
      ok="$measured"
    fi
  fi
  [ "$check" != note ] || ok=""
  [ "$check" != note ] || [ -n "$text" ] || die_usage "A note needs a text: deploys worklog $val add note \"…\""
  [ "$check" = note ] || [ "$check" = rebased ] || [ -n "$ok" ] || die_usage "Say how it went: deploys worklog $val add $check ok|failed \"…\""
  mkdir -p "$(worklog_dir)" 2>/dev/null && chmod 700 "$(worklog_dir)" 2>/dev/null || true
  f="$(worklog_file "$repo")"
  line="$(jq -nc --argjson at "$(worklog_now)" --arg r "$repo" --arg k "$kind" --arg v "$val" --arg br "$br" --arg c "$check" \
    --arg ok "$ok" --arg t "$text" --arg m "${wl_model:-${ANTHROPIC_MODEL:-}}" --arg s "${wl_session:-}" --arg b "$basesha" --arg h "$headsha" \
    '{at:$at, repo:$r, pr:(if $k == "pr" then ($v | tonumber) else null end), branch:(if $br == "" then null else $br end), check:$c,
      ok:(if $ok == "" then null else ($ok == "true") end)}
     + (if $t == "" then {} else {text:$t} end) + (if $m == "" then {} else {model:$m} end) + (if $s == "" then {} else {session:$s} end)
     + (if $b == "" then {} else {base:$b} end) + (if $h == "" then {} else {head:$h} end)')" || die "the entry could not be made"
  # The model and session come from the caller: no secret in them either.
  [ "$(printf '%s\n' "$line" | af_mask)" = "$line" ] || die "the entry looks like it holds a secret; it was not written"
  file_lock "$f" 10 && locked=1
  ( umask 077; printf '%s\n' "$line" >> "$f" ) || { [ -z "$locked" ] || file_unlock "$f"; die "could not write $f"; }
  [ -z "$locked" ] || file_unlock "$f"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$line"; return 0; fi
  jq -r '"Noted for \(.repo)\(if .pr then "#\(.pr)" else " branch \(.branch)" end): \(if .ok == true then "✓" elif .ok == false then "✗" else "·" end) \(.check)\(if .text then ": " + .text else "" end)\(if .base then " (origin/main \(.base[0:7]))" else "" end)"' <<<"$line"
}

worklog_list() {  # worklog_list [<repo>]
  local d f; d="$(worklog_dir)"
  {
    for f in "$d"/*.jsonl; do
      [ -f "$f" ] || continue
      if [ -n "${1:-}" ] && [ "$f" != "$(worklog_file "$1")" ]; then continue; fi
      jq -cs '[.[] | select(type == "object")]' "$f" 2>/dev/null || true
    done
  } | jq -cs "add // [] | ([.[] | select(.pr != null and .branch != null) | {key: (.repo + \"\\t\" + .branch), value: .pr}] | from_entries) as \$m
      | map(. + {_pr: (.pr // \$m[.repo + \"\\t\" + (.branch // \"\")])})
      | group_by(.repo, (if ._pr then \"pr\" + (._pr | tostring) else \"br\" + (.branch // \"\") end))
      | map(sort_by(.at) | {repo:.[0].repo, pr:.[0]._pr, branch:([.[] | .branch // empty] | last // null)} + ($WORKLOG_SUM))
      | sort_by(-(.last // 0))"
}

x_worklog_main() {
  local repo="" verb args=() kind val t yes=0 wl_model="" wl_session="" wl_base=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ -n "${2:-}" ] || die_usage "--repo takes owner/name"; repo="$2"; shift ;;
      --model) case "${2:-}" in ''|*[!A-Za-z0-9._:@/-]*) die_usage "--model takes a model id (letters, digits and . _ : @ / -)" ;; esac; wl_model="$2"; shift ;;
      --session) case "${2:-}" in ''|*[!A-Za-z0-9._:/-]*) die_usage "--session takes a session id or link" ;; esac; wl_session="$2"; shift ;;
      --base) case "${2:-}" in ''|-*|*[!A-Za-z0-9._/-]*) die_usage "--base takes a ref (origin/main)" ;; esac; wl_base="$2"; shift ;;
      --yes) yes=1 ;;
      --) shift; args=(${args[@]+"${args[@]}"} "$@"); break ;;
      -*) die_usage "Unknown option $1. Usage: deploys worklog [<pr|branch> [show|add <check> [ok|failed] \"text\"|post [--yes]]] [--repo <owner/name>] [--json]" ;;
      *) args=(${args[@]+"${args[@]}"} "$1") ;;
    esac
    shift
  done
  set -- ${args[@]+"${args[@]}"}
  if [ -n "$repo" ]; then
    t="$(worklog_slug "$repo")"; [ -n "$t" ] || die_usage "--repo takes owner/name (or a folder whose origin is on GitHub)"; repo="$t"
  fi

  if [ "$#" = 0 ] || { [ "$#" = 1 ] && [ "$1" = list ]; }; then
    t="$(worklog_list "$repo")"
    if [ "${json:-0}" = 1 ]; then printf '%s\n' "$t"; return 0; fi
    [ "$(jq length <<<"$t")" != 0 ] || { echo "No worklog yet. A session adds one: deploys worklog <pr> add tests ok \"…\""; return 0; }
    jq -r '.[] | [ (.repo + (if .pr then "#\(.pr)" else " " + (.branch // "") end)),
        ([ (["rebased", "typecheck", "tests"][] as $c | .checks[$c] | if . == null then empty else (if .ok == true then "✓ " elif .ok == false then "✗ " else "· " end) + .check end) ] | join("  ")),
        (if .last then (.last | strftime("%Y-%m-%d %H:%M")) else "" end),
        (.hint // "") ] | @tsv' <<<"$t" | table
    return 0
  fi

  [ -n "$repo" ] || repo="$(worklog_slug "$PWD")"
  [ -n "$repo" ] || die_usage "Which repository? Give --repo owner/name, or run it in a checkout whose origin is on GitHub."
  t="$(worklog_target "$1")" || die_usage "Give a pull request number (12 or #12) or a branch name (letters, digits and . _ / -)"
  kind="${t%%$'\t'*}"; val="${t#*$'\t'}"
  verb="${2:-show}"
  case "$verb" in
    show) [ "$#" -le 2 ] || die_usage "Usage: deploys worklog <pr|branch> [show] [--json]"; worklog_show "$repo" "$kind" "$val" ;;
    add)
      [ "$#" -ge 3 ] || die_usage "Usage: deploys worklog <pr|branch> add <check> [ok|failed] [\"text\"] (checks: $WORKLOG_CHECKS)"
      shift 2; worklog_add "$repo" "$kind" "$val" "$@" ;;
    post)
      [ "$#" = 2 ] || die_usage "Usage: deploys worklog <pr> post [--yes]"
      [ "$kind" = pr ] || die_usage "post needs a pull request number, not a branch"
      local j body; j="$(worklog_json "$repo" pr "$val")"
      [ "$(jq -r .entries <<<"$j")" != 0 ] || die "No worklog for $repo#$val: nothing to post."
      body="$(worklog_comment "$j")"
      if [ "$yes" != 1 ]; then
        printf '%s\n\n' "$body"
        echo "Nothing was posted. To post this as a comment on $repo#$val: deploys worklog $val post --yes"
        return 0
      fi
      command -v gh >/dev/null 2>&1 || die "gh is not installed: the comment needs the GitHub CLI (gh auth login)."
      local out; out="$(printf '%s' "$body" | jq -Rs '{body:.}' | cli_limit gh api -X POST "repos/$repo/issues/$val/comments" --input - 2>&1)" \
        || die "GitHub refused the comment on $repo#$val: $(printf '%s' "$out" | tail -n 1 | cut -c1-200)"
      if [ "${json:-0}" = 1 ]; then jq -c '{ok:true, url:(.html_url // null)}' <<<"$out" 2>/dev/null || echo '{"ok":true,"url":null}'
      else echo "Posted the worklog on $repo#$val: $(jq -r '.html_url // ""' <<<"$out" 2>/dev/null)"; fi ;;
    *) die_usage "Usage: deploys worklog [<pr|branch> [show|add <check> [ok|failed] \"text\"|post [--yes]]] [--repo <owner/name>] [--json]" ;;
  esac
}
