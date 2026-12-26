#!/bin/bash
# deploys actions-audit (lib/x-actions-audit.sh): risky patterns in workflow files, with a stand-in gh (it prints what
# --jq would) and a stand-in project list (all_json). Never a real account.
. "$(dirname "$0")/lib.sh"
set +e
mkdir -p "$tmp/bin" "$tmp/wf"
cat > "$tmp/wf/greet.yml" <<'Y'
name: Greet
on:
  pull_request_target:
permissions: write-all
jobs:
  greet:
    runs-on: ubuntu-latest
    env:
      TITLE: ${{ github.event.pull_request.title }}
    steps:
      - uses: actions/checkout@v4
        with:
          ref: ${{ github.event.pull_request.head.sha }}
      - uses: some-org/lint-action@v2
      - uses: other/thing@0123456789abcdef0123456789abcdef01234567
      - uses: ./local-action
      - run: echo "${{ github.event.pull_request.title }}"
      - name: multi
        run: |
          echo hi
          echo "${{ github.event.issue.body }}"
          echo "$TITLE"
      - name: after
        with:
          text: ${{ github.event.comment.body }}
Y
cat > "$tmp/wf/ci.yaml" <<'Y'
on: [push]
permissions:
  contents: read
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - run: echo "${{ github.sha }}"
Y
cat > "$tmp/wf/deploy.yml" <<'Y'
on: push
jobs:
  d:
    runs-on: ubuntu-latest
    steps:
      - uses: "vendor/deploy@main"
Y
cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
u=""
for a; do case "$a" in repos/*) u="$a" ;; esac; done
echo "$u" >> "$GH_LOG"
case "$u" in
  repos/acme/shop|repos/acme/api|repos/acme/web) echo "${u#repos/}" ;;
  repos/acme/shop/contents/.github/workflows) printf 'ci.yaml\037s-ci\ngreet.yml\037s-greet\n' ;;
  repos/acme/web/contents/.github/workflows) printf 'deploy.yml\037s-deploy\n' ;;
  repos/acme/api/contents/.github/workflows) echo '{"message":"Not Found"}' >&2; exit 1 ;;
  repos/acme/*/contents/.github/workflows/*) base64 < "$WF/${u##*/}" ;;
  *) echo '{"message":"Not Found"}' >&2; exit 1 ;;
esac
G
chmod +x "$tmp/bin/gh"
export GH_LOG="$tmp/gh.log" WF="$tmp/wf"
run() {
  PATH="$tmp/bin:$PATH" DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e
    all_json() { echo "[{\"platform\":\"vercel\",\"name\":\"shop\",\"repo\":\"acme/shop\"},{\"platform\":\"render\",\"name\":\"api\",\"repo\":\"acme/api\"},
      {\"platform\":\"netlify\",\"name\":\"web\",\"repo\":\"acme/web\"},{\"platform\":\"vercel\",\"name\":\"gone\",\"repo\":\"acme/gone\"}]"; }
    json="$1"; shift; x_actions_audit_main "$@"' _ "$@"
}
j="$(run 1)"; rc=$?
expect "order of repos" "$(jq -c '[.repos[] | [.repo, .problems, .warnings]]' <<<"$j")" '[["acme/shop",4,1],["acme/web",0,2],["acme/api",0,0]]'
expect "greet: the problems" "$(jq -c '.repos[0].workflows[0] | [.file, .problems]' <<<"$j")" '["greet.yml",["permissions: write-all","pull_request_target checks out the pull request code: it runs with the repo secrets","untrusted ${{github.event.issue.body}} in a run: script (pass it through env:)","untrusted ${{github.event.pull_request.title}} in a run: script (pass it through env:)"]]'
expect "greet: only the third-party unpinned action" "$(jq -c '.repos[0].workflows[0].warnings' <<<"$j")" '["some-org/lint-action@v2 is not pinned to a commit"]'
expect "ci: clean" "$(jq -c '.repos[0].workflows[1] | [.file, .problems, .warnings]' <<<"$j")" '["ci.yaml",[],[]]'
expect "deploy: no permissions, quoted action" "$(jq -c '.repos[1].workflows[0].warnings' <<<"$j")" '["no permissions: block: the token gets the repo default (often write)","vendor/deploy@main is not pinned to a commit"]'
expect "no workflows folder" "$(jq -c '.repos[2].workflows' <<<"$j")" '[]'
expect "unreadable" "$(jq -c .unreadable <<<"$j")" '["acme/gone"]'
expect "totals" "$(jq -c '[.problems, .warnings]' <<<"$j")" '[4,3]'
expect "exit 1 on a problem" "$rc" "1"
# The key is repo@content@rules: after an update with new rules, an unchanged file is read again.
expect "the cache keeps findings per content and rules" "$(jq -c 'keys | [map(sub("@[0-9]+$"; "")), all(.[]; test("@[^@]+@[0-9]+$"))]' "$DEPLOYS_CONFIG/actions-audit-cache.json")" '[["acme/shop@s-ci","acme/shop@s-greet","acme/web@s-deploy"],true]'
: > "$GH_LOG"
expect "--exit-zero" "$(run 1 --exit-zero >/dev/null; echo $?)" "0"
expect "an unchanged file is not read again" "$(grep -c 'workflows/' "$GH_LOG")" "0"
o="$(run 0 --exit-zero)"
has "text: repo" "$o" "acme/shop  2 workflows, 4 problems, 1 warning"
has "text: problem" "$o" "PROBLEM  permissions: write-all"
has "text: none" "$o" "acme/api  no workflow"
has "text: unreadable" "$o" "Not readable: acme/gone"
j="$(run 1 --repo acme/web --exit-zero)"
expect "--repo" "$(jq -c '[.repos[].repo]' <<<"$j")" '["acme/web"]'
expect "other repos keep their cache" "$(jq -c 'keys | length' "$DEPLOYS_CONFIG/actions-audit-cache.json")" "3"
run 1 --repo nope >/dev/null 2>&1; expect "a bad --repo" "$?" "2"
run 1 --nope >/dev/null 2>&1; expect "an unknown option" "$?" "2"
exit "$fails"
