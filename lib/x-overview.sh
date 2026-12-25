# shellcheck shell=bash
# lib/x-overview.sh — `deploys overview`: per repo what the checks found and what was changed because of it.
#
#   deploys overview [--no-prs | --local | --cached] [--repo <owner/name>] [--json]
#   deploys overview refresh    saves a new look in two steps: what is on this Mac, then the pull requests; one at a time
#     --no-prs: without GitHub; --local: without GitHub, pull requests as of the last full look; --cached: that last look as it was
#
# Joins what is already saved, and runs no scan: Codex (codex/*.json, per repo the findings still open since its last full
# scan, codex_open_findings in lib/x-codexfixall.sh), OSV-Scanner, gitleaks and Semgrep (the newest finished check in
# scan.json), the nightly check (scan/nightly-state.json) and, from GitHub with gh, the fix pull requests
# (branches claude/scan-*, claude/autofix-* and claude/codexfix-*). --no-prs: without GitHub. Changes nothing but the
# note which fix-all PRs are merged (codex-fixall.json).
# --json, version 2 (only new keys): schemaVersion, stage (local, full), prsAt, prsError, and per repo urgency, urgencyReasons,
# neverChecked, stale, tools {codex, osv, semgrep, gitleaks}, fixes {open, merged, closed}, checkedAt, nightlyAt. Counts
# only: the findings themselves come from `deploys findings <owner/name>` (lib/x-findings.sh). A full look also goes into
# history/overview/<day>.jsonl when something changed; days older than 31 are packed, never deleted.
# --json: {at, repos:[{repo, name, path, codex, check, nightly, leaks, prs, merged, push, private}]}; codex.findings are open, codex.pending wait for the
# merge of their fix PR; push is false when this account may not push there (no fix PR is possible), null when unknown; repo is null when a checkout has no GitHub origin,
# prs is null when they were not asked for or could not be read.
# x-command: overview | What the checks found in each repo and which fix pull requests followed (reads only) | deploys overview [--no-prs] [--local] [--cached] [--repo <owner/name>] [--json] | refresh

overview_github() {  # overview_github <checkout>: owner/name of its GitHub origin, or nothing
  local u; u="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 0
  case "$u" in *github.com[:/]*) ;; *) return 0 ;; esac
  u="${u##*github.com}"; u="${u#[:/]}"; u="${u%/}"; printf '%s\n' "${u%.git}"
}

