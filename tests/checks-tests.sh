#!/bin/bash
# Tests for the static check scripts (scripts/check-bash32.py, scripts/check-secrets.py): the repo passes, and
# each rule fires on a made-up bad file and stays quiet on a good one. No network.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# runs a checker on one made-up line: prints the exit code
chk() { # script line
  printf '%s\n' "$2" > "$tmp/t.sh"
  python3 -I "scripts/$1" "$tmp/t.sh" >/dev/null 2>&1; echo $?
}

expect "check-bash32: the repo passes" "$(python3 -I scripts/check-bash32.py >/dev/null 2>&1; echo $?)" 0
expect "check-secrets: the repo passes" "$(python3 -I scripts/check-secrets.py >/dev/null 2>&1; echo $?)" 0

for bad in 'declare -A m' 'local -A m' 'mapfile -t a < f' 'readarray a < f' 'y=${x,,}' 'y=${x^^}' 'y=${x@Q}' \
           'case a in a) :;&' 'cmd &>> f' 'a |& b' '[[ -v x ]]' 'wait -n' 'echo ${a[-1]}' 'echo $EPOCHSECONDS' \
           'shopt -s globstar' 'read -i x v' 'printf "%(%s)T" -1' 'coproc x { :; }'; do
  expect "check-bash32: refuses  $bad" "$(chk check-bash32.py "$bad")" 1
done
for good in 'declare -a m' 'local x=1' '# mapfile is fine in a comment' 'y="${x#a}"' 'echo "a;&b"' 'mapfile -t a # bash32-ok' \
            'x=$(tr A-Z a-z <<<"$y")' 'case a in a) :;; esac' 'printf "%s\n" 100%' '[ -n "${x:-}" ]'; do
  expect "check-bash32: accepts $good" "$(chk check-bash32.py "$good")" 0
done
for bad in 'x="$(case "$a" in 1) echo a ;; esac)"' 'x="$(uname
  case "$a" in (1) echo a ;; esac)"'; do
  expect "check-bash32: refuses a case in \$( ): $bad" "$(chk check-bash32.py "$bad")" 1
done
for good in 'case "$(uname)" in Darwin) :;; esac' "echo \"\$(echo 'case x in')\"" 'x="$(echo case)"' 'x="$(case a in a) :;; esac)" # bash32-ok'; do
  expect "check-bash32: accepts $good" "$(chk check-bash32.py "$good")" 0
done
printf 'cat <<EOF\ndeclare -A m\nEOF\necho done\n' > "$tmp/h.sh"
expect "check-bash32: a heredoc body is text" "$(python3 -I scripts/check-bash32.py "$tmp/h.sh" >/dev/null 2>&1; echo $?)" 0

for bad in 'declare -g x=1' 'y=${x:0:-1}' 'y=${x:2:-3}' 'exec {FD}>f' 'exec {Log_1}<f'; do
  expect "check-bash32: refuses  $bad" "$(chk check-bash32.py "$bad")" 1
done
for good in 'y=${x:-1}' 'y=${x:-a}' 'y=${x:0:1}' 'echo "${a}>f"' 'declare -a g'; do
  expect "check-bash32: accepts $good" "$(chk check-bash32.py "$good")" 0
done
printf '# cat <<END shows how\ndeclare -A m\necho done\n' > "$tmp/c.sh"
expect "check-bash32: a heredoc in a comment starts no heredoc" "$(python3 -I scripts/check-bash32.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 1
printf 'echo "a \\" b" # mapfile here is a comment\n' > "$tmp/q.sh"
expect "check-bash32: an escaped quote does not hide the comment" "$(python3 -I scripts/check-bash32.py "$tmp/q.sh" >/dev/null 2>&1; echo $?)" 0
printf '# cat <<END\ncurl -H "Authorization: Bearer $k" "$u"\n' > "$tmp/c.sh"
expect "check-secrets: a heredoc in a comment starts no heredoc" "$(python3 -I scripts/check-secrets.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 1
printf 'curl -sS \\\n  -H "Authorization: Bearer $k" \\\n  "$u"\n' > "$tmp/c.sh"
expect "check-secrets: a header on a continuation line" "$(python3 -I scripts/check-secrets.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 1
printf 'h="Authorization: Bearer $k"\ncurl -sS -H "$h" "$u"\n' > "$tmp/c.sh"
expect "check-secrets: a header in a variable" "$(python3 -I scripts/check-secrets.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 1
printf 'hdr=(-H "X-Api-Key: $k")\ncurl -sS "${hdr[@]}" "$u"\n' > "$tmp/c.sh"
expect "check-secrets: a header in an array" "$(python3 -I scripts/check-secrets.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 1
printf 'a="Accept: application/json"\ncurl -sS -H "$a" -K - "$u"\n' > "$tmp/c.sh"
expect "check-secrets: a plain header in a variable is fine" "$(python3 -I scripts/check-secrets.py "$tmp/c.sh" >/dev/null 2>&1; echo $?)" 0

for bad in 'wget --header="Authorization: Bearer $k" "$u"' 'wget -q --header "Private-Token: $t" "$u"' 'curl -H "Authorization: Bearer $k" "$u"' "curl -sS -H 'X-Api-Key: \$k' \$u" 'curl -u "$user:$pw" "$u"' \
           'curl -u"$u:$p" "$u"' 'curl -uadmin:$pw "$u"' 'curl --user="$u:$p" "$u"' 'curl --header="Authorization: Bearer $k" "$u"' \
           'curl --oauth2-bearer "$t" "$u"' 'curl "$u?access_token=$t"' 'curl "$u?api_key=$k"' \
           'security add-generic-password -a me -s svc -w "$key"' 'set -x' 'set -euxo pipefail' 'bash -x ./deploys' 'set -o xtrace'; do
  expect "check-secrets: refuses  $bad" "$(chk check-secrets.py "$bad")" 1
