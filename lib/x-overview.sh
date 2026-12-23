# shellcheck shell=bash
# lib/x-overview.sh — `deploys overview`: per repo what the checks found and what was changed because of it.
#
#   deploys overview [--no-prs] [--json]
#
# Joins what is already saved, and runs no scan: Codex (codex/*.json, per repo the findings still open since its last full
# scan, codex_open_findings in lib/x-codexfixall.sh), OSV-Scanner, gitleaks and Semgrep (the newest finished check in
# scan.json), the nightly check (scan/nightly-state.json) and, from GitHub with gh, the fix pull requests
# (branches claude/scan-*, claude/autofix-* and claude/codexfix-*). --no-prs: without GitHub. Changes nothing but the
# note which fix-all PRs are merged (codex-fixall.json).
# --json: {at, repos:[{repo, name, codex, check, nightly, prs, push}]}; codex.findings are open, codex.pending wait for the
# merge of their fix PR; push is false when this account may not push there (no fix PR is possible), null when unknown; repo is null when a checkout has no GitHub origin,
# prs is null when they were not asked for or could not be read.
# x-command: overview | What the checks found in each repo and which fix pull requests followed (reads only) | deploys overview [--no-prs] [--json]

overview_github() {  # overview_github <checkout>: owner/name of its GitHub origin, or nothing
  local u; u="$(git -C "$1" remote get-url origin 2>/dev/null)" || return 0
  case "$u" in *github.com[:/]*) ;; *) return 0 ;; esac
  u="${u##*github.com}"; u="${u#[:/]}"; u="${u%/}"; printf '%s\n' "${u%.git}"
}

# overview_prs <owner/name> <out file>: {prs, push}: all its fix pull requests (null when gh fails) and whether this
# account may push there (asked once a day; null when unknown). GitHub finds the branches by the start of their name, so
# a busy repo does not push old fixes out of the list.
overview_prs() {
  local prs push
  prs="$(gh pr list --repo "$1" --state all --limit 1000 --search "head:claude/scan- head:claude/autofix- head:claude/codexfix-" \
    --json number,title,state,url,headRefName,createdAt,mergedAt,changedFiles,additions,deletions 2>/dev/null \
    | jq -c '[.[] | select(.headRefName | test("^claude/(scan|autofix|codexfix)-"))]' 2>/dev/null)" || prs=""
  push="$(gh api "repos/$1" --cache 24h --jq .permissions.push 2>/dev/null)" || push=""
  case "$push" in true|false) ;; *) push=null ;; esac
  jq -nc --argjson p "${prs:-null}" --argjson w "$push" '{prs: $p, push: $w}' > "$2.part" && mv "$2.part" "$2"
}

x_overview_main() {
  local prs=1 a
  for a in "$@"; do case "$a" in --no-prs) prs=0 ;; --json) json=1 ;; *) die_usage "deploys overview [--no-prs] [--json]" ;; esac; done
  local tmp line name path gh n=0
  tmp="$(mktemp -d "$(tmp_base)/deploys-overview.XXXXXX")" || die "no temporary folder"
  # Fix PRs merged since the last look settle their findings.
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then cfa_sync; fi
  : > "$tmp/codex"
  while IFS= read -r line; do
    path="$(jq -r '.path // ""' <<<"$line")"; gh=""
    [ -z "$path" ] || gh="$(overview_github "$path")"
    jq -c --arg g "$gh" '. + {repo: (if $g == "" then null else $g end)}' <<<"$line" >> "$tmp/codex"
  done < <(codex_open_findings)
  { [ -s "$CONFIG_DIR/scan.json" ] && jq -c '[.checks[]? | select(.status == "done")] | group_by(.repo | ascii_downcase)
      | map(max_by(.at) | {repo, id, at, osv, gitleaks, semgrep, tools})' "$CONFIG_DIR/scan.json" 2>/dev/null; } > "$tmp/checks" || true
  [ -s "$tmp/checks" ] || echo '[]' > "$tmp/checks"
  local ng="${DEPLOYS_SCAN_DIR:-$CONFIG_DIR/scan}/nightly-state.json"
  { [ -s "$ng" ] && jq -c '[(.repos // {}) | to_entries[] | {repo: .key} + (.value | {at, newFindings, newLeaks, note, reviewStatus,
      known: (if (.known | type) == "array" then (.known | length) else .known end)})]' "$ng" 2>/dev/null; } > "$tmp/nightly" || true
  [ -s "$tmp/nightly" ] || echo '[]' > "$tmp/nightly"
  jq -n -c --slurpfile c "$tmp/codex" --slurpfile k "$tmp/checks" --slurpfile ng "$tmp/nightly" '
    def key: (.repo // "") | ascii_downcase;
    (reduce $c[] as $x ({}; .[(if $x.repo == null then "path:" + ($x.path // $x.name) else ($x | key) end)] = {repo: $x.repo, name: $x.name, codex: $x.codex}))
    | reduce $k[0][] as $x (.; .[$x | key] |= ((. // {repo: $x.repo, name: ($x.repo | split("/") | last)}) + {check: ($x | del(.repo))}))
    | reduce $ng[0][] as $x (.; .[$x | key] |= ((. // {repo: $x.repo, name: ($x.repo | split("/") | last)}) + {nightly: ($x | del(.repo))}))
    | [.[] | {repo, name, codex: (.codex // null), check: (.check // null), nightly: (.nightly // null)}]' > "$tmp/repos" \
    || { rm -rf "$tmp"; die "the saved results could not be read"; }
  if [ "$prs" = 1 ] && command -v gh >/dev/null 2>&1; then
    while IFS= read -r gh; do
      overview_prs "$gh" "$tmp/pr-$(printf '%s' "$gh" | tr '/' '~')" &
      n=$((n + 1)); [ $((n % 8)) != 0 ] || wait
    done < <(jq -r '.[] | .repo // empty' "$tmp/repos")
    wait
  fi
  : > "$tmp/prs"
  local f
  for f in "$tmp"/pr-*; do
    case "$f" in *.part) continue ;; esac
    [ -f "$f" ] || continue
    name="${f##*/pr-}"
    jq -c --arg r "$(printf '%s' "$name" | tr '~' '/')" '{($r): .}' "$f" >> "$tmp/prs"
  done
  local out
  out="$(jq -c --slurpfile p "$tmp/prs" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '
    ($p | add // {}) as $prs
    | def sev($s): [.codex.findings[]? | select(.severity == $s)] | length;
      {at: $at, repos: (map(. + (if .repo == null then {prs: null, push: null} else ($prs[.repo] // {prs: null, push: null}) end))
        | sort_by([-(.nightly.newLeaks // 0), -sev("high"), -((.codex.findings // []) | length), (.name | ascii_downcase)]))}' "$tmp/repos")"
  rm -rf "$tmp"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '.repos[] | . as $r | [ .repo // (.name + " (no GitHub origin)"),
      "codex \(if .codex.at then "\([.codex.findings[] | select(.severity == "high")] | length) high/\(.codex.findings | length)" else "-" end)",
      "osv \(.check.osv // "-")", "secrets \(.check.gitleaks // "-")", "semgrep \(.check.semgrep // "-")",
      "fix PRs \(if .prs then (.prs | length) else "-" end)" ] | join("  ")' <<<"$out"
}
