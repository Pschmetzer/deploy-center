# shellcheck shell=bash
# lib/names.sh: the names for tab completion and lookups (remember_names), sourced by deploys.

# Names for tab completion and lookups, kept up to date by every list read: `names` (one per
# line, read by the completion scripts already in people's shell profiles, and by `ignore`) and
# names.json ([{name, platform, id}], read by lookup).
remember_names() {  # remember_names <p>, the list on stdin
  # In names.json this provider's entries are replaced by the fresh list, so a deleted project
  # goes with the next read; `names` is made from names.json (it used to keep every name for ever).
  # Two providers' lists are read at the same time: each writes its own temp file, and a lost
  # race only costs a name until the next read, never the list itself.
  # Two jq that write straight to the temp file (it was 3 jq, grep, sort and 2 mktemp).
  local p="$1" t="$CONFIG_DIR/names.$$.$RANDOM" n="$CONFIG_DIR/names.json"
  [ -f "$n" ] || n=/dev/null
  # Both are read raw, so a broken one counts as [] and cannot spoil the other.
  jq -cn --arg p "$p" --rawfile l /dev/stdin --rawfile n "$n" '
    def arr: (try fromjson catch []) | if type == "array" then . else [] end;
    ($l | arr) as $l | $n | arr
    | map(select(.platform != $p)) + ($l | map({name, platform:$p, id:(.id // .name)}))' \
    > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names.json" 2>/dev/null
  # Only plain names: the completion scripts read `names`, and a name like $(cmd) from a platform
  # list must never reach a shell. Each character is looked up in $ok (A-Z a-z 0-9 ._:@ +,=-):
  # test() with a regex for every name is many times slower. A name with a line break fails whole.
  jq -r '([range(128)] | map(false)) as $f
    | (reduce ("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:@ +,=-" | explode[]) as $c ($f; .[$c] = true)) as $ok
    | [.[]? | .name | strings | select(length > 0 and all(explode[]; $ok[.] == true))] | unique | .[]' \
    "$CONFIG_DIR/names.json" > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names" 2>/dev/null
  [ ! -e "$t" ] || rm -f "$t"
  return 0
}
