#!/bin/bash
# Example hooks.d script: after a start from deploys, one line in the day's note, as a work log of your own
# (an Obsidian daily-note folder, or any folder of Markdown files). Copy it to
# ~/.config/deploys/hooks.d/post-deploy-diary (chmod 700).
#   DIARY_DIR  the folder; the note is DIARY_DIR/YYYY-MM-DD.md and is made when it is not there
# The line says "started": a hook after the start does not know how the build ends. A post-deploy hook cannot
# stop anything; this one only reports.
set -u
[ -n "${DIARY_DIR:-}" ] || exit 0
[ -d "$DIARY_DIR" ] || { echo "diary: DIARY_DIR is not a folder" >&2; exit 0; }
clean() { printf '%s' "$1" | tr -d '[:cntrl:]'; }
sha="$(clean "${DEPLOYS_SHA:-}")"
if printf -- '- %s %s started on %s%s\n' "$(date +%H:%M)" "$(clean "${DEPLOYS_PROJECT:-?}")" \
  "$(clean "${DEPLOYS_PLATFORM:-?}")" "${sha:+, ${sha:0:7}}" >> "$DIARY_DIR/$(date +%Y-%m-%d).md"; then
  echo "diary: line added" >&2
else
  echo "diary: the note could not be written" >&2
fi
exit 0
