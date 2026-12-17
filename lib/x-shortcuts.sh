# shellcheck shell=bash
# lib/x-shortcuts.sh — `deploys shortcuts [<word>...] [--lang en|de] [--markdown] [--json]`: the keyboard shortcuts of the Mac app,
# per window, read from the list the app shows on ⌘/ (app/ShortcutSheet.swift), so the two cannot drift apart.
# The app bundle and the CLI tarball carry a copy of that file next to the script. Reads only.
# x-command: shortcuts | the Mac app's keyboard shortcuts, per window | deploys shortcuts [<word>...] [--lang en|de] [--markdown] [--json]

# shortcuts_from <file> <lang> <words>: {groups:[{name, entries:[{keys, title}]}]}; every word has to be in the title or keys.
shortcuts_from() {
  jq -cRs --arg lang "$2" --arg words "$3" '
    def str: "\"((?:[^\"\\\\]|\\\\.)*)\"";
    def text: "(?:L\\(" + str + ",\\s*" + str + "\\)|" + str + ")";
    def pick($c; $i): (if $c[$i + 2].string != null then $c[$i + 2].string
                       elif $lang == "de" then $c[$i + 1].string else $c[$i].string end) | gsub("\\\\(?<q>[\"\\\\])"; .q);
    ($words | ascii_downcase | [splits("\\s+")] | map(select(. != ""))) as $w
    | reduce split("\n")[] as $line ([];
        # Only lines the patterns read whole: one odd line is skipped, it does not empty the list.
        if ($line | test("ShortcutGroup\\(name:\\s*" + text)) then
          ($line | match("ShortcutGroup\\(name:\\s*" + text).captures) as $c | . + [{name: pick($c; 0), entries: []}]
        elif length > 0 and ($line | test("keys:\\s*" + text + ",\\s*title:\\s*" + text)) then
          ($line | match("keys:\\s*" + text + ",\\s*title:\\s*" + text).captures) as $c
          | .[-1].entries += [{keys: pick($c; 0), title: pick($c; 3)}]
        else . end)
    | {groups: [ .[] | .entries |= map(select(((.title + " " + .keys) | ascii_downcase) as $t | all($w[]; . as $x | $t | contains($x))))
                 | select(.entries | length > 0) ]}' < "$1"
}

shortcuts_markdown() {
  jq -r 'if (.groups | length) == 0 then "No shortcut matches." else
    .groups[] | "## \(.name)", "", "| Keys | |", "| --- | --- |",
      (.entries[] | "| \(.keys | gsub("\\|"; "\\|")) | \(.title | gsub("\\|"; "\\|")) |"), "" end'
}

shortcuts_print() {
  jq -r 'if (.groups | length) == 0 then "No shortcut matches." else
    .groups[] | .name, (.entries[] | "  \(.keys)\(" " * ([18 - (.keys | length), 2] | max))\(.title)"), "" end'
}

x_shortcuts_main() {
  local md=0 lang="" words="" f="$SELF_DIR/app/ShortcutSheet.swift" out
  local usage="Usage: deploys shortcuts [<word>...] [--lang en|de] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --lang) case "${2:-}" in en|de) lang="$2"; shift ;; *) die_usage "--lang takes en or de" ;; esac ;;
      --markdown) md=1 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) words="$words $1" ;;
    esac
    shift
  done
  if [ -z "$lang" ]; then case "${LC_ALL:-${LANG:-}}" in de*) lang=de ;; *) lang=en ;; esac; fi
  [ -f "$f" ] || die "The shortcut list is not here: it comes with the Mac app (app/ShortcutSheet.swift next to deploys)."
  out="$(shortcuts_from "$f" "$lang" "$words")"
  [ "$(jq '[.groups[].entries[]] | length' <<<"$out")" != 0 ] || [ -n "$words" ] || die "No shortcuts found in $f."
  if [ "${json:-0}" = 1 ]; then jq . <<<"$out"; elif [ "$md" = 1 ]; then shortcuts_markdown <<<"$out"; else shortcuts_print <<<"$out"; fi
}
