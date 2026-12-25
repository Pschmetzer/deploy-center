#!/bin/bash
# Sweeps over every extra command (`deploys more --json`): a wrong option is exit 2, no command answers with a bash error
# message, `<command> --help` is exit 0 and names the command; and names with spaces, quotes and other awkward characters
# go through the commands that take a project name. Fakes only, nothing is started.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0 DEPLOYS_NO_GITHUB=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/cwd"
cd "$tmp/cwd" || exit 1
d="$OLDPWD/deploys"
names="$(bash "$d" more --json | jq -r '.[].name')"
[ "$(printf '%s\n' "$names" | wc -l | tr -d ' ')" -gt 100 ] && ok "more --json lists the extra commands" || fail "more --json lists the extra commands" "too few"

# macOS has no `timeout`: the same in perl (the whole process group goes, exit 124).
if ! command -v timeout >/dev/null 2>&1; then
  timeout() {
    perl -e '$t = shift; $p = fork; die unless defined $p; if (!$p) { setpgrp; exec @ARGV; exit 127 }
      $SIG{ALRM} = sub { kill "KILL", -$p; waitpid $p, 0; exit 124 }; alarm $t; waitpid $p, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$@"
  }
  export -f timeout
fi
# A Deploy Center app running on this Mac is not the test's: `claude` would wait a minute for its answer.
mkdir -p "$tmp/bin"; printf '#!/bin/sh\ncase "$*" in *"Deploy Center.app"*) exit 1 ;; esac\nPATH="${PATH#*:}" exec pgrep "$@"\n' > "$tmp/bin/pgrep"
chmod +x "$tmp/bin/pgrep"; export PATH="$tmp/bin:$PATH"

# One command: a wrong option, --help and no argument. Run eight at a time; each prints what is wrong, one line.
export d tmp
sweep_one() {
  local c="$1" out rc
  out="$(timeout 30 bash "$d" "$c" --bogus-flag 2>&1)"; rc=$?
  { [ "$rc" = 2 ] && [ -n "$out" ]; } || echo "bogus $c(exit $rc)"
  out="$(timeout 30 bash "$d" "$c" --help 2>&1)"; rc=$?
  { [ "$rc" = 0 ] && case "$out" in *"deploys $c"*) true ;; *) false ;; esac; } || echo "help $c(exit $rc)"
  # journal-tail follows until it is stopped: without an argument means --no-follow here.
  local bare=""; [ "$c" != journal-tail ] || bare=--no-follow
  # whatsnew prints the CHANGELOG, which quotes old bash errors in its text: only its errors count.
  if [ "$c" = whatsnew ]; then out="$(timeout 30 bash "$d" "$c" 2>&1 >/dev/null)"; rc=$?
  else out="$(timeout 30 bash "$d" "$c" $bare 2>&1)"; rc=$?; fi
  case "$out" in *": line "[0-9]*": "*|*"unbound variable"*|*"syntax error"*|*"command not found"*) echo "bashmsg $c" ;; esac
  [ "$rc" -le 3 ] || echo "noarg $c(exit $rc)"
}
export -f sweep_one
res="$(printf '%s\n' $names | xargs -P 8 -I{} bash -c 'sweep_one "$1"' _ {} 2>&1)"
# 418: a wrong option is exit 2 with a message, and --help is exit 0 and names the command.
# 419: with no argument no command shows a bash error (a line number, an unbound variable, a syntax error), none exits above 3.
for k in bogus help bashmsg noarg; do
  x="$(printf '%s\n' "$res" | sed -n "s/^$k //p" | tr '\n' ' ')"
  case "$k" in
    bogus) t="every extra command: --bogus-flag is exit 2 with a message" ;;
    help) t="every extra command: --help is exit 0 and names the command" ;;
    bashmsg) t="no extra command shows a bash error without an argument" ;;
    noarg) t="no extra command exits above 3 without an argument" ;;
  esac
  [ -z "$x" ] && ok "$t" || fail "$t" "$x"
done

# 420: names with spaces, quotes, dashes and non-ASCII letters through the commands that take a name: no bash error, no start.
odd=('two words' "it's" 'say "hi"' '-dash' 'ünï cödé' 'a;b' '$(x)' 'tab	name')
bad=""
for n in "${odd[@]}"; do
  for cmd in "star" "snooze" "ignore" "pin" "deploy --dry-run" "watch" "risk"; do
    # shellcheck disable=SC2086  # the words of the command
    out="$(timeout 30 bash "$d" $cmd "$n" 2>&1)"; rc=$?
    case "$out" in *": line "[0-9]*": "*|*"unbound variable"*|*"syntax error"*|*"command not found"*) bad="$bad [$cmd $n]" ;; esac
    [ "$rc" -le 3 ] || bad="$bad [$cmd $n exit $rc]"
  done
done
[ -z "$bad" ] && ok "awkward names: no bash error, nothing breaks" || fail "awkward names" "$bad"
[ ! -s "$tmp/journal.jsonl" ] && ok "awkward names: nothing was started (the journal is empty)" || fail "awkward names" "journal has lines: $(head -n 2 "$tmp/journal.jsonl")"

echo; [ "$fails" = 0 ] && echo "cli sweep tests: all ok" || { echo "cli sweep tests: $fails failed"; exit 1; }
