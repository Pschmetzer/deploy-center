# shellcheck shell=bash
# lib/x-leaks.sh — the secrets the security check found: which are still in the code, which key is in several repos, and
# what you already replaced. No secret value is ever saved or shown.
#
#   deploys leaks [<owner/repo>] [--all] [--json]                        what is open; --all: replaced and no-key ones too
#   deploys leaks mark <owner/repo> <rule> <file> replaced|no-key|open   your verdict on the hits of a rule in a file
#
# gitleaks reads the whole history. Each hit gets: inHead (the same rule still hits that file in today's code), example
# (the path looks like a test, a fixture or docs) and key: a keyed hash (HMAC, the key stays in leaks-hash.key on this Mac),
# the same for the same secret, so one key in three repos is seen as one. Verdicts: leaks-state.json.
# Sourced by deploys; uses ck_has, ck_limit, SCAN_DIR, atomic_write, job_lock_wait and require_write.
# x-command: leaks | The secrets the security check found: still in the code, in several repos, replaced (no value is shown) | deploys leaks [<owner/repo>] [--all] [--json] | mark <owner/repo> <rule> <file> replaced|no-key|open

leaks_file() { echo "$CONFIG_DIR/leaks-state.json"; }
leaks_state() { { [ -s "$(leaks_file)" ] && jq -c 'objects | {items: (.items // {})}' "$(leaks_file)" 2>/dev/null; } || echo '{"items":{}}'; }
leaks_hash_key() {  # the path of the key; made once, readable for this user only
  local k="$CONFIG_DIR/leaks-hash.key"
  if [ ! -s "$k" ]; then ( umask 077; od -An -N32 -tx1 /dev/urandom | tr -d ' \n' > "$k.$$" && mv "$k.$$" "$k" ) || return 1; fi
  echo "$k"
}

# ck_leaks_reduce <key file>: gitleaks JSON with values on stdin; rule, file, line, commit and the keyed hash on stdout.
ck_leaks_reduce() {
  perl -MJSON::PP -MDigest::SHA=hmac_sha256_hex -e '
    open my $k, "<", $ARGV[0] or exit 1; my $key = <$k>; local $/; my $in = <STDIN>;
    my $d = eval { decode_json($in =~ /\S/ ? $in : "[]") }; exit 1 unless ref $d eq "ARRAY";
    print encode_json([map { my $v = $_->{Secret} // ""; utf8::encode($v);
      { RuleID => $_->{RuleID}, File => $_->{File}, StartLine => $_->{StartLine}, Commit => $_->{Commit}, Key => $v eq "" ? undef : substr(hmac_sha256_hex($v, $key), 0, 16) } } @$d]);' "$1" 2>/dev/null
}

