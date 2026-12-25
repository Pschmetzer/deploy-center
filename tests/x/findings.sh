#!/bin/bash
# deploys findings and version 2 of deploys overview (lib/x-findings.sh, lib/x-overview.sh): made-up checks, a stand-in for gh.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NOTIFY=0 FAKE_DIR="$tmp"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
mkdir -p "$SCAN_DIR/checks" "$tmp/bin"
now="$(date +%s)"; day=86400; F="$(fi_file Acme/Web)"
osv='{"file":"package-lock.json","package":"lodash","version":"4.0.0","ecosystem":"npm","ids":["GHSA-1"],"vulns":1,"severity":5.5}'
sg() { jq -nc --arg r "$1" --arg f "$2" --argjson l "$3" --arg s "${4:-ERROR}" '{rule:$r, file:$f, line:$l, severity:$s, message:"text \($l)"}'; }
# check <time> <osv items> <semgrep items> <gitleaks items> [<semgrep status>]
check() {
  jq -n --argjson o "$2" --argjson m "$3" --argjson g "$4" --arg s "${5:-found}" '{repo:"Acme/Web", base:"main", sha:"abc", osv:{status:"found", count:($o | length), items:$o},
    gitleaks:{status:"found", count:($g | length), items:$g}, semgrep:{status:$s, count:($m | length), items:$m, secrets:[], lint:[]}}' > "$SCAN_DIR/checks/check-Acme-Web-$1.json"
  fi_index "$SCAN_DIR/checks/check-Acme-Web-$1.json" "$1"
}
item() { jq -c --arg f "$1" ".items[\$f] | $2" "$F"; }

