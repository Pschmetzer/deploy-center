#!/bin/bash
# deploys-notes.sh — the ⌃↵ action of the Alfred filter on a waiting project: "notes <platform>:<name>" (or "notes <name>")
# → its release notes (`deploys notes`: what is merged but not live, as Markdown) on stdout, for Alfred's
# "Copy to Clipboard". Read-only. Only a project name passes (letters, digits, . _ : -, one / for project/service); anything else is refused.
#
# Env: DEPLOYS  the CLI (default: the app bundle, then deploys on PATH)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
arg="${1:-}"; ref="${arg#notes }"
[[ "$arg" == "notes "* && "$ref" =~ ^[A-Za-z0-9._:-]+(/[A-Za-z0-9._-]+)?$ && "$ref" != *..* ]] || { echo "Not a project: $arg" >&2; exit 1; }
# shellcheck source=find-cli.sh
. "$(dirname "$0")/find-cli.sh"
bin="$(alfred_cli)"; [ -n "$bin" ] || bin="deploys"
# A failed read may still print part of the notes: copying half of them would look complete, so it counts as failed.
notes="$("$bin" notes "$ref" </dev/null 2>/dev/null)" || { echo "Could not read the release notes of $ref (deploys notes $ref)" >&2; exit 1; }
notes="$(printf '%s\n' "$notes" | sed $'s/\x1b\\[[0-9;?]*[ -/]*[@-~]//g')"
[ -n "$(printf '%s' "$notes" | tr -d '[:space:]')" ] || { echo "No release notes for $ref: nothing waits" >&2; exit 1; }
printf '%s\n' "$notes"
