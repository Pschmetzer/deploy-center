#!/bin/bash
# triggers: a .gitlab-ci.yml that deploys is reported; what cannot be read is "not checkable". Stand-ins only.
. "$(dirname "$0")/lib.sh"
set +e
strict() { DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set -euo pipefail; '"$1" _ "${@:2}"; }
out="$(mktemp -d)"; trap 'rm -rf "$out"' EXIT
# gitlab_api stand-in: $FILE is the CI file's answer (empty: HTTP 404), $META the project's (empty: HTTP 404).
run() {
  FILE="$1" META="$2" strict 'gitlab_api() { case "$2" in *raw*) a="$FILE" ;; *) a="$META" ;; esac
      [ -n "$a" ] || { echo "gitlab: HTTP 404: no" >&2; return 1; }; printf "%s" "$a"; }
    rm -f "$1"/*.jsonl; gitlab_ci_hits gitlab.com/me/web "$1"; cat "$1"/*.jsonl | jq -sc "map([.kind, .detail])"' "$out"
}
expect "gitlab: a deploying job is reported" "$(run $'deploy:\n  script: vercel deploy --prod' '')" '[["workflow",".gitlab-ci.yml"]]'
expect "gitlab: a commented command is not" "$(run $'# vercel deploy --prod\ntest:\n  script: npm test' '')" '[]'
expect "gitlab: no CI file in a readable project" "$(run '' '{"id":1}')" '[]'
expect "gitlab: an unreadable project is not checkable" "$(run '' '')" '[["unchecked","not checkable: .gitlab-ci.yml could not be read"]]'
expect "gitlab: a CI file elsewhere is not checkable" "$(run '' '{"ci_config_path":"ci/a.yml"}')" '[["unchecked","not checkable: the CI file is elsewhere (ci/a.yml)"]]'
[ "$fails" -eq 0 ] && echo "All triggers GitLab tests passed." || { echo "$fails failed"; exit 1; }
