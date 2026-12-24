#!/bin/bash
# The answers of `deploys … --json` against docs/schema/*.schema.json: a field that is renamed, dropped or new without
# being in the schema fails here. Stand-ins for curl, vercel, gh and security: no network, made-up projects.
#   bash tests/json-schema-tests.sh
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/out"; fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; printf '%s\n' "$2" | sed 's/^/       /'; fails=$((fails + 1)); }

old=aaaaaaa1111111111111111111111111111111; new=bbbbbbb2222222222222222222222222222222
cat > "$tmp/bin/curl" <<STUB
#!/bin/bash
cat >/dev/null
m=GET; prev=""; for a in "\$@"; do [ "\$prev" = -X ] && m="\$a"; prev="\$a"; done
case "\$m \${*: -1}" in
  "GET https://api.render.com/v1/services?limit=100"*) printf '%s\n200' '[{"cursor":"c1","service":{"id":"srv-1","rootDir":"apps/api","name":"shop-api","type":"web_service","suspended":"not_suspended","repo":"https://github.com/example/shop","branch":"main","autoDeployTrigger":"off"}}]' ;;
  "GET https://api.render.com/v1/services/srv-1") printf '%s\n200' '{"id":"srv-1","name":"shop-api","repo":"https://github.com/example/shop","branch":"main"}' ;;
  "GET https://api.render.com/v1/services/srv-1/deploys?limit="*) printf '%s\n200' '[{"deploy":{"id":"dep-1","status":"live","commit":{"id":"$old","message":"old"},"createdAt":"2026-01-01T00:00:00Z","finishedAt":"2026-01-01T00:01:00Z"}}]' ;;
  "POST https://api.render.com/v1/services/srv-1/deploys") printf '%s\n201' '{"id":"dep-2","status":"created"}' ;;
  *) printf '%s\n404' '{}' ;;
esac
STUB
cat > "$tmp/bin/vercel" <<STUB
#!/bin/bash
case "\$*" in
  "api /v13/deployments"*POST*) echo '{"id":"dpl_new","url":"shop-web-new.vercel.app","readyState":"QUEUED"}' ;;
  "api /v10/projects"*) echo '{"projects":[{"name":"shop-web","link":null,"targets":{"production":{"id":"dpl_old","alias":[],"createdAt":1000,"readyState":"READY","meta":{"githubCommitSha":"$old"}}}}],"pagination":{}}' ;;
  "api /v9/projects/shop-web"*) echo '{"id":"prj_web","name":"shop-web","targets":{"production":{"id":"dpl_old","alias":[]}}}' ;;
  "api /v6/deployments"*) echo '{"deployments":[]}' ;;
  *) exit 1 ;;
esac
STUB
cat > "$tmp/bin/gh" <<STUB
#!/bin/bash
case "\$*" in
  *rate_limit*) echo '{"limit":5000,"remaining":4000,"reset":0}' ;;
  *"compare/"*) echo '{"status":"ahead","ahead_by":1,"behind_by":0,"commits":[{"sha":"$new","commit":{"message":"Add the order page (#21)","committer":{"date":"2026-01-02T00:00:00Z"}},"author":{"type":"User"}}],"files":[{"filename":"package-lock.json","changes":4}]}' ;;
  *"pulls?state=open"*) echo '{"key":"example/shop","value":{"all":2,"drafts":1,"bots":0}}' ;;
  *"/status"*) echo '{"state":"success","total_count":1,"statuses":[{"context":"lint","state":"success"}]}' ;;
  *"/check-runs"*) echo '{"total_count":1,"check_runs":[{"name":"test","status":"completed","conclusion":"success"}]}' ;;
  *"commits/main"*) echo '{"sha":"$new","commit":{"message":"Add the order page","committer":{"date":"2026-01-02T00:00:00Z"}}}' ;;
  *"/contents/"*) echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  *"/contents"*) echo '[]' ;;
  *) exit 1 ;;
