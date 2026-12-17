#!/bin/bash
# deploys env-age (lib/x-env-age.sh): old environment variables by name, with a stand-in deploys and a stand-in
# vercel_env_ages. vercel_env_ages itself must drop every value.
. "$(dirname "$0")/lib.sh"
set +e
export DEPLOYS_NOW=1790000000
cat > "$tmp/self" <<'S'
#!/bin/bash
case "$1 ${2:-}" in
  "list --json") echo '[{"platform":"vercel","name":"shop","id":"prj_shop"},{"platform":"vercel","name":"blog","id":"blog"},{"platform":"render","name":"api","id":"srv-1"},{"platform":"vercel","name":"broken","id":"x"}]' ;;
esac
S
chmod +x "$tmp/self"
run() {
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    vercel_env_ages() { case "$1" in
      prj_shop) echo "[{\"key\":\"STRIPE_KEY\",\"targets\":[\"production\"],\"type\":\"encrypted\",\"updatedAt\":1750000000},
                       {\"key\":\"API_URL\",\"targets\":[\"production\",\"preview\"],\"type\":\"plain\",\"updatedAt\":1789000000},
                       {\"key\":\"OLD_TOKEN\",\"targets\":[\"preview\"],\"type\":\"sensitive\",\"updatedAt\":1770000000},
                       {\"key\":\"VERCEL_URL\",\"targets\":[],\"type\":\"system\",\"updatedAt\":1600000000}]" ;;
      blog) echo "[{\"key\":\"SITE_NAME\",\"targets\":[\"production\"],\"type\":\"plain\",\"updatedAt\":1789900000}]" ;;
      *) echo "oops" ;; esac; }
    SELF="$1"; shift; json="$1"; shift; x_env_age_main "$@"' _ "$tmp/self" "$@"
}
j="$(run 1 2>/dev/null)"
expect "only projects with old variables" "$(jq -c '.projects | map(.project)' <<<"$j")" '["shop"]'
expect "the old ones, oldest first; system ones left out" "$(jq -c '.projects[0].vars | map([.key, .days])' <<<"$j")" '[["STRIPE_KEY",462],["OLD_TOKEN",231]]'
expect "counts" "$(jq -c '.projects[0] | [.old, .total]' <<<"$j")" "[2,3]"
expect "--days 300" "$(run 1 --days 300 2>/dev/null | jq -c '.projects[0].vars | map(.key)')" '["STRIPE_KEY"]'
expect "--all: every variable of every project" "$(run 1 --all 2>/dev/null | jq -c '.projects | map([.project, (.vars | length)])')" '[["shop",3],["blog",1]]'
expect "a named project" "$(run 1 blog --all 2>/dev/null | jq -c '.projects | map(.project)')" '["blog"]'
has "a named project on a host without dates says so" "$(run 0 api 2>&1)" "render:api: the host does not say"
has "an unreadable answer is said" "$(run 1 2>&1 >/dev/null)" "Could not read the variables of vercel:broken"
o="$(run 0 2>/dev/null)"
has "text: heading" "$o" "unchanged for 180 days or more"
has "text: project" "$o" "shop (vercel): 2 of 3"
has "text: variable" "$o" "STRIPE_KEY  462 days  production"
has "text: changes nothing" "$o" "nothing was changed here"
has "nothing old" "$(run 0 --days 9999 2>/dev/null)" "No environment variable is older than 9999 days"
run 0 --days x >/dev/null 2>&1; expect "a bad --days is refused" "$?" "2"
run 0 'a b' >/dev/null 2>&1; expect "a bad name is refused" "$?" "2"
# The real provider function keeps no value: a made-up answer with values goes through vercel_env_ages.
v="$(DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; vercel_call() { echo "{\"envs\":[{\"key\":\"K\",\"value\":\"s3cr3t-value\",\"target\":\"production\",\"type\":\"plain\",\"updatedAt\":1750000000000,\"createdAt\":1740000000000}]}"; }; vercel_env_ages prj')"
expect "vercel_env_ages: names and dates" "$(jq -c '.[0] | [.key, .targets, .updatedAt, .createdAt]' <<<"$v")" '["K",["production"],1750000000,1740000000]'
case "$v" in *s3cr3t*) fail "vercel_env_ages keeps no value" ;; *) ok "vercel_env_ages keeps no value" ;; esac
# a production variable changed after the live deploy (lastAt) is named, also in a project with nothing old
cat > "$tmp/self2" <<'S'
#!/bin/bash
case "$1 ${2:-}" in "list --json") echo '[{"platform":"vercel","name":"shop","id":"prj_shop","lastAt":1780000000},{"platform":"vercel","name":"blog","id":"blog","lastAt":1789000000}]' ;; esac
S
chmod +x "$tmp/self2"
late() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    vercel_env_ages() { case "$1" in
      prj_shop) echo "[{\"key\":\"API_URL\",\"targets\":[\"production\"],\"updatedAt\":1789000000},{\"key\":\"PREVIEW_ONLY\",\"targets\":[\"preview\"],\"updatedAt\":1789000000}]" ;;
      blog) echo "[{\"key\":\"SITE_NAME\",\"targets\":[\"production\"],\"updatedAt\":1789900000}]" ;; esac; }
    SELF="$1"; json="$2"; x_env_age_main' _ "$tmp/self2" "$1"; }
expect "changed since the live deploy: production only" "$(late 1 | jq -c '.projects | map([.project, .changed, .old])')" '[["shop",["API_URL"],0],["blog",["SITE_NAME"],0]]'
o="$(late 0)"
has "text: changed since" "$o" "shop (vercel): API_URL"
case "$o" in *"unchanged for"*) fail "no empty age list" ;; *) ok "no empty age list" ;; esac
has "more lists it" "$(cli more)" "env-age"
exit "$fails"
