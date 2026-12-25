#!/bin/bash
# The app knows the states of Vercel and Render (app/Model.swift, Platform) by name. Every state their providers
# read as a phase must be handled there, or a deploy ends on the host while its row keeps "running":
# queued and building in DeployState.known, every end in Store.ended, and Row.look must colour it like its phase.
# Reads the sources only (no Swift, no network). Run: tests/providers/app-states.sh (tests/script-tests.sh runs it too).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }

# The jq phase table of a provider as "<state lowercased> <phase>" lines.
phases() {  # phases <file> <variable>
  sed -n "/^$2='/,/';\$/p" "$1" | sed 's/elif /\n/g; s/ else /\n/g; s/ if /\n/g' \
    | while IFS= read -r line; do
        ph="$(printf '%s\n' "$line" | sed -n 's/.*then "\([a-z]*\)".*/\1/p')"
        [ -n "$ph" ] || continue
        printf '%s\n' "$line" | sed 's/then ".*//' | grep -o '== "[A-Za-z_]*"' | sed 's/== "\(.*\)"/\1/' \
          | tr '[:upper:]' '[:lower:]' | while read -r s; do echo "$s $ph"; done
      done
}

known="$(sed -n '/static let known/,/]$/p' app/DeployState.swift | grep -o '"[a-z_]*"')"
ended="$(sed -n '/private func ended(/,/^    }$/p' app/Store.swift | grep -E '^ +case \(')"
look="$(sed -n '/static func look(_ raw/,/^    }$/p' app/Row.swift)"
ok_words="$(printf '%s\n' "$look" | grep 'return .ok')"
cancel_words="$(printf '%s\n' "$look" | grep 'return .cancelled')"
fail_words="$(printf '%s\n' "$look" | grep 'return .failed')"

check() {  # check <platform> <state> <phase>
  local p="$1" s="$2" ph="$3"
  case "$ph" in
    queued|building)
      printf '%s\n' "$known" | grep -qx "\"$s\"" && ok "$p $s is a known running state" || fail "$p $s" "not in DeployState.known" ;;
    *)
      printf '%s\n' "$ended" | grep -qF "(.$p, \"$s\")" && ok "$p $s ends the row" || fail "$p $s" "no case in Store.ended: the row stays running" ;;
  esac
  case "$ph" in
    ready) printf '%s' "$ok_words" | grep -qF "\"$s\"" && ok "$p $s looks live" || fail "$p $s" "Row.look does not show it as live" ;;
    canceled) printf '%s' "$cancel_words" | grep -qF "\"$s\"" && ok "$p $s looks cancelled" || fail "$p $s" "Row.look does not show it as cancelled" ;;
    failed)
      # Item.isFailureState: a word with "fail" in it, or "error".
      { case "$s" in *fail*|error) true ;; *) false ;; esac || printf '%s' "$fail_words" | grep -qF "\"$s\""; } \
        && ok "$p $s looks failed" || fail "$p $s" "Row.look does not show it as failed" ;;
  esac
}

for spec in vercel:VERCEL_PHASE render:RENDER_PHASE; do
  p="${spec%%:*}"
  table="$(phases "providers/$p.sh" "${spec#*:}")"
  n="$(printf '%s\n' "$table" | grep -c .)"
  [ "$n" -ge 7 ] && ok "$p: $n states read from the provider" || fail "$p" "only $n states read from providers/$p.sh: did the table move?"
  while read -r s ph; do [ -z "$s" ] || check "$p" "$s" "$ph"; done <<< "$table"
done
# Not in the phase table: a finished build Vercel holds back from production.
check vercel staged held

echo
[ "$fails" = 0 ] && echo "All app state tests passed." || { echo "$fails failed."; exit 1; }
