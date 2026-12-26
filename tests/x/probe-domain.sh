#!/bin/bash
# The checks that take a domain also take a project name: its production address (lib/x-probe.sh, probe_domain).
. "$(dirname "$0")/lib.sh"
set +e
pd() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
  all_json() { [ -z "${LIST_FAILS:-}" ] || { echo "[]"; return 1; }; echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"www.shop.example\",\"url\":\"https://shop.vercel.app\"},
    {\"platform\":\"netlify\",\"name\":\"docs\",\"url\":\"http://docs.netlify.app/\"},{\"platform\":\"render\",\"name\":\"shop\",\"url\":\"https://shop.onrender.com\"},
    {\"platform\":\"render\",\"name\":\"worker\",\"url\":null}]"; }
  probe_domain "$1"' _ "$1"; }
expect "a project name: its address" "$(pd docs)" "docs.netlify.app"
expect "platform:name" "$(pd vercel:shop)" "www.shop.example"
expect "a domain stays" "$(pd shop.example)" "shop.example"
expect "host:port stays" "$(pd localhost:3000)" "localhost:3000"
expect "an unknown word stays" "$(pd nosuch)" "nosuch"
has "one name on two platforms" "$(pd shop 2>&1)" "platform:name"
has "no production address" "$(pd worker 2>&1)" "worker has no production address"
has "list failed" "$(LIST_FAILS=1 pd docs 2>&1)" "Could not read the projects"
mkdir -p "$tmp/bin"; printf '#!/bin/bash\necho "${@: -1}" >> "$CURL_LOG"\nexit 22\n' > "$tmp/bin/curl"; chmod +x "$tmp/bin/curl"
for c in launch leak route webhook; do
  : > "$tmp/curl.log"
  PATH="$tmp/bin:$PATH" CURL_LOG="$tmp/curl.log" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"domain\":\"shop.example\"}]"; }
    c="$1"; set -- shop; [ "$c" != route ] || set -- shop --save; [ "$c" != webhook ] || set -- shop --path /hook
    "x_${c}_check_main" "$@"' _ "$c" >/dev/null 2>&1
  has "$c-check asks the project's address" "$(cat "$tmp/curl.log")" "https://shop.example"
done
exit "$fails"
