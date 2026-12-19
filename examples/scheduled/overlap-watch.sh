#!/bin/bash
# overlap-watch.sh — every 30 minutes: tells about new double work once. OFF until you switch it on (README.md).
#   deploys overlap --notify     open pull requests, session branches and local Claude sessions that change the same
#                                files or have a similar title; each new pair once (Mac notice, DEPLOYS_NOTIFY_CMD, the
#                                push webhook of `deploys notify`, which reaches your phone)
# It reads GitHub and this computer only: it closes, merges, stops and deploys nothing.
set -u
. "$(dirname "$0")/lib.sh"
dc overlap --notify >/dev/null 2>&1 || true
