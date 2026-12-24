#!/bin/bash
# deploys compliance (lib/x-compliance.sh): the control check and the evidence folder. Made-up projects, no network.
. "$(dirname "$0")/lib.sh"
export DEPLOYS_NO_GITHUB=1
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d' ' -f1; else shasum -a 256 | cut -d' ' -f1; fi; }
# A journal with a hash chain, as journal_add writes it: prevHash is the SHA-256 of the line before with its newline.
jline() {  # jline <at> <name> <result> [by]
  local prev=""
  [ ! -s "$DEPLOYS_JOURNAL" ] || prev="$(tail -n 1 "$DEPLOYS_JOURNAL" | sha)"
  jq -nc --arg at "$1" --arg n "$2" --arg r "$3" --arg by "${4:-}" --arg h "$prev" \
    '{at:$at, platform:"Vercel", name:$n, result:$r, seconds:null, detail:""} + (if $by == "" then {} else {by:$by} end) + {prevHash:(if $h == "" then null else $h end)}' >> "$DEPLOYS_JOURNAL"
}
now="$(date +%s)"
iso() { jq -rn --argjson t "$1" '$t | todate'; }

# Nothing at all: no team config, no journal.
j="$(cli compliance --json)"
expect "empty: no failure" "$(jq -r '.counts.fail // 0' <<<"$j")" "0"
expect "empty: approvals is info" "$(jq -r '.controls[] | select(.id == "change.approvals") | .status' <<<"$j")" "info"
expect "empty: no journal" "$(jq -r '.controls[] | select(.id == "journal.chain") | .detail' <<<"$j")" "No journal yet."
cli compliance >/dev/null; expect "empty: exit 0" "$?" "0"

# Two projects: shop needs an approval (that expires), blog does not.
printf '{"projects":{"shop":{"approvals":1,"approvalsValidHours":24},"blog":{"approvals":0}}}' > "$DEPLOYS_CONFIG/overrides.json"
jline "$(iso $((now - 7200)))" shop live dev-one
jline "$(iso $((now - 3600)))" shop live dev-one
jline "$(iso $((now - 1800)))" blog live
jline "$(iso $((now - 900)))" shop failed dev-two
# The team journal: an approval right before the first shop deploy; nothing near the second.
printf '{"at":%s,"kind":"approved","project":"shop","platform":"vercel","sha":"3f2a9c1","by":"dev-one","need":1,"approvals":[{"user":"dev-two","via":"review"}]}\n' "$((now - 7260))" > "$DEPLOYS_CONFIG/team-journal.jsonl"
printf '{"at":%s,"kind":"forced","project":"shop","platform":"vercel","sha":"9b1d2e4","by":"dev-one","need":1,"approvals":[],"reason":"hotfix for the checkout"}\n' "$((now - 86400 * 3))" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
j="$(cli compliance --json)"
st() { jq -r --arg i "$1" '.controls[] | select(.id == $i) | .status' <<<"$j"; }
expect "approvals: one of two projects" "$(st change.approvals)" "warn"
expect "approvals: blog named" "$(jq -c '.controls[] | select(.id == "change.approvals") | .items' <<<"$j")" '["blog"]'
expect "approvals expire" "$(st change.approvals-expire)" "ok"
expect "no freeze: info" "$(st change.freeze)" "info"
expect "chain holds" "$(st journal.chain)" "ok"
expect "no copy yet" "$(st journal.backup)" "warn"
expect "who: one line without by" "$(st journal.who)" "warn"
expect "forced: one" "$(st change.forced)" "warn"
has "forced: the reason is listed" "$(jq -r '.controls[] | select(.id == "change.forced") | .items[0]' <<<"$j")" "hotfix for the checkout"
expect "unapproved: the second shop deploy" "$(st change.unapproved)" "fail"
expect "unapproved: one item" "$(jq -r '.controls[] | select(.id == "change.unapproved") | .items | length' <<<"$j")" "1"
has "controls are named" "$(jq -r '.controls[] | select(.id == "change.unapproved") | .controls | join(",")' <<<"$j")" "SOC 2 CC8.1"
cli compliance >/dev/null; expect "a failed control: exit 1" "$?" "1"
cli compliance --exit-zero >/dev/null; expect "--exit-zero: exit 0" "$?" "0"
t="$(cli compliance)"
has "text: status and title" "$t" "FAIL Production deploys with a recorded approval"
has "text: not a certification" "$t" "not a certification"
# The same rule as audit gaps: an approval of another commit does not count for a deploy.
cp "$DEPLOYS_JOURNAL" "$tmp/journal.keep"
printf '{"at":"%s","platform":"Vercel","name":"shop","result":"live","sha":"0000aaa111"}\n' "$(iso $((now - 7230)))" > "$DEPLOYS_JOURNAL"
expect "unapproved: another commit" "$(cli compliance --json | jq -r '.controls[] | select(.id == "change.unapproved") | .status')" "fail"
sed -i.bak 's/0000aaa111/3f2a9c1def/' "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_JOURNAL.bak"
expect "approved: the same commit, long form" "$(cli compliance --json | jq -r '.controls[] | select(.id == "change.unapproved") | .status')" "ok"
cp "$tmp/journal.keep" "$DEPLOYS_JOURNAL"
# Outside the period nothing counts.
j="$(cli compliance --days 1 --json)"
expect "--days 1: the forced deploy of 3 days ago is out" "$(st change.forced)" "ok"

# A changed line breaks the chain.
cp "$DEPLOYS_JOURNAL" "$tmp/journal.good"
sed -i.bak '2s/dev-one/dev-six/' "$DEPLOYS_JOURNAL"; rm -f "$DEPLOYS_JOURNAL.bak"
j="$(cli compliance --json)"
expect "a changed line: chain fails" "$(st journal.chain)" "fail"
cp "$tmp/journal.good" "$DEPLOYS_JOURNAL"

