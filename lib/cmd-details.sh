# shellcheck shell=bash
# lib/cmd-details.sh — `deploys details <owner/repo>`: everything about one repo the window shows on demand.
# Sourced by deploys only for this command; it gets the arguments of the command line.

cmd_details() {
    # Everything about one repo the window shows on demand: the commits between what is live and
    # the branch (with their PRs), the files they touch and which of them are risky to ship
    # unread, the CI result of the branch head, and the pull requests still open.
    repo="${2:?owner/repo}"; base="${3:-}"; ref="${4:-}"
    safe_repo "$repo"; [ -z "$base" ] || [ "$base" = null ] || safe_ref "$base"
    # Without a branch: the repo's default branch, never a silent "main" (many repos use another).
    if [ -z "$ref" ] || [ "$ref" = null ]; then
      ref="$(default_branch_of "$repo")"
      [ -n "$ref" ] || die "The default branch of $repo could not be read. Give the branch: deploys details $repo ${base:-<live sha>} <branch>"
    fi
    safe_ref "$ref"
    case "$(githost_of "$repo")" in gitlab) gitlab_details "$repo" "$base" "$ref"; exit 0 ;; bitbucket) bitbucket_details "$repo" "$base" "$ref"; exit 0 ;; esac
    # The comparison goes through a file, not an argument: with its patches it can be megabytes,
    # more than one argument may hold ("Argument list too long"). The patches are not needed.
    dt="$(mktemp -d)"; echo null > "$dt/cmp"; cmperr=""; openerr=""
    trap_fn exit_rmrf "$dt"
    if [ -n "$base" ] && [ "$base" != "null" ]; then
      # Before the patches go: what looks like a secret in an added line (file, line, kind; never
      # the value), and how much each lockfile changed.
      { gh api --cache 5m "repos/$repo/compare/$base...$(ref_enc "$ref")" 2>"$dt/cmp.err" \
        | jq "$RISK_DEF$SECRETS_JQ"' | .risk = risk | del(.files[]?.patch)' > "$dt/cmp.t" 2>/dev/null \
        && [ -s "$dt/cmp.t" ] && mv "$dt/cmp.t" "$dt/cmp"; } \
        || cmperr="$(grep -v '^[[:space:]]*$' "$dt/cmp.err" | tail -n 1 | cut -c1-200 || true)"
      [ "$(head -c 4 "$dt/cmp")" != null ] || [ -n "$cmperr" ] || cmperr="GitHub could not compare $base with $ref"
    fi
    # Every page (--paginate prints one object each): a failure past the first 100 counts too.
    # Failed as CI_RULE says (ci, deploy-changed --when-green): finished and not success/neutral/skipped.
    checks="$(gh api --cache 2m --paginate "repos/$repo/commits/$(ref_enc "$ref")/check-runs?per_page=100" 2>/dev/null \
      | jq -s 'if length == 0 then null else [.[] | (.check_runs // [])[]] as $r
               | {total:(.[0].total_count // ($r | length)),
                  failed:([$r[] | select(.status == "completed" and (((.conclusion // "") | IN("success", "neutral", "skipped")) | not))] | length),
                  running:([$r[] | select(.status!="completed")] | length)} end' 2>/dev/null || true)"
    # A failing gh (pipefail) after jq already printed must not leave two values: one JSON value or null.
    { [ -n "$checks" ] && jq -e 'type == "object" or . == null' >/dev/null 2>&1 <<<"$checks"; } || checks=null
    open="$(gh pr list -R "$repo" --state open --limit 50 --json number,title,author,isDraft,updatedAt,url,statusCheckRollup,reviewDecision 2>"$dt/open.err" \
      | jq '[.[] | {number, title, author:.author.login, bot:(.author.is_bot // (.author.login | test("\\[bot\\]|dependabot|renovate"))),
                    draft:.isDraft, updatedAt, url, approved:(.reviewDecision == "APPROVED"),
                    ci:(.statusCheckRollup // [] | map(.conclusion // .state // "") | map(ascii_upcase)
                        | if length == 0 then "none" elif any(. == "FAILURE" or . == "ERROR" or . == "TIMED_OUT") then "failed"
                          elif any(. == "" or . == "PENDING" or . == "IN_PROGRESS" or . == "QUEUED") then "running" else "passed" end)}]' 2>/dev/null)" || { open='[]'; openerr="$(grep -v '^[[:space:]]*$' "$dt/open.err" | tail -n 1 | cut -c1-200 || true)"; openerr="${openerr:-the open pull requests could not be read}"; }
    [ -n "$open" ] || open='[]'
    echo "$open" > "$dt/open"
    jq -n --slurpfile c "$dt/cmp" --argjson checks "$checks" --slurpfile open "$dt/open" --arg repo "$repo" --arg cmperr "$cmperr" --arg openerr "$openerr" "$RISK_DEF"'
      ($c[0] // {}) as $c | $open[0] as $open |
      {commits:[($c.commits // [])[] | {sha:.sha[0:7], full:.sha, url:.html_url,
                 msg:(.commit.message | split("\n")[0]), author:(.author.login // .commit.author.name),
                 bot:((.author.type // "") == "Bot"),
                 verified:.commit.verification.verified, verification:(.commit.verification.reason // null),
                 coAuthors:[.commit.message | scan("(?im)^co-authored-by:[ \\t]*([^<\\n]*?)[ \\t]*<([^>\\n]*)>") | {name:.[0], email:.[1]}],
                 at:(.commit.committer.date | fromdateiso8601),
                 pr:((.commit.message | (capture("\\(#(?<n>[0-9]+)\\)") // capture("Merge pull request #(?<n>[0-9]+)")) | .n | tonumber) // null)}] | reverse,
       files:(($c.files // []) | length), additions:(($c.files // []) | map(.additions) | add // 0),
       deletions:(($c.files // []) | map(.deletions) | add // 0),
       # Files that change how the thing runs, not only what it shows: worth a look before going live.
       risky:($c | risky_files), risk:($c.risk // null),   # the risk with the patches read (destructive SQL, a workflow that deploys)
       # More than GitHub lists (300 files): the risk and the secret scan cover only what it lists.
       scanPartial:((($c.files // []) | length) >= 300 or ($c.secretsPartial // false)),
       # FEA-032: lines that look like a secret, added in this diff: {file, line, kind}. No values.
       secrets:($c.secrets // []),
       # FEA-029: each lockfile the diff touches, with its added and removed lines.
       lockfiles:[($c.files // [])[] | select(.filename | test("(^|/)(package-lock\\.json|npm-shrinkwrap\\.json|pnpm-lock\\.yaml|yarn\\.lock|bun\\.lockb?|Pipfile\\.lock|poetry\\.lock|uv\\.lock|Gemfile\\.lock|Cargo\\.lock|go\\.sum|composer\\.lock)$"))
                  | {file:.filename, additions:(.additions // 0), deletions:(.deletions // 0)}],
       # FEA-039: commits whose signature GitHub could not verify (unsigned counts too).
       unverified:([($c.commits // [])[] | select((.commit.verification.verified // false) | not)] | length),
       onlyDocs:($c | only_docs), onlyBots:(($c.commits // []) | length > 0 and all((.author.type // "") == "Bot" or ((.author.login // "") | test("\\[bot\\]")))),
       compareUrl:($c.html_url // null), issues:([($c.commits // [])[] | .commit.message | scan("\\b[A-Z][A-Z0-9]{1,9}-[0-9]{1,6}\\b") | select(test("^(UTF|SHA|ISO|RFC|CVE|GHSA|HTTP|TLS|AES|RSA|MD|ES|PEP|CWE|OWASP)-") | not)] | unique | .[0:30]),
       checks:$checks, open:$open}
       # An empty list below is "not read" when one of these is set, never "nothing".
       + {compareError:(if $cmperr == "" then null else $cmperr end), openError:(if $openerr == "" then null else $openerr end)}'
    rm -rf "$dt"
}
