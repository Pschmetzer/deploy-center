#!/bin/bash
# deploys thanks: a heart for the approved pull requests of the newest live deploy, never without --yes.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
S=aaaa111aaaa111aaaa111aaaa111aaaa111aaaa
out="$( export DEPLOYS_LIB=1; . ./deploys; set +e; . lib/x-thanks.sh
  live_last_or_die() { [ "$1" = web ] || die "The journal has no deploy of $1"; jq -nc --arg s "$S" '{repo:"acme/shop", sha:$s, prs:[{n:12},{n:13},{n:14}]}'; }
  gh() { case "$*" in
      *POST*) echo "$*" >> "$tmp/posted" ;;
      *pulls/12/*) echo '[{"state":"CHANGES_REQUESTED","submitted_at":"2026-01-01T00:00:00Z","user":{"login":"dev-two","type":"User"}},{"state":"APPROVED","submitted_at":"2026-01-02T00:00:00Z","user":{"login":"dev-two","type":"User"}}]' ;;
      *pulls/13/*) echo '[{"state":"APPROVED","submitted_at":"2026-01-01T00:00:00Z","user":{"login":"dev-two","type":"User"}},{"state":"DISMISSED","submitted_at":"2026-01-02T00:00:00Z","user":{"login":"dev-two","type":"User"}},{"state":"APPROVED","submitted_at":"2026-01-02T00:00:00Z","user":{"login":"helper[bot]","type":"Bot"}}]' ;;
      *--paginate*pulls/14/*) echo '[{"state":"APPROVED","submitted_at":"2026-01-01T00:00:00Z","user":{"login":"dev-three","type":"User"}}]'; echo '[{"state":"CHANGES_REQUESTED","submitted_at":"2026-01-03T00:00:00Z","user":{"login":"dev-three","type":"User"}}]' ;;
      *) echo '[]' ;; esac; }
  x_thanks_main web; [ -f "$tmp/posted" ] && echo "posted without --yes"
  x_thanks_main web --yes; (x_thanks_main api) 2>&1; x_thanks_main web x 2>&1 )"
has "says whom it would thank" "$out" "Would thank dev-two with a heart on acme/shop#12."
case "$out" in *"without --yes"*|*"#13"*|*"#14"*) fail "only the approved one, only with --yes" "$out" ;; *) ok "only the approved one, only with --yes" ;; esac
expect "--yes: one heart" "$(cat "$tmp/posted")" "api -X POST repos/acme/shop/issues/12/reactions -f content=heart"
has "without a deploy it says so" "$out" "no deploy of api"
cli thanks >/dev/null 2>&1; expect "without a project: usage" "$?" 2
[ "$fails" = 0 ]