done
for good in 'curl -sS -K - "$u"' 'curl -H "Accept: application/json" -K - "$u"' 'curl -H "Range: bytes=-5" "$u"' 'curl --header="Accept: application/json" "$u"' 'curl --url "$u" -K -' \
            'printf "header = \"Authorization: Bearer %s\"\n" "$k" | curl -K - "$u"' \
            'security find-generic-password -a me -s svc -w' 'security -i' 'set -eu' 'set -e -o pipefail' \
            '# curl -H "Authorization: x" is the bad way' 'curl -H "Authorization: x" "$u" # secrets-ok: fixed demo value'; do
  expect "check-secrets: accepts $good" "$(chk check-secrets.py "$good")" 0
done

# --- scripts/export-strings.py: the export and the missing-pair check ---
expect "export-strings: TSV starts with its header" "$(python3 -I scripts/export-strings.py | head -1)" $'file\tline\tEnglish\tDeutsch'
expect "export-strings: --json is a list of pairs" "$(python3 -I scripts/export-strings.py --json | jq -r 'type + " " + (.[0] | keys | join(","))')" "array de,en,file,line"
expect "export-strings: as many rows as check-strings counts" \
  "$(python3 -I scripts/export-strings.py | tail -n +2 | wc -l | tr -d ' ')" "$(python3 -I scripts/check-strings.py | sed -n 's/^\([0-9]*\) L(en, de) pairs.*/\1/p')"
expect "export-strings: no visible literal without a pair (or in the ignore list)" "$(python3 -I scripts/export-strings.py --check --strict >/dev/null; echo $?)" 0
mkdir -p "$tmp/es"
printf 'import SwiftUI\nstruct V: View { var body: some View { Text("Save changes") } }\n' > "$tmp/es/V.swift"
expect "export-strings: a Text without L is found, one with a pair is not" \
  "$(python3 -I scripts/export-strings.py --check "$tmp/es/V.swift" | head -1 | grep -c 'Save changes')" 1
printf 'import SwiftUI\nstruct V: View { var body: some View { Text(L("Save changes", "Änderungen sichern")) } }\n' > "$tmp/es/W.swift"
expect "export-strings: an L pair is clean" "$(python3 -I scripts/export-strings.py --check --strict "$tmp/es/W.swift" >/dev/null; echo $?)" 0

# --- scripts/check-build.py: Package.swift and the build agree ---
expect "check-build: the repo passes" "$(python3 -I scripts/check-build.py >/dev/null 2>&1; echo $?)" 0
mkdir -p "$tmp/cb/scripts"; cp Package.swift build.sh "$tmp/cb/"; cp scripts/sparkle.sh "$tmp/cb/scripts/"
sed 's/exact: "[0-9.]*"/exact: "0.0.1"/' Package.swift > "$tmp/cb/Package.swift"
expect "check-build: a different Sparkle pin fails" "$(python3 -I scripts/check-build.py "$tmp/cb" >/dev/null 2>&1; echo $?)" 1
cp Package.swift "$tmp/cb/Package.swift"; sed 's/^MIN_OS="[0-9.]*"/MIN_OS="13.0"/' build.sh > "$tmp/cb/build.sh"
expect "check-build: a different minimum macOS fails" "$(python3 -I scripts/check-build.py "$tmp/cb" >/dev/null 2>&1; echo $?)" 1
cp build.sh "$tmp/cb/build.sh"; sed 's/needs macOS 15/needs macOS 14/;s/^| macOS 15 or newer/| macOS 14 or newer/' README.md > "$tmp/cb/README.md"
expect "check-build: a README naming another minimum macOS fails" "$(python3 -I scripts/check-build.py "$tmp/cb" >/dev/null 2>&1; echo $?)" 1
rm "$tmp/cb/README.md"

# --- scripts/sparkle.sh --latest: asks the release page, downloads nothing ---
mkdir -p "$tmp/sp"; spv="$(sed -n 's/^SPARKLE_VERSION=//p' scripts/sparkle.sh)"
sparkle_at() { printf '#!/bin/sh\nprintf "%%s" "%s"\n' "$1" > "$tmp/sp/curl"; chmod +x "$tmp/sp/curl"; PATH="$tmp/sp:$PATH" bash scripts/sparkle.sh --latest >/dev/null 2>&1; echo $?; }
rel="https://github.com/sparkle-project/Sparkle/releases/tag"
expect "sparkle --latest: the pinned one is the newest" "$(sparkle_at "$rel/$spv")" 0
expect "sparkle --latest: a newer one is exit 1" "$(sparkle_at "$rel/99.10.0")" 1
expect "sparkle --latest: an older one marked latest" "$(sparkle_at "$rel/1.27.3")" 0
expect "sparkle --latest: no answer is exit 2" "$(sparkle_at "")" 2

# --- scripts/third-party-notices.py: what the app carries, from the pins ---
tpn="$(python3 -I scripts/third-party-notices.py)"
expect "third-party-notices: Sparkle at its pinned version" "$(grep -c "Sparkle) | $(sed -n 's/^SPARKLE_VERSION=//p' scripts/sparkle.sh) |" <<<"$tpn")" 1
expect "third-party-notices: every package the app carries, no development ones" "$(grep -c '| the MCP server |$' <<<"$tpn")" "$(jq '[.packages | to_entries[] | select(.key != "" and (.value.dev | not)) | "\(.key | split("node_modules/") | last) \(.value.version)"] | unique | length' integrations/mcp/package-lock.json)"
expect "third-party-notices: every license is named" "$(grep -c 'see the package' <<<"$tpn")" 0

