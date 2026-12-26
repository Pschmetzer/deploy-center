#!/bin/bash
# A command that changes or deletes something refuses a word it does not know (a typo such as --dryrun, a leftover
# word) with exit 2 before anything is sent; `watch --and --json` says why a project is missing; `cancel` with only a
# preview running says where it is. A copy of the program with logging stand-ins: nothing real is ever touched.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" CALLS="$tmp/calls"
unset DEPLOYS_CALLER DEPLOYS_NO_JOURNAL DEPLOYS_READONLY
export RENDER_API_KEY=rnd_fake
mkdir -p "$HOME" "$DEPLOYS_CONFIG" "$tmp/bin" "$tmp/app"; : > "$CALLS"
for c in curl gh vercel glab security launchctl; do
  printf '#!/bin/bash\necho "%s $*" >> "$CALLS"\nexit 1\n' "$c" > "$tmp/bin/$c"; chmod +x "$tmp/bin/$c"
done
# gh reads the repo and finds no team file in it (what real gh says), so no rule of the team applies.
printf '#!/bin/bash\necho "gh $*" >> "$CALLS"\ncase "$*" in *contents/*) echo "gh: Not Found (HTTP 404)" >&2 ;; "api repos/acme/shop") echo "{}"; exit 0 ;; esac\nexit 1\n' > "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"
cp -R deploys lib providers "$tmp/app/"
# Only the calls that change something are stand-ins; the functions that read the words stay the real ones.
for p in cloudflare coolify digitalocean netlify render vercel; do
  printf '%s_off_one() { echo "%s off $*" >> "$CALLS"; }\n' $p $p >> "$tmp/app/providers/$p.sh"
done
for p in cloudflare coolify digitalocean netlify amplify; do
  printf '%s_on_one() { echo "%s on $*" >> "$CALLS"; }\n' $p $p >> "$tmp/app/providers/$p.sh"
done
cat >> "$tmp/app/providers/amplify.sh" <<'F'
amp_resolve() { AMP_APP=a1; AMP_BRANCH=main; AMP_APPJSON='{}'; }
amp_branches() { echo '[{"branchName":"main","enableAutoBuild":true}]'; }
amp_set_auto() { echo "amplify off $*" >> "$CALLS"; echo false; }
F
cat >> "$tmp/app/providers/render.sh" <<'F'
render_id_of() { echo "srv-$1"; }
render_call() { echo "render call $*" >> "$CALLS"; echo '{}'; }
F
printf '{"web":{"org":"acme","repo":"shop"}}' > "$DEPLOYS_CONFIG/vercel-repos.json"
cat >> "$tmp/app/providers/vercel.sh" <<'F'
with_team() { echo "$1"; }
vercel_api_write() { echo "vercel write $*" >> "$CALLS"; }
vercel_has() { case "$1" in shop) echo shop ;; *) return 1 ;; esac; }
vercel_status() { printf 'dpl_1\tready\tREADY\n'; }
vercel_latest() { if [ "${2:-}" = --preview ] && [ -n "${PREVIEW:-}" ]; then printf 'dpl_pre\tbuilding\tBUILDING\n'; else printf 'dpl_1\tready\tREADY\n'; fi; }
vercel_cancel() { echo "vercel cancel $*" >> "$CALLS"; }
F
printf 'hook_remove() { echo "hook remove $*" >> "$CALLS"; }\nhook_deploy_json() { echo "hook deploy $*" >> "$CALLS"; echo "{}"; }\n' >> "$tmp/app/providers/hook.sh"
printf 'coolify_cli_unpin() { echo "coolify unpin $*" >> "$CALLS"; }\n' >> "$tmp/app/providers/coolify.sh"
printf 'cloudflare_selftest() { echo "cloudflare selftest $*" >> "$CALLS"; }\n' >> "$tmp/app/providers/cloudflare.sh"
printf '[{"repo":"acme/shop","workflow":"pages.yml","ref":"main"}]' > "$DEPLOYS_CONFIG/ghpages.json"
D="$tmp/app/deploys"
for p in amplify cloudflare coolify digitalocean ghpages hook netlify; do "$D" providers enable $p >/dev/null 2>&1 || fail setup "could not enable $p"; done

