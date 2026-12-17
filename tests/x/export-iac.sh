#!/bin/bash
# deploys export-iac (lib/x-export-iac.sh): the repo lines that keep auto-deploy off; prints only.
. "$(dirname "$0")/lib.sh"
set +e
run() {
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"auto\":false},{\"platform\":\"render\",\"name\":\"api\",\"auto\":false},
      {\"platform\":\"vercel\",\"name\":\"blog\",\"auto\":true},{\"platform\":\"netlify\",\"name\":\"docs\",\"auto\":false},{\"platform\":\"fly\",\"name\":\"x\"}]"; }
    json="$1"; shift; x_export_iac_main "$@"' _ "$@"
}
o="$(run 0)"
has "vercel lines" "$o" '"git": { "deploymentEnabled": false }'
has "vercel file" "$o" "# vercel/shop: auto-deploy is off. Put this in vercel.json"
has "render lines" "$o" "autoDeployTrigger: off"
has "on: no lines" "$o" "# vercel/blog: auto-deploy is ON now, no lines"
has "other host" "$o" "# netlify/docs: auto-deploy is off; no file setting known for this host"
has "unknown state" "$o" "# fly/x: auto-deploy state unknown"
expect "a named project" "$(run 0 api | grep -c deploymentEnabled)" "0"
expect "json" "$(run 1 shop | jq -c '[.projects[0].file, (.projects | length)]')" '["vercel.json",1]'
run 0 nosuch >/dev/null 2>&1; expect "an unknown project" "$?" "1"
run 0 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
