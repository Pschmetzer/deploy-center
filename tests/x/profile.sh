#!/bin/bash
# DEPLOYS_PROFILE: a second account per platform, with its own config folder and keychain items.
. "$(dirname "$0")/lib.sh"
set +e
export ASKED="$tmp/asked"
mkdir -p "$tmp/bin"
# A keychain that holds only the default account's items: what a profile must never fall back to.
cat > "$tmp/bin/security" <<'S'
#!/bin/bash
[ "$1" = find-generic-password ] || exit 1
s=""; while [ $# -gt 0 ]; do [ "$1" != -s ] || s="$2"; shift; done
echo "$s" >> "$ASKED"
case "$s" in deploy-center-netlify) echo default-key ;; deploy-center-netlify@work) [ -n "${WORK_KEY:-}" ] && echo work-key || exit 44 ;; *) exit 44 ;; esac
S
chmod +x "$tmp/bin/security"; export PATH="$tmp/bin:$PATH"
unset NETLIFY_AUTH_TOKEN NETLIFY_API_TOKEN DEPLOYS_PROFILE
probe() { DEPLOYS_LIB=1 bash -c '. ./deploys >/dev/null 2>&1; set +e; . providers/netlify.sh; k="$(key_of netlify)"; echo "${k:-none}|$CONFIG_DIR|$NETLIFY_KEYCHAIN"'; }
expect "no profile: the default item and folder" "$(probe)" "default-key|$DEPLOYS_CONFIG|deploy-center-netlify"
expect "the name \"default\" is no profile" "$(DEPLOYS_PROFILE=default probe)" "default-key|$DEPLOYS_CONFIG|deploy-center-netlify"
expect "a profile that was not made is refused" "$(DEPLOYS_PROFILE=work cli providers >/dev/null 2>&1; echo $?)" "2"
cli profile create work >/dev/null
: > "$ASKED"
expect "a profile without a key: none, not the default one" "$(DEPLOYS_PROFILE=work probe)" "none|$DEPLOYS_CONFIG/profiles/work|deploy-center-netlify@work"
expect "and the default item is not asked for" "$(grep -cx 'deploy-center-netlify' "$ASKED")" "0"
expect "a profile with its own key" "$(WORK_KEY=1 DEPLOYS_PROFILE=work probe)" "work-key|$DEPLOYS_CONFIG/profiles/work|deploy-center-netlify@work"
expect "the profile's folder is made, for this user only" "$(ls -ld "$DEPLOYS_CONFIG/profiles/work" | cut -c1-10)" "drwx------"
for bad in ../x "a b" a/b -x; do
  out="$(DEPLOYS_PROFILE="$bad" cli providers 2>&1)"; rc=$?
  expect "a bad name is refused: $bad" "$rc:$(grep -c 'DEPLOYS_PROFILE is a name' <<<"$out")" "2:1"
done
exit "$fails"