# --- scripts/check-workflows.py: pinned actions, timeouts, checkout without credentials ---
expect "check-workflows: the repo passes" "$(python3 -I scripts/check-workflows.py >/dev/null 2>&1; echo $?)" 0
expect "the text of a pull request is checked again after an edit" "$(grep -c 'types: \[edited\]\|check-public.sh --stdin' .github/workflows/pr-text.yml)" 2
mkdir -p "$tmp/cw/.github/workflows"
printf 'name: X\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n        with:\n          persist-credentials: false\n' > "$tmp/cw/.github/workflows/x.yml"
expect "check-workflows: a clean workflow passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
sed 's/@3d3c[0-9a-f]*/@v4/' "$tmp/cw/.github/workflows/x.yml" > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: an action pinned to a tag fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
rm "$tmp/cw/.github/workflows/y.yml"; grep -v timeout-minutes "$tmp/cw/.github/workflows/x.yml" > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: a job without timeout fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
grep -v persist-credentials "$tmp/cw/.github/workflows/x.yml" > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: checkout keeping credentials fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
# The version comment and the SHA agree wherever the action is used.
sed 's/@3d3c[0-9a-f]*/& # v7.0.1/' "$tmp/cw/.github/workflows/x.yml" > "$tmp/cw/.github/workflows/y.yml"; cp "$tmp/cw/.github/workflows/y.yml" "$tmp/cw/.github/workflows/z.yml"
expect "check-workflows: the same SHA with the same comment passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
sed 's/# v7.0.1/# v6.0.0/' "$tmp/cw/.github/workflows/y.yml" > "$tmp/cw/.github/workflows/z.yml"
expect "check-workflows: one SHA called two versions fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'the SHA 3d3c42e5aac5 is v6.0.0 (.github/workflows/z.yml) and v7.0.1')" 1
sed 's/@3d3c/@4d4d/' "$tmp/cw/.github/workflows/y.yml" > "$tmp/cw/.github/workflows/z.yml"
expect "check-workflows: one version with two SHAs fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'actions/checkout: v7.0.1 is the SHA 3d3c42e5aac5 (.github/workflows/y.yml) and the SHA 4d4d42e5aac5')" 1
rm "$tmp/cw/.github/workflows/z.yml"
# A composite action: its outside actions are pinned, and Dependabot watches its folder (else no update ever).
mkdir -p "$tmp/cw/act/one"; rm -f "$tmp/cw/.github/workflows/y.yml"
printf 'runs:\n  using: composite\n  steps:\n    - uses: actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9\n' > "$tmp/cw/act/one/action.yml"
expect "check-workflows: a composite action without dependabot.yml passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
printf 'version: 2\nupdates:\n  - package-ecosystem: github-actions\n    directory: /\n  - package-ecosystem: npm\n    directory: /act/one\n' > "$tmp/cw/.github/dependabot.yml"
expect "check-workflows: a composite action dependabot does not watch fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'does not watch /act/one')" 1
printf 'version: 2\nupdates:\n  - package-ecosystem: github-actions\n    directories:\n      - "/"\n      - "/act/one/"\n' > "$tmp/cw/.github/dependabot.yml"
expect "check-workflows: listed under directories, it passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
printf 'version: 2\nupdates:\n  - package-ecosystem: "github-actions"\n    directories: ["/", "/act/one"]\n' > "$tmp/cw/.github/dependabot.yml"
expect "check-workflows: the inline [..] list counts too" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
printf 'runs:\n  using: composite\n  steps:\n    - uses: actions/cache@v4\n' > "$tmp/cw/act/one/action.yml"
expect "check-workflows: a composite action pinned to a tag fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'actions/cache@v4 is not pinned')" 1
mkdir -p "$tmp/cw/node_modules/x"; cp "$tmp/cw/act/one/action.yml" "$tmp/cw/node_modules/x/"; rm -r "$tmp/cw/act" "$tmp/cw/.github/dependabot.yml"
expect "check-workflows: an action.yml under node_modules is not ours" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
rm -r "$tmp/cw/node_modules"
printf 'name: X\non:\n  pull_request_target:\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - run: echo hi\n' > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: pull_request_target fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c pull_request_target)" 1
printf 'name: X\non: [push, pull_request_target]\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - run: echo hi\n' > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: pull_request_target in a list fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
printf 'name: X\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - name: t\n        run: |\n          echo start\n          echo "${{ github.event.pull_request.title }}"\n' > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: an expression in a run: block fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'y.yml:12:')" 1
printf 'name: X\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - run: echo ${{ github.head_ref }}\n' > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: an expression in a one-line run: fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
printf 'name: X\npermissions:\n  contents: read\njobs:\n  a:\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      - name: t\n        run: |\n          echo "$T"\n        env:\n          T: ${{ github.event.pull_request.title }}\n' > "$tmp/cw/.github/workflows/y.yml"
expect "check-workflows: an expression in env: passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
mkdir -p "$tmp/cw/integrations/action"
printf 'name: A\nruns:\n  using: composite\n  steps:\n    - shell: bash\n      run: echo "${{ inputs.project }}"\n' > "$tmp/cw/integrations/action/action.yml"
expect "check-workflows: an expression in the action's run: fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'action.yml:6:')" 1
rm -rf "$tmp/cw/integrations"; rm -f "$tmp/cw/.github/workflows/y.yml"
# Example workflows people copy: pinned, no pull_request_target, no ${{ }} in run:; this repo's action may use a release tag.
mkdir -p "$tmp/cw/examples"
printf 'on: push\njobs:\n  a:\n    steps:\n      - uses: Pschmetzer/deploy-center/integrations/action@v1.2.3\n      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1\n' > "$tmp/cw/examples/ok.yml"
expect "check-workflows: an example with a release tag of this action passes" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
printf '# never use pull_request_target here\non: push\njobs:\n  a:\n    steps:\n      - run: echo ok\n' > "$tmp/cw/examples/comment.yml"
expect "check-workflows: pull_request_target in a comment is fine" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 0
printf 'on: push\njobs:\n  a:\n    steps:\n      - uses: Pschmetzer/deploy-center/integrations/action@main\n' > "$tmp/cw/examples/bad.yml"
expect "check-workflows: an example on @main fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" 2>&1 >/dev/null | grep -c 'examples/bad.yml: .*@main is not pinned')" 1
printf 'on: push\njobs:\n  a:\n    steps:\n      - uses: actions/checkout@v4\n' > "$tmp/cw/examples/bad.yml"
expect "check-workflows: an example with an outside action on a tag fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
printf 'on:\n  pull_request_target:\njobs:\n  a:\n    steps:\n      - run: echo ok\n' > "$tmp/cw/examples/bad.yml"
expect "check-workflows: an example on pull_request_target fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
printf 'on: issue_comment\njobs:\n  a:\n    steps:\n      - run: echo "${{ github.event.comment.body }}"\n' > "$tmp/cw/examples/bad.yml"
expect "check-workflows: an example with an expression in run: fails" "$(python3 -I scripts/check-workflows.py "$tmp/cw" >/dev/null 2>&1; echo $?)" 1
rm -rf "$tmp/cw/examples"

