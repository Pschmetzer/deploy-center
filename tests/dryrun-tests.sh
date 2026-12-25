#!/bin/bash
# `deploys --dry-run`: reads go out, writes are shown and not sent, secrets stay out of what is shown.
# No network: the "real" curl, aws and gh behind the stand-ins only write down what reached them.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
has()  { case "$2" in *"$3"*) ok "$1" ;; *) fail "$1" "[$3] not in: $2" ;; esac; }
lacks() { case "$2" in *"$3"*) fail "$1" "[$3] is in: $2" ;; *) ok "$1" ;; esac; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
for t in curl aws gh; do
  printf '#!/bin/bash\necho "%s $*" >> "%s/sent"\ncase "$*" in *"-K -"*) cat > /dev/null ;; esac\necho "{}"\n' "$t" "$tmp" > "$tmp/bin/$t"
done
chmod +x "$tmp/bin"/*
export PATH="$tmp/bin:$PATH" TMPDIR="$tmp"
. ./lib/dryrun.sh
dryrun_setup
: > "$tmp/sent"
sent() { grep -c . "$tmp/sent"; }

curl -sS -X GET https://api.example.com/v1/things >/dev/null
expect "a read is sent" "$(sent)" 1
printf 'header = "Authorization: Bearer abc"\n' | curl -sS -K - -X GET https://api.example.com/v1/things >/dev/null
expect "a read with a config on stdin is sent" "$(sent)" 2

: > "$tmp/sent"
out="$(printf 'header = "Authorization: Bearer fixture-bearer"\n' | curl -sS -K - -X POST --data-binary '{"name":"web","env":{"A":"fixture-env"},"apiKey":"fixture-key","clearCache":false}' -w '\n%{http_code}' 'https://api.example.com/v1/deploys?token=fixture-query' 6>&1 2>&1)"
expect "a write is not sent" "$(sent)" 0
has "the method and address are shown" "$out" "DRY RUN, not sent: POST https://api.example.com/v1/deploys?token=***"
has "the body is shown" "$out" '"name":"web"'
lacks "no key, env or query secret" "$out" fixture-
has "the caller reads a refusal" "$out" $'\n400'

out="$(printf 'url = "https://hooks.example.com/deploy/fixture-hook"\nrequest = "POST"\n' | curl -K - 6>&1 2>&1)"
expect "a deploy hook is not called" "$(sent)" 0
lacks "the hook link stays secret" "$out" fixture-hook
has "its host is shown" "$out" "POST https://hooks.example.com/"

printf '%s' '{"query":"query { me { id } }"}' | curl -sS -X POST --data-binary @- https://api.example.com/graphql >/dev/null
expect "a GraphQL query is a read" "$(sent)" 1
out="$(curl -sS -X POST --data '{"query":"mutation { redeploy }"}' https://api.example.com/graphql 2>&1)"
expect "a GraphQL mutation is a write" "$(sent)" 1
for m in PUT PATCH DELETE; do curl -sSf -X "$m" https://api.example.com/v1/x >/dev/null 2>&1; done
expect "PUT, PATCH and DELETE are not sent" "$(sent)" 1

: > "$tmp/sent"
aws amplify list-apps >/dev/null; gh pr view 1 >/dev/null; gh api repos/example/alpha/pulls >/dev/null
expect "aws and gh reads run" "$(sent)" 3
aws amplify start-job --app-id a1 >/dev/null 2>&1; gh pr merge 1 >/dev/null 2>&1; gh api -X POST repos/example/alpha/dispatches >/dev/null 2>&1
gh api repos/example/alpha/issues -f title=x >/dev/null 2>&1
expect "aws and gh writes do not run" "$(sent)" 3

git init -q "$tmp/repo" && git -C "$tmp/repo" status >/dev/null; expect "git reads run" "$?" 0
out="$(git -C "$tmp/repo" push origin main 6>&1 2>&1)"; expect "git push does not run" "$?" 1
has "git push is shown" "$out" "DRY RUN, not run: git -C"

exec 6>&-
export DEPLOYS_CONFIG="$tmp/config"
has "deploys --dry-run runs a command" "$(env -u DEPLOYS_DRY_RUN bash ./deploys --dry-run --version 2>&1)" "."
env -u DEPLOYS_DRY_RUN bash ./deploys --dry-run deploy web --on-success true >/dev/null 2>&1; expect "no --on-success with it" "$?" 1

echo
[ "$fails" = 0 ] && echo "All dry-run tests passed." || { echo "$fails failed."; exit 1; }
