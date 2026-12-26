#!/bin/bash
# Example hooks.d script: tells the receiver which commit was started for production, so it leaves the list of what waits.
# Copy it to ~/.config/deploys/hooks.d/post-deploy-live (chmod 700).
#   WAITING_URL    the address of the receiver, https:// (http:// only on 127.0.0.1)
#   WAITING_TOKEN  its LIVE_TOKEN (it goes to curl on stdin only)
# Both from the environment or, for an app started from the Dock (it has none of your shell's), from
# ~/.config/deploys/waiting.env (chmod 600): the lines WAITING_URL=... and WAITING_TOKEN=... The file is read, not run.
# Which repo a project builds from: ~/.config/deploys/waiting-repos.json, {"example-web": "example-org/example-web"}
# A post-deploy hook runs after the start: a build that fails later is off the list all the same.
set -u
[ -n "${DEPLOYS_SHA:-}" ] && [ "${DEPLOYS_TARGET:-production}" = production ] || exit 0
file="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/waiting.env"
if { [ -z "${WAITING_URL:-}" ] || [ -z "${WAITING_TOKEN:-}" ]; } && [ -f "$file" ]; then
  # ls for the rights of one file: stat differs between macOS and Linux.
  case "$(ls -ldL "$file" 2>/dev/null | cut -c5-10)" in
    ------)
      while IFS= read -r line || [ -n "$line" ]; do
        line="${line%$'\r'}"; line="${line#export }"; v="${line#*=}"; v="${v#[\"\']}"; v="${v%[\"\']}"
        case "$line" in
          WAITING_URL=*) WAITING_URL="${WAITING_URL:-$v}" ;;
          WAITING_TOKEN=*) WAITING_TOKEN="${WAITING_TOKEN:-$v}" ;;
        esac
      done < "$file" ;;
    *) echo "waiting: $file can be read by others and is not used (chmod 600 $file)" >&2 ;;
  esac
fi
[ -n "${WAITING_URL:-}" ] && [ -n "${WAITING_TOKEN:-}" ] || { echo "waiting: WAITING_URL and WAITING_TOKEN are not set (environment or $file): the commit stays on the list" >&2; exit 0; }
repo="$(jq -r --arg p "${DEPLOYS_PROJECT:-}" '.[$p] // empty' "${DEPLOYS_CONFIG:-$HOME/.config/deploys}/waiting-repos.json" 2>/dev/null)"
[ -n "$repo" ] || exit 0
case "$WAITING_TOKEN" in *[!A-Za-z0-9_-]*) echo "waiting: the token may hold letters, digits, _ and - only" >&2; exit 0 ;; esac
case "$WAITING_URL" in *[!A-Za-z0-9.:/_-]*) echo "waiting: WAITING_URL is not a plain address" >&2; exit 0 ;; https://*|http://127.0.0.1:*) ;; *) echo "waiting: WAITING_URL needs https://" >&2; exit 0 ;; esac
code="$(printf 'url = "%s/live"\nheader = "Authorization: Bearer %s"\n' "${WAITING_URL%/}" "$WAITING_TOKEN" \
  | curl -sS -K - --max-time 15 -H 'Content-Type: application/json' -o /dev/null -w '%{http_code}' \
      --data-binary "$(jq -nc --arg r "$repo" --arg s "$DEPLOYS_SHA" '{repo:$r, sha:$s}')" 2>/dev/null)" || code=000
case "$code" in 2*) ;; *) echo "waiting: the receiver answered HTTP $code" >&2 ;; esac
exit 0
