#!/bin/bash
# deploys config-read (lib/x-config-read.sh): made-up host config files read for branch, ignore rule, health path, workflows.
. "$(dirname "$0")/lib.sh"
set +e
d="$tmp/app"; mkdir -p "$d/.github/workflows"
has "an empty folder" "$(cli config-read "$d")" "No vercel.json"
echo '{"ignoreCommand":"bash skip.sh","git":{"deploymentEnabled":{"docs":false,"main":true}}}' > "$d/vercel.json"
cat > "$d/render.yaml" <<'Y'
previews:
  generation: off
services:
  - type: web
    name: shop-api   # the API
    branch: "release"
    healthCheckPath: /healthz
    autoDeployTrigger: checksPass
    buildFilter:
      paths:
        - api/**
    envVars:
      - key: name
        value: other
  - name: shop-cron
    type: cron
    autoDeploy: false
databases:
  - name: shop-db
Y
printf '[context.production]\n  ignore = "no"\n[build]\n  ignore = "git diff --quiet HEAD^ HEAD"\n' > "$d/netlify.toml"
printf 'jobs:\n  go:\n    steps:\n      - run: npx vercel deploy --prod\n' > "$d/.github/workflows/ship.yml"; printf 'jobs:\n  t:\n    steps:\n      - run: npm test\n' > "$d/.github/workflows/test.yml"
j="$(cli config-read "$d" --json)"
expect "render: services only, each with its own lines" "$(jq -c '[.render[] | [.name, .branch, .healthPath, .autoDeploy, .buildFilter]]' <<<"$j")" '[["shop-api","release","/healthz","checksPass",true],["shop-cron",null,null,"off",false]]'
expect "vercel" "$(jq -c '.vercel' <<<"$j")" '{"ignoreCommand":"bash skip.sh","deploymentEnabled":{"docs":false,"main":true}}'
expect "netlify: the rule of [build]" "$(jq -r '.netlify.ignore' <<<"$j")" "git diff --quiet HEAD^ HEAD"
expect "only the workflow that deploys" "$(jq -c .workflows <<<"$j")" '[".github/workflows/ship.yml"]'
has "printed" "$(cli config-read "$d")" "A push builds: every branch but docs"
expect "without --save nothing is written" "$([ -e "$DEPLOYS_CONFIG/health-paths.json" ] && echo yes)" ""
DEPLOYS_READONLY=1 cli config-read "$d" --save >/dev/null 2>&1; expect "observer mode: refused" "$?" 1
echo '{"vercel:web":"/up"}' > "$DEPLOYS_CONFIG/health-paths.json"
cli config-read "$d" --save >/dev/null 2>&1; expect "--save adds the path" "$(jq -c . "$DEPLOYS_CONFIG/health-paths.json" | jq -cS .)" '{"render:shop-api":"/healthz","vercel:web":"/up"}'
sed 's#/healthz#/other#' "$d/render.yaml" > "$d/r" && mv "$d/r" "$d/render.yaml"; cli config-read "$d" --save >/dev/null 2>&1
expect "a path that is there stays" "$(jq -r '."render:shop-api"' "$DEPLOYS_CONFIG/health-paths.json")" "/healthz"
mkdir "$d/crlf"; printf 'services:\r\n\r\n  - type: web\r\n    name: "shop #1"   # the API\r\n    healthCheckPath: "/healthz"\r\n    branch: main\r\n' > "$d/crlf/render.yaml"
expect "render: Windows line ends, quotes and a # inside them" "$(cli config-read "$d/crlf" --json | jq -c '[.render[] | [.name, .branch, .healthPath]]')" '[["shop #1","main","/healthz"]]'
printf '[build]\n  ignore = "bash -c \\"echo #1\\"" # skip unchanged builds\n' > "$d/crlf/netlify.toml"
expect "netlify: a comment behind the rule is not part of it" "$(cli config-read "$d/crlf" --json | jq -r .netlify.ignore)" 'bash -c "echo #1"'
echo '{' > "$d/vercel.json"; cli config-read "$d" >/dev/null 2>&1; expect "a broken vercel.json is an error" "$?" 1
[ "$fails" = 0 ]
