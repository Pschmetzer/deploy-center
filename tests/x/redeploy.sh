#!/bin/bash
# deploys redeploy (lib/x-redeploy.sh): starts only after a yes, with the live commit. Nothing leaves this Mac.
. "$(dirname "$0")/lib.sh"
calls="$tmp/calls"; export calls
printf '#!/bin/bash\necho "$*" >> "$calls"\ncase "$*" in *deploy-json*) echo "{\\"id\\":\\"d1\\"}" ;; esac\n' > "$tmp/self"; chmod +x "$tmp/self"
run() {  # run <platform> <args of deploys redeploy...>
  local plat="$1"; shift
  (
    DEPLOYS_LIB=1; . ./deploys
    SELF="$tmp/self"
    resolve() { PLAT="$plat"; PID=p1; PNAME="$1"; }
    all_json() { echo "[{\"platform\":\"$plat\",\"name\":\"web\",\"id\":\"p1\",\"lastSha\":\"abcdef1234567890\"}]"; return 1; }
    x_redeploy_main "$@"
  ) 2>&1
}
reset() { : > "$calls"; }
reset
o="$(run vercel web)"; rc=$?
expect "without --yes and no terminal: refused" "$rc" 1
has "without --yes: says how to go ahead" "$o" "deploys redeploy web --yes"
expect "without --yes: nothing started" "$(cat "$calls")" ""
o="$(run vercel web --dry-run)"
has "dry run: names the commit" "$o" "abcdef1"
expect "dry run: nothing started" "$(cat "$calls")" ""
run vercel web --yes >/dev/null
expect "yes: deploy --sha with the live commit" "$(cat "$calls")" "deploy vercel:web --sha abcdef1234567890"
reset
o="$(run vercel web --no-cache --yes)"
has "no-cache on Vercel: refused" "$o" "cannot build without the build cache"
expect "no-cache on Vercel: nothing started" "$(cat "$calls")" ""
run render web --no-cache --yes >/dev/null
expect "no-cache on Render: the host's own deploy" "$(cat "$calls")" "render deploy web --sha abcdef1234567890 --no-cache"
reset
run render web --no-cache --wait --yes >/dev/null
expect "no-cache --wait: follows the deploy" "$(tail -n 1 "$calls")" "watch render:web d1"
reset
o="$(run netlify web --yes)"
has "newest-commit-only host: refused" "$o" "only build the newest commit"
expect "newest-commit-only host: nothing started" "$(cat "$calls")" ""
o="$(DEPLOYS_READONLY=1 run vercel web --yes)"
has "observer mode: refused" "$o" "Observer mode"
expect "observer mode: nothing started" "$(cat "$calls")" ""
[ "$fails" = 0 ]
