#!/bin/bash
# Round 70 (docs/IDEEN-70.md): the providers. Stand-ins only; no host is called, nothing is deployed or switched.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; for p in providers/*.sh; do . "$p"; done; set -euo pipefail; '"$1" _ "${@:2}"; }

# DigitalOcean: an app (its spec can hold plain env values) never goes to jq as an argument.
mkdir -p "$tmp/bin"; real_jq="$(command -v jq)"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "$JQ_ARGS"\nexec "%s" "$@"\n' "$real_jq" > "$tmp/bin/jq"; chmod +x "$tmp/bin/jq"
app='{"id":"a1","spec":{"envs":[{"key":"DB_PASSWORD","value":"plain-secret-value"}]}}'
o="$(JQ_ARGS="$tmp/jq.args" PATH="$tmp/bin:$PATH" strict 'digitalocean_call() { echo "{\"deployments\":[{\"id\":\"d1\"}]}"; }; digitalocean_app_last "$1"' "$app")"
expect "digitalocean: the row" "$(jq -c '[.id, ._d.last.id]' <<<"$o")" '["a1","d1"]'
expect "digitalocean: no env value in jq's arguments" "$(grep -c 'plain-secret-value' "$tmp/jq.args")" "0"
has "digitalocean: the PUT bodies use stdin too" "$(grep -c "printf '%s' \"\$new\" | jq -c '{spec:." providers/digitalocean.sh)" "2"

# Heroku: after "Rollback to v5" the live commit is v5's, not the deploy rolled back from.
rel='[{"version":8,"current":true,"status":"succeeded","description":"Rollback to v5","created_at":"2026-12-14T10:00:00Z"},
 {"version":7,"status":"succeeded","description":"Deploy bbbbbbbb","created_at":"2026-12-14T09:00:00Z","slug":{"id":"s7"}},
 {"version":6,"status":"succeeded","description":"Set FOO config vars","created_at":"2026-12-14T08:00:00Z"},
 {"version":5,"status":"succeeded","description":"Deploy aaaaaaaa","created_at":"2026-12-14T07:00:00Z","slug":{"id":"s5"}}]'
o="$(REL="$rel" strict 'heroku_apps() { echo "[{\"name\":\"web\",\"web_url\":\"https://web.example.invalid/\"}]"; }; heroku_releases() { echo "$REL"; }; heroku_json' 2>/dev/null)"
expect "heroku: the live commit after a rollback" "$(jq -r '.[0].lastSha' <<<"$o")" "aaaaaaaa"
o="$(REL="$(jq -c '.[1:]' <<<"$rel")" strict 'heroku_apps() { echo "[{\"name\":\"web\"}]"; }; heroku_releases() { echo "$REL"; }; heroku_json' 2>/dev/null)"
expect "heroku: without a rollback the newest deploy" "$(jq -r '.[0].lastSha' <<<"$o")" "bbbbbbbb"

# hook remove: a damaged state file does not take the secret URL file, the lock or the other hooks with it.
printf '[{"name":"a","url":"stored"},{"name":"b","url":"stored"}]' > "$DEPLOYS_CONFIG/hooks.json"
printf '{"a":{"ok":true,' > "$DEPLOYS_CONFIG/hook-state.json"
o="$(strict 'hook_store() { echo file; }; hook_url_file() { echo "$DEPLOYS_CONFIG/hook-url-$1"; }; : > "$(hook_url_file a)"; hook_remove a' 2>&1)"
has "hook remove: removed" "$o" "Hook a removed"
expect "hook remove: the URL file is gone" "$([ -e "$DEPLOYS_CONFIG/hook-url-a" ] && echo kept || echo gone)" "gone"
expect "hook remove: no lock left" "$([ -e "$DEPLOYS_CONFIG/hook-state.json.lock" ] && echo left || echo none)" "none"
expect "hook remove: the damaged state is kept aside" "$(cat "$DEPLOYS_CONFIG/hook-state.json.bak")" '{"a":{"ok":true,'
expect "hook remove: the state is valid again" "$(jq -c . "$DEPLOYS_CONFIG/hook-state.json")" '{}'
expect "hook remove: the other hook stays" "$(jq -c 'map(.name)' "$DEPLOYS_CONFIG/hooks.json")" '["b"]'
rm -f "$DEPLOYS_CONFIG"/hook*

# hook: a name with no DNS answer (getent exits 2) is explained, not a silent exit.
printf '#!/bin/sh\nexit 2\n' > "$tmp/bin/getent"; chmod +x "$tmp/bin/getent"
o="$(PATH="$tmp/bin:$PATH" strict 'x="$(hook_resolve nothing.example.invalid)"; echo "[$x]"' 2>&1)"
expect "hook: no answer is nothing" "$o" "[]"
o="$(PATH="$tmp/bin:$PATH" strict 'hook_pin https://nothing.example.invalid/x' 2>&1)"
has "hook: and is explained" "$o" "could not be looked up"

# Render: a damaged off-mode file keeps the service off instead of "On Commit".
printf '{"srv-1": "checksPass"' > "$DEPLOYS_CONFIG/render-off-mode.json"
o="$(strict 'render_call() { echo "CALLED $*" >&2; }; render_on_one srv-1 api' 2>&1)"; rc=$?
expect "render on: a damaged mode file is an error" "$rc" "1"
expect "render on: nothing was switched" "$(grep -c CALLED <<<"$o")" "0"
expect "render on: the file stays" "$(cat "$DEPLOYS_CONFIG/render-off-mode.json")" '{"srv-1": "checksPass"'
printf '{"srv-1": "checksPass"}' > "$DEPLOYS_CONFIG/render-off-mode.json"
o="$(strict 'render_call() { echo "CALLED $*" >&2; }; render_state_edit() { :; }; render_on_one srv-1 api' 2>&1)"
has "render on: checksPass comes back" "$o" '"autoDeployTrigger":"checksPass"'
rm -f "$DEPLOYS_CONFIG/render-off-mode.json"

# GitHub Pages: a damaged sites file is named, not "no sites".
o="$(GF="$tmp/ghpages.json" strict 'ghpages_file() { echo "$GF"; }; printf "[{\"repo\":" > "$GF"; ghpages_sites' 2>&1)"; rc=$?
expect "ghpages: a damaged file is an error" "$rc" "1"
has "ghpages: and names it" "$o" "is damaged"

# Plurals: one Render service could not be switched.
has "render: one service" "$(grep -c 'Render service$(\[ "$bad" = 1 \] || echo s) could not be switched' providers/render.sh)" "2"

[ "$fails" -eq 0 ] && echo "All round 70 tests passed." || { echo "$fails failed"; exit 1; }
