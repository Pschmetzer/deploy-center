#!/bin/bash
# deploys-fzf.sh — pick a project with fzf: failed, building, waiting and live projects in one list, with
# `deploys why` in the preview. Enter prints the project (platform:name), so it fits in other commands:
#
#   deploys logs "$(deploys-fzf.sh)"
#
# Keys in the list:
#   ctrl-l  the newest build log, in your pager
#   ctrl-o  open the site
#   ctrl-r  read the projects again
#   ctrl-d  deploy to production, after a y/N question (only y or yes starts it)
#
# It reads with `deploys status --json --no-github` and `deploys changed --json`, like the prompt segment.
#
# Env: DEPLOYS         the CLI (default: the app bundle, then deploys on PATH)
#      DEPLOYS_LANG    de: the list and the question in German
#      DEPLOYS_FZF_OPTS  more fzf options, for example "--height 60%"
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

de=false
case "${DEPLOYS_LANG:-${LANG:-}}" in de*) de=true ;; esac
say() { if $de; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
fi
self="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
tty="${DEPLOYS_FZF_TTY:-/dev/tty}"   # the tests answer the question through a file

need_cli() {
  if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
    say "The deploys CLI was not found. Install Deploy Center, or set DEPLOYS to the CLI." \
        "Die deploys-CLI wurde nicht gefunden. Installiere Deploy Center oder setze DEPLOYS auf die CLI." >&2; echo >&2
    exit 127
  fi
}

# One line per project: "platform:name<TAB>✗ name  platform  failed", failed first, then building, waiting, live.
list() {
  local out waiting src=0
  out="$("$bin" status --json --no-github </dev/null 2>/dev/null)" || src=$?
  # An empty list with a failed exit is "nothing could be read" (an expired token), not "all live".
  jq -e --argjson rc "$src" 'type == "array" and (length > 0 or $rc == 0)' >/dev/null 2>&1 <<<"$out" || {
    say "Could not read the projects (run deploys status in a terminal to see why)." \
        "Konnte die Projekte nicht lesen (deploys status im Terminal zeigt, warum)." >&2; echo >&2
    return 1; }
  local wrc=0
  waiting="$("$bin" changed --json </dev/null 2>/dev/null)" || wrc=$?
  # A failed read is "not known", not "nothing waiting": rows missing from the list then say so. A failed exit
  # leaves projects of unknown state out of the list (as the SwiftBar plugin reads it).
  known=true; [ "$wrc" = 0 ] || known=false
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$waiting" || { waiting='[]'; known=false; }
  jq -r --argjson waiting "$waiting" --argjson known "$known" --argjson de "$de" '
    def w(en; de): if $de then de else en end;
    # The phase the CLI gives decides (CRASHED, UNHEALTHY, ABANDONED and rejected are failed too); else the raw state.
    def failed: if (.phase | type) == "string" then .phase == "failed" else (.state // .lastState // "") | test("fail|error|crash|unhealthy|degraded|abandon|reject"; "i") end;
    def ref: "\(.platform):\(.name)";
    ($waiting | map(select(type == "object") | {key: ref, value: (.pendingCommits // null)}) | from_entries) as $w
    | map(select(type == "object" and .name and .platform))
    | map(. as $p | ref as $r
        | if failed then {o: 0, i: "✗", s: w("failed"; "fehlgeschlagen")}
          elif .building then {o: 1, i: "⚙", s: w("building"; "baut")}
          elif ($w | has($r)) then {o: 2, i: "⏳",
            s: (if ($w[$r] | type) == "number" then "\($w[$r]) " + (if $w[$r] == 1 then w("commit waiting"; "Commit wartet") else w("commits waiting"; "Commits warten") end) else w("changes waiting"; "Änderungen warten") end)}
          elif $known then {o: 3, i: "✓", s: "live"}
          else {o: 3, i: "?", s: w("live? (waiting not read)"; "live? (Wartende nicht gelesen)")} end
        | . + {r: $r, n: $p.name, p: $p.platform})
    | sort_by(.o, .n) | .[]
    | "\(.r)\t\(.i) \(.n)  \(.p)  \(.s)"' <<<"$out"
}

# "sha<TAB>commits" of the waiting head of platform:name, where the host can deploy a given commit; else nothing.
pin() {
  local p="${1%%:*}" n="${1#*:}"
  "$bin" providers --json </dev/null 2>/dev/null | jq -e --arg p "$p" 'any(.[]; (.id // .name) == $p and .caps.sha == true)' >/dev/null 2>&1 || return 0
  "$bin" changed --json </dev/null 2>/dev/null | jq -r --arg p "$p" --arg n "$n" \
    '[.[] | select(.platform == $p and .name == $n)][0] // empty | select((.headSha // "") | test("^[0-9a-fA-F]{7,40}$")) | "\(.headSha)\t\(.pendingCommits // "?")"' 2>/dev/null
}

deploy_one() {
  local ref="$1" platform name answer pinned sha="" en="" de_=""
  case "$ref" in *:*) platform="${ref%%:*}"; name="${ref#*:}" ;; *) echo "deploys-fzf: platform:name expected" >&2; return 2 ;; esac
  pinned="$(pin "$ref")"
  if [ -n "$pinned" ]; then
    sha="${pinned%%$'\t'*}"
    en=", ${pinned#*$'\t'} commit(s) waiting, at ${sha:0:7}"; de_=", ${pinned#*$'\t'} Commit(s) warten, Stand ${sha:0:7}"
  fi
  say "Deploy $name ($platform$en) to production now? [y/N] " "$name ($platform$de_) jetzt in Produktion deployen? [j/N] "
  read -r answer <"$tty" || answer=""
  case "$answer" in
    y|Y|yes|YES|j|J|ja|JA) "$bin" "$platform" deploy "$name" --yes ${sha:+--sha "$sha"} <"$tty" ;;
    *) say "Nothing was started." "Nichts wurde gestartet."; echo ;;
  esac
  say "Press Enter to go back." "Enter führt zurück."; read -r _ <"$tty" || true
}

case "${1:-}" in
  -h|--help) sed -n '2,/^set /p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
  --list) need_cli; list; exit $? ;;
  --pin) need_cli; pin "${2:-}"; exit 0 ;;
  # Run from inside fzf, whose own output is the pick: these talk to the terminal through stderr.
  --deploy) exec 1>&2; need_cli; deploy_one "${2:-}"; exit $? ;;
  --logs) exec 1>&2; need_cli; "$bin" logs "${2:-}" </dev/null 2>&1 | ${PAGER:-less -R}; exit 0 ;;
  "") ;;
  *) echo "deploys-fzf: unknown option $1" >&2; exit 2 ;;
