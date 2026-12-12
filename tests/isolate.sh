# shellcheck shell=bash
# Sourced first by every test suite: no test may touch this account's real history or config.
# With this set, `deploys` keeps the history in DEPLOYS_CONFIG (never in the Mac app's file) and never uses
# the real ~/.config/deploys.
export DEPLOYS_TESTING=1