# --- the index: fingerprints without lines, baseline, new, gone ---
check $((now - 20 * day)) "[$osv]" "[$(sg js.eval a.js 4),$(sg js.eval a.js 9)]" '[]'
expect "two hits of a rule in a file are one finding" "$(item 'sg|js.eval|a.js' '[.count, .lines, .baseline]')" '[2,[4,9],true]'
expect "a package has its ecosystem in the fingerprint" "$(item 'osv|package-lock.json|npm|lodash|4.0.0' '[.severity, .cvss, .ids]')" '["medium",5.5,["GHSA-1"]]'
check $((now - 2 * day)) "[$osv]" "[$(sg js.eval a.js 40),$(sg js.sqli b.js 1)]" '[]'
expect "a moved line is the same finding" "$(item 'sg|js.eval|a.js' "[.lines, (.firstSeenAt == \"$(jq -nr "$now - 20 * $day | todate")\")]")" '[[40],true]'
expect "what came later is not baseline" "$(item 'sg|js.sqli|b.js' .baseline)" "false"
check $((now - day)) "[$osv]" "[]" '[]' error
expect "a tool that failed: nothing reads as fixed" "$(item 'sg|js.sqli|b.js' .goneAt)" "null"
check $((now - 3600)) "[]" "[$(sg js.sqli b.js 1)]" '[]'
expect "gone from a finished check: fixed" "$(cli findings Acme/Web --all --json | jq -c '[.findings[] | [.fp, .status, .new]] | sort')" \
  '[["osv|package-lock.json|npm|lodash|4.0.0","fixed",false],["sg|js.eval|a.js","fixed",false],["sg|js.sqli|b.js","open",true]]'
check $((now - 1800)) "[]" "[$(sg js.sqli b.js 1),$(sg js.eval a.js 2)]" '[]'
expect "back again: open and new" "$(cli findings acme/web --json | jq -c '[.findings[] | select(.fp == "sg|js.eval|a.js") | [.status, .new]]')" '[["open",true]]'

# --- decisions ---
fi_change '.repos["acme/web"]["sg|js.eval|a.js"] = {status: "ignored", note: "demo"}'
expect "a stored decision is shown with its note" "$(cli findings acme/web --all --json | jq -c '.findings[] | select(.fp == "sg|js.eval|a.js") | [.status, .note]')" '["ignored","demo"]'
expect "it leaves the open list" "$(cli findings acme/web --json | jq -c '[.findings[].fp]')" '["sg|js.sqli|b.js"]'
fi_change 'del(.repos["acme/web"]["sg|js.eval|a.js"])'
leak() { jq -nc --argjson h "$1" '{rule:"aws-key", file:"c.js", line:3, commit:"abc1234", inHead:$h}'; }
check $((now - 900)) "[]" "[$(sg js.sqli b.js 1)]" "[$(leak true)]"
echo '{"items":{"acme/web|aws-key|c.js":{"state":"replaced","at":"2026-01-01T00:00:00Z"}}}' > "$(leaks_file)"
expect "a verdict on a secret is the one of deploys leaks" "$(leaks_state | jq -r '.items["acme/web|aws-key|c.js"].state'):$(cli findings acme/web --all --json | jq -r '.findings[] | select(.tool == "gitleaks") | .status')" "replaced:accepted"
rm -f "$(leaks_file)"

# --- a fix pull request ---
printf '## Fixed\n- b.js: bug -> fix\n## Not changed\n- c.js: no\n' > "$tmp/report.md"
fi_link Acme/Web "check-Acme-Web-$((now - 900))" claude/scan-web-1 "$tmp/report.md"
expect "the branch is kept with the finding its report names" "$(fi_state | jq -c '.repos["acme/web"] | map_values(.fixBranch) | with_entries(select(.value))')" '{"sg|js.sqli|b.js":"claude/scan-web-1"}'
st() { mkdir -p "$DEPLOYS_CONFIG/cache"; jq -n --arg s "$1" '{"acme/web":{at:"2026-01-01T00:00:00Z", prs:{"7":{number:7, url:"u", state:$s, headRefName:"claude/scan-web-1", createdAt:"2026-01-01T00:00:00Z"}}}}' > "$(fi_pr_index)"
  cli findings acme/web --all --json | jq -r '.findings[] | select(.fp == "sg|js.sqli|b.js") | .status'; }
expect "open pull request: fixing; closed: open again" "$(st OPEN) $(st CLOSED)" "fixing open"

# --- findings set ---
fset() { cli findings set "$@" 2>&1; }
one() { cli findings acme/web --all --json | jq -c '.findings[] | select(.fp == "sg|js.sqli|b.js") | [.status, .note]'; }
expect "set: a decision" "$(fset Acme/Web 'sg|js.sqli|b.js' falsePositive --note 'test only')" "Marked: falsePositive."
expect "set: shown with its note" "$(one)" '["falsePositive","test only"]'
fset acme/web 'sg|js.sqli|b.js' ignored >/dev/null
expect "set again: the old note goes" "$(one)" '["ignored",null]'
fset acme/web 'sg|js.sqli|b.js' open >/dev/null
expect "set open: taken back, the fix branch stays" "$(fi_state | jq -c '.repos["acme/web"]["sg|js.sqli|b.js"]')" '{"fixBranch":"claude/scan-web-1"}'
has "set: a finding that is not there" "$(fset acme/web 'sg|no|where.js' ignored)" "no such finding"
has "set: a secret belongs to leaks mark" "$(fset acme/web 'lk|aws-key|c.js' accepted)" "deploys leaks mark"
has "set: a Codex finding belongs to codex mark" "$(fset acme/web 'cx|a.js|x' accepted)" "deploys codex mark"
has "set: fixed is worked out, not set" "$(fset acme/web 'sg|js.sqli|b.js' fixed)" "ignored|falsePositive|accepted|open"
before="$(fi_state)"
has "set: refused in observer mode" "$(DEPLOYS_READONLY=1 fset acme/web 'sg|js.sqli|b.js' ignored)" "Observer mode"
expect "set: and nothing was written" "$(fi_state)" "$before"
. integrations/claude-code/scripts/deploys-call.sh
gate() { deploys_call "$1"; echo "${DC_SUB:-none}"; }
expect "Claude gate: set asks, also with the quoted fingerprint" "$(gate "deploys findings set acme/web 'sg|js.sqli|b.js' ignored")" "write"
expect "Claude gate: the list only reads" "$(gate "deploys findings acme/web --all")" "none"

# --- urgency ---
urg() { cli overview --no-prs --json | jq -c '.repos[] | [.urgency, .urgencyReasons]'; }
jq -n --argjson t "$((now - 900))" '{runs:[], checks:[{id:"check-Acme-Web-\($t)", repo:"Acme/Web", at:$t, status:"done", osv:0, gitleaks:1, semgrep:1, tools:{osv:"clean",gitleaks:"found",semgrep:"found"}}]}' > "$SCAN_STATE"
expect "a secret in today's code is critical" "$(urg)" '["critical",["secret in HEAD: 1","new high finding: 1"]]'
check $((now - 800)) "[]" "[]" "[$(leak false)]"; expect "only in the history: medium" "$(urg)" '["medium",["secret in the history or an example: 1"]]'
check $((now - 700)) "[$(jq -c '.severity = 9.8' <<<"$osv")]" "[]" "[]"; expect "CVSS 9.8: critical" "$(urg)" '["critical",["package with CVSS 9 or more: 1"]]'
check $((now - 600)) "[$(jq -c '.severity = 7.5' <<<"$osv")]" "[]" "[]"; expect "CVSS 7.5: high" "$(urg)" '["high",["package with CVSS 7 or more: 1"]]'
check $((now - 500)) "[]" "[$(sg js.x a.js 1 INFO)]" "[]"; expect "small things only: low" "$(urg)" '["low",[]]'
check $((now - 400)) "[]" "[]" "[]"; expect "nothing open: none" "$(urg)" '["none",[]]'
expect "the new keys, and the old ones as they were" "$(cli overview --no-prs --json | jq -c '[.schemaVersion, .prsAt, (.repos[0] | [.neverChecked, .stale, .tools.semgrep.open, .fixes, .prs, (.check.at | type), .check.gitleaks])]')" '[2,null,[false,false,0,null,null,"number",1]]'

# --- pull requests: page by page, then only what changed ---
cat > "$tmp/bin/gh" <<'SH'
#!/bin/bash
printf '%s\n' "$*" >> "$FAKE_DIR/asked"
pr() { printf '{"number":%s,"title":"t","state":"%s","url":"u%s","headRefName":"claude/scan-%s","createdAt":"2026-01-0%sT00:00:00Z"}' "$1" "$2" "$1" "$1" "$1"; }
[ ! -e "$FAKE_DIR/mute" ] || exit 1
case "$*" in
  *'after: "c1"'*) [ ! -e "$FAKE_DIR/nopage" ] || exit 1; echo "{\"data\":{\"p\":{\"pageInfo\":{\"hasNextPage\":false},\"nodes\":[$(pr 1 MERGED)]}}}" ;;
  *'updated:>='*) echo "{\"data\":{\"r0\":{\"viewerPermission\":\"WRITE\",\"isPrivate\":true},\"m0\":{\"issueCount\":2},\"p0\":{\"pageInfo\":{\"hasNextPage\":false},\"nodes\":[$(pr 2 CLOSED)]}}}" ;;
  *viewerPermission*) echo "{\"data\":{\"r0\":{\"viewerPermission\":\"WRITE\",\"isPrivate\":true},\"m0\":{\"issueCount\":1},\"p0\":{\"pageInfo\":{\"hasNextPage\":true,\"endCursor\":\"c1\"},\"nodes\":[$(pr 3 OPEN),$(pr 2 OPEN)]}}}" ;;
  *) exit 1 ;;
