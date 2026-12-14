# shellcheck shell=bash
# lib/x-updates.sh — `deploys updates`: which installed apps and tools have an update waiting. Read on demand only,
# nothing is installed: each row names the command that would.
#
#   deploys updates [--json]     Homebrew formulae and casks (brew outdated) and App Store apps (mas outdated, when
#                                mas is installed). No `brew update` first: the list is as fresh as the last one.
#
# Tests set DEPLOYS_BREW and DEPLOYS_MAS (fakes).
# Sourced by deploys; uses die, die_usage, json.
# x-command: updates | apps and tools with an update waiting (Homebrew, App Store) | deploys updates [--json]

x_updates_main() {
  local a
  for a in "$@"; do case "$a" in --json) json=1 ;; *) die_usage "Usage: deploys updates [--json]" ;; esac; done
  local brew="${DEPLOYS_BREW:-brew}" mas="${DEPLOYS_MAS:-mas}" b='{}' m="" notes=() rows
  if command -v "$brew" >/dev/null 2>&1; then
    b="$(HOMEBREW_NO_AUTO_UPDATE=1 "$brew" outdated --json=v2 2>/dev/null)" || { b='{}'; notes[${#notes[@]}]="brew outdated failed"; }
    jq -e . >/dev/null 2>&1 <<<"$b" || { b='{}'; notes[${#notes[@]}]="brew outdated gave no JSON"; }
  else notes[${#notes[@]}]="Homebrew is not installed"; fi
  if command -v "$mas" >/dev/null 2>&1; then
    m="$("$mas" outdated 2>/dev/null)" || { m=""; notes[${#notes[@]}]="mas outdated failed"; }
  else notes[${#notes[@]}]="App Store apps are not listed (brew install mas)"; fi
  # mas prints "<id> <name> (<old> -> <new>)".
  rows="$(jq -nc --argjson b "$b" --arg m "$m" '
    [ ($b.formulae // [])[] | {source: "formula", name: .name, installed: (.installed_versions | join(", ")), latest: .current_version,
        pinned: (.pinned // false), command: ("brew upgrade " + .name)} ] +
    [ ($b.casks // [])[] | {source: "cask", name: .name, installed: (.installed_versions | if type == "array" then join(", ") else . end),
        latest: .current_version, pinned: false, command: ("brew upgrade --cask " + .name)} ] +
    [ $m | split("\n")[] | capture("^\\s*(?<id>[0-9]+)\\s+(?<name>.+)\\s+\\((?<old>[^()]+) -> (?<new>[^()]+)\\)\\s*$") |
        {source: "appstore", name: .name, installed: .old, latest: .new, pinned: false, command: ("mas upgrade " + .id)} ]')" \
    || die "The update lists could not be read."
  if [ "${json:-0}" = 1 ]; then
    jq -nc --argjson items "$rows" '{items: $items, notes: $ARGS.positional}' --args ${notes[@]+"${notes[@]}"}; return 0
  fi
  jq -r 'if length == 0 then "Nothing to update." else (.[] | "  \(.source)  \(.name)  \(.installed) -> \(.latest)\(if .pinned then "  [pinned]" else "" end)    \(.command)") end' <<<"$rows"
  local n; for n in ${notes[@]+"${notes[@]}"}; do echo "$n"; done
}
