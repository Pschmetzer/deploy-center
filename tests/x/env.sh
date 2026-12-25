#!/bin/bash
# deploys env (lib/x-env.sh): names only, set and rm ask first and never put a value on a command line or in the journal.
# The hosts' API calls are replaced; nothing leaves this Mac.
. "$(dirname "$0")/lib.sh"
calls="$tmp/calls"; export calls
run() {  # run <platform> <args of deploys env...>
  local plat="$1"; shift
  (
    DEPLOYS_LIB=1; . ./deploys
    resolve() { PLAT="$plat"; PID=p1; PNAME="$1"; }
    vercel_call() {
      case "$*" in
        *--method*) echo "vercel $1 $3" >> "$calls"; case "$*" in *--input*) cat "${@: -1}" >> "$calls.bodies"; echo >> "$calls.bodies" ;; esac ;;
        *) echo '{"envs":[{"id":"e1","key":"API_URL","value":"hidden-v","target":["production","preview"]},{"id":"e2","key":"TOKEN","value":"hidden-t","target":["production"]}]}' ;;
      esac
    }
    render_env_names() { echo '[{"key":"DB","targets":["production"]}]'; }
    render_call() { echo "render $1 $2" >> "$calls"; [ -z "${3:-}" ] || printf '%s\n' "$3" >> "$calls.bodies"; }
    netlify_call() {
      case "$1 $2" in
        "GET /sites/p1") echo '{"account_id":"acc1"}' ;;
        "GET "*) echo '[{"key":"A","values":[{"id":"v1","context":"production","value":"hidden-a"},{"id":"v2","context":"deploy-preview","value":"hidden-b"}]}]' ;;
        *) echo "netlify $1 $2" >> "$calls"; [ -z "${3:-}" ] || printf '%s\n' "$3" >> "$calls.bodies" ;;
      esac
    }
    x_env_main "$@"
  ) 2>&1
}
reset() { : > "$calls"; : > "$calls.bodies"; : > "$DEPLOYS_JOURNAL"; }
reset
out="$(run vercel web list)"
has "list: names and targets" "$out" "API_URL	production, preview"
expect "list: no value" "$(grep -c hidden <<<"$out")" 0
expect "list --json: no value" "$(run vercel web list --json | grep -c hidden)" 0
printf 'API_URL=x\nexport NEW_ONE=y\n' > "$tmp/.env"
out="$(run vercel web diff "$tmp/.env")"; rc=$?
expect "diff: a missing name is exit 1" "$rc" 1
has "diff: says which" "$out" "  - NEW_ONE"
has "diff: and what only the host has" "$out" "  - TOKEN"
out="$(printf 'sekret-1' | run vercel web set NEW_ONE)"
expect "set without --yes and no terminal: refused, nothing sent" "$(grep -c -- '--yes' <<<"$out"):$(wc -l < "$calls" | tr -d ' ')" "1:0"
reset; out="$(printf 'sekret-1' | run vercel web set NEW_ONE --yes)"
expect "set: a new variable is posted" "$(cat "$calls")" "vercel /v10/projects/p1/env POST"
expect "set: the body" "$(jq -c '[.key, .value, .target]' "$calls.bodies")" '["NEW_ONE","sekret-1",["production"]]'
expect "set: the value is not printed or journaled" "$(grep -c sekret <<<"$out"):$(grep -c sekret "$DEPLOYS_JOURNAL")" "0:0"
has "set: the journal names the variable" "$(cat "$DEPLOYS_JOURNAL")" "Variable NEW_ONE set"
reset; printf 'line one\nline two' | run vercel web set TOKEN --yes >/dev/null
expect "set: an existing one is changed, several lines kept" "$(cat "$calls"):$(jq -r .value "$calls.bodies" | wc -l | tr -d ' ')" "vercel /v9/projects/p1/env/e2 PATCH:2"
reset; out="$(printf s | run vercel web set API_URL --yes)"
has "set: a value shared with preview is not changed by itself" "$out" "Nothing was changed"
expect "set: nothing sent" "$(wc -l < "$calls" | tr -d ' ')" 0
has "rm: not one target of a shared value" "$(run vercel web rm API_URL --target preview --yes)" "cannot be removed"
reset; run vercel web rm TOKEN --yes >/dev/null
expect "rm" "$(cat "$calls")" "vercel /v9/projects/p1/env/e2 DELETE"
has "a value on the command line is refused" "$(run vercel web set NAME value --yes)" "never given on the command line"
reset; printf v | run render api set DB --yes >/dev/null; run render api rm DB --yes >/dev/null
expect "render: put and delete" "$(paste -sd' ' "$calls")" "render PUT /services/p1/env-vars/DB render DELETE /services/p1/env-vars/DB"
reset; printf v | run netlify site set A --target preview --yes >/dev/null; run netlify site rm A --target preview --yes >/dev/null; run netlify site rm A --yes >/dev/null
expect "netlify: one context, one value, the whole variable" "$(paste -sd' ' "$calls")" \
  "netlify PATCH /accounts/acc1/env/A?site_id=p1 netlify DELETE /accounts/acc1/env/A/value/v2?site_id=p1 netlify DELETE /accounts/acc1/env/A?site_id=p1"
has "digitalocean: no change" "$(printf v | run digitalocean app set X --yes)" "starts a deployment"
exit "$fails"