esac
SH
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH"; rm -f "$(fi_pr_index)"
look() { cli overview --json 2>/dev/null | jq -c '[.prsError, (.repos[0] | [([.prs[]? | "\(.number) \(.state)"]), .fixes])]'; }
: > "$tmp/nopage"; expect "a missing page: not half a list" "$(look)" '["GitHub not read for 1 of 1 repo(s)",[[],null]]'
rm "$tmp/nopage"; expect "both pages" "$(look)" '[null,[["3 OPEN","2 OPEN","1 MERGED"],{"open":2,"merged":1,"closed":0}]]'
expect "then only what changed since, the rest stays" "$(look)" '[null,[["3 OPEN","2 CLOSED","1 MERGED"],{"open":1,"merged":2,"closed":1}]]'

# --- refresh, and the history ---
h="$DEPLOYS_CONFIG/history/overview"; lines() { cat "$h"/*.jsonl | wc -l | tr -d ' '; }
expect "the same look twice is one line" "$(lines)" "1"
cli overview refresh; expect "refresh says nothing and saves a full look" "$?:$(jq -r .stage "$(overview_cache)"):$(lines)" "0:full:1"
at="$(jq -r .prsAt "$(overview_cache)")"; : > "$tmp/mute"; check $((now - 300)) "[]" "[$(sg js.sqli b.js 1)]" "[]"; cli overview refresh 2>/dev/null
expect "without GitHub the pull requests and their time stay" "$(jq -c --arg a "$at" '[(.prsAt == $a), (.repos[0].prs | length), .repos[0].urgency]' "$(overview_cache)")" '[true,3,"high"]'
expect "a new finding is a new line, with its fingerprint" "$(lines):$(tail -n 1 "$h"/*.jsonl | jq -c '.repos["acme/web"].open')" '2:["sg|js.sqli|b.js"]'
mkdir -p "$DEPLOYS_CONFIG/locks/overview-refresh"; echo $$ > "$DEPLOYS_CONFIG/locks/overview-refresh/pid"; : > "$tmp/asked"
expect "one refresh at a time" "$(cli overview refresh 2>&1; echo $?):$(wc -l < "$tmp/asked" | tr -d ' ')" "0:0"; rm -rf "$DEPLOYS_CONFIG/locks/overview-refresh"
echo '{"at":"2025-01-01T00:00:00Z","repos":{}}' > "$h/2025-01-01.jsonl"; ov_gzip "$h" 10
expect "an old day is packed, not deleted" "$(gzip -dc "$h/2025-01-01.jsonl.gz" | jq -r .at):$([ -e "$h/2025-01-01.jsonl" ] && echo left || echo gone)" "2025-01-01T00:00:00Z:gone"

# --- scan.json, old check files, and repos from before the index ---
jq -n --argjson n "$now" '{runs:[], checks:([range(120) | {id:"n\(.)", repo:"acme/web", at:($n - . * 60), status:"done"}] + [{id:"run", repo:"acme/web", at:1, status:"running"}, {id:"last", repo:"acme/quiet", at:1700000000, status:"done"},
  {id:"old", repo:"acme/quiet", at:1690000000, status:"done"}])}' > "$SCAN_STATE"; sc_trim
expect "all of 30 days, a running one and the newest of each repo stay" "$(jq -c '[(.checks | length), (.checks[-2:] | map(.id))]' "$SCAN_STATE")" '[122,["run","last"]]'
expect "the rest is in the archive" "$(cat "$SCAN_DIR"/checks-archive/*.jsonl 2>/dev/null; gzip -dc "$SCAN_DIR"/checks-archive/*.gz 2>/dev/null)" '{"id":"old","repo":"acme/quiet","at":1690000000,"status":"done"}'
for t in 1700000000 1700000500; do jq '.repo = "acme/lost"' "$SCAN_DIR/checks/check-Acme-Web-$((now - 900)).json" > "$SCAN_DIR/checks/check-acme-lost-$t.json"; touch -t 202301010000 "$SCAN_DIR/checks/check-acme-lost-$t.json"; done
fi_prune_checks; expect "the newest check of a repo outlives 30 days" "$(cd "$SCAN_DIR/checks" && echo check-acme-lost-*)" "check-acme-lost-1700000500.json"
rm -f "$SCAN_DIR/findings/.backfilled"; fi_backfill
expect "a repo that had dropped out of scan.json is back, nothing in it is new" "$(jq -c '[.checks[] | select(.repo == "acme/lost") | [.id, .at, .gitleaks]]' "$SCAN_STATE"):$(cli findings acme/lost --json | jq -c '[.findings[].new] | unique')" '[["check-acme-lost-1700000500",1700000500,1]]:[false]'

# --- the fingerprints of before in the nightly state ---
c="$tmp/c.json"; jq -n --argjson o "$osv" '{osv:{items:[($o | .ids = ["A-1","A-2"]), ($o | .package = "many" | .ids = ["B-\(range(7))"])]}, semgrep:{items:[{rule:"r", file:"f.js", severity:"ERROR", message:"m|x"}], secrets:[]}, gitleaks:{items:[]}}' \
  | jq '.osv.items = [.osv.items[0], (.osv.items[1:] | .[0] + {ids: map(.ids[])})]' > "$c"
old='{"repos":{"acme/web":{"seen":["osv|package-lock.json|lodash|4.0.0|A-1","osv|package-lock.json|many|4.0.0|B-0,B-1,B-2,B-3,B-4","osv|gone.json|x|1|C-1","sg|r|f.js|m|x"],"leaks":["lk|a|b|c"]}}}'
new="$(ng_migrate_fp acme/web "$c" <<<"$old")"
expect "yesterday's findings are still known; an advisory that is new is news" "$(ng_prints "$c" | jq -c --argjson s "$new" "$NG_JQ"'($s.repos["acme/web"].seen | set) as $k | [(.osv[], .code[]) | select(known($k) | not) | .fp]')" '["osv|package-lock.json|npm|lodash|4.0.0"]'
expect "a package the check does not name stays as it was" "$(jq -c '[.repos["acme/web"] | (.seen | index("osv|gone.json|x|1|C-1") != null), .leaks]' <<<"$new")" '[true,["lk|a|b|c"]]'
expect "the second time changes nothing" "$(ng_migrate_fp acme/web "$c" <<<"$new")" "$new"

# --- no caps ---
jq -n '{osv:{items:[]}, semgrep:{items:[range(200) | {rule:"r\(.)", file:"a.js", line:1, severity:"ERROR", message:("m" * 400)}]}}' > "$SCAN_DIR/checks/big.json"
expect "all findings go into the prompt, messages shortened" "$(ck_findings_prompt big | grep -c '^- a.js:1: r[0-9]* (ERROR): m\{300\}$')" "200"
jq -n '{osv:{items:[]}, semgrep:{items:[range(2000) | {rule:"r\(.)", file:"a.js", line:1, severity:"ERROR", message:("m" * 400)}]}}' > "$SCAN_DIR/checks/big.json"
p="$(ck_findings_prompt big)"; expect "more than one prompt holds: said, not cut off" "$([ "${#p}" -lt 100000 ] && echo fits):$(grep -c 'more did not fit' <<<"$p")" "fits:1"
exit "$fails"