# --- scripts/check-docs.py: Settings tabs on more than one case line, a code block never closed ---
cd_root="$tmp/cdroot"; mkdir -p "$cd_root/docs" "$cd_root/app"
printf '# X\n\n## A\n' > "$cd_root/README.md"; cp "$cd_root/README.md" "$cd_root/README.de.md"
printf '# Docs\n\n| Page | What |\n|---|---|\n| [A](a.md) | a |\n\nThe Settings window has two tabs.\n\n| Tab | What |\n|---|---|\n| General | x |\n| Team | y |\n' > "$cd_root/docs/README.md"
printf '# A\n\n```bash\necho hi\n```\n' > "$cd_root/docs/a.md"
printf 'enum SettingsTab: String {\n    case general\n    case team\n}\n' > "$cd_root/app/SettingsSupport.swift"
expect "check-docs: two tabs on two case lines pass" "$(python3 -I scripts/check-docs.py "$cd_root" >/dev/null 2>&1; echo $?)" 0
printf 'enum SettingsTab: String {\n    case general\n    case team, help\n}\n' > "$cd_root/app/SettingsSupport.swift"
expect "check-docs: a tab on the second case line is counted" "$(python3 -I scripts/check-docs.py "$cd_root" | grep -c "no row for the tab 'help'")" 1
printf 'enum SettingsTab: String {\n    case a, b, c, d, e, f, g\n    case h, i, j, k, l, m\n}\n' > "$cd_root/app/SettingsSupport.swift"
expect "check-docs: 13 tabs do not crash" "$(python3 -I scripts/check-docs.py "$cd_root" 2>&1 | grep -c 'the app has 13')" 1
printf 'enum SettingsTab: String {\n    case general, team\n}\n' > "$cd_root/app/SettingsSupport.swift"
printf '# A\n\n```bash\necho hi\n' > "$cd_root/docs/a.md"
expect "check-docs: a code block never closed fails" "$(python3 -I scripts/check-docs.py "$cd_root" | grep -c 'docs/a.md:3: a code block that is never closed')" 1

# --- scripts/build-facts.py: the facts to quote follow VERSION and providers/ ---
bf="$tmp/bf"; mkdir -p "$bf/providers"
printf '1.2.3\n' > "$bf/VERSION"; printf 'MIN_OS="15.0"\n' > "$bf/build.sh"
printf 'vercel_meta() { echo \047{"label":"Vercel","defaultOn":true}\047; }\n' > "$bf/providers/vercel.sh"
python3 -I scripts/build-facts.py "$bf" >/dev/null
expect "build-facts: version and hosts come from the code" "$(jq -c '[.version, .hostCount, .hosts[0].name, .platforms.macApp]' "$bf/site/facts.json")" '["1.2.3",1,"Vercel","macOS 15 or later"]'
expect "build-facts: --check passes after writing" "$(python3 -I scripts/build-facts.py --check "$bf" >/dev/null 2>&1; echo $?)" 0
printf '1.2.4\n' > "$bf/VERSION"
expect "build-facts: --check fails when VERSION moved on" "$(python3 -I scripts/build-facts.py --check "$bf" >/dev/null 2>&1; echo $?)" 1

# --- scripts/check-docs.py: totals written in prose follow the code ---
cn="$tmp/cnroot"; mkdir -p "$cn/docs" "$cn/providers" "$cn/site/de"
printf '# Docs\n' > "$cn/docs/README.md"; printf '# X\n' > "$cn/README.md"; cp "$cn/README.md" "$cn/README.de.md"
for p in vercel render; do printf '{"label":"x","defaultOn":true}\n' > "$cn/providers/$p.sh"; done
printf '<b><span>2 hosts</span></b>\n' > "$cn/site/index.html"; printf '<b><span>drei Hosts</span></b>\n' > "$cn/site/de/index.html"
out="$(python3 -I scripts/check-docs.py "$cn" 2>&1)"
expect "check-docs: a right count passes" "$(printf '%s\n' "$out" | grep -c '^site/index.html:1: says')" 0
expect "check-docs: a wrong count written as a German word fails" "$(printf '%s\n' "$out" | grep -c 'site/de/index.html:1: says "drei Hosts</span>", the code has 2')" 1
expect "check-docs: a sentence that is gone only warns" "$(printf '%s\n' "$out" | grep -c '^warning: site/index.html: the sentence with the number of opt-in hosts')" 1

