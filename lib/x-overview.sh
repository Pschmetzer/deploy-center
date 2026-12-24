# shellcheck shell=bash
# lib/x-overview.sh — `deploys overview`: per repo what the checks found and what was changed because of it.
#
#   deploys overview [--no-prs | --local | --cached] [--repo <owner/name>] [--json]
#     --no-prs: without GitHub; --local: without GitHub, pull requests as of the last full look; --cached: that last look as it was
#
# Joins what is already saved, and runs no scan: Codex (codex/*.json, per repo the findings still open since its last full
# scan, codex_open_findings in lib/x-codexfixall.sh), OSV-Scanner, gitleaks and Semgrep (the newest finished check in
# scan.json), the nightly check (scan/nightly-state.json) and, from GitHub with gh, the fix pull requests
# (branches claude/scan-*, claude/autofix-* and claude/codexfix-*). --no-prs: without GitHub. Changes nothing but the
# note which fix-all PRs are merged (codex-fixall.json).
# --json: {at, repos:[{repo, name, path, codex, check, nightly, leaks, prs, merged, push, private}]}; codex.findings are open, codex.pending wait for the
# merge of their fix PR; push is false when this account may not push there (no fix PR is possible), null when unknown; repo is null when a checkout has no GitHub origin,
# prs is null when they were not asked for or could not be read.
# x-command: overview | What the checks found in each repo and which fix pull requests followed (reads only) | deploys overview [--no-prs] [--local] [--cached] [--repo <owner/name>] [--json]

overview_github() {  # overview_github <checkout>: owner/name of its GitHub origin, or nothing
  local u; u="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 0
  case "$u" in *github.com[:/]*) ;; *) return 0 ;; esac
  u="${u##*github.com}"; u="${u#[:/]}"; u="${u%/}"; printf '%s\n' "${u%.git}"
}

