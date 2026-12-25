# shellcheck shell=bash
# lib/x-env.sh — `deploys env pull|push`: a project's environment variables to and from a .env file.
#
#   deploys env pull <project> [--target production|preview] [--out <file>] [--force]
#   deploys env push <project> <file> --target production|preview [--yes]
#
# pull writes the file readable by you only (0600) and prints names, never a value; it does not overwrite a file
# without --force, and says so when git would commit it. push only lists what it would set; with --yes it sets the
# variables of that one target (new ones and changed ones; nothing is deleted). Variables shared with another
# target, or set for one git branch, are left alone: changing them would change the other one too. Values are
# never printed, logged, journaled or put on a command line. A new build picks the values up; nothing is started.
# Hosts: pull where the provider has <p>_env_values (Vercel, Render), push where it has <p>_env_set (Vercel).
# Sourced by deploys; uses resolve, require_write, die, die_usage, json, journal_cli, meta_str.
# x-command: env | a project's environment variables to a .env file (0600) and back; push changes nothing without --yes | deploys env pull <project> [--target preview] [--out <file>] | env push <project> <file> --target production|preview [--yes]

ENV_USAGE="Usage: deploys env pull <project> [--target production|preview] [--out <file>] [--force] | env push <project> <file> --target production|preview [--yes]"

# envfile_write: stdin is [{key, value}]; .env lines on stdout. Single quotes (taken literally) where the value
# allows it, else double quotes with \\ \" \$ \n \r. Pure.
envfile_write() {
  jq -r 'sort_by(.key)[] | select(.key | test("^[A-Za-z_][A-Za-z0-9_.-]*$"))
    | .key + "=" + (if (.value | test("[\u0027\n\r]")) | not then "\u0027" + .value + "\u0027"
        else "\"" + (.value | gsub("\\\\"; "\\\\") | gsub("\""; "\\\"") | gsub("\\$"; "\\$") | gsub("\n"; "\\n") | gsub("\r"; "\\r")) + "\"" end)'
}

# envfile_read: stdin is a .env file; [{key, value}] on stdout (the last line of a key counts). The file is never
# run by a shell. A line that cannot be read is an error naming its number, not its text. Pure.
envfile_read() {
  jq -Rsc '
    def unq: . as $s | [scan("\\\\.|[^\\\\]+|\\\\$")] | map(if . == "\\n" then "\n" elif . == "\\r" then "\r"
      elif . == "\\\"" then "\"" elif . == "\\\\" then "\\" elif . == "\\$" then "$" else . end) | join("");
    split("\n") | to_entries
    | map(.key as $n | (.value | sub("\r$"; "") | sub("^[ \t]+"; "")) as $l
        | select($l != "" and ($l | startswith("#") | not))
        | ($l | capture("^(export[ \t]+)?(?<k>[A-Za-z_][A-Za-z0-9_.-]*)[ \t]*=[ \t]*(?<v>.*)$") // error("line \($n + 1): not KEY=value")) as $m
        | ($m.v) as $v
        | {key: $m.k, value:
            (if ($v | startswith("\u0027")) then ($v | capture("^\u0027(?<x>[^\u0027]*)\u0027[ \t]*(#.*)?$") // error("line \($n + 1): the quote does not close on the line")).x
             elif ($v | startswith("\"")) then ($v | capture("^\"(?<x>(\\\\.|[^\"\\\\])*)\"[ \t]*(#.*)?$") // error("line \($n + 1): the quote does not close on the line")).x | unq
             else ($v | sub("(^|[ \t]+)#.*$"; "") | sub("[ \t]+$"; "")) end)})
    | reduce .[] as $e ({}; .[$e.key] = $e.value) | to_entries'
}

env_pull() {
  local name="" target=production out="" force=0 data n tmp dir skipped
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --target) target="${2:-}"; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a file"; out="$2"; shift ;;
      --force) force=1 ;;
      -*) die_usage "Unknown option $1. $ENV_USAGE" ;;
      *) [ -z "$name" ] || die_usage "$ENV_USAGE"; name="$1" ;;
    esac
    shift
  done
  [ -n "$name" ] || die_usage "$ENV_USAGE"
  case "$target" in production|preview) ;; *) die_usage "--target is production or preview" ;; esac
  resolve "$name"
  declare -F "${PLAT}_env_values" >/dev/null || die "$(meta_str "$PLAT" label): environment values cannot be pulled from here (use the host's own tool)"
  [ -n "$out" ] || out=".env.$(printf '%s' "$PNAME" | tr -c 'A-Za-z0-9._\n-' '-').$target"
  [ ! -L "$out" ] && [ ! -d "$out" ] || die "$out is a link or a folder; choose a file"
  [ ! -e "$out" ] || [ "$force" = 1 ] || die "$out is already there; pass --force to replace it, or --out <file>"
  data="$("${PLAT}_env_values" "$PID" "$target")" || die "Could not read the variables of $PNAME"
  dir="$(dirname "$out")"
  tmp="$(umask 077; mktemp "$dir/.env-pull.XXXXXX")" || die "Cannot write in $dir"
  { echo "# $PNAME ($target), pulled with deploys env pull. Holds secrets: do not commit it."
    printf '%s' "$data" | jq -c .vars | envfile_write; } > "$tmp" && chmod 600 "$tmp" && mv -f "$tmp" "$out" \
    || { rm -f "$tmp"; die "Cannot write $out"; }
  n="$(printf '%s' "$data" | jq '.vars | length')"
  skipped="$(printf '%s' "$data" | jq -r '.unreadable | join(", ")')"
  if [ "${json:-0}" = 1 ]; then printf '%s' "$data" | jq -c --arg f "$out" --arg t "$target" '{file:$f, target:$t, names:[.vars[].key], unreadable}'
  else
    echo "Wrote $n variable(s) of $PNAME ($target) to $out (readable by you only)."
    [ -z "$skipped" ] || echo "Not in the file, the host does not give these values back: $skipped"
  fi
  if git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 && ! git -C "$dir" check-ignore -q -- "$(basename "$out")" 2>/dev/null; then
    echo "Warning: git would commit $out. Add it to .gitignore." >&2
  fi
}

