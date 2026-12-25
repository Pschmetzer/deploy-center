# shellcheck shell=bash
# lib/x-findings.sh — `deploys findings`: every finding of a repo with a lasting fingerprint, since when it is there, and
# what became of it. The data behind `deploys overview` (docs/SCAN.md, "Findings").
#
#   deploys findings <owner/repo> [--all] [--json]      what is open or being fixed; --all: also fixed and decided ones
#   deploys findings set <owner/repo> <fp> ignored|falsePositive|accepted|open [--note <text>]
#                                                       your decision on a package or code finding; open takes it back
#
# Fingerprints (fp) hold no line and no message, since both change while the finding stays:
#   osv|<file>|<ecosystem>|<package>|<version>   sg|<rule>|<file>   lk|<rule>|<file>   cx|<file>|<first 8 words of the title>
# <scan>/findings/<owner~repo>.json: what the checks found, with firstSeenAt, lastSeenAt and goneAt; written by every check.
# findings-state.json: only decisions and the branch of a fix; open, fixing and fixed are worked out, never stored. A verdict
# on a secret stays in leaks-state.json, one on a Codex finding in codex-fixall.json.
# Sourced by deploys; uses SCAN_DIR, sc_*, atomic_write, job_lock_wait, codex_all_findings, leaks_state, require_write.
# x-command: findings | Every finding of a repo with its fingerprint, since when, and what became of it | deploys findings <owner/repo> [--all] [--json] | set <owner/repo> <fp> ignored|falsePositive|accepted|open [--note <text>]

