#!/bin/bash
# deploys config-check (lib/x-config-check.sh): cost traps in vercel.json, render.yaml and netlify.toml, with line numbers.
. "$(dirname "$0")/lib.sh"
set +e
p="$tmp/proj"; mkdir -p "$p"
cat > "$p/vercel.json" <<'J'
{
  "buildCommand": "rm -rf node_modules && npm ci && npm run build",
  "regions": ["fra1", "iad1"],
  "functions": { "api/x.js": { "memory": 3009 } }
}
J
cat > "$p/render.yaml" <<'J'
services:
  - type: web
    name: demo-api
    autoDeploy: true
    numInstances: 3
    buildCommand: npm ci --no-cache && npm run build
J
printf '[build]\n  command = "npm run build"\n' > "$p/netlify.toml"
o="$(cli config-check "$p")"; rc=$?
expect "exit 1 with findings" "$rc" "1"
has "vercel: the cache-deleting build on line 2" "$o" "vercel.json:2  the build or install command throws the cache away"
has "vercel: no ignoreCommand" "$o" 'vercel.json  no "ignoreCommand"'
has "vercel: two regions on line 3" "$o" "vercel.json:3  more than one function region"
has "vercel: memory" "$o" "vercel.json:4  the largest function memory"
has "render: autoDeploy on line 4" "$o" "render.yaml:4  autoDeploy: true"
has "render: instances" "$o" "render.yaml:5  more than one instance"
has "render: --no-cache" "$o" "render.yaml:6  the build command throws the cache away"
has "netlify: no ignore" "$o" 'netlify.toml  no "ignore"'
expect "--exit-zero with findings" "$(cli config-check "$p" --exit-zero >/dev/null; echo $?)" "0"
has "--exit-zero still lists the findings" "$(cli config-check "$p" --exit-zero)" "render.yaml:4  autoDeploy: true"
expect "json" "$(cli config-check "$p" --json | jq -c '[(.findings | length), .files]')" "[8,3]"
q="$tmp/clean"; mkdir -p "$q"; printf '{"ignoreCommand":"git diff --quiet HEAD^ HEAD -- ."}\n' > "$q/vercel.json"
has "a clean file" "$(cli config-check "$q")" "No cost trap found"; expect "exit 0 when clean" "$(cli config-check "$q" >/dev/null; echo $?)" "0"
f2="$tmp/force"; mkdir -p "$f2"
printf '{"ignoreCommand":"x","installCommand":"npm install --force","buildCommand":"prisma migrate reset --force-reset && next build"}\n' > "$f2/vercel.json"
has "npm --force is no cache killer" "$(cli config-check "$f2")" "No cost trap found"
printf '{"ignoreCommand":"x","buildCommand":"turbo run build --force"}\n' > "$f2/vercel.json"
has "turbo --force is" "$(cli config-check "$f2")" "vercel.json:1  the build or install command throws the cache away"
has "no config file" "$(cli config-check "$tmp")" "No vercel.json, render.yaml or netlify.toml"
cli config-check "$tmp/nope" >/dev/null 2>&1; expect "a missing folder exits 2" "$?" "2"
exit "$fails"
