#!/bin/bash
# The app knows the states of Vercel and Render (app/Model.swift, Platform) by name. Every state their providers
# read as a phase must be handled there, or a deploy ends on the host while its row keeps "running":
# queued and building in DeployWord.inProgress, every end in Store.ended, and Row.look must colour it like its phase.
# Reads the sources only (no Swift, no network). Run: tests/providers/app-states.sh (tests/script-tests.sh runs it too).
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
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

# The app names states as cases of the DeployWord enum (app/DeployState.swift): "<raw value> <case>" lines.
words="$(sed -n '/^enum DeployWord/,/^}$/p' app/DeployState.swift | sed -n 's/^    case //p' | tr ',' '\n' \
  | sed -n 's/^ *\([A-Za-z]*\) *= *"\([a-z_]*\)" *$/\2 \1/p; s/^ *\([A-Za-z]*\) *$/\1 \1/p')"
known="$(sed -n '/static let inProgress/,/]$/p' app/DeployState.swift | sed 's/.*= *\[//')"
ended="$(sed -n '/private func ended(/,/^    }$/p' app/Store.swift | grep -E '^ +case \(')"
look="$(sed -n '/static func look(_ raw/,/^    }$/p' app/Row.swift)"
ok_words="$(printf '%s\n' "$look" | grep 'return .ok')"
cancel_words="$(printf '%s\n' "$look" | grep 'return .cancelled')"
fail_words="$(printf '%s\n' "$look" | grep 'return .failed')"

word() { printf '%s\n' "$words" | awk -v r="$1" '$1 == r { print $2; exit }'; }   # word <raw state>: its case
# names <text> <regex before> <case>: the text names exactly this case (.canceled is not .cancelled).
names() { printf '%s\n' "$1" | grep -qE "$2\\.$3([^A-Za-z]|\$)"; }

check() {  # check <platform> <state> <phase>
  local p="$1" s="$2" ph="$3" w
  w="$(word "$s")"
  [ -n "$w" ] || { fail "$p $s" "no case of DeployWord: the app does not know this state"; return; }
  case "$ph" in
    queued|building)
      names "$known" "" "$w" && ok "$p $s is a known running state" || fail "$p $s" "not in DeployWord.inProgress" ;;
    *)
      names "$ended" "\\(\\.$p, " "$w" && ok "$p $s ends the row" || fail "$p $s" "no case in Store.ended: the row stays running" ;;
  esac
  case "$ph" in
    ready) names "$ok_words" "" "$w" && ok "$p $s looks live" || fail "$p $s" "Row.look does not show it as live" ;;
    canceled) names "$cancel_words" "" "$w" && ok "$p $s looks cancelled" || fail "$p $s" "Row.look does not show it as cancelled" ;;
    failed)
      # Item.isFailureState: a word with "fail" in it, or "error".
      { case "$s" in *fail*|error) true ;; *) false ;; esac || names "$fail_words" "" "$w"; } \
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