# jq: the fingerprints, and one word for the severities of all tools.
FI_JQ='def fp_osv: "osv|\(.file)|\(.ecosystem // "")|\(.package)|\(.version)"; def fp_sg: "sg|\(.rule)|\(.file)"; def fp_lk: "lk|\(.rule)|\(.file)";
  def fp_cx: "cx|\(.file)|\(.title | tostring | ascii_downcase | [scan("[a-z0-9]+")] | .[0:8] | join("-"))";
  def sev: ascii_upcase | if IN("ERROR", "CRITICAL", "HIGH") then "high" elif IN("WARNING", "MEDIUM") then "medium" else "low" end;
  def cvss: if . == null then "medium" elif . >= 7 then "high" elif . >= 4 then "medium" else "low" end;
  def iso: if type == "number" then (floor | todate) else . end;
  def recent($now): . != null and (fromdateiso8601? // 0) > $now - 604800;'

fi_dir() { echo "$SCAN_DIR/findings"; }
fi_file() { echo "$(fi_dir)/$(printf '%s' "$1" | tr 'A-Z/' 'a-z~' | tr -cd 'a-z0-9._~-').json"; }
fi_state_file() { echo "$CONFIG_DIR/findings-state.json"; }
fi_state() { { [ -s "$(fi_state_file)" ] && jq -c 'objects | {schemaVersion: 1, repos: (.repos // {})}' "$(fi_state_file)" 2>/dev/null; } || echo '{"schemaVersion":1,"repos":{}}'; }
fi_pr_index() { echo "$CONFIG_DIR/cache/fix-prs.json"; }

# fi_index <check file> [<epoch>]: the results of a check into the repo's index. A tool that did not get through keeps what
# it had found: nothing reads as fixed because a scan failed. What a tool finds on its first full run was there before
# (baseline), so it is not new.
fi_index() {
  local repo f d rc=0; repo="$(jq -r '.repo // ""' "$1" 2>/dev/null)"; [ -n "$repo" ] || return 1
  f="$(fi_file "$repo")"; d="$CONFIG_DIR/locks/findings-$(basename "$f" .json)"; mkdir -p "$(fi_dir)" "$CONFIG_DIR/locks"
  job_lock_wait "$d" 30 || return 1
  jq -n -c --slurpfile c "$1" --slurpfile old <({ [ -s "$f" ] && jq -c objects "$f" 2>/dev/null; } || echo '{}') --argjson t "${2:-$(date +%s)}" "$FI_JQ"'
    ($t | todate) as $at | $c[0] as $c | (($old[0] // {}) | {srcs: (.srcs // {}), items: (.items // {}), tools: (.tools // {})}) as $o
    | def src: (.rule | capture("^(?<t>oxlint|ruff|shellcheck|fallow)/").t) // "semgrep";
      def ran($s): ($s // "") | IN("clean", "found");
      ([ (if ran($c.osv.status) then "osv" else empty end), (if ran($c.gitleaks.status) then "gitleaks" else empty end),
         (if ran($c.semgrep.status) then "semgrep" else empty end), ($c.semgrep.lint // [])[] ]) as $ran
    | ([ ($c.osv.items[]? | {fp: fp_osv, tool: "osv", src: "osv", file, severity: (.severity | cvss), cvss: .severity, ids: (.ids // []), title: "\(.package) \(.version)", rule: null, line: null}),
         ($c.semgrep.items[]? | {fp: fp_sg, tool: "semgrep", src: src, file, severity: (.severity // "" | sev), title: (.message // .rule), rule, line}),
         ($c.gitleaks.items[]? | {fp: fp_lk, tool: "gitleaks", src: "gitleaks", file, severity: "high", title: .rule, rule, line, commit, inHead, example: (.example // false)}),
         ($c.semgrep.secrets[]? | {fp: fp_lk, tool: "gitleaks", src: "semgrep", file, severity: "high", title: .rule, rule, line, inHead: true, example: false}) ]
       | group_by(.fp) | map(.[0] + {lines: (map(.line // empty) | unique), count: length, ids: (map(.ids // []) | add | unique), cvss: (map(.cvss // empty) | max),
           severity: (map(.severity) | if index("high") then "high" elif index("medium") then "medium" else "low" end), example: all(.[]; .example == true),
           inHead: (if any(.[]; .inHead == true) then true elif all(.[]; .inHead == false) then false else null end),
           occurrences: (if .[0].tool == "gitleaks" then map({commit: (.commit // null), line}) else null end)} | del(.line, .commit))
       | map(. as $n | $o.items[.fp] as $was | {key: .fp, value: (. + (if $was != null and $was.goneAt == null
           then {firstSeenAt: $was.firstSeenAt, baseline: $was.baseline} else {firstSeenAt: $at, baseline: ($was == null and $o.srcs[$n.src] == null)} end) + {lastSeenAt: $at})}) | from_entries) as $now
    | {schemaVersion: 1, repo: $c.repo, at: $at, sha: ($c.sha // null), srcs: ($o.srcs + (reduce $ran[] as $s ({}; .[$s] = true))),
       tools: (reduce ("osv", "gitleaks", "semgrep") as $k ($o.tools; ($c[$k].items // [] | length) as $n | .[$k] = {state: ($c[$k].status // "missing"), checkedAt: (if ran($c[$k].status) then $at else (.[$k].checkedAt // null) end),
         error: ($c[$k].error // null), itemsTotal: ($c[$k].count // $n), truncated: (($c[$k].count // $n) > $n)})),
       items: (($o.items | with_entries(select($now[.key] == null) | if .value.goneAt == null and (.value.src as $s | $ran | index($s)) != null then .value.goneAt = $at else . end)) + $now)}' \
    | { local out; out="$(cat)"; [ -n "$out" ] && printf '%s\n' "$out" | atomic_write "$f"; } || rc=1
  job_unlock "$d"; return "$rc"
}

# The newest check file of each repo, one name per line (check-<repo>-<time>.json, without the -new ones of a night).
fi_newest_checks() {
  find "$SCAN_DIR/checks" -name 'check-*.json' 2>/dev/null | sed -n 's|^.*/\(check-.*\)-\([0-9]\{1,\}\)\.json$|\1 \2|p' \
    | awk '{ if ($2 + 0 > n[$1] + 0) n[$1] = $2 } END { for (k in n) print k "-" n[k] ".json" }'
}
# Check files go after 30 days, but never the newest of a repo: it is the only word on that repo.
fi_prune_checks() {
  local keep f; keep="$(fi_newest_checks)"
  while IFS= read -r f; do
    case $'\n'"$keep"$'\n' in *$'\n'"${f##*/}"$'\n'*) ;; *) rm -f "$f" ;; esac
  done < <(find "$SCAN_DIR/checks" -name '*.json' -mtime +30 2>/dev/null)
}
# Once: the newest check of each repo from before there was an index. A repo whose record had already dropped out of
# scan.json gets it back. Everything in it counts as there before.
fi_backfill() {
  local f id t add='[]'; [ -d "$SCAN_DIR/checks" ] && [ ! -e "$(fi_dir)/.backfilled" ] || return 0
  mkdir -p "$(fi_dir)" || return 0
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    id="${f%.json}"; t="${id##*-}"; f="$SCAN_DIR/checks/$f"
    jq -e '.repo and .sha' "$f" >/dev/null 2>&1 || continue
    [ -s "$(fi_file "$(jq -r .repo "$f")")" ] || fi_index "$f" "$t" || continue
    add="$(jq -c --arg i "$id" --argjson t "$t" --argjson a "$add" '$a + [{id: $i, repo, base, at: $t, status: "done", sha, osv: .osv.count, gitleaks: ((.gitleaks.count // 0) + (.semgrep.secrets // [] | length)), semgrep: .semgrep.count,
      tools: {osv: .osv.status, gitleaks: .gitleaks.status, semgrep: .semgrep.status}}]' "$f")"
  done < <(fi_newest_checks)
  [ "$add" = '[]' ] || sc_edit '(.checks // []) as $c | .checks = ($c + [$a[] | select((.repo | ascii_downcase) as $r | any($c[]; (.repo | ascii_downcase) == $r and .status == "done") | not)])' --argjson a "$add" || return 0
  : > "$(fi_dir)/.backfilled"
}

# sc_trim: scan.json keeps running checks, the newest finished one of each repo and the last 30 days; older ones go to
# <scan>/checks-archive/YYYY-MM.jsonl, never away.
sc_trim() {
  local st cut now m n ok=1; now="$(date +%s)"; m="$SCAN_DIR/checks-archive"
  sc_lock || return 1
  st="$(sc_state)"
  cut="$(jq -c --argjson t "$now" '(.checks // []) as $c | ([$c[] | select(.status == "done")] | group_by(.repo | ascii_downcase) | map(max_by(.at).id)) as $new
    | [$c[] | select(.status == "running" or (.at // $t) > $t - 2592000 or (.id as $i | $new | index($i) != null) | not)]' <<<"$st" 2>/dev/null)" || cut='[]'
  if [ -n "$cut" ] && [ "$cut" != '[]' ]; then
    # Archived first: a stop in between leaves an entry twice, never not at all.
    mkdir -p "$m" || ok=0
    while IFS= read -r n; do jq -c --arg m "$n" '.[] | select((.at | todate[0:7]) == $m)' <<<"$cut" >> "$m/$n.jsonl" || ok=0; done < <(jq -r '[.[].at | todate[0:7]] | unique[]' <<<"$cut")
    [ "$ok" = 0 ] || jq --slurpfile x <(printf '%s' "$cut") '($x[0] | map(.id)) as $gone | .checks |= map(select(.id as $i | $gone | index($i) | not))' <<<"$st" | sc_save || true
  fi
  sc_unlock
  ov_gzip "$m" 7
}

# ov_gzip <folder> <characters of the name that are the date, 7 month or 10 day>: files over 31 days old are packed, none is deleted.
ov_gzip() {
  local f cut; cut="$(jq -nr --argjson n "$2" 'now - 31 * 86400 | todate | .[0:$n]')"
  for f in "$1"/*.jsonl; do
    [ -f "$f" ] || continue
    local b="${f##*/}"; b="${b%.jsonl}"
    [[ "$b" < "$cut" ]] || continue
    # Never over an earlier pack: a late line is appended to it as a second gzip member.
    if gzip -nc "$f" >> "$f.gz"; then rm -f "$f"; fi
  done
  return 0
}

# fi_link <owner/repo> <findings id> <branch> <report>: the findings a scan was given and whose file its report names under
# "Fixed" belong to that branch. Whether its pull request is open is asked of the PR index, never stored.
fi_link() {
  local f="$SCAN_DIR/checks/$2.json" files; [ -s "$f" ] || return 0
  files="$(sed -n '/^## Fixed/,/^## Not/p' "$4" | sed -n 's/^- `\{0,1\}\([^`:]*\)`\{0,1\}:.*/\1/p' | jq -R . | jq -sc .)"
  fi_change '.repos[$r] = (reduce $k[] as $f (.repos[$r] // {}; .[$f] = ((.[$f] // {}) + {fixBranch: $b})))' --arg r "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" --arg b "$3" \
    --argjson k "$(jq -c --argjson f "$files" "$FI_JQ"'[(.osv.items[]? | select(.file as $x | $f | index($x)) | fp_osv), (.semgrep.items[]? | select(.file as $x | $f | index($x)) | fp_sg)] | unique' "$f")"
}
fi_change() {  # fi_change <jq filter> [jq option...]: one change to findings-state.json under its lock
  local d="$CONFIG_DIR/locks/findings-state" f="$1" st rc=0; shift
  json_keep "$(fi_state_file)"; mkdir -p "$CONFIG_DIR/locks"
  job_lock_wait "$d" 30 || { echo "findings-state.json is locked." >&2; return 1; }
  { st="$(fi_state | jq -c "$@" "$f")" && printf '%s\n' "$st" | atomic_write "$(fi_state_file)"; } || rc=1
  job_unlock "$d"; return "$rc"
}

# fi_checked [<owner/repo>]: one line per repo of the index: {repo, tools, at, items: [the findings with status and fix]}.
# A decision counts only while the finding is there; a secret has no "fixing", a pull request does not replace a key.
fi_checked() {
  local files=() f
  if [ -n "${1:-}" ]; then f="$(fi_file "$1")"; [ ! -s "$f" ] || files=("$f")
  else for f in "$(fi_dir)"/*.json; do [ -s "$f" ] && files+=("$f"); done; fi
  [ "${#files[@]}" -gt 0 ] || return 0
  jq -c --slurpfile st <(fi_state) --slurpfile lk <(leaks_state) --slurpfile pr <({ [ -s "$(fi_pr_index)" ] && jq -c objects "$(fi_pr_index)" 2>/dev/null; } || echo '{}') "$FI_JQ"'
    (.repo | ascii_downcase) as $r | ($st[0].repos[$r] // {}) as $d | ([($pr[0][$r].prs // {})[]] | sort_by(.createdAt) | map({key: (.headRefName // ""), value: .}) | from_entries) as $p
    | {repo, at, tools, items: [.items[] | . as $i | ($d[.fp] // {}) as $s
        | (if .tool == "gitleaks" then ($lk[0].items["\($r)|\(.rule)|\(.file)"] // {} | {status: {"replaced": "accepted", "no-key": "falsePositive"}[.state // ""], note, at}) else $s end) as $v
        | (if $s.fixBranch then {branch: $s.fixBranch, prUrl: $p[$s.fixBranch].url, state: $p[$s.fixBranch].state} else null end) as $fix
        | del(.src, .baseline, .goneAt) + {new: ((.baseline | not) and (.firstSeenAt | recent(now))),
            status: (if .goneAt != null then "fixed" elif $v.status != null and $v.status != "open" then $v.status elif $fix.state == "OPEN" then "fixing" else "open" end),
            note: ($v.note // null), statusAt: ($i.goneAt // $v.at // null), fix: $fix}]}' "${files[@]}"
}
# fi_codex: the Codex findings of `codex_all_findings` lines (stdin) in the same shape: {name, path, items}.
fi_codex() {
  jq -c "$FI_JQ"'([.all[].first] | min) as $base | {name, path, items: [.all[] | {fp: fp_cx, id, tool: "codex", severity: (.severity // "low"), file, lines: [.line // empty], title, rule: null, ids: [], inHead: null, firstSeenAt: .first, lastSeenAt: .at,
      confirmed, new: (.first != $base and (.first | recent(now))),
      status: (if .fate == "open" then "open" elif .fate == "pending" then "fixing" elif .fate == "later" then "ignored" else ({"not-a-bug": "falsePositive", "accepted": "accepted"}[.result // ""] // "fixed") end),
      note, statusAt: .merged, fix: (if .pr then {branch: null, prUrl: .pr, state: (if .merged then "MERGED" elif .fate == "pending" then "OPEN" else null end)} else null end)}]}'
}

# fi_all <owner/repo>: the findings of all four tools as one JSON array.
fi_all() {
  local line p
  { fi_checked "$1" | jq -c '.items'
    while IFS= read -r line; do
      p="$(jq -r '.path // ""' <<<"$line")"
      if [ -n "$p" ] && [ "$(overview_github "$p" | tr 'A-Z' 'a-z')" = "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" ]; then fi_codex <<<"$line" | jq -c '.items'; fi
    done < <(codex_all_findings 2>/dev/null)
  } | jq -s -c 'add // [] | sort_by([({"open": 0, "fixing": 1}[.status] // 2), ({"high": 0, "medium": 1}[.severity] // 2), .tool, .file])'
}

# fi_set <owner/repo> <fp> <status> [--note <text>]: only package and code findings. A secret and a Codex finding keep
# their verdict where they always had it, so there is one word on each.
fi_set() {
  local use="deploys findings set <owner/repo> <fp> ignored|falsePositive|accepted|open [--note <text>]" repo="${1:-}" fp="${2:-}" st="${3:-}" note=""
  case "$#" in 3) ;; 5) [ "$4" = --note ] || die_usage "$use"; note="$5" ;; *) die_usage "$use" ;; esac
  case "$repo" in */*/*|*[!A-Za-z0-9._/-]*|/*|*/) die_usage "$use" ;; */*) ;; *) die_usage "$use" ;; esac
  case "$st" in ignored|falsePositive|accepted|open) ;; *) die_usage "$use" ;; esac
  case "$fp" in
    "osv|"*|"sg|"*) ;;
    "lk|"*) die "A secret is marked with: deploys leaks mark <owner/repo> <rule> <file> replaced|no-key|open" ;;
    "cx|"*) die "A Codex finding is marked with: deploys codex mark <id> not-a-bug|accepted|open|later <YYYY-MM-DD>" ;;
    *) die_usage "$use" ;;
  esac
  require_write "findings set"
  fi_backfill
  jq -e --arg f "$fp" '.items | has($f)' "$(fi_file "$repo")" >/dev/null 2>&1 || die "$repo has no such finding. The fingerprints: deploys findings $repo --all"
  fi_change '.repos[$r] = ((.repos[$r] // {}) | .[$f] = ((.[$f] // {} | del(.status, .note, .at))
      + (if $s == "open" then {} else {status: $s, at: $at} + (if $n == "" then {} else {note: $n} end) end)) | if .[$f] == {} then del(.[$f]) else . end)' \
    --arg r "$(printf '%s' "$repo" | tr 'A-Z' 'a-z')" --arg f "$fp" --arg s "$st" --arg n "$note" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" || return 1
  echo "Marked: $st."
}

x_findings_main() {
  if [ "${1:-}" = set ]; then shift; fi_set "$@"; return; fi
  local repo="" all=0 out use="deploys findings <owner/repo> [--all] [--json]"
  while [ "$#" -gt 0 ]; do case "$1" in --json) json=1 ;; --all) all=1 ;; -*) die_usage "$use" ;; *) [ -z "$repo" ] || die_usage "$use"; repo="$1" ;; esac; shift; done
  case "$repo" in */*/*|*[!A-Za-z0-9._/-]*|/*|*/) die_usage "$use" ;; */*) ;; *) die_usage "$use" ;; esac
  fi_backfill
  out="$(fi_all "$repo" | jq -c --argjson a "$all" '[.[] | select($a == 1 or .status == "open" or .status == "fixing")]')"
  if [ "${json:-0}" = 1 ]; then jq -c --arg r "$repo" '{schemaVersion: 1, repo: $r, findings: .}' <<<"$out"; return 0; fi
  jq -r 'if length == 0 then "Nothing open (or never checked: deploys check start <owner/repo>)." else "\(length) finding(s)",
    (.[] | "  [\(.severity)] \(.tool)  \(.file)\(if (.lines | length) > 0 then ":\(.lines | map(tostring) | join(","))" else "" end)  \(.title | gsub("\\s+"; " ") | .[0:160])\(if .status == "open" then "" else "  (\(.status))" end)\(if .new then "  new" else "" end)\n      \(.fp)") end' <<<"$out"
}
