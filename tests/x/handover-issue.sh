#!/bin/bash
# deploys handover --issue: the note as an issue, only with --yes and only in a private repository.
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
mkdir "$tmp/bin"; cat > "$tmp/bin/gh" <<'G'
#!/bin/bash
case "$*" in *POST*) printf '%s\n' "$*" >> "$GH_LOG"; echo "https://github.example/acme/notes/issues/5" ;; *repos/acme/notes*) echo true ;; *repos/acme/open*) echo false ;; *) exit 1 ;; esac
G
chmod +x "$tmp/bin/gh"; export PATH="$tmp/bin:$PATH" GH_LOG="$tmp/log"
jq -nc '{at:(now - 600 | floor | todate), platform:"Vercel", name:"shop-web", result:"failed", seconds:null, detail:"token=ghp_0123456789abcdefghijklmnopqrstuvwxyz"}' > "$DEPLOYS_JOURNAL"
out="$(cli handover --no-budget --issue acme/notes)"
has "says what it would write" "$out" "Would open this as an issue in acme/notes"; has "with the note" "$out" "shop-web"
expect "nothing without --yes" "$([ -e "$GH_LOG" ] && echo sent)" ""
has "a public repository is refused" "$(cli handover --no-budget --issue acme/open --yes 2>&1)" "not a private repository"
expect "still nothing sent" "$([ -e "$GH_LOG" ] && echo sent)" ""
expect "--yes: the address of the issue" "$(cli handover --no-budget --issue acme/notes --yes)" "https://github.example/acme/notes/issues/5"
has "the note is in it" "$(cat "$GH_LOG")" "shop-web"
case "$(cat "$GH_LOG")" in *ghp_0123*) fail "a key is masked" "found" ;; *) ok "a key is masked" ;; esac
[ "$fails" = 0 ]