# overview_ask <file with one owner/name per line> <out file>: lines {<owner/name>: {prs, merged, push, private}}: the fix
# pull requests (GitHub finds the branches by the start of their name), how many were merged in all, whether this account
# may push, and whether the repo is private. One request for eight repos. A repo GitHub does not answer for has no line.
overview_ask() {
  local b n=0; : > "$2"
  while IFS= read -r b; do
    n=$((n + 1)); overview_ask_batch "$b" > "$2.b$n" &
  done < <(jq -R . "$1" | jq -s -c '[.[] | select(test("^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"))] as $all | range(0; $all | length; 8) as $o | $all[$o:$o + 8]')
  wait
  while [ "$n" -gt 0 ]; do cat "$2.b$n" >> "$2"; rm -f "$2.b$n"; n=$((n - 1)); done
}
# overview_ask_batch <JSON array of owner/name>. The answer is filed under the name the checkout uses: a renamed repo
# answers with its new one.
overview_ask_batch() {
  local q; q="$(jq -r 'to_entries | map(
      (.value | split("/")) as $n | ("repo:\(.value) is:pr head:claude/scan- head:claude/autofix- head:claude/codexfix-") as $s | .key as $k
      | "r\($k): repository(owner: \($n[0] | tojson), name: \($n[1] | tojson)) { viewerPermission isPrivate } "
      + "m\($k): search(query: \($s + " is:merged" | tojson), type: ISSUE, first: 1) { issueCount } "
      + "p\($k): search(query: \($s + " sort:created-desc" | tojson), type: ISSUE, first: 50) { nodes { ... on PullRequest { number title state url headRefName createdAt mergedAt changedFiles additions deletions mergeCommit { oid } } } }")
      | "query { " + join(" ") + " }"' <<<"$1")"
  { gh api graphql -f query="$q" 2>/dev/null || true; } | jq -c --argjson names "$1" '.data // empty | . as $d | range(0; $names | length) as $i | $d["r\($i)"] | select(. != null and $d["m\($i)"] != null and $d["p\($i)"] != null) | {($names[$i]): {
      push: (.viewerPermission | IN("ADMIN", "MAINTAIN", "WRITE")), private: .isPrivate, merged: $d["m\($i)"].issueCount,
      prs: [$d["p\($i)"].nodes[]? | select(.headRefName // "" | test("^claude/(scan|autofix|codexfix)-")) | . + {mergeCommit: .mergeCommit.oid}] | sort_by(.createdAt) | reverse}}' 2>/dev/null || true
}

overview_cache() { echo "$CONFIG_DIR/cache/overview.json"; }

x_overview_main() {
  local prs=1 keep=0 only="" use="deploys overview [--no-prs | --local | --cached] [--repo <owner/name>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --no-prs) prs=0 ;; --local) prs=0; keep=1 ;; --json) json=1 ;;
      --cached) [ -s "$(overview_cache)" ] || return 1; cat "$(overview_cache)"; return 0 ;;
      --repo) [ -n "${2:-}" ] || die_usage "$use"; only="$2"; shift ;;
      *) die_usage "$use" ;;
    esac; shift
  done
  local tmp line path gh behind
  tmp="$(mktemp -d "$(tmp_base)/deploys-overview.XXXXXX")" || die "no temporary folder"
  # Fix PRs merged since the last look settle their findings.
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then cfa_sync; fi
  : > "$tmp/codex"
  while IFS= read -r line; do
    path="$(jq -r '.path // ""' <<<"$line")"; gh=""
    [ -z "$path" ] || gh="$(overview_github "$path")"
    [ -z "$only" ] || [ "$gh" = "$only" ] || continue
    # Commits that landed since Codex read the repo (as far as the checkout has fetched them).
    behind="$(jq -r '.codex.commit // empty' <<<"$line")"
    [ -z "$behind" ] || behind="$(git -C "$path" rev-list --count "$behind..origin/$(repos_default "$path")" 2>/dev/null)" || behind=""
    jq -c --arg g "$gh" --arg b "$behind" '. + {repo: (if $g == "" then null else $g end)} | .codex.newCommits = (if $b == "" then null else ($b | tonumber) end)' <<<"$line" >> "$tmp/codex"
  done < <(codex_open_findings)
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
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then
    jq -r '.[] | .repo // empty' "$tmp/repos" > "$tmp/names"; overview_ask "$tmp/names" "$tmp/asked"
    if [ -s "$tmp/names" ]; then
      # Said per repo: a repo GitHub did not answer for keeps its last known row.
      local nn miss
      nn="$(wc -l < "$tmp/names" | tr -d ' ')"
      miss="$(jq -Rn --slurpfile a "$tmp/asked" '[inputs] | map(ascii_downcase) as $n | ([$a[] | keys[]] | map(ascii_downcase)) as $got | [$n[] | select(. as $x | $got | index($x) | not)] | length' < "$tmp/names" 2>/dev/null)" || miss="$nn"
      [ -s "$tmp/asked" ] || miss="$nn"
      [ "${miss:-0}" = 0 ] || echo "GitHub not read for $miss of $nn repo(s): their pull requests are as of the last look." >&2
    fi
    cat "$tmp/asked" >> "$tmp/prs"
  fi
  # What the check found as secrets, by verdict: the numbers only, the hits are in `deploys leaks`.
  leaks_all 2>/dev/null | jq -c 'group_by(.repo) | map({key: (.[0].repo | ascii_downcase), value: {open: ([.[] | select(.state == "open")] | length), inHead: ([.[] | select(.state == "open" and .inHead == true)] | length),
    example: ([.[] | select(.state == "open" and .example == true)] | length), replaced: ([.[] | select(.state != "open")] | length)}}) | from_entries' > "$tmp/leaks" 2>/dev/null || echo '{}' > "$tmp/leaks"
  local out
  out="$(jq -c --slurpfile p "$tmp/prs" --slurpfile lk "$tmp/leaks" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    ($p | add // {} | with_entries(.key |= ascii_downcase)) as $low
    | def sev($s): [.codex.findings[]? | select(.severity == $s)] | length;
      {at: $at, repos: (map(. + {prs: null, merged: null, push: null, private: null} + (if .repo == null then {} else ($low[.repo | ascii_downcase] // {}) + {leaks: ($lk[0][.repo | ascii_downcase] // null)} end))
        | sort_by([-(.nightly.newLeaks // 0), -sev("high"), -((.codex.findings // []) | length), (.name | ascii_downcase)]))}' "$tmp/repos")"
  rm -rf "$tmp"
  if [ "$prs" = 1 ]; then
    # The next window opens with this. A single repo goes into its row, the rest stays.
    if [ -z "$only" ]; then printf '%s\n' "$out" | atomic_write "$(overview_cache)" || true
    elif [ -s "$(overview_cache)" ]; then jq -c --argjson n "$out" '.repos |= map(. as $r | first($n.repos[] | select(.repo == $r.repo)) // $r)' "$(overview_cache)" 2>/dev/null | atomic_write "$(overview_cache)" || true; fi
  fi
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '.repos[] | . as $r | [ .repo // (.name + " (no GitHub origin)"),
      "codex \(if .codex.at then "\([.codex.findings[] | select(.severity == "high")] | length) high/\(.codex.findings | length)" else "-" end)",
      "osv \(.check.osv // "-")", "secrets \(.check.gitleaks // "-")", "semgrep \(.check.semgrep // "-")",
      "fix PRs \(if .prs then (.prs | length) else "-" end)" ] | join("  ")' <<<"$out"
}
