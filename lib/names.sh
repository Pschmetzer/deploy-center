# shellcheck shell=bash
# lib/names.sh: the names for tab completion and lookups (remember_names), sourced by deploys.
# shellcheck disable=SC2154  # CONFIG_DIR comes from deploys

# Names for tab completion and lookups, kept up to date by every list read: `names` (one per
# line, read by the completion scripts already in people's shell profiles, and by `ignore`) and
# names.json ([{name, platform, id}], read by lookup).
remember_names() {  # remember_names <p>, the list on stdin
  # In names.json this provider's entries are replaced by the fresh list, so a deleted project
  # goes with the next read; `names` is made from names.json (it used to keep every name for ever).
  # Two providers' lists are read at the same time: each writes its own temp file, and a lost
  # race only costs a name until the next read, never the list itself.
  local p="$1" list t; list="$(cat)"
  t="$(mktemp "$CONFIG_DIR/names.XXXXXX" 2>/dev/null)" || return 0

  { cat "$CONFIG_DIR/names.json" 2>/dev/null || echo '[]'; } \
    | jq -c --arg p "$p" --argjson l "$(echo "$list" | jq -c 'if type == "array" then . else [] end' 2>/dev/null || echo '[]')" \
        '(if type == "array" then . else [] end) | map(select(.platform != $p)) + ($l | map({name, platform:$p, id:(.id // .name)}))' \
        > "$t" 2>/dev/null && mv -f "$t" "$CONFIG_DIR/names.json" 2>/dev/null; rm -f "$t"
  t="$(mktemp "$CONFIG_DIR/names.XXXXXX" 2>/dev/null)" || return 0
  # Only plain names: the completion scripts read this file, and a name like $(cmd) from a
  # platform list must never reach a shell. ASCII classes in the C locale: [[:alnum:]] means other things in other locales.
  jq -r '.[]? | .name' "$CONFIG_DIR/names.json" 2>/dev/null | { LC_ALL=C grep -E '^[A-Za-z0-9._:@ +,=-]+$' || true; } | sort -u > "$t" 2>/dev/null \
    && mv -f "$t" "$CONFIG_DIR/names" 2>/dev/null; rm -f "$t" "$CONFIG_DIR/names.tmp" "$CONFIG_DIR/names.new"
  return 0
}