env_push() {
  local name="" file="" target="" yes=0 vars have plan body
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --target) target="${2:-}"; shift ;;
      --yes|-y) yes=1 ;;
      -*) die_usage "Unknown option $1. $ENV_USAGE" ;;
      *) if [ -z "$name" ]; then name="$1"; elif [ -z "$file" ]; then file="$1"; else die_usage "$ENV_USAGE"; fi ;;
    esac
    shift
  done
  [ -n "$name" ] && [ -n "$file" ] || die_usage "$ENV_USAGE"
  case "$target" in production|preview) ;; *) die_usage "Say which: --target production or --target preview. $ENV_USAGE" ;; esac
  [ -f "$file" ] && [ -r "$file" ] || die "Cannot read $file"
  vars="$(envfile_read < "$file" 2>/dev/null)" || die "$file: $(envfile_read < "$file" 2>&1 >/dev/null | grep -o 'line [0-9]*: [a-zA-Z =-]*' | head -n 1)"
  [ "$(printf '%s' "$vars" | jq length)" != 0 ] || die "$file holds no variable"
  [ "$yes" != 1 ] || require_write "env push --yes"
  resolve "$name"
  declare -F "${PLAT}_env_set" >/dev/null || die "$(meta_str "$PLAT" label): environment values cannot be pushed from here (use the host's own tool)"
  have="$("${PLAT}_env_targets" "$PID")" || die "Could not read the variables of $PNAME"
  # Names only: what is new, what gets a value again, and what is left alone because it is not this target's alone.
  plan="$(printf '%s' "$vars" | jq -c --argjson h "$have" --arg t "$target" '
    [.[] | .key as $k | [$h[] | select(.key == $k and .branch == "" and (.targets | index($t)) != null)] as $here
      | {key:$k, action:(if ($here | length) == 0 then "add" elif any($here[]; (.targets | length) > 1) then "shared" else "set" end),
         type:(($here[0].type // "encrypted") | if . == "sensitive" then . else "encrypted" end)}]')"
  if [ "${json:-0}" = 1 ]; then printf '%s' "$plan" | jq -c --arg t "$target" --argjson y "$yes" '{target:$t, applied:($y == 1), add:[.[] | select(.action == "add") | .key], set:[.[] | select(.action == "set") | .key], shared:[.[] | select(.action == "shared") | .key]}'
  else
    printf '%s' "$plan" | jq -r --arg p "$PNAME" --arg t "$target" '"\($p) (\($t)):",
      (.[] | "  " + (if .action == "add" then "add    " elif .action == "set" then "set    " else "skip   " end) + .key
        + (if .action == "shared" then "  (also used by another environment: change it on the host)" else "" end))'
  fi
  [ "$(printf '%s' "$plan" | jq '[.[] | select(.action != "shared")] | length')" != 0 ] || return 0
  if [ "$yes" != 1 ]; then [ "${json:-0}" = 1 ] || echo "Nothing was changed. To set them: the same command with --yes."; return 0; fi
  # The values go from the file through pipes into a file only you can read, and from there to the host.
  body="$(umask 077; mktemp)" || die "No temporary file"
  trap 'rm -f "$body"; exit 130' INT; trap 'rm -f "$body"; exit 143' TERM
  printf '%s\n%s\n' "$vars" "$plan" | jq -sc --arg t "$target" '.[0] as $v | ($v | from_entries) as $m
    | [.[1][] | select(.action != "shared") | {key, value:$m[.key], type, target:[$t]}]' > "$body"
  local rc=0; "${PLAT}_env_set" "$PID" "$body" || rc=$?
  rm -f "$body"; trap - INT TERM
  [ "$rc" = 0 ] || die "The host did not take all variables of $PNAME; look at them before trying again"
  journal_cli "$PLAT" "$PNAME" other "Environment variables set for $target: $(printf '%s' "$plan" | jq -r '[.[] | select(.action != "shared") | .key] | join(", ")')"
  [ "${json:-0}" = 1 ] || echo "Set. The next build of $PNAME picks them up; nothing was started."
}

x_env_main() {
  case "${1:-}" in
    pull) shift; env_pull "$@" ;;
    push) shift; env_push "$@" ;;
    -h|--help) echo "$ENV_USAGE" ;;
    *) die_usage "$ENV_USAGE" ;;
  esac
}
