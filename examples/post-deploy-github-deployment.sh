#!/bin/bash
# Example hooks.d script: after a start from deploys, a GitHub deployment for that commit, so the repo's
# "Deployments" box and the pull request show it ("Deployed to production"). Copy it to
# ~/.config/deploys/hooks.d/post-deploy-github (chmod 700). Needs gh, logged in with a token that may write
# deployments (repo scope, or a fine-grained token with "Deployments: write").
#
# Which repo a project builds from: one line per project in ~/.config/deploys/github-deployments.json,
#   {"example-web": "example-org/example-web", "example-api": "example-org/example-api"}
# A project not in it is left alone. A post-deploy hook cannot stop anything; this one only reports.
set -u
map="${DEPLOYS_CONFIG:-$HOME/.config/deploys}/github-deployments.json"
[ -n "${DEPLOYS_SHA:-}" ] || exit 0           # no commit known: nothing to point the deployment at
[ -f "$map" ] || exit 0
repo="$(jq -r --arg p "${DEPLOYS_PROJECT:-}" '.[$p] // empty' "$map" 2>/dev/null)"
case "$repo" in ""|*[!A-Za-z0-9._/-]*|*/*/*) exit 0 ;; esac
case "${DEPLOYS_STATE:-}" in
  ERROR|error|failed|FAILED|canceled|CANCELED) state=failure ;;
  *) state=in_progress ;;                     # started: the host builds now
esac
env="${DEPLOYS_TARGET:-production}"
# One JSON body (with --input, gh would send -f fields as query parameters). No required contexts: the
# deployment is a record of a start, not a gate.
id="$(jq -cn --arg ref "$DEPLOYS_SHA" --arg env "$env" --arg d "Started by Deploy Center (${DEPLOYS_PLATFORM:-?})" \
    '{ref:$ref, environment:$env, auto_merge:false, required_contexts:[], description:$d}' \
  | gh api "repos/$repo/deployments" -X POST --input - --jq '.id' 2>/dev/null)" \
  || { echo "github-deployment: $repo: no deployment created" >&2; exit 0; }
case "$id" in ''|*[!0-9]*) exit 0 ;; esac
gh api "repos/$repo/deployments/$id/statuses" -X POST -f state="$state" \
  -f description="${DEPLOYS_PLATFORM:-?}: ${DEPLOYS_STATE:-started}" >/dev/null 2>&1 || true
echo "github-deployment: $repo $env ${DEPLOYS_SHA:0:7} ($state)" >&2
