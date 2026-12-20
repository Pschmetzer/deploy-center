#!/bin/bash
# Round 50: repo and CI checks under errexit and pipefail, as `deploys` runs them. A stand-in gh only.
. "$(dirname "$0")/lib.sh"
set +e
r() { PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1"'; echo "rc=$?"' 2>&1; }
wf=$'on: push\npermissions: read-all\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi'
o="$(PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; x="$(aa_scan <<<"$1")"; jq -c "[(.problems | length), (.warnings | length)]" <<<"$x"; echo "rc=$?"' _ "$wf" 2>&1 | tr '\n' ' ')"
expect "actions-audit: run: steps only, no abort" "$o" "[0,0] rc=0 "
mkdir -p "$tmp/bin"; printf '#!/bin/bash\necho "gh: Not Found (HTTP 404)" >&2\nexit 1\n' > "$tmp/bin/gh"; chmod +x "$tmp/bin/gh"
expect "stale-previews: an unreadable pull request is no answer, not the end" "$(r 'x="$(stale_pr_state acme/web 7)"; echo "[$x]"' | tr '\n' ' ')" "[] rc=0 "
rows='[{"repo":"acme/web","projects":["vercel:web"],"deps":{"dependencies":{"some-lib":"some-user/some-lib#v2.1","other":"^1.2.0"}}},{"repo":"acme/api","projects":["render:api"],"deps":{"dependencies":{"some-lib":"^3.0.0","other":"^1.4.0"}}}]'
expect "deps-drift: an owner/repo spec is no version" "$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; ddrift_from "$1" 0 ""' _ "$rows" | jq .drifting)" "0"
exit "$fails"
