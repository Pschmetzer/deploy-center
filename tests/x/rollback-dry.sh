#!/bin/bash
# deploys rollback <p> --dry-run: which deploy a rollback would go back to; nothing is rolled back.
. "$(dirname "$0")/lib.sh"
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
export FAKE_CALLS="$tmp/calls"; : > "$FAKE_CALLS"
for pv in fake other; do
cat > "$inst/providers/$pv.sh" <<P
${pv}_meta() { printf '{"id":"$pv","label":"$pv-host","noun":"project","defaultOn":false,"keyEnv":["X_KEY"],"keychain":"deploy-center-x","caps":{"off":false,"sha":false,"cancel":false,"rollback":true,"logs":false,"preview":false}}\n'; }
${pv}_ready() { return 0; }
${pv}_json() { printf '[{"name":"$pv-shop","id":"s1","deployable":true}]\n'; }
${pv}_has() { case "\$1" in $pv-shop) echo s1;; *) return 1;; esac; }
${pv}_deploy_json() { echo "deploy \$*" >> "\$FAKE_CALLS"; printf '{"id":"d1","state":"building"}\n'; }
${pv}_rollback() { echo "rollback \$*" >> "\$FAKE_CALLS"; printf '{"id":"d0","state":"READY"}\n'; }
P
done
# only fake can say its target ahead, and look up a named one (dpl_x; anything else is unknown)
cat >> "$inst/providers/fake.sh" <<'P'
fake_rollback_lookup() { echo "lookup $*" >> "$FAKE_CALLS"; [ "$2" != dpl_x ] || printf '{"sha":"fed9876abc","createdAt":%s}\n' "$(( $(date +%s) - 10800 ))"; }
P
cat >> "$inst/providers/fake.sh" <<'P'
fake_rollback_target() { echo "target $*" >> "$FAKE_CALLS"; printf '{"id":"dpl_old","sha":"abc1234def","createdAt":%s,"wasLive":true,"liveId":"dpl_now"}\n' "$(( $(date +%s) - 7200 ))"; }
P
printf '{"enabled":["fake","other"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { bash "$inst/deploys" "$@" 2>&1; }
out="$(c rollback fake-shop --dry-run)"
has "names the target" "$out" "would go back to:"
has "its id" "$out" "deploy    dpl_old"
has "its commit" "$out" "commit    abc1234"
has "its age" "$out" "(2 h ago)"
has "it was live" "$out" "was live  yes"
has "what is live now" "$out" "live now  dpl_now"
has "nothing was done" "$out" "Nothing was rolled back. To do it: deploys rollback fake-shop"
expect "the target was asked with the provider's id" "$(cat "$FAKE_CALLS")" "target s1"
j="$(c rollback fake-shop --dry-run --json)"
expect "--json" "$(jq -c '[.project, .platform, .started, .target.id, .target.ageSeconds >= 7200]' <<<"$j")" '["fake-shop","fake-host",false,"dpl_old",true]'
out="$(c rollback fake-shop dpl_x --dry-run)"
has "a named deploy is the target" "$out" "deploy    dpl_x"
has "its commit is read from the host" "$out" "commit    fed9876"
has "its age too" "$out" "(3 h ago)"
out="$(c rollback fake-shop dpl_typo --dry-run)"; expect "an unknown id is an error" "$?" "1"
has "it says so" "$out" 'cannot go to "dpl_typo"'
case "$out" in *"Nothing was rolled back. To do it"*) fail "no command is offered for a typo" "$out" ;; *) ok "no command is offered for a typo" ;; esac
out="$(c rollback fake-shop dpl_typo --dry-run --json)"; expect "--json: an error too" "$?" "1"
out="$(c rollback other-shop dpl_x --dry-run)"; expect "a provider that cannot look it up refuses" "$?" "1"
has "a provider without a target function says so" "$(c rollback other-shop --dry-run)" "does not say ahead which deploy"
expect "it too: --json known false" "$(c rollback other-shop --dry-run --json | jq -c '[.known, .started]')" '[false,false]'
case "$(cat "$FAKE_CALLS")" in *rollback*) fail "nothing was rolled back" "$(cat "$FAKE_CALLS")" ;; *) ok "nothing was rolled back" ;; esac
# observer mode: a dry run only reads, so it is allowed; a real rollback is not
export DEPLOYS_READONLY=1
c rollback fake-shop --dry-run >/dev/null; expect "observer mode allows --dry-run" "$?" "0"
c rollback fake-shop --yes >/dev/null; expect "observer mode refuses the real one" "$?" "1"
unset DEPLOYS_READONLY
# the real one still goes through
c rollback fake-shop --yes >/dev/null
has "without --dry-run the rollback runs" "$(cat "$FAKE_CALLS")" "rollback s1"
exit "$fails"
