#!/bin/bash
# Example hooks.d script: after a start from deploys, a deploy on the commit's Sentry release, so Sentry can tell
# which release an error first showed up in. Copy it to ~/.config/deploys/hooks.d/post-deploy-sentry (chmod 700).
# Needs sentry-cli, logged in through the environment (SENTRY_AUTH_TOKEN, SENTRY_ORG and, for a project that is not
# in a .sentryclirc, SENTRY_PROJECT): the token stays in the environment, never on a command line.
# The release is named by the commit (create it with `sentry-cli releases new <sha>` in your CI; this script
# does not make releases, it only marks the deploy). A post-deploy hook cannot stop anything.
#   SENTRY_SET_COMMITS=1  also run `sentry-cli releases set-commits <sha> --auto` (needs the repository integration in
#                         Sentry), so "suspect commits" work; add SENTRY_FINALIZE=1 to finalize the release as well.
set -u
[ -n "${DEPLOYS_SHA:-}" ] || exit 0                    # no commit known: no release to point at
command -v sentry-cli >/dev/null 2>&1 || { echo "sentry-release: sentry-cli is not installed" >&2; exit 0; }
case "$DEPLOYS_SHA" in *[!0-9a-f]*) exit 0 ;; esac
if [ "${SENTRY_SET_COMMITS:-}" = 1 ]; then
  if sentry-cli releases set-commits "$DEPLOYS_SHA" --auto >/dev/null 2>&1; then echo "sentry-release: commits set on ${DEPLOYS_SHA:0:7}" >&2
  else echo "sentry-release: set-commits failed (repository integration set up? release exists?)" >&2; fi
fi
if [ "${SENTRY_FINALIZE:-}" = 1 ]; then
  sentry-cli releases finalize "$DEPLOYS_SHA" >/dev/null 2>&1 && echo "sentry-release: ${DEPLOYS_SHA:0:7} finalized" >&2 || echo "sentry-release: finalize failed" >&2
fi
env="${DEPLOYS_TARGET:-production}"
case "$env" in *[!A-Za-z0-9._-]*) env=production ;; esac
if sentry-cli releases deploys "$DEPLOYS_SHA" new -e "$env" -n "${DEPLOYS_PROJECT:-deploy}" >/dev/null 2>&1; then
  echo "sentry-release: ${DEPLOYS_SHA:0:7} deployed to $env" >&2
else
  echo "sentry-release: no deploy marked (is there a release named ${DEPLOYS_SHA:0:7}?)" >&2
fi
exit 0
