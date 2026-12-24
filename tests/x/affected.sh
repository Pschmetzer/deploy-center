#!/bin/bash
# deploys affected (lib/x-affected.sh): which live project holds an npm package. Made-up projects; the project list and
# gh are stand-ins, no network.
. "$(dirname "$0")/lib.sh"
export FIX="$tmp/fix"; mkdir -p "$FIX"
sha=1111111111111111111111111111111111111111

jq -n --arg s "$sha" '[
  {platform:"vercel", name:"shop", repo:"acme/shop", lastSha:$s, rootDir:null},
  {platform:"vercel", name:"web", repo:"acme/mono", lastSha:$s, rootDir:"apps/web"},
  {platform:"render", name:"api", repo:"acme/api", lastSha:$s},
  {platform:"render", name:"legacy", repo:"acme/legacy", lastSha:$s},
  {platform:"render", name:"worker", repo:"acme/py", lastSha:$s},
  {platform:"netlify", name:"blog", repo:"acme/blog", lastSha:null}]' > "$tmp/all.json"

put() { mkdir -p "$FIX/$(dirname "$1")"; cat > "$FIX/$1"; }
# shop: npm lockfile 3, the package direct in one version and nested in another, plus an alias
put acme/shop/package.json <<<'{}'
put acme/shop/package-lock.json <<'JSON'
{"lockfileVersion":3,"packages":{
 "":{"dependencies":{"left-pad":"^1.0.0","a":"1"}},
 "node_modules/left-pad":{"version":"1.3.0"},
 "node_modules/a":{"version":"1.0.0"},
 "node_modules/a/node_modules/left-pad":{"version":"1.1.0"},
 "node_modules/pad-alias":{"name":"left-pad","version":"1.2.0"},
 "node_modules/not-left-pad":{"version":"9.0.0"}}}
JSON
# web: a monorepo with a pnpm 9 lockfile at its root
put acme/mono/apps/web/package.json <<<'{}'
put acme/mono/pnpm-lock.yaml <<'YAML'
lockfileVersion: '9.0'

importers:

  .:
    devDependencies:
      typescript:
        specifier: ^5
        version: 5.4.0

  apps/web:
    dependencies:
      '@acme/ui':
        specifier: ^2
        version: 2.0.0(left-pad@1.3.0)
      pad:
        specifier: npm:left-pad@1.0.0
        version: left-pad@1.0.0

  apps/other:
    dependencies:
      left-pad:
        specifier: ^1
        version: 1.3.0

packages:

  '@acme/ui@2.0.0':
    resolution: {integrity: sha512-x}

  left-pad@1.0.0:
    resolution: {integrity: sha512-x}

  left-pad@1.3.0:
    resolution: {integrity: sha512-x}

snapshots:

  left-pad@1.3.0: {}
YAML
put acme/api/yarn.lock <<<'# yarn'
put acme/api/package.json <<<'{}'
# legacy: npm lockfile 1, where only package.json says what is direct
put acme/legacy/package.json <<<'{"dependencies":{"a":"1"}}'
put acme/legacy/package-lock.json <<'JSON'
{"lockfileVersion":1,"dependencies":{"a":{"version":"1.0.0","dependencies":{"left-pad":{"version":"0.9.0"}}},"b":{"version":"2.0.0"}}}
JSON
put acme/py/requirements.txt <<<'flask'

run() {  # run <args...>: `deploys affected` with the stand-ins
  ( export DEPLOYS_LIB=1; a=("$@")   # sourcing takes --json out of "$@"
    . ./deploys; set +e; json=0
    x_all_json() { cat "$tmp/all.json"; }
    gh() {
      local p="${2#repos/}"; p="${p%%\?*}"
      local repo="${p%%/contents*}" path="${p#*/contents}"
      path="$FIX/$repo$path"
      if [ -d "$path" ]; then
        ( cd "$path" && for f in *; do [ -d "$f" ] && t='dir' || t='file'; jq -nc --arg n "$f" --arg t "$t" '{name:$n, type:$t}'; done ) | jq -s .
      else cat "$path" 2>/dev/null; fi
    }
    x_affected_main ${a[@]+"${a[@]}"} )
}

