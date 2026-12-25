#!/bin/bash
# Keys in files where there is no keychain (lib/x-keystore.sh), and profiles (lib/x-profile.sh). No network, no real keychain:
# PATH holds the tools the program needs, and no `security`, except where a stand-in is wanted.
# Run: bash tests/x/keystore-profile.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
export USER=tester
mkdir -p "$tmp/no" "$tmp/kc"
cat > "$tmp/no/curl" <<'C'
#!/bin/bash
conf="$(cat)"
case "$conf" in *rnd_goodkey*) printf '[]\n200' ;; *) printf '{"message":"no"}\n401' ;; esac
C
chmod +x "$tmp/no/curl"
# Without the stand-in keychain of tests/stubs: a PATH that has no `security` at all.
bare="$tmp/no:$(printf '%s' "$PATH" | tr ':' '\n' | while IFS= read -r d; do [ -x "$d/security" ] || printf '%s:' "$d"; done)"
no() { PATH="$bare" bash deploys "$@"; }
k="$DEPLOYS_CONFIG/keys/deploy-center-render"
echo '{"enabled":["render"]}' > "$DEPLOYS_CONFIG/providers.json"

has "no keychain and nothing asked for: said, with the two ways" "$(no key-store)" "DEPLOYS_KEY_STORE=file deploys render set-key"
expect "and nothing is made" "$([ -e "$DEPLOYS_CONFIG/keys" ] && echo there)" ""
out="$(echo rnd_goodkey123456789012 | DEPLOYS_KEY_STORE=file no render set-key 2>&1)"
has "set-key keeps the key in a file and says where" "$out" "$k"
case "$out" in *rnd_goodkey*) fail "the key is not printed" "$out" ;; *) ok "the key is not printed" ;; esac
expect "the file and its folder are for this user only" "$(ls -ld "$DEPLOYS_CONFIG/keys" "$k" | cut -c1-10 | paste -sd' ' -)" "drwx------ -rw-------"
lib() { PATH="$bare" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; '"$1"; }
expect "key_of finds it without the variable, once there is a store" "$(lib 'key_of render')" "rnd_goodkey123456789012"
expect "a name that is not there: 44, as the keychain says" "$(lib 'security find-generic-password -a x -s deploy-center-fly -w; echo $?')" "44"
expect "its age is known" "$(lib 'keychain_age_days render')" "0"
chmod 644 "$k"; lib 'key_of render' >/dev/null
expect "a file opened to others is closed again" "$(ls -l "$k" | cut -c1-10)" "-rw-------"
expect "a name that leaves the folder is refused" "$(lib 'printf "add-generic-password -U -a x -s ../../evil -w abc\n" | security -i; echo $?')$([ -e "$tmp/evil" ] && echo made)" "1"
expect "key-store --json names it, never the key" "$(no key-store --json | jq -c '[.store, .names]')" '["files",["deploy-center-render"]]'

# --- a real keychain is always used ---
cat > "$tmp/kc/security" <<K
#!/bin/bash
if [ "\$1" = -i ]; then cat >> "$tmp/kcin"; else echo "\$*" >> "$tmp/kcargs"; exit 44; fi
K
chmod +x "$tmp/kc/security"
kc() { PATH="$tmp/kc:$bare" "$@"; }
rm -rf "$DEPLOYS_CONFIG/keys"
echo rnd_goodkey123456789012 | kc env DEPLOYS_KEY_STORE=file bash deploys render set-key >/dev/null 2>&1
expect "with a keychain no file is written" "$([ -e "$DEPLOYS_CONFIG/keys" ] && echo there),$(grep -c 'deploy-center-render -w' "$tmp/kcin")" ",1"

# --- profiles ---
echo '{"deny":[{"days":["mon","tue","wed","thu","fri","sat","sun"],"reason":"closed"}]}' > "$DEPLOYS_CONFIG/window.json"
expect "an unknown profile is refused" "$(DEPLOYS_PROFILE=work cli list >/dev/null 2>&1; echo $?)" "2"
expect "a name that leaves the folder is refused" "$(DEPLOYS_PROFILE=../x cli list >/dev/null 2>&1; echo $?),$(cli profile create ../x >/dev/null 2>&1; echo $?)" "2,2"
echo '{"enabled":["netlify"]}' > "$DEPLOYS_CONFIG/providers.json"
cli profile create work >/dev/null
p="$DEPLOYS_CONFIG/profiles/work"
expect "a new profile has the rules, not the hosts" "$([ -s "$p/window.json" ] && echo rules),$([ -e "$p/providers.json" ] && echo hosts)" "rules,"
expect "profile list marks the one in use" "$(DEPLOYS_PROFILE=work cli profile list),$(cli profile --json | jq -c .)" '* work,{"active":null,"profiles":["work"]}'
DEPLOYS_PROFILE=work cli providers enable koyeb >/dev/null 2>&1
expect "what a profile changes stays in it" "$(jq -c '.enabled | index("koyeb") != null' "$p/providers.json"),$(jq -c .enabled "$DEPLOYS_CONFIG/providers.json")" 'true,["netlify"]'
: > "$tmp/kcin"; : > "$tmp/kcargs"
DEPLOYS_PROFILE=work cli providers enable render >/dev/null 2>&1
echo rnd_goodkey123456789012 | DEPLOYS_PROFILE=work kc bash deploys render set-key >/dev/null 2>&1
expect "its key has its own name in the keychain" "$(grep -o -- '-s [^ ]*' "$tmp/kcin")" "-s deploy-center-render@work"
DEPLOYS_PROFILE=work PATH="$tmp/kc:$bare" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; key_of render'
expect "and is asked for by that name" "$(grep -c -- '-s deploy-center-render@work' "$tmp/kcargs"),$(grep -c -- '-s deploy-center-render ' "$tmp/kcargs")" "1,0"
: > "$DEPLOYS_CONFIG/readonly"
expect "observer mode of the main config holds in a profile, whatever the variable says" "$(DEPLOYS_READONLY=0 DEPLOYS_PROFILE=work cli deploy web 2>&1 | grep -c 'Observer mode')" "1"
rm "$DEPLOYS_CONFIG/readonly"
expect "no scheduled jobs from a profile" "$(DEPLOYS_PROFILE=work cli guard schedule on 2>&1 | grep -c 'run for the main config')" "1"

echo
[ "$fails" = 0 ] && echo "All key store and profile tests passed." || { echo "$fails failed."; exit 1; }
