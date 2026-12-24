#!/bin/bash
# deploys journal-check (lib/x-journal-check.sh): a made-up journal with one problem of each kind.
. "$(dirname "$0")/lib.sh"
DEPLOYS_LIB=1 . ./deploys 2>/dev/null; set +e
now=1790000000; h=3600
at() { date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ; }
ln() { printf '{"at":"%s","platform":"vercel","name":"%s","result":"%s","detail":"x"}\n' "$(at "$1")" "$2" "$3"; }
good="$( ln $((now - 5*h)) web live; ln $((now - 4*h)) web failed; ln $((now - 4*h + 60)) api note )"
o="$(journal_check_from "$now" 50 <<<"$good")"
expect "a good journal has no problem" "$(jq -c '[.lines, .readable, .problems]' <<<"$o")" "[3,3,0]"
has "text: no problem" "$(journal_check_print f <<<"$o")" "No problem found."
bad="$(
  ln $((now - 5*h)) web live                                   # 1
  printf 'not json\n'                                          # 2 broken
  printf '\n'                                                  # 3 empty
  printf '{"at":"%s","platform":"vercel","result":"live"}\n' "$(at $((now - 4*h)))"   # 4 no name
  printf '{"at":"yesterday","platform":"vercel","name":"web","result":"live"}\n'      # 5 no ISO time
  ln $((now + 2*h)) web live                                   # 6 future
  ln $((now - 3*h)) web exploded                               # 7 unknown result
  ln $((now - 9*h)) web live                                   # 8 older than line 7 by 6 h
  ln $((now - 9*h)) web live                                   # 9 the same as line 8
  ln $((now - 9*h + 30)) api live                              # 10 30 s later: in order
)"
o="$(journal_check_from "$now" 50 <<<"$bad")"
expect "one problem of each kind, by line" "$(jq -c '[.list[] | [.line, .kind]]' <<<"$o")" '[[2,"broken"],[3,"empty"],[4,"missing"],[5,"time"],[6,"future"],[7,"result"],[8,"order"],[9,"double"]]'
expect "the counts" "$(jq -c '[.lines, .readable, .problems, .byKind.order]' <<<"$o")" "[10,8,8,1]"
expect "--limit 3" "$(journal_check_from "$now" 3 <<<"$bad" | jq -c '[.shown, .problems]')" "[3,8]"
txt="$(journal_check_from "$now" 3 <<<"$bad" | journal_check_print f)"
has "text: a line" "$txt" "line 4: missing: no \"name\""
has "text: more" "$txt" "… and 5 more (--limit)"
has "text: the sum" "$txt" "8 problem(s):"
has "cli: no journal yet" "$(cli journal-check)" "empty or not there yet"
cli journal-check --limit 0 >/dev/null 2>&1; expect "cli: --limit 0 refused" "$?" "2"
cli journal-check --bad >/dev/null 2>&1; expect "cli: unknown option, usage" "$?" "2"
echo "$good" > "$DEPLOYS_JOURNAL"; cli journal-check >/dev/null 2>&1; expect "cli: a good journal exits 0" "$?" "0"
echo "$bad" > "$DEPLOYS_JOURNAL"; cli journal-check >/dev/null 2>&1; expect "cli: a bad one exits 1" "$?" "1"
expect "cli: --json names the file" "$(cli journal-check --json | jq -r '.file == env.DEPLOYS_JOURNAL')" "true"
expect "cli: the journal is not changed" "$(printf '%s\n' "$bad" | cmp - "$DEPLOYS_JOURNAL" >/dev/null && echo same)" "same"
# Every result lib/ writes is known: journal_add and journal_cli, and the PR run's events (a "pushed" one is journalled as resolved, updated or fixed).
written="$( { grep -hE 'journal_(add|cli) ' deploys lib/*.sh | grep -v '^[[:space:]]*#' | sed 's|declare -F journal_add >/dev/null||' | sed -nE 's/.*journal_(add|cli) ("\$[^"]*"|"[^"]*"|[^" ]+) ("\$\([^)]*\)[^"]*"|"[^"]*"|[^" ]+) ([a-z][a-z-]*)( .*|$)/\4/p'
  grep -hoE '(prs_event [a-z]+|prs_tc_pass) "\$[^ ]+" "?[a-z]+' lib/*.sh | awk '{w=$NF; gsub(/"/,"",w); if (w == "pushed") w = ($2 == "fix" ? "fixed" : $2 == "resolve" ? "resolved" : "updated"); print w}'; } | sort -u)"
expect "the search sees the writers" "$(grep -cxE 'ended|ok|migration-resolved|check-removed|resolved|fixed|red|handed|stalled' <<<"$written")" "9"
expect "every result the CLI writes is known" "$(jq -Rsc --argjson k "$JOURNAL_RESULTS" 'split("\n") - [""] - $k' <<<"$written")" "[]"
has "more lists it" "$(cli more)" "journal-check"
exit "$fails"
