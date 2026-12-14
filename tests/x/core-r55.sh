#!/bin/bash
# Round 55 (docs/IDEEN-55.md): the core deploy paths, with a stand-in provider in a copy of the tool.
# No network, no real account.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set +e
inst="$tmp/inst"; mkdir -p "$inst"; cp -R deploys lib providers VERSION "$inst/"
export FAKE_CALLS="$tmp/calls"; : > "$FAKE_CALLS"; unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL
cat > "$inst/providers/fake.sh" <<'P'
fake_meta() { printf '{"id":"fake","label":"FakeHost","noun":"service","defaultOn":false,"keyEnv":["X_KEY"],"keychain":"deploy-center-x","caps":{"off":false,"sha":true,"cancel":true,"rollback":true,"logs":false,"preview":true}}\n'; }
fake_ready() { return 0; }
fake_json() { printf '[{"name":"shop","id":"srv-1","deployable":true}]\n'; }
fake_has() { case "$1" in shop|srv-1) echo srv-1;; *) return 1;; esac; }
fake_deploy_json() { echo "deploy $*" >> "$FAKE_CALLS"; printf '{"id":null,"state":"building"}\n'; }
fake_rollback() { echo "rollback $*" >> "$FAKE_CALLS"; printf '{"id":"d0","state":"READY"}\n'; }
fake_cancel() { echo "cancel $*" >> "$FAKE_CALLS"; }
fake_status() { printf 'd1\tready\tREADY\n'; }
fake_latest() { printf 'd1\tready\tREADY\n'; }
P
printf '{"enabled":["fake"]}' > "$DEPLOYS_CONFIG/providers.json"
c() { env -u DEPLOYS_LIB bash "$inst/deploys" "$@"; }

out="$(c deploy shop --wait --yes 2>&1)"; rc=$?
expect "deploy --wait: a start without an id is not followed to the old deploy" "$rc" 3
has "deploy --wait: says why" "$out" "the platform named no deploy id"
has "deploy: the start line says no id, not null" "$out" "(no id, building)"

: > "$DEPLOYS_JOURNAL"
c rollback shop --yes >/dev/null 2>&1
expect "rollback: the journal names the project, not the host's id" "$(jq -r 'select(.result == "rollback") | .name' "$DEPLOYS_JOURNAL")" "shop"

: > "$FAKE_CALLS"
c fake cancel shop --yes >/dev/null 2>&1
expect "cancel --yes: the host never gets --yes as a deploy id" "$(cat "$FAKE_CALLS")" "cancel shop"

: > "$DEPLOYS_JOURNAL"; c rollback shop --yes >/dev/null 2>&1
out="$(c journal report 2>&1)"
has "journal report: one entry" "$out" "1 entry."

[ "$fails" -eq 0 ] && echo "All round 55 core tests passed." || { echo "$fails failed"; exit 1; }