# --- scripts/check-script-flags.py: every scripts/*.sh sets -e or -u, unless it says why not ---
expect "check-script-flags: the repo passes" "$(python3 -I scripts/check-script-flags.py >/dev/null 2>&1; echo $?)" 0
mkdir -p "$tmp/sf/scripts"; printf '#!/bin/bash\nset -euo pipefail\n' > "$tmp/sf/scripts/a.sh"
expect "check-script-flags: a script with set -eu passes" "$(python3 -I scripts/check-script-flags.py "$tmp/sf" >/dev/null 2>&1; echo $?)" 0
printf '#!/bin/bash\necho hi\n' > "$tmp/sf/scripts/b.sh"
expect "check-script-flags: a script without flags fails" "$(python3 -I scripts/check-script-flags.py "$tmp/sf" >/dev/null 2>&1; echo $?)" 1
printf '#!/bin/bash\n# check-script-flags: skip sourced by the shell\necho hi\n' > "$tmp/sf/scripts/b.sh"
expect "check-script-flags: a skip line with a reason passes" "$(python3 -I scripts/check-script-flags.py "$tmp/sf" >/dev/null 2>&1; echo $?)" 0
printf '#!/bin/bash\nset -x -e\n' > "$tmp/sf/scripts/b.sh"
expect "check-script-flags: -e after another option group passes" "$(python3 -I scripts/check-script-flags.py "$tmp/sf" >/dev/null 2>&1; echo $?)" 0
printf '#!/bin/bash\n# check-script-flags: skip\necho hi\n' > "$tmp/sf/scripts/b.sh"
expect "check-script-flags: a skip line without a reason fails" "$(python3 -I scripts/check-script-flags.py "$tmp/sf" >/dev/null 2>&1; echo $?)" 1

# --- scripts/new-provider.sh: refuses bad names and existing hosts, and what it scaffolds passes its own test ---
expect "new-provider: a bad name is refused" "$(bash scripts/new-provider.sh 'Bad Name' >/dev/null 2>&1; echo $?)" 2
expect "new-provider: an existing host is refused" "$(bash scripts/new-provider.sh deno >/dev/null 2>&1; echo $?)" 1
np="$tmp/np"; mkdir -p "$np/scripts" "$np/providers" "$np/tests/providers" "$np/tests/fixtures" "$np/tests/lib"
cp scripts/new-provider.sh "$np/scripts/"; cp tests/lib/fake-curl.sh "$np/tests/lib/"; cp tests/isolate.sh "$np/tests/"
expect "new-provider: scaffolds a host" "$(cd "$np" && bash scripts/new-provider.sh acme Acme >/dev/null 2>&1; echo $?)" 0
expect "new-provider: the files are there" "$(cd "$np" && ls providers/acme.sh tests/providers/acme.sh tests/fixtures/acme/env tests/fixtures/acme/expect.json 2>&1 | wc -l | tr -d ' ')" 4
expect "new-provider: the scaffold's own test passes" "$(cd "$np" && bash tests/providers/acme.sh 2>&1 | tail -1)" "All acme tests passed."
expect "new-provider: the scaffold's test sources tests/isolate.sh" "$(grep -c '^\. "$(dirname "${BASH_SOURCE\[0\]}")/../isolate.sh"$' "$np/tests/providers/acme.sh")" 1
# Every capability is off on a fresh scaffold, so each stub says "<Label> cannot ..." (tests/providers/contract.sh).
npout="$(cd "$np" && . providers/acme.sh && for c in off:"acme_off x" cancel:"acme_cancel x y" rollback:"acme_rollback x" \
  logs:"acme_logs x 5" sha:"acme_deploy_json x --sha abc1234" preview:"acme_deploy_json x --preview"; do
    said="$( (${c#*:}) 2>&1 )"; printf '%s' "$said" | grep -q "Acme cannot" || echo "${c%%:*}"; done)"
expect "new-provider: a capability that is off says \"cannot\"" "$npout" ""
expect "new-provider: a plain deploy says it is not implemented" "$(cd "$np" && . providers/acme.sh; (acme_deploy_json x) 2>&1 | grep -c 'deploy_json is not implemented')" 1
expect "new-provider: the stub's meta is valid, off by default" "$(cd "$np" && . providers/acme.sh && acme_meta | jq -c '[.id, .defaultOn, .keyEnv[0]]')" '["acme",false,"ACME_TOKEN"]'

# --- scripts/clean-worktrees.sh: lists first, keeps dirty, unpushed, busy and young worktrees ---
cw="$tmp/cw"; mkdir -p "$cw"
git init -q --bare "$cw/origin.git"
git init -q -b main "$cw/repo" && cd "$cw/repo" || exit 1
git config user.email t@example.invalid; git config user.name t
echo a > a; git add a; git commit -q -m one; git remote add origin "$cw/origin.git"; git push -q origin main 2>/dev/null
for n in old dirty unpushed; do git worktree add -q -b "wt-$n" ".claude/worktrees/$n" main; done
echo x > .claude/worktrees/dirty/new.txt
( cd .claude/worktrees/unpushed && echo b > b && git add b && git commit -q -m two )
for n in old dirty unpushed; do
  touch -t 202001010000 ".git/worktrees/$n/HEAD" ".git/worktrees/$n/logs/HEAD" ".claude/worktrees/$n" 2>/dev/null
done
cd "$OLDPWD" || exit 1
cwl() { ( cd "$cw/repo" && bash "$OLDPWD/scripts/clean-worktrees.sh" "$@" 2>&1 ); }
cwl_out="$(cwl)"
expect "clean-worktrees: a clean old worktree is listed as stale" "$(echo "$cwl_out" | grep -c '^stale  old$')" 1
expect "clean-worktrees: uncommitted work is kept" "$(echo "$cwl_out" | grep -c '^kept   dirty: uncommitted')" 1
expect "clean-worktrees: an unpushed commit is kept" "$(echo "$cwl_out" | grep -c '^kept   unpushed: 1 commit')" 1
expect "clean-worktrees: listing removes nothing" "$(ls "$cw/repo/.claude/worktrees" | tr '\n' ' ')" "dirty old unpushed "
expect "clean-worktrees: --hours 100000 keeps even the old one" "$(cwl --hours 100000 | grep -c '^stale')" 0
cwl --remove >/dev/null
expect "clean-worktrees: --remove takes only the stale one" "$(ls "$cw/repo/.claude/worktrees" | tr '\n' ' ')" "dirty unpushed "
expect "clean-worktrees: its merged branch goes with it" "$(git -C "$cw/repo" branch --list wt-old | wc -l | tr -d ' ')" 0

