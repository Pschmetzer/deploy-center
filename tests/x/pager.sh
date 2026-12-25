#!/bin/bash
# Long answers on a terminal go through $PAGER (lib/cliout.sh). The terminal check is faked here; `script` checks the real one.
. "$(dirname "$0")/lib.sh"
set +e
printf '%s\n' '#!/bin/bash' 'echo "args: $*"; echo "paged: ${DEPLOYS_PAGED:-}"' 'exit ${FAKE_RC:-0}' > "$tmp/self"; chmod +x "$tmp/self"
. ./lib/cliout.sh
SELF="$tmp/self"; json=0; RED=""
page_tty() { return 0; }
export PAGER="sed s/^/paged-/"
for c in "history web" "timeline " "journal report" "config "; do page_wanted ${c}; expect "paged: $c" "$?" "0"; done
for c in "journal verify" "config export" "config import" "deploy web" "rollback web"; do page_wanted $c; expect "not paged: $c" "$?" "1"; done
json=1 page_wanted history web; expect "--json is not paged" "$?" "1"
PAGER=cat page_wanted history web; expect "PAGER=cat turns it off" "$?" "1"
PAGER= page_wanted history web; expect "an empty PAGER turns it off" "$?" "1"
PAGER=no-such-pager page_wanted history web; expect "a missing pager: plain output" "$?" "1"
PAGED=1 page_wanted history web; expect "the paged run does not page again" "$?" "1"
expect "through the pager" "$(page_run history web)" $'paged-args: history web\npaged-paged: 1'
RED=x; has "colours are kept" "$(page_run history web)" "history web --color=always"; RED=""
FAKE_RC=3 page_run history web >/dev/null; expect "the status is the command's" "$?" "3"
page_tty() { return 1; }; page_wanted history web; expect "a pipe is not paged" "$?" "1"
[ "$fails" = 0 ] || exit 1