# A recent copy.
cli journal backup >/dev/null 2>&1
j="$(cli compliance --json)"
expect "a fresh copy: ok" "$(st journal.backup)" "ok"

# Evidence.
cli compliance evidence --dir "$tmp/ev" --seed 7 >/dev/null; expect "evidence: exit 0" "$?" "0"
for f in README.txt journal.csv journal-verify.json team-journal.jsonl team-config.json controls.json sample.csv; do
  [ -s "$tmp/ev/$f" ] && ok "evidence: $f" || fail "evidence: $f" "missing or empty"
done
expect "evidence: README hashes match" "$(cd "$tmp/ev" && sed -n 's/^\([0-9a-f]\{64\}\)  \(.*\)$/\1  \2/p' README.txt | { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -c --quiet; else sha256sum -c --quiet; fi; } >/dev/null 2>&1; echo $?)" "0"
expect "evidence: files are 0600" "$(find "$tmp/ev" -type f ! -perm 600 | wc -l | tr -d ' ')" "0"
expect "evidence: sample has the header and 3 deploys" "$(wc -l < "$tmp/ev/sample.csv" | tr -d ' ')" "4"
has "evidence: a sampled shop deploy is approved by dev-two" "$(cat "$tmp/ev/sample.csv")" '"shop","dev-one","yes","yes","dev-two"'
expect "evidence: the rules that applied" "$(jq -c '.projects.shop.approvals.value' "$tmp/ev/team-config.json")" "1"
cli compliance evidence --dir "$tmp/ev2" --seed 7 >/dev/null
expect "evidence: the same seed picks the same deploys" "$(cmp -s "$tmp/ev/sample.csv" "$tmp/ev2/sample.csv"; echo $?)" "0"
cli compliance evidence --dir "$tmp/ev" >/dev/null 2>&1; expect "evidence: a folder with files is refused" "$?" "1"
cli compliance evidence >/dev/null 2>&1; expect "evidence: no --dir: exit 2" "$?" "2"
cli compliance --days x >/dev/null 2>&1; expect "--days x: exit 2" "$?" "2"
cli compliance nonsense >/dev/null 2>&1; expect "an unknown word: exit 2" "$?" "2"
# A secret in a --force reason does not reach the evidence.
printf '{"at":%s,"kind":"forced","project":"shop","by":"dev-one","need":1,"approvals":[],"reason":"key ghp_abcdefghijklmnopqrstuvwxyz0123456789 leaked"}\n' "$now" >> "$DEPLOYS_CONFIG/team-journal.jsonl"
cli compliance evidence --dir "$tmp/ev3" >/dev/null
case "$(cat "$tmp/ev3/team-journal.jsonl")" in *ghp_abcdefghijklmnop*) fail "evidence: reasons masked" "the token is in team-journal.jsonl" ;; *) ok "evidence: reasons masked" ;; esac
case "$(cat "$tmp/ev3/breakglass.json")" in *ghp_abcdefghijklmnop*) fail "evidence: break-glass masked" "the token is in breakglass.json" ;; *) ok "evidence: break-glass masked" ;; esac
for f in team-journal-verify.json breakglass.json tickets.json; do
  [ -s "$tmp/ev3/$f" ] && ok "evidence: $f" || fail "evidence: $f" "missing or empty"
done
has "evidence: the extra files are in README.txt" "$(cat "$tmp/ev3/README.txt")" "breakglass.json"
expect "evidence: README hashes match with the extra files" "$(cd "$tmp/ev3" && sed -n 's/^\([0-9a-f]\{64\}\)  \(.*\)$/\1  \2/p' README.txt | { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -c --quiet; else sha256sum -c --quiet; fi; } >/dev/null 2>&1; echo $?)" "0"
cli compliance evidence --dir "$tmp/ev4" --tar >/dev/null; expect "evidence --tar: one file" "$(tar -tzf "$tmp/ev4.tar.gz" | grep -c 'ev4/README.txt')" "1"
has "listed in more" "$(cli more)" "compliance"
# The GitHub parts, with a stand-in gh and stand-ins for the branch check and the team repos.
mkdir -p "$tmp/ghev/bin" "$tmp/ghev/out"
printf '#!/bin/bash\ncase "$2" in */commits\\?path=deploy-center.json*) echo "[{\\"sha\\":\\"abc\\",\\"title\\":\\"approvals: 2\\"}]" ;; *) echo "[]" ;; esac\n' > "$tmp/ghev/bin/gh"
printf '#!/bin/bash\necho "{\\"repos\\":[]}"\n' > "$tmp/ghev/bin/bpr"
chmod +x "$tmp/ghev/bin/gh" "$tmp/ghev/bin/bpr"
names="$(PATH="$tmp/ghev/bin:$PATH" DEPLOYS_NO_GITHUB='' DEPLOYS_LIB=1 bash -c '. ./deploys 2>/dev/null; set +e; . lib/x-compliance.sh
  SELF="$1"; team_repo_list() { echo acme/shop; }; compliance_github "$2" 2026-01-01' _ "$tmp/ghev/bin/bpr" "$tmp/ghev/out")"
expect "evidence: branch protection and team file commits" "$(echo $names)" "branch-protection.json team-file-changes.json"
expect "evidence: the team file's commits, per repo" "$(jq -c '[.[] | [.repo, .path, .commits[0].sha]]' "$tmp/ghev/out/team-file-changes.json")" '[["acme/shop","deploy-center.json","abc"]]'
exit "$fails"