out="$(run left-pad --json)"; rc=$?
expect "found: exit 1" "$rc" 1
v() { jq -r --arg p "$1" '[.projects[] | select(.project == $p) | .versions[] | "\(.version):\(if .direct then "direct" else "indirect" end)"] | join(" ")' <<<"$out"; }
expect "npm 3: direct, nested and aliased versions" "$(v shop)" "1.3.0:direct 1.1.0:indirect 1.2.0:indirect"
expect "pnpm 9: the alias is direct, another app's is not" "$(v web)" "1.0.0:direct 1.3.0:indirect"
expect "npm 1: through another package" "$(v legacy)" "0.9.0:indirect"
expect "the root lockfile of the monorepo" "$(jq -r '.projects[] | select(.project == "web") | .lockfile' <<<"$out")" "pnpm-lock.yaml"
expect "yarn and no live commit are not clean; python is not asked about" \
  "$(jq -r '[.unread[].project] | sort | join(" ")' <<<"$out")" "api blog"

out="$(run left-pad@1.1.0 --json)"
expect "one version" "$(jq -r '[.projects[] | "\(.project):\(.versions | map(.version) | join(","))"] | join(" ")' <<<"$out")" "shop:1.1.0"
out="$(run @acme/ui --json)"
expect "a scoped name" "$(v web)" "2.0.0:direct"
t="$(run left-pad@7.7.7)"; rc=$?
expect "not found but not all read: exit 3" "$rc" 3
has "text: says so" "$t" "No live lockfile that was read holds left-pad@7.7.7."
has "text: what was not checked" "$t" "Not checked: api (render): a yarn or bun lockfile"
has "text: a hit" "$(run left-pad@1.3.0)" "shop (vercel, live 1111111): 1.3.0 direct  [package-lock.json]"
jq 'map(select(.name == "shop"))' "$tmp/all.json" > "$tmp/one" && mv "$tmp/one" "$tmp/all.json"
run left-pad@7.7.7 >/dev/null; expect "all read, not found: exit 0" "$?" 0
run >/dev/null 2>&1; expect "no package: exit 2" "$?" 2
run 'a b' >/dev/null 2>&1; expect "not a package name: exit 2" "$?" 2

# lockfiles 6 and 5 of pnpm
# shellcheck disable=SC2016
pn() { ( export DEPLOYS_LIB=1; . ./deploys; set +e; affected_pnpm "$1" . <<<"$2" | jq -r 'map("\(.version):\(.direct)") | join(" ")' ); }
expect "pnpm 6" "$(pn left-pad "lockfileVersion: '6.0'

dependencies:
  left-pad:
    specifier: ^1
    version: 1.3.0

packages:

  /left-pad@1.3.0:
    dev: false

  /left-pad@1.1.0(react@18.0.0):
    dev: false")" "1.1.0:false 1.3.0:true"
expect "pnpm 5" "$(pn @acme/pad "lockfileVersion: 5.4

specifiers:
  '@acme/pad': ^1

dependencies:
  '@acme/pad': 1.3.0_react@18.0.0

packages:

  /@acme/pad/1.3.0_react@18.0.0:
    dev: false

  /@acme/pad/1.0.0:
    dev: false")" "1.0.0:false 1.3.0:true"
expect "pnpm 5 workspace: the specifiers are no versions" "$( (export DEPLOYS_LIB=1; . ./deploys; set +e; affected_pnpm lodash apps/web <<<"lockfileVersion: 5.4

importers:

  apps/web:
    specifiers:
      lodash: ^4.17.0
    dependencies:
      lodash: 4.17.21

packages:

  /lodash/4.17.21:
    dev: false" | jq -r 'map("\(.version):\(.direct)") | join(" ")') )" "4.17.21:true"
exit "$fails"