# --- scripts/ci-step-times.py: the slowest steps of a run, from the run's job list ---
st="$(python3 -I scripts/ci-step-times.py tests/fixtures/ci/jobs.json)"
expect "ci-step-times: five rows" "$(echo "$st" | grep -c '^| [a-z]')" 5
expect "ci-step-times: the slowest first" "$(echo "$st" | grep '^| [a-z]' | head -1)" "| test | Script tests | 11m 26s | success |"
expect "ci-step-times: a skipped step is left out" "$(echo "$st" | grep -c 'Upload')" 0
expect "ci-step-times: a step still running is left out" "$(echo "$st" | grep -c 'Still running')" 0
expect "ci-step-times: a pipe in a step name does not break the table" "$(echo "$st" | grep -c 'Build / universal')" 1
expect "ci-step-times: --top 2" "$(python3 -I scripts/ci-step-times.py tests/fixtures/ci/jobs.json --top 2 | grep -c '^| [a-z]')" 2
expect "ci-step-times: no jobs, no table" "$(echo '{"jobs": []}' > "$tmp/nojobs.json"; python3 -I scripts/ci-step-times.py "$tmp/nojobs.json" | tail -1)" "No finished steps."
expect "ci-step-times: a missing file is exit 2" "$(python3 -I scripts/ci-step-times.py "$tmp/none.json" 2>/dev/null; echo $?)" 2
expect "ci.yml: step-times runs on the weekly run only" "$(sed -n '/^  step-times:/,/^  [a-z]/p' .github/workflows/ci.yml | grep -c "if: always() && github.event_name == 'schedule'")" 1
# --- scripts/ci-mac-needed.sh: a docs-only pull request skips the macOS jobs, anything else runs them ---
mac() { printf '%b' "$1" | bash scripts/ci-mac-needed.sh; }
expect "ci-mac-needed: docs and Markdown only skip macOS" "$(mac 'docs/CLI.md\ndocs/providers/vercel.md\nREADME.md\n')" false
expect "ci-mac-needed: the website and doc images skip macOS" "$(mac 'site/index.html\nsite/css/a.css\ndocs/images/app.png\n')" false
expect "ci-mac-needed: the CLI needs macOS" "$(mac 'docs/CLI.md\ndeploys\n')" true
expect "ci-mac-needed: the app needs macOS" "$(mac 'app/Sources/A.swift\n')" true
expect "ci-mac-needed: site/install.sh needs macOS" "$(mac 'site/install.sh\n')" true
expect "ci-mac-needed: an example workflow under docs/ needs macOS" "$(mac 'docs/deploy-on-label.yml\n')" true
expect "ci-mac-needed: the JSON schema under docs/ needs macOS" "$(mac 'docs/deploy-center.schema.json\n')" true
expect "ci-mac-needed: a top-level file that is not Markdown needs macOS" "$(mac 'VERSION\n')" true
expect "ci-mac-needed: an empty list runs everything" "$(mac '')" true
expect "ci-mac-needed: Markdown in a code folder needs macOS" "$(mac 'integrations/mcp/README.md\n')" true
ci="$(cat .github/workflows/ci.yml)"
expect "ci.yml: the macOS jobs depend on the path check" "$(echo "$ci" | grep -c "if: needs.changes.outputs.mac == 'true'")" 2
expect "ci.yml: ci-ok runs always" "$(echo "$ci" | sed -n '/^  ci-ok:/,$p' | grep -c '^    if: always()')" 1
jobs="$(echo "$ci" | sed -n "/^jobs:/,\$p" | sed -n 's/^  \([a-z-]*\):$/\1/p' | grep -v -x -e ci-ok -e flaky -e coverage -e external-links -e step-times | sort)"
needed="$(echo "$ci" | sed -n '/^  ci-ok:/,$p' | sed -n 's/^    needs: \[\(.*\)\]/\1/p' | tr -d ' ' | tr ',' '\n' | sort)"
expect "ci.yml: ci-ok waits for every job (not the weekly-only ones)" "$needed" "$jobs"

# --- scripts/check-public.sh: commits, tags, history, another clone, and the pre-push hook ---
# Made-up identities; the "personal" address is put together so this file holds none.
bad_mail="someone@mail-provider.$(printf 'net')"
pub="$tmp/pub"; mkdir -p "$pub/scripts" "$pub/.githooks"
cp scripts/check-public.sh scripts/image-meta.py scripts/install-hooks.sh "$pub/scripts/"; cp .githooks/pre-push "$pub/.githooks/"
printf 'zebraword\n' > "$tmp/words"
unset MAIL   # a login shell sets it to the mailbox path; here it names a made-up commit address
pg() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 git -C "$pub" -c user.name=t -c commit.gpgsign=false -c tag.gpgsign=false \
  -c user.email="${MAIL:-1+t@users.noreply.github.com}" "$@"; }
