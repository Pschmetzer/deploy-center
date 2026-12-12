# shellcheck shell=bash
# Sourced first by every test suite: no test may touch this account's real history or config.
# With this set, `deploys` keeps the history in DEPLOYS_CONFIG (never in the Mac app's file) and never uses
# the real ~/.config/deploys.
export DEPLOYS_TESTING=1
# Your own settings (DEPLOYS_AUTOFIX_PER_DAY, DEPLOYS_TIMEOUT …) change what the tests expect.
for _v in $(env | sed -n 's/^\(DEPLOYS_[A-Z0-9_]*\)=.*/\1/p'); do
  case "$_v" in DEPLOYS_TESTING|DEPLOYS_CONFIG|DEPLOYS_JOURNAL|DEPLOYS_TEST_*|DEPLOYS_BIN|DEPLOYS_LIB) ;; *) unset "$_v" ;; esac
done
unset _v
