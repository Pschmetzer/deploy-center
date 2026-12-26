#!/bin/bash
# <provider>_rollback_lookup: the deploy named for `rollback --dry-run`, read from the host. The calls are stand-ins.
. "$(dirname "$0")/lib.sh"
run() {  # run <provider> <stand-ins> <deploy>: its lookup with `deploys` sourced
  DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; eval "$1"; out="$("${2}_rollback_lookup" "$4" "$3" 2>/dev/null)" || out=""
    [ -z "$out" ] || jq -c "[.sha, .createdAt]" <<<"$out"' _ "$2" "$1" "$3" "${PID:-app}"
}
t=2023-11-14T22:13:20Z e=1700000000
S='render_id_of() { echo srv-1; }; render_call() { case "$2" in */deploys/dep-1) echo "{\"id\":\"dep-1\",\"commit\":{\"id\":\"abc\"},\"createdAt\":\"'$t'\"}" ;; *) return 1 ;; esac; }'
expect "render" "$(run render "$S" dep-1)" "[\"abc\",$e]"
expect "render: unknown" "$(run render "$S" dep-2)" ""
S='netlify_id_of() { echo site-1; }; netlify_call() { case "$2" in /deploys/d1) echo "{\"id\":\"d1\",\"site_id\":\"site-1\",\"commit_ref\":\"abc\",\"created_at\":\"'$t'\"}" ;; /deploys/d9) echo "{\"id\":\"d9\",\"site_id\":\"site-9\"}" ;; *) return 1 ;; esac; }'
expect "netlify" "$(run netlify "$S" d1)" "[\"abc\",$e]"
expect "netlify: a deploy of another site" "$(run netlify "$S" d9)" ""
S='vercel_call() { case "$1" in */dpl_1) echo "{\"id\":\"dpl_1\",\"name\":\"app\",\"createdAt\":1700000000000,\"meta\":{\"githubCommitSha\":\"abc\"}}" ;; */dpl_9) echo "{\"id\":\"dpl_9\",\"name\":\"else\"}" ;; *) return 1 ;; esac; }'
expect "vercel" "$(run vercel "$S" dpl_1)" "[\"abc\",$e]"
expect "vercel: a deployment of another project" "$(run vercel "$S" dpl_9)" ""
expect "vercel: unknown" "$(run vercel "$S" dpl_2)" ""
S='cf_proj() { echo /p; }; cf_call() { case "$2" in */a1) echo "{\"id\":\"a1\",\"environment\":\"production\",\"latest_stage\":{\"name\":\"deploy\",\"status\":\"success\"},\"deployment_trigger\":{\"metadata\":{\"commit_hash\":\"abc\"}},\"created_on\":\"'$t'\"}" ;; */a2) echo "{\"id\":\"a2\",\"environment\":\"preview\"}" ;; *) return 1 ;; esac; }'
expect "cloudflare" "$(run cloudflare "$S" a1)" "[\"abc\",$e]"
expect "cloudflare: a preview is no target" "$(run cloudflare "$S" a2)" ""
S='heroku_call() { case "$2" in /apps/app/releases/5) echo "{\"id\":\"r5\",\"description\":\"Deploy abc1234\",\"created_at\":\"'$t'\"}" ;; *) return 1 ;; esac; }'
expect "heroku, by version" "$(run heroku "$S" v5)" "[\"abc1234\",$e]"
S='railway_deploys() { echo "[{\"id\":\"x1\",\"createdAt\":\"'$t'\",\"meta\":{\"commitHash\":\"abc\"}}]"; }'
expect "railway" "$(run railway "$S" x1)" "[\"abc\",$e]"
expect "railway: unknown" "$(run railway "$S" x2)" ""
S='ghpages_site() { echo "{\"repo\":\"o/r\"}"; }; ghpages_call() { case "$2" in */runs/7) echo "{\"id\":7,\"head_sha\":\"abc\",\"created_at\":\"'$t'\"}" ;; *) return 1 ;; esac; }'
expect "ghpages" "$(run ghpages "$S" 7)" "[\"abc\",$e]"
S='firebase_call() { echo "{\"versions\":[{\"name\":\"sites/app/versions/v1\",\"status\":\"FINALIZED\",\"createTime\":\"'$t'\"},{\"name\":\"sites/app/versions/v2\",\"status\":\"DELETED\"}]}"; }'
expect "firebase" "$(run firebase "$S" v1)" "[null,$e]"
expect "firebase: a deleted version" "$(run firebase "$S" v2)" ""
S='cloudrun_revisions() { echo "[{\"name\":\"x/revisions/app-1\",\"createTime\":\"'$t'\",\"conditions\":[{\"type\":\"Ready\",\"state\":\"CONDITION_SUCCEEDED\"}]}]"; }'
expect "cloudrun" "$(run cloudrun "$S" app-1)" "[null,$e]"
expect "cloudrun: unknown" "$(run cloudrun "$S" app-2)" ""
S='argocd_app() { echo "{\"status\":{\"history\":[{\"id\":3,\"revision\":\"abc\",\"deployedAt\":\"'$t'\"}]}}"; }'
expect "argocd" "$(run argocd "$S" 3)" "[\"abc\",$e]"
expect "argocd: unknown" "$(run argocd "$S" 4)" ""
S='coolify_id_of() { echo id1; }; coolify_deployments() { echo "{\"deployments\":[{\"deployment_uuid\":\"u\",\"status\":\"finished\",\"commit\":\"abc1234def\",\"created_at\":\"'$t'\"}]}"; }'
expect "coolify, by commit" "$(run coolify "$S" abc1234)" "[\"abc1234def\",$e]"
expect "coolify: an unknown commit" "$(run coolify "$S" fff1234)" ""
S='digitalocean_id_fast() { echo id1; }; digitalocean_call() { case "$2" in */deployments/d1) echo "{\"deployment\":{\"id\":\"d1\",\"created_at\":\"'$t'\",\"services\":[{\"source_commit_hash\":\"abc\"}]}}" ;; *) return 1 ;; esac; }'
expect "digitalocean" "$(run digitalocean "$S" d1)" "[\"abc\",$e]"
expect "digitalocean: unknown" "$(run digitalocean "$S" d2)" ""
S='amp_resolve() { AMP_APP=a AMP_BRANCH=main; }; amp_jobs() { echo "[{\"jobId\":\"4\",\"commitId\":\"abc1234def\",\"startTime\":1700000000}]"; }; amp_aws() { return 1; }'
expect "amplify, by job" "$(run amplify "$S" 4)" "[\"abc1234def\",$e]"
expect "amplify, by commit" "$(run amplify "$S" abc1234)" "[\"abc1234def\",$e]"
expect "amplify: an unknown job" "$(run amplify "$S" 99)" ""
exit "$fails"