cp_run() { (cd "$pub" && DEPLOYS_PRIVATE_WORDS="$tmp/words" scripts/check-public.sh "$@" 2>&1); }
rc() { cp_run "$@" >/dev/null; echo $?; }
pg init -q; pg add -A; pg commit -qm init
first="$(pg rev-parse HEAD)"
expect "check-public: no-reply commits pass" "$(rc --commits HEAD)" 0
expect "check-public: a clean history passes" "$(rc --history)" 0
echo a > "$pub/a"; pg add a; MAIL="$bad_mail" pg commit -qm a
expect "check-public: a personal commit address fails" "$(rc --commits "$first..HEAD")" 1
expect "check-public: the address is not printed" "$(cp_run --commits "$first..HEAD" | grep -c "$bad_mail")" 0
expect "check-public: a fork's address can be left alone" "$(DEPLOYS_SKIP_IDENTITY=1 rc --commits "$first..HEAD")" 0
pg reset -q --hard "$first"
echo "the zebraword" > "$pub/a"; pg add a; pg commit -qm add; pg rm -q a; pg commit -qm remove
expect "check-public: the files are clean again" "$(rc)" 0
expect "check-public: a private word added and removed is found in the commits" "$(rc --commits "$first..HEAD")" 1
expect "check-public: and in the history" "$(rc --history)" 1
pg reset -q --hard "$first"; pg reflog expire --expire=now --all
MAIL="$bad_mail" pg tag -a v1 -m one
expect "check-public: a tag with a personal address fails" "$(rc --tag v1)" 1
pg tag -d v1 >/dev/null
echo x > "$pub/NOTES-PRIVAT.md"; pg add NOTES-PRIVAT.md
expect "check-public: a tracked *PRIVAT* file fails" "$(rc)" 1
pg rm -qf NOTES-PRIVAT.md
# A PNG whose text chunk names a private word, and one without (the chunk checksums are not read).
png() { printf '\211PNG\r\n\032\n\000\000\000\024tEXtComment\000%s\000\000\000\000' "$1" > "$pub/shot.png"; pg add shot.png; }
png 'a zebraword!'; expect "check-public: a private word in an image's metadata fails" "$(rc)" 1
png 'nothing here'; expect "check-public: a clean image passes" "$(rc)" 0
pg rm -qf shot.png
mkdir -p "$pub/tests"; echo "ghp_$(printf 'q%.0s' {1..36})" > "$pub/tests/k"; pg add tests/k
expect "check-public: a real-looking token in a test file fails" "$(rc)" 1
echo "ghp_FAKE$(printf 'q%.0s' {1..36})" > "$pub/tests/k"; pg add tests/k
expect "check-public: a made-up one passes" "$(rc)" 0
pg rm -qf tests/k
other="$tmp/tap"; mkdir "$other"; git -C "$other" init -q; echo "the zebraword" > "$other/f"; git -C "$other" add f
expect "check-public: --dir checks another clone" "$(rc --dir "$other")" 1

# One line at a time on stdin: the exit code.
cps() { printf '%s\n' "$1" | (cd "$pub" && DEPLOYS_PRIVATE_WORDS=/dev/null scripts/check-public.sh --stdin >/dev/null 2>&1); echo $?; }
expect "check-public: a home folder at the end of a path fails" "$(cps "cd /ho""me/someone")" 1
expect "check-public: a home folder before a colon fails" "$(cps "-v /ho""me/someone:/data")" 1
expect "check-public: the node image's home passes" "$(cps 'WORKDIR /home/node')" 0
expect "check-public: a placeholder that climbs out fails" "$(cps "ls /Us""ers/me/../someone/x")" 1
expect "check-public: an allowed address does not hide a real one" "$(cps "demo@example.com and $bad_mail")" 1
expect "check-public: allowed addresses alone pass" "$(cps 'demo@example.com, 1+t@users.noreply.github.com, git@github.com:a/b')" 0
expect "check-public: a look-alike of example.com fails" "$(cps "x@examples.$(printf 'net')")" 1
pg reset -q --hard "$first"
printf 'the zebraword\nline two\n' > "$pub/ctx"; pg add ctx; pg commit -qm ctx -q
base="$(pg rev-parse HEAD)"; printf 'the zebraword\nline three\n' > "$pub/ctx"; pg add ctx; pg commit -qm edit
expect "check-public: --commits does not count context lines as added" "$(rc --commits "$base..HEAD")" 0
pg reset -q --hard "$first"; pg reflog expire --expire=now --all

# The hook: a push of clean commits goes through, one with a personal address does not.
git init -q --bare "$tmp/remote.git"; pg remote add origin "$tmp/remote.git"
expect "install-hooks: sets core.hooksPath" "$( (cd "$pub" && GIT_CONFIG_GLOBAL=/dev/null scripts/install-hooks.sh >/dev/null); pg config core.hooksPath)" .githooks
hook_push() { DEPLOYS_SKIP_PRECHECK=1 DEPLOYS_PRIVATE_WORDS="$tmp/words" pg push -q origin HEAD:main >/dev/null 2>&1; echo $?; }
expect "pre-push: clean commits are pushed" "$(hook_push)" 0
echo b > "$pub/b"; pg add b; MAIL="$bad_mail" pg commit -qm b
expect "pre-push: a personal address is not pushed" "$([ "$(hook_push)" = 0 ] && echo pushed || echo stopped)" stopped


