#!/bin/bash
# Hardening of the providers' own HTTP code: an API address override must be https, every curl of a
# provider asks for https only (also after a redirect), and a body file is removed when Ctrl-C or
# kill ends a call. No network, no account. Run: bash tests/providers/hardening.sh
. "$(dirname "${BASH_SOURCE[0]}")/../isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# --- an http:// (or other) API address is refused, https is kept ---
for pv in cloudflare:CLOUDFLARE_API_BASE:CLOUDFLARE_API deno:DENO_API:DENO_API digitalocean:DIGITALOCEAN_API:DIGITALOCEAN_API \
          firebase:FIREBASE_API:FIREBASE_API fly:FLY_API:FLY_API ghpages:GHPAGES_API:GHPAGES_API \
          heroku:HEROKU_API:HEROKU_API koyeb:KOYEB_API:KOYEB_API netlify:NETLIFY_API:NETLIFY_API \
          northflank:NORTHFLANK_API:NORTHFLANK_API scalingo:SCALINGO_API:SCALINGO_API \
          scalingo:SCALINGO_AUTH:SCALINGO_AUTH railway:RAILWAY_API:RAILWAY_API azureswa:AZURESWA_API:AZURESWA_API \
          cloudrun:CLOUDRUN_API:CLOUDRUN_API clevercloud:CLEVERCLOUD_API:CLEVERCLOUD_API platformsh:PLATFORMSH_API:PLATFORMSH_API \
          platformsh:PLATFORMSH_AUTH:PLATFORMSH_AUTH; do
  p="${pv%%:*}"; rest="${pv#*:}"; env="${rest%%:*}"; var="${rest#*:}"
  got="$(env "$env=http://127.0.0.1:9/v1" bash -c ". ./providers/$p.sh 2>/dev/null; printf '%s' \"\${$var}\"")"
  expect "$p: an http:// address override is not used" "$got" "https://refused.invalid"
  got="$(env "$env=https://api.example.test/v1" bash -c ". ./providers/$p.sh 2>&1; printf '%s' \"\${$var}\"")"
  expect "$p: an https:// address override is kept" "$got" "https://api.example.test/v1"
done

# --- every curl a provider starts itself asks for https only; the calls of the others are lib/http.sh's ---
grep -qF -- '--proto "$proto" --proto-redir "=https"' lib/http.sh && ok "http_call: curl asks for https only" || fail "http_call: curl asks for https only" "no --proto"
for p in cloudflare heroku netlify; do
  n="$(grep -c 'curl -' providers/$p.sh)"
  [ "$n" = 0 ] && ok "$p: no curl of its own" || fail "$p: no curl of its own" "$n lines"
done
for p in digitalocean railway render; do
  n="$(grep -cE -- '--proto "?=https"? --proto-redir "?=https"?' providers/$p.sh)"
  [ "$n" -ge 1 ] && ok "$p: curl asks for https only" || fail "$p: curl asks for https only" "no --proto =https"
done

# --- Ctrl-C while curl runs: the body file is gone ---
mkdir -p "$tmp/bin" "$tmp/tmp"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
cat > /dev/null
kill -INT "$TESTPID"; sleep 1
printf '{}\n200'
SH
printf '#!/bin/bash\nexit 44\n' > "$tmp/bin/security"
chmod +x "$tmp/bin"/*
for p in render heroku netlify digitalocean cloudflare; do
  rm -f "$tmp/tmp"/*
  case "$p" in
    render) call="render_call POST /services/srv-a/deploys '{\"clearCache\":\"do_not_clear\"}'"; keyenv="RENDER_API_KEY=rnd_fixture" ;;
    heroku) call="heroku_call POST /apps/alpha/dynos '{\"a\":1}'"; keyenv="HEROKU_API_KEY=hk_fixture" ;;
    netlify) call="netlify_call POST /sites/s1/builds '{\"a\":1}'"; keyenv="NETLIFY_AUTH_TOKEN=nf_fixture" ;;
    digitalocean) call="digitalocean_call POST /v2/apps/a1/deployments '{\"a\":1}'"; keyenv="DIGITALOCEAN_TOKEN=do_fixture" ;;
    cloudflare) call="cf_call POST /accounts/a/pages/projects/x/deployments '{\"a\":1}'"; keyenv="CLOUDFLARE_API_TOKEN=cf_fixture" ;;
  esac
  ( env "$keyenv" PATH="$tmp/bin:/usr/bin:/bin" TMPDIR="$tmp/tmp" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" CLOUDFLARE_ACCOUNT_ID=a \
      bash -c 'export TESTPID=$$; . ./deploys 2>/dev/null; . ./providers/'"$p"'.sh; '"$call" ) >/dev/null 2>&1
  left="$(ls -A "$tmp/tmp" | wc -l | tr -d ' ')"
  expect "$p: no temp file left after Ctrl-C" "$left" "0"
done

# --- the folder of parallel reads goes too when the command ends early ---
par_case() {  # par_case <what happens after the folder was made>: "<files left> <entries left for the end>"
  rm -rf "$tmp/par"; mkdir "$tmp/par"
  env PATH="$tmp/bin:/usr/bin:/bin" TMPDIR="$tmp/par" DEPLOYS_CONFIG="$tmp/config" HOME="$tmp" DEPLOYS_LIB=1 \
    bash -c '. ./deploys; . lib/standalone.sh; n=${#EXIT_CMDS[@]}
      f() { local d=""; par_tmp d; [ -d "$d" ] || echo none; : > "$d/1"; '"$1"'; par_tmp_rm "$d"; }
      f; echo "$((${#EXIT_CMDS[@]} - n))"' 2>/dev/null
  echo "left $(ls -A "$tmp/par" | wc -l | tr -d ' ')"
}
expect "parallel reads: the folder is removed, nothing stays for the end" "$(par_case : | tr '\n' ' ')" "0 left 0 "
expect "parallel reads: also when the command fails halfway" "$(par_case 'exit 3' | tr '\n' ' ')" "left 0 "
expect "parallel reads: also when it is killed" "$(par_case 'kill -TERM $$; sleep 1' | tr '\n' ' ')" "left 0 "

[ "$fails" = 0 ] || { echo "$fails failed"; exit 1; }
echo "all ok"
