#!/bin/bash
# deploys ignore-step: a fake vercel CLI with a made-up project; no network, no account.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
has() { case "$2" in *"$3"*) echo "ok   $1" ;; *) echo "FAIL $1: no [$3] in [$2]"; fails=$((fails+1)) ;; esac; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_VERCEL_REST=0 DEPLOYS_VERCEL_TEAM=team_demo
export FX="$tmp/fx" CALLS="$tmp/calls" BODY="$tmp/body"
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin"; : > "$CALLS"
# `vercel api <url> [--method PATCH --input <file>]`
cat > "$tmp/bin/vercel" <<'EOS'
#!/bin/bash
[ "${1:-}" = api ] || exit 1
echo "$*" | sed 's/--input .*/--input/' >> "$CALLS"
url="$2"; m=GET; inp=""
while [ $# -gt 0 ]; do case "$1" in --method) m="$2" ;; --input) inp="$2" ;; esac; shift; done
[ "$m" = GET ] || { cp "$inp" "$BODY"; echo '{"id":"prj_demo"}'; exit 0; }
case "$url" in /v9/projects/demo-web*) cat "$FX" ;; *) echo "Error: Not found" >&2; exit 1 ;; esac
EOS
chmod +x "$tmp/bin/vercel"; export PATH="$tmp/bin:$PATH"
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
run() { local rc=0 o; o="$(lib x_ignore_step_main "$@" 2>&1)" || rc=$?; printf '%s\n' "$o"; echo "rc=$rc"; }
def='git diff --quiet ${VERCEL_GIT_PREVIOUS_SHA:-HEAD^} HEAD -- .'

echo '{"id":"prj_demo","name":"demo-web","commandForIgnoringBuildStep":null}' > "$FX"
r="$(run demo-web)"
has "ignore-step: without --yes the proposal is shown" "$r" "Would be: $def"
has "ignore-step: and nothing is written" "$r" "Nothing was changed"
expect "ignore-step: only a read" "$(grep -c PATCH "$CALLS")" 0
r="$(run demo-web --yes)"
has "ignore-step: --yes writes" "$r" "Set to: $def"
has "ignore-step: by the project's id" "$(cat "$CALLS")" "/v9/projects/prj_demo?teamId=team_demo --method PATCH"
expect "ignore-step: the body" "$(jq -r .commandForIgnoringBuildStep "$BODY")" "$def"
echo "{\"id\":\"prj_demo\",\"commandForIgnoringBuildStep\":\"exit 1\"}" > "$FX"
r="$(run demo-web --remove --yes --json)"
expect "ignore-step: --remove sends null" "$(jq -c . "$BODY") $(sed -n 1p <<<"$r" | jq -c '[.current,.new,.changed]')" '{"commandForIgnoringBuildStep":null} ["exit 1",null,true]'
: > "$CALLS"
r="$(run demo-web --command 'exit 1' --yes)"
has "ignore-step: the same is left alone" "$r" "already so"
expect "ignore-step: without a write" "$(grep -c PATCH "$CALLS")" 0
r="$(DEPLOYS_READONLY=1 run demo-web --yes)"
has "ignore-step: observer mode refuses" "$r" "Observer mode"
expect "ignore-step: and writes nothing" "$(grep -c PATCH "$CALLS")" 0
r="$(run nothing-here --yes)"
has "ignore-step: an unknown project is an error" "$r" "Could not read the Vercel project"
r="$(run 'a/b' --yes)"
has "ignore-step: a path is no name" "$r" "Invalid name"
r="$(run demo-web --command "$(printf 'a\nb')")"
has "ignore-step: one line only" "$r" "one line"
exit "$fails"