# deploy, rollback and cancel need --yes here (no terminal; the refusal has its own checks in cli-deploy-safety-tests.sh).
yes_for() { case " ${1:-} ${2:-} " in *" deploy "*|*" rollback "*|*" cancel "*) echo --yes ;; esac; }
# shellcheck disable=SC2046  # yes_for prints several words or none
run() { : > "$CALLS"; "$D" "$@" $(yes_for "$@") >"$tmp/out" 2>"$tmp/err"; rc=$?; }
state() { local f; for f in "$DEPLOYS_CONFIG"/*.json; do echo "$f"; cat "$f"; done; }
# refused <words...>: exit 2, a usage line, and no stand-in was called.
refused() {
  local before; before="$(state)"; run "$@"
  if [ "$rc" = 2 ] && grep -q 'Usage: deploys' "$tmp/err" && [ ! -s "$CALLS" ] && [ "$before" = "$(state)" ]; then ok "refused: $*"
  else fail "refused: $*" "rc=$rc calls=[$(tr '\n' ';' < "$CALLS")] err=$(head -n 1 "$tmp/err")"; fi
}
# goes <line in the calls> <words...>: the valid form still reaches the stand-in.
goes() { local want="$1"; shift; run "$@"; grep -qF -- "$want" "$CALLS" && ok "goes: $*" || fail "goes: $*" "rc=$rc calls=[$(tr '\n' ';' < "$CALLS")] err=$(head -n 1 "$tmp/err")"; }

for p in amplify cloudflare coolify digitalocean netlify render vercel; do
  refused "$p" autodeploy-off web --dryrun
  refused "$p" off web --dry-run
  refused "$p" autodeploy-on web --dryrun
  refused "$p" autodeploy-on web extra
done
for p in cloudflare coolify digitalocean netlify; do
  goes "$p off web" "$p" autodeploy-off web
  goes "$p on web" "$p" autodeploy-on web
done
goes "amplify off a1 main" amplify off web
goes "amplify on web" amplify autodeploy-on web
goes "render off srv-web" render autodeploy-off web
goes "render call PATCH /services/srv-web" render autodeploy-on web
goes "vercel off web" vercel autodeploy-off web
goes "vercel write /v9/projects/web/link" vercel autodeploy-on web
refused netlify off web --all
refused vercel autodeploy-on web --dry-run=1
refused render autodeploy-on web --dry-run=1
refused vercel off web --previews
goes "coolify off web --previews" coolify off web --previews
goes "netlify off web --rule-added" netlify off web --rule-added
goes "amplify off a1 main" amplify off web --all

refused hook remove n1 --dry-run
refused hook rm n1 extra
goes "hook remove n1" hook remove n1
refused hook deploy web extra
goes "hook deploy web" hook deploy web
refused ghpages remove acme/shop --dry-run
grep -q acme/shop "$DEPLOYS_CONFIG/ghpages.json" && ok "the Pages site is still there" || fail "Pages site" "removed"
refused ghpages add acme/other pages.yml main extra
refused coolify unpin web --dry-run
goes "coolify unpin web" coolify unpin web
refused render forget-key --dry-run
goes "security delete-generic-password" render forget-key
refused cloudflare selftest web --yes --dryrun
goes "cloudflare selftest web --yes" cloudflare selftest web --yes
refused autodeploy allow render web 1 --dryrun
refused autodeploy revoke render web --dryrun
refused speed on --dryrun
refused speed off --dryrun
refused nightly run --dryrun
refused nightly start extra
refused guard schedule on --dryrun
refused guard schedule on --every 5
refused guard schedule on --every 10 now
refused prepare off --dry-run
refused schedule every off --dryrun
refused autoship off --dryrun
refused morning schedule off --dryrun
refused codex schedule off --dryrun
# Something to delete, so that a word which was ignored shows.
"$D" lock shop why >/dev/null 2>&1 || fail setup lock
"$D" freeze add fri 15:00 >/dev/null 2>&1 || fail setup freeze
"$D" group add g shop blog >/dev/null 2>&1 || fail setup group
printf '{"tasks":[{"id":"t1","name":"t1"}]}' > "$DEPLOYS_CONFIG/tasks.json"
printf '[{"name":"shop","platform":"vercel","id":"shop","at":9999999999}]' > "$DEPLOYS_CONFIG/deploy-at.json"
refused deploy-at cancel shop --dryrun
refused unlock shop --dryrun
refused freeze remove 1 --dryrun
refused freeze remove --match "fri 15:00" --dryrun
refused group remove g --dryrun
refused tasks remove t1 --dryrun
refused tasks forget-token --dry-run
run freeze remove --match "fri 15:00"; [ "$rc" = 0 ] && ok "goes: freeze remove --match (deploys incident uses it)" || fail "freeze remove --match" "rc=$rc $(head -n 1 "$tmp/err")"
run unlock shop; [ "$rc" = 0 ] && ok "goes: unlock shop" || fail "unlock shop" "rc=$rc $(head -n 1 "$tmp/err")"
refused prs schedule off --dryrun
refused prs schedule on --dry-run
refused clean schedule off --dryrun
refused clean schedule worktrees off --dryrun
refused autofix forget-token --dry-run
refused ai forget-key --dry-run
refused rollback vercel:shop dpl_1 dpl_2
refused cancel vercel:shop dpl_1 --to dpl_2
refused vercel cancel shop dpl_1 dpl_2
goes "vercel cancel" cancel vercel:shop dpl_7

# cancel looks at the newest production deploy; a running preview is named, not "no deploy is running".
PREVIEW=1 run cancel vercel:shop
grep -q 'deploys cancel vercel:shop dpl_pre' "$tmp/err" && ! grep -q 'vercel cancel' "$CALLS" && ok "cancel names the running preview, cancels nothing" || fail "cancel preview" "$(cat "$tmp/err")"
run cancel vercel:shop
grep -q 'no deploy is running' "$tmp/err" && ! grep -q dpl_pre "$tmp/err" && ok "cancel with nothing running says so" || fail "cancel idle" "$(cat "$tmp/err")"

# watch --and --json: what failed says why on stderr; stdout stays one JSON array.
run watch vercel:shop --and vercel:nosuch --json
jq -e 'type == "array" and any(.[]; .project == "vercel:shop")' "$tmp/out" >/dev/null 2>&1 && grep -q '\[vercel:nosuch\].*nosuch' "$tmp/err" \
  && ok "watch --and --json says why a project failed" || fail "watch --and --json" "out=$(cat "$tmp/out") err=$(cat "$tmp/err")"

[ "$fails" = 0 ] && echo "All safe-words tests passed." || { echo "$fails failed."; exit 1; }