# overview_ask <file with one owner/name per line> <out file>: lines {<owner/name>: {prs, merged, push, private}}: the fix
# pull requests (GitHub finds the branches by the start of their name), how many were merged in all, whether this account
# may push, and whether the repo is private. One request for eight repos. A repo GitHub does not answer for has no line.
# All pull requests ever seen stay in cache/fix-prs.json ({<repo>: {at, prs: {<number>: PR}}}); GitHub is asked only for
# those updated since, page by page.
overview_ask() {
  local b n=0 at idx; : > "$2"; at="$(jq -nr 'now | todate')"
  idx="$({ [ -s "$(fi_pr_index)" ] && jq -c objects "$(fi_pr_index)" 2>/dev/null; } || true)"; printf '%s\n' "${idx:-"{}"}" > "$2.index"
  while IFS= read -r b; do
    n=$((n + 1)); overview_ask_batch "$b" > "$2.b$n" &
  done < <(jq -R . "$1" | jq -s -c --slurpfile x "$2.index" '[.[] | select(test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"))
      | {repo: ., since: ($x[0][ascii_downcase].at // null | if . == null then null else (fromdateiso8601 - 600 | todate) end)}] as $all | range(0; $all | length; 8) as $o | $all[$o:$o + 8]')
  wait
  while [ "$n" -gt 0 ]; do cat "$2.b$n" >> "$2.new"; rm -f "$2.b$n"; n=$((n - 1)); done
  if [ -s "$2.new" ]; then
    jq -s -c --slurpfile x "$2.index" --arg at "$at" 'reduce .[] as $l ($x[0]; ($l | to_entries[0]) as $e | ($e.key | ascii_downcase) as $k
      | .[$k] = {at: $at, prs: ((.[$k].prs // {}) + ($e.value.prs | map({key: (.number | tostring), value: .}) | from_entries))})' "$2.new" > "$2.index2" \
      && jq -c --slurpfile x "$2.index2" 'to_entries[0] as $e | {($e.key): ($e.value + {prs: ([$x[0][$e.key | ascii_downcase].prs[]] | sort_by(.createdAt) | reverse)})}' "$2.new" > "$2" \
      && atomic_write "$(fi_pr_index)" < "$2.index2"
  fi
  rm -f "$2.new" "$2.index" "$2.index2"
}
OV_PR='number title state url headRefName createdAt mergedAt changedFiles additions deletions mergeCommit { oid }'
OV_HEADS='head:claude/scan- head:claude/autofix- head:claude/codexfix-'
# overview_ask_batch <JSON array of {repo, since}>. The answer is filed under the name the checkout uses: a renamed repo
# answers with its new one.
overview_ask_batch() {
  local q; q="$(jq -r --arg f "$OV_PR" --arg h "$OV_HEADS" 'to_entries | map(
      (.value.repo | split("/")) as $n | ("repo:\(.value.repo) is:pr " + $h) as $s | .key as $k
      | "r\($k): repository(owner: \($n[0] | tojson), name: \($n[1] | tojson)) { viewerPermission isPrivate } "
      + "m\($k): search(query: \($s + " is:merged" | tojson), type: ISSUE, first: 1) { issueCount } "
      + "p\($k): search(query: \($s + (if .value.since then " updated:>=" + .value.since else "" end) + " sort:created-desc" | tojson), type: ISSUE, first: 50) { pageInfo { hasNextPage endCursor } nodes { ... on PullRequest { \($f) } } }")
      | "query { " + join(" ") + " }"' <<<"$1")"
  { gh api graphql -f query="$q" 2>/dev/null || true; } | jq -c --argjson names "$1" '.data // empty | . as $d | range(0; $names | length) as $i | $d["r\($i)"] | select(. != null and $d["m\($i)"] != null and $d["p\($i)"] != null)
    | {name: $names[$i].repo, since: $names[$i].since, next: (if $d["p\($i)"].pageInfo.hasNextPage == true then $d["p\($i)"].pageInfo.endCursor else null end),
      push: (.viewerPermission | IN("ADMIN", "MAINTAIN", "WRITE")), private: .isPrivate, merged: $d["m\($i)"].issueCount, nodes: [$d["p\($i)"].nodes[]?]}' 2>/dev/null \
    | while IFS= read -r q; do overview_ask_rest "$q"; done || true
}
# overview_ask_rest <one repo's answer>: with its further pages, as the line overview_ask files. A page that fails drops the
# repo: half a list would be filed as "asked up to now" and the rest never asked for again.
overview_ask_rest() {
  local all next page q; all="$1"; next="$(jq -r '.next // ""' <<<"$1")"
  while [ -n "$next" ]; do
    q="$(jq -r --arg f "$OV_PR" --arg h "$OV_HEADS" --arg c "$next" '"query { p: search(query: \("repo:\(.name) is:pr \($h)" + (if .since then " updated:>=" + .since else "" end) + " sort:created-desc" | tojson), type: ISSUE, first: 50, after: \($c | tojson)) { pageInfo { hasNextPage endCursor } nodes { ... on PullRequest { \($f) } } } }"' <<<"$1")"
    page="$(gh api graphql -f query="$q" 2>/dev/null | jq -c '.data.p | select(. != null)')" || return 0
    [ -n "$page" ] || return 0
    all="$(printf '%s\n%s\n' "$all" "$page" | jq -s -c '.[0].nodes += .[1].nodes | .[0]')"
    q="$(jq -r 'if .pageInfo.hasNextPage == true then .pageInfo.endCursor // "" else "" end' <<<"$page")"
    [ "$q" != "$next" ] || break; next="$q"
  done
  jq -c '{(.name): {push, private, merged, prs: [.nodes[] | select(.headRefName // "" | test("^claude/(scan|autofix|codexfix)-")) | . + {mergeCommit: .mergeCommit.oid}]}}' <<<"$all"
}

# overview_v2 <file of the rows> <file of the findings per repo> [<PRs read at>] [<error>] [<stage>]: the version 2 keys. A finding that is decided or
# in an open pull request is not open. Urgency:
#   critical  a secret in today's code (a test or example only counts as medium), a new secret of the last nightly check, a package with CVSS 9 or more
#   high      a high finding of the last 7 days that was not there at the first look, a package with CVSS 7 or more
#   medium    any other open high or package finding of medium weight, a secret only in the history
#   low       something smaller is open          none      nothing is open
OV_JQ='def tool($all): ($all | map(select(.status == "open"))) as $o | {total: ($all | map(select(.status != "fixed")) | length), open: ($o | length), fixing: ($all | map(select(.status == "fixing")) | length),
      ignored: ($all | map(select(.status | IN("ignored", "falsePositive", "accepted"))) | length), new: ($o | map(select(.new)) | length),
      bySeverity: {high: ($o | map(select(.severity == "high")) | length), medium: ($o | map(select(.severity == "medium")) | length), low: ($o | map(select(.severity == "low")) | length)}};
  def old($k): {state: (.check.tools[$k] // (if .check then "missing" else "neverChecked" end)), checkedAt: (.check.at // null | iso), error: null, total: (.check[$k] // 0), open: (.check[$k] // 0), fixing: 0, ignored: 0, new: 0, bySeverity: null};
  def v2($now): . as $r | (.found.items // []) as $i | (.cx.items // []) as $c
    | ([$i[], ($c[] | if .confirmed == false then .severity = "low" else . end)] | map(select(.status == "open"))) as $o
    | ([$o[] | select(.tool == "gitleaks" and .inHead == true and (.example | not))] | length) as $head | ([$o[] | select(.tool == "osv" and (.cvss // 0) >= 9)] | length) as $c9
    | ([$o[] | select(.tool == "osv" and (.cvss // 0) >= 7 and .cvss < 9)] | length) as $c7 | ([$o[] | select(.tool != "gitleaks" and .tool != "osv" and .new and .severity == "high")] | length) as $newhigh
    | ([$o[] | select(.tool == "gitleaks" and (.inHead != true or .example))] | length) as $hist | ([$o[] | select(.tool != "gitleaks" and .tool != "osv" and .severity == "high" and (.new | not))] | length) as $high
    | (.nightly.newLeaks // 0) as $nl | ($o | map(select(.tool == "osv" and .severity == "medium")) | length) as $osvm
    | def why($n; $t): if $n > 0 then "\($t): \($n)" else empty end;
      [why($head; "secret in HEAD"), why($nl; "new secret"), why($c9; "package with CVSS 9 or more")] as $crit | [why($newhigh; "new high finding"), why($c7; "package with CVSS 7 or more")] as $hi
    | [why($high; "high finding"), why($hist; "secret in the history or an example"), why($osvm; "vulnerable package")] as $med
    | ([.check.at, .codex.checked, .codex.at] | map(select(. != null) | iso) | max) as $last
    | del(.found, .cx) + {urgency: (if ($crit | length) > 0 then "critical" elif ($hi | length) > 0 then "high" elif ($med | length) > 0 then "medium" elif ($o | length) > 0 then "low" else "none" end),
        urgencyReasons: ($crit + $hi + $med), neverChecked: ($last == null), stale: ($last != null and (($last | fromdateiso8601? // $now) < $now - 1209600)),
        tools: ({codex: ({state: (if .codex.error != null then "error" elif .codex.at == null then "neverChecked" elif any($c[]; .status == "open") then "found" else "clean" end), checkedAt: (.codex.checked // .codex.at // null), error: (.codex.error // null)} + tool($c))}
          + (["osv", "semgrep", "gitleaks"] | map(. as $k | {key: $k, value: (if $r.found == null then ($r | old($k)) else ($i | map(select(.tool == $k))) as $m | ($r.found.tools[$k] // {state: "missing", checkedAt: null, error: null, itemsTotal: 0, truncated: false}) + tool($m)
              + (if $k == "gitleaks" then {hits: ($m | map(select(.status != "fixed") | .count) | add // 0), unique: ($m | map(select(.status != "fixed")) | length), inHead: ($m | map(select(.status == "open" and .inHead == true)) | length)} else {} end) end)}) | from_entries)),
        fixes: (if .prs == null then null else {open: ([.prs[] | select(.state == "OPEN")] | length), merged: (.merged // 0), closed: ([.prs[] | select(.state == "CLOSED")] | length)} end),
        checkedAt: $last, nightlyAt: (.nightly.at // null | iso)};
  def key: (.repo // ("local:" + (.name // "?"))) | ascii_downcase;'
overview_v2() {
  jq -c --slurpfile f "$2" --arg pa "${3:-}" --arg pe "${4:-}" --arg stage "${5:-full}" "$FI_JQ$OV_JQ"'
    ([$f[] | select(.repo) | {key: (.repo | ascii_downcase), value: .}] | from_entries) as $found | ([$f[] | select(.name) | {key: (.path // .name), value: .}] | from_entries) as $cx
    | {schemaVersion: 2, at, stage: $stage, prsAt: (if $pa == "" then null else $pa end), prsError: (if $pe == "" then null else $pe end),
       repos: [.repos[] | . + {found: $found[.repo // "" | ascii_downcase], cx: $cx[.path // .name // ""]} | v2(now)]}' "$1"
}
# overview_history <file with the look> <file of the findings per repo>: a line for today when the urgency, a count or the open findings changed.
overview_history() {
  local d="$CONFIG_DIR/history/overview" line last f
  mkdir -p "$d" "$CONFIG_DIR/locks"; job_lock "$CONFIG_DIR/locks/overview-history" || return 0
  line="$(jq -c --slurpfile f "$2" "$FI_JQ$OV_JQ"'([$f[] | select(.repo) | {key: (.repo | ascii_downcase), value: .items}] | from_entries) as $found | ([$f[] | select(.name) | {key: (.path // .name), value: .items}] | from_entries) as $cx
    | {at, repos: ([.repos[] | . as $r | {key: key, value: {urgency, counts: (.tools | map_values(.open)), open: ([($found[$r.repo // "" | ascii_downcase] // [])[], ($cx[$r.path // $r.name // ""] // [])[] | select(.status == "open") | .fp] | unique)}}] | from_entries)}' "$1")" || line=""
  f="$(find "$d" -name '20*.jsonl*' 2>/dev/null | sort | tail -n 1)"; last=""
  case "$f" in *.gz) last="$(gzip -dc "$f" 2>/dev/null | tail -n 1)" ;; ?*) last="$(tail -n 1 "$f")" ;; esac
  if [ -n "$line" ] && [ "$(jq -cS 'del(.at)' <<<"$line")" != "$(jq -cS 'del(.at)' <<<"${last:-null}" 2>/dev/null)" ]; then printf '%s\n' "$line" >> "$d/$(jq -r '.at[0:10]' <<<"$line").jsonl"; fi
  ov_gzip "$d" 10; job_unlock "$CONFIG_DIR/locks/overview-history"
}

overview_cache() { echo "$CONFIG_DIR/cache/overview.json"; }

x_overview_main() {
  local prs=1 keep=0 only="" save=0 asked="" perr="" stage=full use="deploys overview [--no-prs | --local | --cached] [--repo <owner/name>] [--json] | refresh"
  if [ "${1:-}" = refresh ]; then
    [ "$#" = 1 ] || die_usage "$use"
    # Someone else is at it: their look is as new as ours would be.
    mkdir -p "$CONFIG_DIR/locks"; job_lock "$CONFIG_DIR/locks/overview-refresh" || return 0
    local rc=0; ( json=0 x_overview_main --save --local ) >/dev/null || rc=1
    ( json=0 x_overview_main ) >/dev/null || rc=1
    job_unlock "$CONFIG_DIR/locks/overview-refresh"; return "$rc"
  fi
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --no-prs) prs=0 ;; --local) prs=0; keep=1; stage=local ;; --save) save=1 ;; --json) json=1 ;;
      --cached) [ -s "$(overview_cache)" ] || return 1; cat "$(overview_cache)"; return 0 ;;
      --repo) [ -n "${2:-}" ] || die_usage "$use"; only="$2"; shift ;;
      *) die_usage "$use" ;;
    esac; shift
  done
  [ "$prs" = 0 ] || save=1
  local tmp line path gh behind
  fi_backfill
  tmp="$(mktemp -d "$(tmp_base)/deploys-overview.XXXXXX")" || die "no temporary folder"
  # Fix PRs merged since the last look settle their findings.
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then cfa_sync; fi
  : > "$tmp/codex"; codex_all_findings > "$tmp/all"
  while IFS= read -r line; do
    path="$(jq -r '.path // ""' <<<"$line")"; gh=""
    [ -z "$path" ] || gh="$(overview_github "$path")"
    [ -z "$only" ] || [ "$gh" = "$only" ] || continue
    # Commits that landed since Codex read the repo (as far as the checkout has fetched them).
    behind="$(jq -r '.codex.commit // empty' <<<"$line")"
    [ -z "$behind" ] || behind="$(git -C "$path" rev-list --count "$behind..origin/$(repos_default "$path")" 2>/dev/null)" || behind=""
    jq -c --arg g "$gh" --arg b "$behind" '. + {repo: (if $g == "" then null else $g end)} | .codex.newCommits = (if $b == "" then null else ($b | tonumber) end)' <<<"$line" >> "$tmp/codex"
  done < <(codex_open_findings all < "$tmp/all")
  { fi_codex < "$tmp/all"; fi_checked "$only"; } > "$tmp/found"
  { [ -s "$CONFIG_DIR/scan.json" ] && jq -c '[.checks[]? | select(.status == "done")] | group_by(.repo | ascii_downcase)
      | map(max_by(.at) | {repo, id, at, osv, gitleaks, semgrep, tools})' "$CONFIG_DIR/scan.json" 2>/dev/null; } > "$tmp/checks" || true
  [ -s "$tmp/checks" ] || echo '[]' > "$tmp/checks"
  local ng="${DEPLOYS_SCAN_DIR:-$CONFIG_DIR/scan}/nightly-state.json"
  { [ -s "$ng" ] && jq -c '[(.repos // {}) | to_entries[] | {repo: .key} + (.value | {at, newFindings, newLeaks, note, reviewStatus,
      known: (if (.known | type) == "array" then (.known | length) else .known end)})]' "$ng" 2>/dev/null; } > "$tmp/nightly" || true
  [ -s "$tmp/nightly" ] || echo '[]' > "$tmp/nightly"
  jq -n -c --slurpfile c "$tmp/codex" --slurpfile k "$tmp/checks" --slurpfile ng "$tmp/nightly" --arg o "$only" '
    def key: (.repo // "") | ascii_downcase;
    (reduce $c[] as $x ({}; .[(if $x.repo == null then "path:" + ($x.path // $x.name) else ($x | key) end)] = {repo: $x.repo, name: $x.name, path: $x.path, codex: $x.codex}))
    | reduce $k[0][] as $x (.; .[$x | key] |= ((. // {repo: $x.repo, name: ($x.repo | split("/") | last)}) + {check: ($x | del(.repo))}))
    | reduce $ng[0][] as $x (.; .[$x | key] |= ((. // {repo: $x.repo, name: ($x.repo | split("/") | last)}) + {nightly: ($x | del(.repo))}))
    | [.[] | select($o == "" or .repo == $o) | {repo, name, path, codex: (.codex // null), check: (.check // null), nightly: (.nightly // null)}]' > "$tmp/repos" \
    || { rm -rf "$tmp"; die "the saved results could not be read"; }
  : > "$tmp/prs"
  # The last look first, GitHub's answer over it: a repo GitHub does not answer for (offline, rate limit) keeps its row.
  if { [ "$prs" = 1 ] || [ "$keep" = 1 ]; } && [ -s "$(overview_cache)" ]; then
    jq -c '.repos[]? | select(.repo != null and .prs != null) | {(.repo): {prs, merged, push, private}}' "$(overview_cache)" > "$tmp/prs" 2>/dev/null || : > "$tmp/prs"
  fi
  [ "$prs" = 0 ] || command -v gh >/dev/null 2>&1 || perr="gh is not installed"
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then
    jq -r '.[] | .repo // empty' "$tmp/repos" > "$tmp/names"; overview_ask "$tmp/names" "$tmp/asked"
    if [ -s "$tmp/names" ]; then
      # Said per repo: a repo GitHub did not answer for keeps its last known row.
      local nn miss
      nn="$(wc -l < "$tmp/names" | tr -d ' ')"
      miss="$(jq -Rn --slurpfile a "$tmp/asked" '[inputs] | map(ascii_downcase) as $n | ([$a[] | keys[]] | map(ascii_downcase)) as $got | [$n[] | select(. as $x | $got | index($x) | not)] | length' < "$tmp/names" 2>/dev/null)" || miss="$nn"
      [ -s "$tmp/asked" ] || miss="$nn"
      if [ "${miss:-0}" = 0 ]; then asked=1; else perr="GitHub not read for $miss of $nn repo(s)"; fi
      [ "${miss:-0}" = 0 ] || echo "GitHub not read for $miss of $nn repo(s): their pull requests are as of the last look." >&2
    fi
    cat "$tmp/asked" >> "$tmp/prs"
  fi
  # What the check found as secrets, by verdict: the numbers only, the hits are in `deploys leaks`.
  leaks_all 2>/dev/null | jq -c 'group_by(.repo) | map({key: (.[0].repo | ascii_downcase), value: {open: ([.[] | select(.state == "open")] | length), inHead: ([.[] | select(.state == "open" and .inHead == true)] | length),
    example: ([.[] | select(.state == "open" and .example == true)] | length), replaced: ([.[] | select(.state != "open")] | length)}}) | from_entries' > "$tmp/leaks" 2>/dev/null || echo '{}' > "$tmp/leaks"
  local out was
  jq -c --slurpfile p "$tmp/prs" --slurpfile lk "$tmp/leaks" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    ($p | add // {} | with_entries(.key |= ascii_downcase)) as $low
    | def sev($s): [.codex.findings[]? | select(.severity == $s)] | length;
      {at: $at, repos: (map(. + {prs: null, merged: null, push: null, private: null} + (if .repo == null then {} else ($low[.repo | ascii_downcase] // {}) + {leaks: ($lk[0][.repo | ascii_downcase] // null)} end))
        | sort_by([-(.nightly.newLeaks // 0), -sev("high"), -((.codex.findings // []) | length), (.name | ascii_downcase)]))}' "$tmp/repos" > "$tmp/look"
  # When the pull requests were read: now, or as before.
  was="$(jq -r '.prsAt // ""' "$(overview_cache)" 2>/dev/null)" || was=""
  if [ -n "$asked" ]; then was="$(jq -r .at "$tmp/look")"; elif [ "$prs$keep" = 00 ]; then was=""; fi
  # Asked again: a branch whose pull request was only just read.
  [ "$prs" = 0 ] || { fi_codex < "$tmp/all"; fi_checked "$only"; } > "$tmp/found"
  overview_v2 "$tmp/look" "$tmp/found" "$was" "$perr" "$stage" > "$tmp/v2" || { rm -rf "$tmp"; die "the look could not be put together"; }
  [ "$prs" = 0 ] || [ -n "$only" ] || overview_history "$tmp/v2" "$tmp/found" || true
  out="$(cat "$tmp/v2")"; rm -rf "$tmp"
  if [ "$save" = 1 ]; then
    # The next window opens with this. A single repo goes into its row, the rest stays.
    if [ -z "$only" ]; then printf '%s\n' "$out" | atomic_write "$(overview_cache)" || true
    elif [ -s "$(overview_cache)" ]; then jq -c --slurpfile x <(printf '%s' "$out") '$x[0] as $n | .repos |= map(. as $r | first($n.repos[] | select(.repo == $r.repo)) // $r)' "$(overview_cache)" 2>/dev/null | atomic_write "$(overview_cache)" || true; fi
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '.repos[] | . as $r | [ .repo // (.name + " (no GitHub origin)"),
      "codex \(if .codex.at then "\([.codex.findings[] | select(.severity == "high")] | length) high/\(.codex.findings | length)" else "-" end)",
      "osv \(.check.osv // "-")", "secrets \(.check.gitleaks // "-")", "semgrep \(.check.semgrep // "-")",
      "fix PRs \(if .prs then (.prs | length) else "-" end)", (if .urgency | IN("critical", "high") then "\(.urgency): \(.urgencyReasons | join(", "))" else empty end) ] | join("  ")' <<<"$out"
}
