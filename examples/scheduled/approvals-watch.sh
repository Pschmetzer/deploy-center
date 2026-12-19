#!/bin/bash
# approvals-watch.sh — every minute: a push when a Claude Code session waits 2 min or more for your approval or answer.
# OFF until you switch it on (README.md).
#   deploys approvals --notify   each wait once (Mac notice, DEPLOYS_NOTIFY_CMD, the push webhook of `deploys notify`,
#                                which reaches your phone)
# It reads this computer only: it approves, answers and ends nothing.
set -u
. "$(dirname "$0")/lib.sh"
dc approvals --notify >/dev/null 2>&1 || true