esac
STUB
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
printf '#!/bin/bash\nexit 0\n' > "$tmp/bin/sleep"
chmod +x "$tmp/bin/"*

# run <config> <command …>: one call with a config folder of its own (a start keeps a lock there).
run() {
  local c="$tmp/$1"; shift
  mkdir -p "$c"; echo '{"shop-web":{"repo":"example/shop","ref":"main"}}' > "$c/vercel-repos.json"
  env PATH="$tmp/bin:$PATH" DEPLOYS_CONFIG="$c" DEPLOYS_JOURNAL="$c/journal.jsonl" DEPLOYS_VERCEL_TEAM=team_test \
    DEPLOYS_NOTIFY=0 RENDER_API_KEY=rnd_example /bin/bash ./deploys "$@" </dev/null
}
# fits <schema> <name> <jq test> <config> <command …>: the answer fits the schema and is not an empty one. The calls run side
# by side, each with a config folder of its own; their lines come at the end, in order.
fit() {
  local schema="$1" name="$2" probe="$3" cfg="$4" f out; shift 4
  f="$tmp/out/$name.json"
  run "$cfg" "$@" > "$f" 2> "$tmp/out/$name.err"
  if ! jq -e "$probe" "$f" >/dev/null 2>&1; then bad "deploys $*: the answer holds something to check" "$(head -c 600 "$f"; head -3 "$tmp/out/$name.err")"; return; fi
  if out="$(python3 -I scripts/check-schema.py --named --schema "docs/schema/$schema.schema.json" "$f")"; then ok "deploys $* fits $schema.schema.json"
  else bad "deploys $* fits $schema.schema.json" "$out"; fi
}
names=""
fits() { names="$names $2"; fit "$@" > "$tmp/out/$2.log" & }
fits projects changed 'length == 2 and all(.[]; .changed)' a changed --json
fits projects list 'length == 2' b list --json
fits status status 'length == 2' c status --json
fits deploy-changed plan 'length == 2 and all(.[]; .action == "would-deploy")' d deploy-changed --json
fits deploy-changed started 'length == 2 and all(.[]; .action == "started")' e deploy-changed --yes --json
fits deploy deploy '.id == "dep-2"' f deploy render:shop-api --yes --json
fits deploy deploy-vercel '.id == "dpl_new"' g deploy vercel:shop-web --yes --json
fits history history 'length == 1' h history render:shop-api --json
fits ci ci '.state == "green"' i ci render:shop-api --json
fits window window-none '.configured == false' j window --json
mkdir -p "$tmp/k"; echo '{"deny":[{"reason":"freeze"}]}' > "$tmp/k/window.json"
fits window window-closed '.denied' k window --json
wait
for x in $names; do cat "$tmp/out/$x.log"; done
fails="$(cat "$tmp/out/"*.log | grep -c '^FAIL')"

# The example in docs/CLI.md is one of these answers too.
sed -n '/^An example (made-up names), `deploys changed --json`/,/^```$/p' docs/CLI.md | sed -n '/^```json$/,/^```$/p' | sed '/^```/d' > "$tmp/out/doc.json"
out="$(python3 -I scripts/check-schema.py --named --schema docs/schema/projects.schema.json "$tmp/out/doc.json")" && ok "the example in docs/CLI.md fits projects.schema.json" || bad "the example in docs/CLI.md fits projects.schema.json" "$out"

# The check notices what it is there for.
jq 'map(del(.changed))' "$tmp/out/changed.json" > "$tmp/out/x1.json"
jq 'map(. + {brandNew:1})' "$tmp/out/changed.json" > "$tmp/out/x2.json"
for x in x1 x2; do
  python3 -I scripts/check-schema.py --named --schema docs/schema/projects.schema.json "$tmp/out/$x.json" >/dev/null && bad "$x: a dropped or new field fails" "it passed" || ok "$x: a dropped or new field fails"
done
[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all passed"