esac

need_cli
command -v fzf >/dev/null 2>&1 || { say "fzf is not installed (brew install fzf)." "fzf ist nicht installiert (brew install fzf)." >&2; echo >&2; exit 127; }
command -v jq >/dev/null 2>&1 || { say "jq is not installed (brew install jq)." "jq ist nicht installiert (brew install jq)." >&2; echo >&2; exit 127; }

lines="$(list)" || exit 1
q="$(printf '%q' "$self")"
b="$(printf '%q' "$bin")"
header="$(say "enter: print  ctrl-l: log  ctrl-o: open  ctrl-r: reload  ctrl-d: deploy (asks)" \
              "Enter: ausgeben  Strg-L: Log  Strg-O: öffnen  Strg-R: neu lesen  Strg-D: deployen (fragt)")"
extra=(); read -r -a extra <<<"${DEPLOYS_FZF_OPTS:-}"   # a list of options, split at spaces
picked="$(printf '%s\n' "$lines" | fzf --delimiter "$(printf '\t')" --with-nth 2.. --no-multi --ansi \
  --header "$header" --preview "$b why {1}" --preview-window 'right,55%,wrap' \
  --bind "ctrl-l:execute($q --logs {1})" \
  --bind "ctrl-o:execute-silent($b open {1})" \
  --bind "ctrl-r:reload($q --list)" \
  --bind "ctrl-d:execute($q --deploy {1})+reload($q --list)" \
  ${extra[@]+"${extra[@]}"})" || exit $?
tab="$(printf '\t')"
printf '%s\n' "${picked%%"$tab"*}"