ck_gitleaks() {
  ck_has gitleaks || { echo '{"status":"missing","count":0,"items":[]}'; return; }
  local out="" rc=0 head="[]" key
  # The values go through a pipe into the hash and nowhere else. Where that is not possible: redacted, without a hash.
  if key="$(leaks_hash_key)" && perl -MJSON::PP -MDigest::SHA -e 1 2>/dev/null; then
    out="$(cd "$1" && { ck_limit gitleaks git --no-banner --report-format json --report-path - --exit-code 2 . 2>/dev/null || [ $? = 2 ]; } | ck_leaks_reduce "$key")" || out=""
  fi
  [ -n "$out" ] || out="$(cd "$1" && ck_limit gitleaks git --redact --no-banner --report-format json --report-path - --exit-code 2 . 2>/dev/null)" || rc=$?
  case "$rc" in 0|2) ;; *) jq -nc --arg e "gitleaks exited $rc" '{status:"error", count:0, items:[], error:$e}'; return ;; esac
  # Older gitleaks versions have no "dir": then inHead stays unknown.
  head="$(cd "$1" && { ck_limit gitleaks dir --redact --no-banner --report-format json --report-path - --exit-code 2 . 2>/dev/null || [ $? = 2 ]; } | jq -c '[.[]? | "\(.RuleID)|\(.File | ltrimstr("./"))"] | unique')" || head=null
  printf '%s' "${out:-[]}" | jq -ec --argjson head "${head:-null}" '($head // [] | map({key: ., value: true}) | from_entries) as $h
    | [.[] | {rule:.RuleID, file:.File, line:.StartLine, commit:((.Commit // "")[0:7])}
        + (if .Key then {key: .Key} else {} end)
        + (if $head == null then {} else {inHead: ($h["\(.RuleID)|\(.File)"] // false)} end)
        + (if .File | test("(^|/)(tests?|__tests__|spec|fixtures?|examples?|mocks?|docs?|samples?)/|\\.(test|spec|example|sample)\\.|\\.example$|\\.md$"; "i") then {example: true} else {} end)]
    | unique | sort_by(.file, .line) | {status:(if length > 0 then "found" else "clean" end), count:length, items:.}' 2>/dev/null \
    || echo '{"status":"error","count":0,"items":[],"error":"gitleaks: unreadable output"}'
}

# Every hit of the newest check of each repo, with its verdict: one JSON array.
leaks_all() {
  local f files=() id
  while IFS= read -r id; do f="$SCAN_DIR/checks/$id.json"; [ -s "$f" ] && files+=("$f"); done \
    < <(jq -r '[.checks[]? | select(.status == "done")] | group_by(.repo | ascii_downcase) | map(max_by(.at))[].id' "$CONFIG_DIR/scan.json" 2>/dev/null)
  [ "${#files[@]}" -gt 0 ] || { echo '[]'; return 0; }
  jq -s -c --slurpfile st <(leaks_state) '($st[0].items) as $v
    | [.[] | .repo as $r | ((.gitleaks.items // []) + (.semgrep.secrets // []))[] | {repo: $r} + . + {state: ($v["\($r | ascii_downcase)|\(.rule)|\(.file)"].state // "open"), marked: ($v["\($r | ascii_downcase)|\(.rule)|\(.file)"].at // null)}]
    | ([.[] | select(.key) | {key, repo}] | unique | group_by(.key) | map({key: .[0].key, value: map(.repo)}) | from_entries) as $where
    | map(if .key and ($where[.key] | length) > 1 then . + {alsoIn: ($where[.key] - [.repo])} else . end)' "${files[@]}"
}

x_leaks_main() {
  local repo="" all=0 out key
  if [ "${1:-}" = mark ]; then
    [ "$#" = 5 ] || die_usage "deploys leaks mark <owner/repo> <rule> <file> replaced|no-key|open"
    case "$5" in replaced|no-key|open) ;; *) die_usage "deploys leaks mark <owner/repo> <rule> <file> replaced|no-key|open" ;; esac
    require_write "leaks mark"
    [ "$(leaks_all | jq --arg r "$2" --arg u "$3" --arg f "$4" 'any(.[]; (.repo | ascii_downcase) == ($r | ascii_downcase) and .rule == $u and .file == $f)')" = true ] || die "The newest check of $2 has no such hit."
    key="$(printf '%s' "$2" | tr 'A-Z' 'a-z')|$3|$4"; mkdir -p "$CONFIG_DIR/locks"; json_keep "$(leaks_file)"
    job_lock_wait "$CONFIG_DIR/locks/leaks" 30 || die "leaks-state.json is locked."
    leaks_state | jq -c --arg k "$key" --arg s "$5" --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" 'if $s == "open" then del(.items[$k]) else .items[$k] = {state: $s, at: $at} end' | atomic_write "$(leaks_file)"
    job_unlock "$CONFIG_DIR/locks/leaks"; echo "Marked: $5."; return 0
  fi
  while [ "$#" -gt 0 ]; do case "$1" in --json) json=1 ;; --all) all=1 ;; -*) die_usage "deploys leaks [<owner/repo>] [--all] [--json]" ;; *) repo="$1" ;; esac; shift; done
  out="$(leaks_all | jq -c --arg r "$repo" --argjson a "$all" '[.[] | select(($r == "" or (.repo | ascii_downcase) == ($r | ascii_downcase)) and ($a == 1 or .state == "open"))]
    | sort_by([(.inHead | not), (.example // false), .repo, .file])')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  jq -r '"\(length) hit(s), \([.[] | select(.inHead == true)] | length) still in the code, \([.[] | select(.example)] | length) look like examples",
    (.[] | "  \(.repo)  \(.rule)  \(.file):\(.line)" + (if .inHead then "  still there" else "" end) + (if .example then "  example?" else "" end)
      + (if .alsoIn then "  same key in " + (.alsoIn | join(", ")) else "" end) + (if .state != "open" then "  \(.state)" else "" end))' <<<"$out"
}
