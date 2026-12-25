# shellcheck shell=bash
# lib/managed.sh — the organization's rules for this computer: one JSON file that only root can write, put there by MDM
# or configuration management. It can only tighten: team repos are added, observers are added, this computer may only
# watch, and every production deploy needs at least so many approvals. See docs/TEAM.md. Bash 3.2.
#
#   macOS  /Library/Application Support/Deploy Center/managed.json
#   Linux  /etc/deploy-center/managed.json
#   {"teamRepos": ["acme/rules"], "observers": ["a-login"], "readonly": false, "minApprovals": 1}
#
# A file that is there but cannot be trusted or read (not root's alone, broken JSON, a key this version does not know)
# makes this computer an observer: going on would skip the organization's rules without a word.
# Tests: with DEPLOYS_TESTING=1, DEPLOYS_MANAGED_TEST_FILE is read as a further file. It comes on top of the real one and
# can only tighten too, so it needs no root.

case "${OSTYPE:-}" in
  darwin*) MANAGED_FILE="/Library/Application Support/Deploy Center/managed.json" ;;
  *) MANAGED_FILE="/etc/deploy-center/managed.json" ;;
esac

# The managed files that are there, one per line. Nothing is started when there is none.
managed_files() {
  if [ -e "$MANAGED_FILE" ] || [ -L "$MANAGED_FILE" ]; then printf '%s\n' "$MANAGED_FILE"; fi
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -e "${DEPLOYS_MANAGED_TEST_FILE:-}" ]; then printf '%s\n' "$DEPLOYS_MANAGED_TEST_FILE"; fi
}

# managed_trusted <file>: a plain file, and it and its folder belong to root and nobody else may write them.
managed_trusted() {
  local p
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  for p in "$1" "${1%/*}"; do
    [ "$(stat -c %u "$p" 2>/dev/null || stat -f %u "$p" 2>/dev/null)" = 0 ] || return 1
    [ -z "$(find "$p" -maxdepth 0 ! -type l \( -perm -0020 -o -perm -0002 \) 2>/dev/null)" ] || return 1
  done
}

MANAGED_CHECK='if type == "object"
  and ((keys - ["teamRepos","observers","readonly","minApprovals"]) == [])
  and ((has("teamRepos") | not) or (.teamRepos | type == "array" and all(.[]; type == "string" and test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))))
  and ((has("observers") | not) or (.observers | type == "array" and all(.[]; type == "string" or (type == "object" and (.login | type) == "string"))))
  and ((has("readonly") | not) or (.readonly | type == "boolean"))
  and ((has("minApprovals") | not) or (.minApprovals | type == "number" and . == floor and . >= 0 and . <= 10))
  then . else error("not a managed file") end'

# The rules in effect as one JSON object, or nothing without a managed file:
# {paths, teamRepos, observers, readonly, minApprovals, error}. Needs jq (managed_readonly works without).
managed_json() {
  local files f part parts="" err=""
  files="$(managed_files)"; [ -n "$files" ] || return 0
  while IFS= read -r f; do
    if [ "$f" = "$MANAGED_FILE" ] && ! managed_trusted "$f"; then
      err="$f is not root's alone (owner root, not writable by others, file and folder)"
    elif part="$(jq -ces "if length == 1 then .[0] else error(\"not one object\") end | $MANAGED_CHECK" "$f" 2>/dev/null)"; then
      parts="$parts$part"$'\n'
    else err="$f is not a valid managed file (docs/TEAM.md)"; fi
  done <<<"$files"
  printf '%s' "$parts" | jq -cs --arg paths "$files" --arg err "$err" '{paths: ($paths | split("\n")),
    teamRepos: ([.[].teamRepos // [] | .[]] | unique), observers: [.[].observers // [] | .[]],
    readonly: any(.[]; .readonly == true), minApprovals: ([.[].minApprovals // 0] | max // 0),
    error: (if $err == "" then null else $err end)}'
}

# Where observer mode comes from when the organization sets it, or nothing.
managed_readonly() {
  [ -n "$(managed_files)" ] || return 0
  command -v jq >/dev/null 2>&1 || { echo "your organization has a managed file, and it cannot be read without jq"; return 0; }
  managed_json | jq -r 'if .error then "your organization: \(.error)"
    elif .readonly then "set by your organization in \(.paths | join(", "))" else empty end'
}

# The team repos the organization sets, one per line.
managed_repos() {
  [ -n "$(managed_files)" ] || return 0
  managed_json 2>/dev/null | jq -r '.teamRepos[]' 2>/dev/null || true
}
