#!/bin/bash
# deploys park: made-up data in a temporary folder.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
expect() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fails=$((fails+1)); fi; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
# shellcheck source=/dev/null
lib() { ( DEPLOYS_LIB=1 . ./deploys; "$@" ); }
lib x_park_main shop aaaaaaa1 "client says no" >/dev/null
lib x_park_main shop bbbbbbb2 >/dev/null
fake() { (
  # shellcheck source=/dev/null
  DEPLOYS_LIB=1 . ./deploys
  twin_side() { printf 'shop\tacme/shop\tccccccc3\tmain\n'; }
  gh() {
    case "$*" in
      *compare/ccccccc3...main*) echo '{"total_commits":1,"commits":[{"sha":"aaaaaaa1ffff"}]}' ;;
      *) echo ahead ;;
    esac
  }
  x_park_main "$@"
); }
rc=0; r="$(fake check --json)" || rc=$?
expect "one waits, one is live" "$(jq -c '[.parked[].state]' <<<"$r")" '["waiting","live"]'
expect "exit 1 while one waits" "$rc" 1
lib x_park_main remove shop aaaaaaa1 >/dev/null
rc=0; fake check >/dev/null || rc=$?
expect "none waiting" "$rc" 0
rc=0; lib x_park_main shop nothex >/dev/null 2>&1 || rc=$?
expect "a commit is hex" "$rc" 2
# the deploy paths name a parked commit: changed --why, plan, deploy. A deploy hook project and a made-up gh.
mkdir -p "$tmp/bin" "$DEPLOYS_CONFIG/hook-urls"
printf '{"enabled":["hook"]}' > "$DEPLOYS_CONFIG/providers.json"
printf '[{"name":"web","repo":"acme/web","ref":"main","method":"POST"}]' > "$DEPLOYS_CONFIG/hooks.json"
printf '{"web":{"sha":"ccccccc3","at":1,"ok":true}}' > "$DEPLOYS_CONFIG/hook-state.json"
echo 'https://build.example.com/hook' > "$DEPLOYS_CONFIG/hook-urls/web"
cat > "$tmp/bin/gh" <<G
#!/bin/bash
echo "\$*" >> "$tmp/calls"
q="."; a=("\$@"); for ((i = 0; i < \${#a[@]}; i++)); do [ "\${a[i]}" = --jq ] && q="\${a[i+1]}"; done
c='{"date":"2026-01-01T00:00:00Z"}'
case "\$*" in
  *compare*) jq -r "\$q" <<<"{\"status\":\"ahead\",\"total_commits\":1,\"commits\":[{\"sha\":\"ddddddd4ffff\",\"commit\":{\"message\":\"m\",\"author\":\$c,\"committer\":\$c}}],\"files\":[]}" ;;
  *commits/main*) jq -r "\$q" <<<"{\"sha\":\"ddddddd4ffff\",\"commit\":{\"message\":\"m\",\"author\":\$c,\"committer\":\$c}}" ;;
  *) exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
run() { PATH="$tmp/bin:$PATH" DEPLOYS_HOOK_STORE=file bash ./deploys "$@" 2>&1; }
says() { expect "$1" "$(grep -c "$2" <<<"$3")" "$4"; }
lib x_park_main web ddddddd4 "wait for the launch" >/dev/null
says "changed --why names it" "Parked: web ddddddd wait for the launch" "$(run changed --why)" 1
says "plan names it" "Parked: web ddddddd wait for the launch" "$(run plan)" 1
says "deploy names it" "Parked: web ddddddd wait for the launch" "$(run deploy web --dry-run)" 1
says "deploy-changed names it in its list" "Parked: web ddddddd wait for the launch" "$(run deploy-changed)" 1
one="$( export PATH="$tmp/bin:$PATH" DEPLOYS_HOOK_STORE=file DEPLOYS_LIB=1; . ./deploys; hook_deploy_json() { echo '{"id":"x"}'; }; deploy_one hook web 2>&1 )"
says "and each of its starts does" "Parked: web ddddddd wait for the launch" "$one" 1
says "park check takes platform:name" '"state":"waiting"' "$(run park check hook:web --json)" 1
lib x_park_main remove web ddddddd4 >/dev/null
rm -f "$tmp/calls"; rm -rf "$DEPLOYS_CONFIG/etag"; o="$(run deploy web --dry-run)"
says "nothing parked for it: no line" "Parked" "$o" 0
says "nothing parked for it: GitHub is not asked" compare "$(cat "$tmp/calls" 2>/dev/null)" 0
# the question of the Claude Code plugin
printf '#!/bin/bash\ncase "$1 $2" in "park check") echo %s; exit 1 ;; esac\nexit 1\n' \
  "'{\"parked\":[{\"sha\":\"ddddddd4\",\"reason\":\"wait for the launch\",\"state\":\"waiting\"}]}'" > "$tmp/bin/fake"; chmod +x "$tmp/bin/fake"
q="$(echo '{"tool_input":{"command":"deploys deploy web"}}' | DEPLOYS="$tmp/bin/fake" bash integrations/claude-code/scripts/before-deploy.sh)"
says "the plugin's question names it" "Parked, and this deploy takes it: ddddddd wait for the launch." "$q" 1
exit "$fails"
