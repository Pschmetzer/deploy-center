#!/bin/bash
# deploys-error.sh — the ⌥↵ action of the Alfred filter on a failed project: "error <platform>:<name>" (or "error <name>")
# → the first error block of its newest build log as a prompt for Claude Code, Cursor or a chat, on stdout, for Alfred's
# "Copy to Clipboard". Read-only: it reads `deploys logs`, which masks keys, tokens and passwords itself.
# The excerpt is the CLI's own (deploys ai): from 10 lines before the first error line, 80 lines at most; without an
# error line, the last 80 lines. Only a project name passes (letters, digits, . _ : -); anything else is refused.
#
# Env: DEPLOYS  the CLI (default: the app bundle, then deploys on PATH)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
arg="${1:-}"; ref="${arg#error }"
[[ "$arg" == "error "* && "$ref" =~ ^[A-Za-z0-9._:-]+$ ]] || { echo "Not a project: $arg" >&2; exit 1; }
bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="deploys"
fi
log="$("$bin" logs "$ref" 300 </dev/null 2>/dev/null)" || { echo "Could not read the build log of $ref (deploys logs $ref)" >&2; exit 1; }
[ -n "$log" ] || { echo "The build log of $ref is empty" >&2; exit 1; }
# Colour codes out; the same excerpt as the CLI's ai_excerpt.
excerpt="$(printf '%s\n' "$log" | sed $'s/\x1b\\[[0-9;?]*[ -/]*[@-~]//g' | awk '{ l[NR] = $0; s = tolower($0)
  if (!f && s ~ /(error|failed|failure|fatal|exception|traceback|err!|cannot find|exited with [0-9]+)/ \
      && s !~ /((0|no|zero) (errors?|failed|failures?)|warn|deprecat|cache not found)/) f = NR }
  END { a = f ? f - 10 : NR - 79; if (a < 1) a = 1; b = f ? a + 79 : NR; for (i = a; i <= b && i <= NR; i++) print l[i] }')"
# A fence longer than any run of backticks in the log, so the log cannot close it.
longest="$(printf '%s\n' "$excerpt" | grep -o '`*' | awk '{ if (length($0) > m) m = length($0) } END { print m + 0 }')"
n=$((longest + 1)); [ "$n" -ge 3 ] || n=3
fence="$(printf '%*s' "$n" '' | tr ' ' '`')"
name="${ref#*:}"; plat=""; [ "$name" = "$ref" ] || plat="${ref%%:*}"
case "$plat" in
  "") ;; amplify) plat="AWS Amplify" ;; digitalocean) plat="DigitalOcean" ;; ghpages) plat="GitHub Pages" ;; hook) plat="Deploy hook" ;;
  cloudflare) plat="Cloudflare Pages" ;; firebase) plat="Firebase Hosting" ;; deno) plat="Deno Deploy" ;; fly) plat="Fly.io" ;;
  *) plat="$(printf '%s' "${plat:0:1}" | tr '[:lower:]' '[:upper:]')${plat:1}" ;;
esac
printf 'The %sdeploy of "%s" failed.\n\nBuild log (first error):\n%s\n%s\n%s\n\nFind the cause and propose a fix.\n' \
  "${plat:+$plat }" "$name" "$fence" "$excerpt" "$fence"