# --- round 35: checks that passed silently ---
mkdir -p "$tmp/r35/.github/workflows"
printf 'on: push\npermissions: {}\njobs: # all\n  a:\n    runs-on: x\n    steps:\n      - uses: evil/action@main\n' > "$tmp/r35/.github/workflows/b.yaml"
expect "check-workflows: a .yaml file with 'jobs: # comment' is read" "$(python3 -I scripts/check-workflows.py "$tmp/r35" 2>&1 | grep -c 'not pinned\|no timeout-minutes')" 2
printf '#!/bin/bash\nx=$(( 1 << n ))\ndeclare -A m\n' > "$tmp/r35/a.sh"
expect "check-bash32: a shift in \$(( )) is no heredoc" "$(python3 -I scripts/check-bash32.py "$tmp/r35/a.sh" >/dev/null 2>&1; echo $?)" 1
printf '#!/bin/bash\nx=$(( 1 << n ))\ncurl -H "Authorization: Bearer $t" https://x.example.test\n' > "$tmp/r35/b.sh"
expect "check-secrets: a shift in \$(( )) is no heredoc" "$(python3 -I scripts/check-secrets.py "$tmp/r35/b.sh" >/dev/null 2>&1; echo $?)" 1
# record-fixture.py: names, ids, domains and e-mails of a real answer are made up, stably; a key left in it refuses the file.
rf() {  # rf <json> <token>: save through the script's own save(), print the file
  python3 -I - "$1" "$2" "$tmp/rf" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location("rf", "scripts/record-fixture.py"); rf = importlib.util.module_from_spec(spec); spec.loader.exec_module(rf)
body, tok, out = sys.argv[1:4]
os.environ["T"] = tok
class A: host = "api.host.test"; path = "/v1/services?limit=2"; token_env = "T"; keep_host = []; out = out
rf.save(body, 200, A)
print(open(os.path.join(out, "GET_v1_services_limit_2.json")).read())
PY
}
rm -rf "$tmp/rf"
out="$(rf '{"data":[{"id":"3f2b8c1e-1111-2222-3333-444455556666","name":"my-real-shop","url":"https://my-real-shop.example.org/x","owner":"jane@example.org"},{"id":"9a9a9a9a-1111-2222-3333-444455556666","name":"my-real-blog","url":"https://my-real-shop.example.org/y","owner":"jane@example.org"}]}' tok123 2>&1)"
expect "record-fixture: real names are gone" "$(printf '%s' "$out" | grep -c -E "my-real|example.org|jane")" 0
expect "record-fixture: made-up names, the same one for the same value" "$(printf '%s' "$out" | grep -c '"name": "alpha"')/$(printf '%s' "$out" | grep -c '"name": "beta"')" "1/1"
expect "record-fixture: the same domain becomes the same example.com host" "$(printf '%s' "$out" | grep -o 'https://[a-z0-9.]*example.com' | sort -u | wc -l | tr -d ' ')" 1
expect "record-fixture: the status line follows the body" "$(tail -n 1 "$tmp/rf/GET_v1_services_limit_2.json")" 200
expect "record-fixture: HOST is written" "$(cat "$tmp/rf/HOST")" "api.host.test"
rm -rf "$tmp/rf"
out="$(rf '{"meta":{"githubCommitMessage":"Fix the acme checkout","githubCommitRef":"acme-branch","githubOrg":"acme-org","githubRepo":"acme-repo","githubCommitAuthorName":"Acme Person","githubCommitAuthorLogin":"acme-login","description":"The acme shop"}}' tok123 2>&1)"
expect "record-fixture: prefixed name, branch and repo keys and commit texts are made up" "$(printf '%s' "$out" | grep -c -i "acme")/$(printf '%s' "$out" | grep -c '"Example text."')" "0/2"
rm -rf "$tmp/rf"
out="$(rf '{"data":[{"note":"token ghp_abcdefghijklmnopqrstuvwxyz0123"}]}' tok123 2>&1)"
expect "record-fixture: a key left in the answer refuses the file" "$(printf '%s' "$out" | grep -c 'looks like a key')/$(find "$tmp/rf" -mindepth 1 -maxdepth 1 -exec basename {} \; 2>/dev/null | grep -c GET_)" "1/0"
out="$(rf '{"echo":"tok123-value"}' tok123 2>&1)"
expect "record-fixture: the token itself refuses the file" "$(printf '%s' "$out" | grep -c 'looks like a key')" 1

# stamp-host-checked: only a host with a date is stamped; running twice changes nothing more
sh_dir="$tmp/shc"; mkdir -p "$sh_dir/docs" "$sh_dir/site/guides"; cp -R site/guides/netlify-stop-builds "$sh_dir/site/guides/"
jq '.hosts.Netlify.checked="2026-12-01"' docs/host-docs-checklist.json > "$sh_dir/docs/host-docs-checklist.json"
python3 -I scripts/stamp-host-checked.py --root "$sh_dir" >/dev/null
expect "stamp-host-checked: the guide gets its line" "$(grep -c 'Checked against <a href="https://docs.netlify.com"' "$sh_dir/site/guides/netlify-stop-builds/index.html")" 1
expect "stamp-host-checked: a second run changes nothing" "$(python3 -I scripts/stamp-host-checked.py --root "$sh_dir")" "stamp-host-checked: 0 guides changed, 0 problems"
expect "stamp-host-checked: the shipped checklist stamps nothing" "$(jq '[.hosts[].checked | select(. != null)] | length' docs/host-docs-checklist.json)" 0

# check-phone-feed: the Swift model of the phone feed reads only fields the golden file has (a typo would always be nil).
expect "check-phone-feed: the repo passes" "$(python3 -I scripts/check-phone-feed.py >/dev/null 2>&1; echo $?)" 0
sed 's/var swap: Bool?/var swapped: Bool?/' shared/PhoneFeed.swift > "$tmp/pf.swift"
o="$(python3 -I scripts/check-phone-feed.py --model "$tmp/pf.swift" 2>&1)"; rc=$?
expect "check-phone-feed: a renamed field fails" "$rc" 1
expect "check-phone-feed: names it" "$(grep -c 'oncall.swapped' <<<"$o")" 1
sed 's/var found: Int?; var scanned: Int?/var found: Int?; var scanned: Int?; var projects: [String]?/' shared/PhoneFeed.swift > "$tmp/pf.swift"
expect "check-phone-feed: a field read from the feed passes" "$(python3 -I scripts/check-phone-feed.py --model "$tmp/pf.swift" >/dev/null 2>&1; echo $?)" 0
sed 's/static let format = "deploy-center-phone-feed"/static let format = "other"/' shared/PhoneFeed.swift > "$tmp/pf.swift"
expect "check-phone-feed: another format fails" "$(python3 -I scripts/check-phone-feed.py --model "$tmp/pf.swift" >/dev/null 2>&1; echo $?)" 1
expect "check-phone-feed: --unread lists what the model lags behind" "$(python3 -I scripts/check-phone-feed.py --unread | grep -c '^unread: ')" "$(python3 -I scripts/check-phone-feed.py | sed -n 's/.*problems, \([0-9]*\) fields.*/\1/p')"

echo
if [ "$fails" -gt 0 ]; then echo "$fails failed"; exit 1; fi
echo "All check-script tests passed."
