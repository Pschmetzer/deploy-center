#!/bin/bash
# Hardening of the CLI: more token formats in af_mask, masked errors and notifications, a journal whose end was cut off,
# plain-text keys in shell profiles, private temp files, one rule for the characters of a key. Fakes only.
. "$(dirname "${BASH_SOURCE[0]}")/isolate.sh"
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
exec </dev/null
fails=0
ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1: $2"; fails=$((fails+1)); }
expect() { [ "$2" = "$3" ] && ok "$1" || fail "$1" "expected [$3], got [$2]"; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export DEPLOYS_CONFIG="$tmp/config" HOME="$tmp/home" NO_COLOR=1 DEPLOYS_TESTING=1 DEPLOYS_JOURNAL="$tmp/journal.jsonl" TZ=UTC DEPLOYS_NOTIFY=0
mkdir -p "$HOME" "$DEPLOYS_CONFIG"
X1="xa""pp"; S1="sq0a""tp"; R1="r""8"; A1="s""k"   # prefixes of tokens, joined so that no line here looks like one
m() { ( DEPLOYS_LIB=1 . ./deploys; printf '%s\n' "$1" | af_mask ); }

# Corpus: every token shape is masked and its secret part is gone. Made-up values, and the prefix is joined here
# (P is the prefix, B the rest), so no line of this file looks like a real token to a scanner.
while IFS='|' read -r name pre rest; do
  tok="${pre}${rest}"
  out="$(m "x $tok y")"
  case "$out" in *"$tok"*) fail "mask: $name" "token still there: $out" ;; *"[masked]"*) ok "mask: $name" ;; *) fail "mask: $name" "no mask: $out" ;; esac
done <<'CORPUS'
Slack app-level|xa|pp-1-A0123456789-0123456789012-abcdef0123456789abcdef
Anthropic OAuth-style|s|k.eyJhbGciOiJIUzI1NiJ9abcdefgh
age secret key|AGE-SECRET|-KEY-1QQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQQ
Square access|sq0a|tp-abcdefghijklmnop1234
Square secret|sq0c|sp-abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG
Replicate|r|8_abcdefghijklmnopqrstuvwxyz0123456789
Slack bot (before)|xo|xb-123456789012-abcdefghijkl
GitHub (before)|gh|p_abcdefghijklmnopqrstuvwxyz0123456789
CORPUS
expect "mask: plain text stays" "$(m 'build finished in 12 s for alpha')" "build finished in 12 s for alpha"

# die and die_usage mask what they print and the JSON error.
out="$( (DEPLOYS_LIB=1 . ./deploys; die "Could not use ${X1}-1-A0123456789-0123456789012-abcdef0123456789abcdef") 2>&1 )"
case "$out" in *"${X1}-1-A0123"*) fail "die: masks a token" "$out" ;; *"Error: Could not use [masked]"*) ok "die: masks a token" ;; *) fail "die: masks a token" "$out" ;; esac
out="$( (DEPLOYS_LIB=1 . ./deploys; die_usage "Usage: deploys x ${S1}-abcdefghijklmnop1234") 2>&1 )"; rc=$?
case "$out" in *"${S1}-abcdef"*) fail "die_usage: masks a token" "$out" ;; *) ok "die_usage: masks a token" ;; esac
( DEPLOYS_LIB=1 . ./deploys; die "Usage: deploys y"; ) >/dev/null 2>&1; expect "die: Usage still exits 2" "$?" 2
out="$( (DEPLOYS_LIB=1 . ./deploys; die "mail me at someone@example.invalid") 2>&1 )"
expect "die: an address stays" "$out" "Error: mail me at someone@example.invalid"

# af_notify and run_notify: what goes to the screen and to the command of your own is masked.
cat > "$tmp/notify.sh" <<'SH'
#!/bin/bash
cat > "$NOTIFY_OUT"
SH
chmod +x "$tmp/notify.sh"
out="$( (export NOTIFY_OUT="$tmp/n1" DEPLOYS_NOTIFY_CMD="$tmp/notify.sh"; DEPLOYS_LIB=1 . ./deploys; af_notify "Autofix: p failed, log said ${R1}_abcdefghijklmnopqrstuvwxyz0123456789") )"
expect "af_notify: the screen text is masked" "$out" "Autofix: p failed, log said [masked]"
expect "af_notify: the command gets the masked text" "$(cat "$tmp/n1")" "Autofix: p failed, log said [masked]"
expect "af_notify: a plain text is unchanged" "$( (DEPLOYS_LIB=1 . ./deploys; af_notify "Autofix: alpha is fixed") )" "Autofix: alpha is fixed"

# The journal: a cut end shows in verify and in doctor.
J="$DEPLOYS_JOURNAL"; rm -f "$J" "$J.head"
for i in 1 2 3; do ( DEPLOYS_LIB=1 . ./deploys; journal_add vercel "p$i" started "n$i" ); done
expect "journal: three lines, head file written" "$(wc -l < "$J" | tr -d ' '):$([ -s "$J.head" ] && echo head)" "3:head"
expect "journal: head is private" "$(stat -c %a "$J.head" 2>/dev/null || stat -f %Lp "$J.head")" 600
bash deploys journal verify >/dev/null 2>&1; expect "journal verify: intact exits 0" "$?" 0
expect "journal verify --json: truncated false" "$(bash deploys journal verify --json | jq -r .truncated)" false
head -n 2 "$J" > "$J.x" && mv "$J.x" "$J"
out="$(bash deploys journal verify 2>&1)"; rc=$?
expect "journal verify: a cut end exits 1" "$rc" 1
case "$out" in *"cut off"*) ok "journal verify: says the end is cut off" ;; *) fail "journal verify: says the end is cut off" "$out" ;; esac
expect "journal verify --json: truncated true" "$(bash deploys journal verify --json | jq -r .truncated)" true
case "$(bash deploys doctor --text 2>&1)" in *"FIX  the end of the journal looks cut off"*) ok "doctor: the cut end is a FIX" ;; *) fail "doctor: the cut end is a FIX" "no line" ;; esac
# Lines the app added after ours are no cut (the app does not write the head).
rm -f "$J" "$J.head"; ( DEPLOYS_LIB=1 . ./deploys; journal_add vercel p1 started a )
last="$(tail -n 1 "$J")"; hash="$(printf '%s\n' "$last" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
printf '{"at":"2026-01-01T00:00:00Z","platform":"Vercel","name":"p2","result":"started","detail":"","prevHash":"%s"}\n' "$hash" >> "$J"
bash deploys journal verify >/dev/null 2>&1; expect "journal verify: a line added by the app is no cut" "$?" 0
# The app moved our last line into an archive: no cut. Gone from the archives too: a cut.
rm -f "$J" "$J.head" "$tmp"/journal-archive-*.jsonl; ( DEPLOYS_LIB=1 . ./deploys; journal_add vercel p1 started a )
last="$(tail -n 1 "$J")"; hash="$(printf '%s\n' "$last" | { sha256sum 2>/dev/null || shasum -a 256; } | cut -d' ' -f1)"
printf '{"at":"2026-01-01T00:00:00Z","platform":"Vercel","name":"p2","result":"started","detail":"","prevHash":"%s"}\n' "$hash" > "$J.new"
mv "$J" "$tmp/journal-archive-2026-01.jsonl"; mv "$J.new" "$J"
bash deploys journal verify >/dev/null 2>&1; expect "journal verify: our last line in an archive is no cut" "$?" 0
rm -f "$tmp"/journal-archive-*.jsonl
bash deploys journal verify >/dev/null 2>&1; expect "journal verify: our last line in no archive is a cut" "$?" 1
# The front of the file may be shortened by the app (our last line stays in it).
( DEPLOYS_LIB=1 . ./deploys; journal_add vercel p3 started c ); tail -n 2 "$J" > "$J.x" && mv "$J.x" "$J"
bash deploys journal verify >/dev/null 2>&1; expect "journal verify: a shortened front is no cut" "$?" 0
# The app's comments lie beside the journal: a backup takes them along.
echo '{"entry":"why"}' > "$tmp/journal-notes.json"
bash deploys journal backup --dir "$tmp/bk" >/dev/null 2>&1
expect "journal backup: the comments go along" "$(cat "$tmp/bk/journal-notes.json" 2>/dev/null)" '{"entry":"why"}'
# The app moves older lines into journal-archive-*.jsonl: they are history too.
arch="$(dirname "$J")/journal-archive-2020-01.jsonl"; printf '{"n":1}\n' > "$arch"
bash deploys journal backup --dir "$tmp/bk" >/dev/null 2>&1
expect "journal backup: the archives go along" "$(cat "$tmp/bk/journal-archive-2020-01.jsonl" 2>/dev/null)" '{"n":1}'
printf '{"n":2}\n' >> "$arch"; bash deploys journal backup --dir "$tmp/bk" >/dev/null 2>&1
expect "journal backup: a grown archive is copied again, --keep leaves it" "$(bash deploys journal backup --dir "$tmp/bk" --keep 1 >/dev/null 2>&1; wc -l < "$tmp/bk/journal-archive-2020-01.jsonl" | tr -d ' ')" 2
printf '{"n":1}\n' > "$arch"; bash deploys journal backup --dir "$tmp/bk" >/dev/null 2>&1
expect "journal backup: a cut-off archive keeps the good copy" "$(wc -l < "$tmp/bk/journal-archive-2020-01.jsonl" | tr -d ' ')" 2
bash deploys journal restore latest --dir "$tmp/bk" --yes --allow-broken >/dev/null 2>&1
expect "journal restore: a cut-off archive comes back" "$(wc -l < "$arch" | tr -d ' ')" 2
: > "$arch"; bash deploys journal restore latest --dir "$tmp/bk" --yes --allow-broken >/dev/null 2>&1
expect "journal restore: an emptied archive comes back" "$(wc -l < "$arch" | tr -d ' ')" 2
rm -f "$arch"; bash deploys journal restore latest --dir "$tmp/bk" --yes --allow-broken >/dev/null 2>&1
expect "journal restore: a missing archive comes back" "$(wc -l < "$arch" 2>/dev/null | tr -d ' ')" 2
rm -f "$arch" "$tmp/bk/journal-archive-2020-01.jsonl"
rm -f "$tmp/journal-notes.json"

# doctor: a key in plain text in a profile or .env (the name is said, never the value).
printf 'export PATH=$PATH:/x\nexport VERCEL_TOKEN=abcdefghijklmnop123456\nexport RENDER_API_KEY="$(op read x)"\n' > "$HOME/.zshrc"
printf "ANTHROPIC_API_KEY=${A1}-ant-abcdefghijklmnop\nPORT=3000\n" > "$HOME/.env"
out="$(bash deploys doctor --text 2>&1)"
case "$out" in *"WARN a key in plain text in ~/.zshrc: VERCEL_TOKEN"*) ok "doctor: a plain key in .zshrc" ;; *) fail "doctor: a plain key in .zshrc" "$(printf '%s' "$out" | grep -i plain)" ;; esac
case "$out" in *"~/.env: ANTHROPIC_API_KEY"*) ok "doctor: a plain key in .env" ;; *) fail "doctor: a plain key in .env" "$(printf '%s' "$out" | grep -i plain)" ;; esac
case "$out" in *abcdefghijklmnop*) fail "doctor: never prints a value" "value in output" ;; *) ok "doctor: never prints a value" ;; esac
case "$out" in *RENDER_API_KEY*) fail "doctor: a key read by a command is fine" "named" ;; *) ok "doctor: a key read by a command is fine" ;; esac
rm -f "$HOME/.zshrc" "$HOME/.env"
case "$(bash deploys doctor --text 2>&1)" in *"ok   no key in plain text"*) ok "doctor: clean profiles say ok" ;; *) fail "doctor: clean profiles say ok" "no ok line" ;; esac

# doctor: the age of a key in the keychain (a stand-in `security` answers with a modified date; no key is printed).
mkdir -p "$tmp/kbin"
cat > "$tmp/kbin/security" <<'SH'
#!/bin/bash
case "$*" in *"-s deploy-center-vercel"*) printf 'keychain: "/x"\n    "acct"<blob>="u"\n    "mdat"<timedate>=0x32303230303130313030303030305A00  "%s\\000"\n' "${FAKE_MDAT:-20200101000000Z}"; exit 0 ;; esac
exit 44
SH
chmod +x "$tmp/kbin/security"
case "$(PATH="$tmp/kbin:$PATH" bash deploys doctor --text 2>&1)" in *"WARN the vercel key was saved "*" days ago (more than 180)"*) ok "doctor: an old key in the keychain is a reminder to rotate it" ;; *) fail "doctor: an old key in the keychain is a reminder" "no WARN" ;; esac
case "$(PATH="$tmp/kbin:$PATH" FAKE_MDAT="$(date -u +%Y%m%d%H%M%S)Z" bash deploys doctor --text 2>&1)" in *"ok   keys in the keychain are younger than 180 days"*) ok "doctor: a new key is fine" ;; *) fail "doctor: a new key is fine" "no ok" ;; esac
case "$(PATH="$tmp/kbin:$PATH" DEPLOYS_KEY_MAX_AGE_DAYS=0 bash deploys doctor --text 2>&1)" in *"keychain are younger"*|*"key was saved"*) fail "doctor: DEPLOYS_KEY_MAX_AGE_DAYS=0 turns it off" "still there" ;; *) ok "doctor: DEPLOYS_KEY_MAX_AGE_DAYS=0 turns it off" ;; esac

# Temp files: TMPDIR if set, else a private folder of ours.
expect "tmp_base: TMPDIR wins" "$( (DEPLOYS_LIB=1 . ./deploys; TMPDIR="$tmp/t/" tmp_base) )" "$tmp/t"
d="$( (DEPLOYS_LIB=1 . ./deploys; unset TMPDIR; XDG_RUNTIME_DIR=""; x="$(tmp_base)"; printf "%s" "$x") )"
case "$d" in /tmp/deploys-*) expect "tmp_base: a private folder under /tmp" "$(stat -c %a "$d" 2>/dev/null || stat -f %Lp "$d")" 700 ;; /tmp) fail "tmp_base: a private folder" "fell back to /tmp" ;; *) fail "tmp_base: a private folder" "$d" ;; esac
f="$( (DEPLOYS_LIB=1 . ./deploys; unset TMPDIR; export XDG_RUNTIME_DIR=""; mktemp) )"; case "$f" in /tmp/deploys-*/deploys.*) ok "mktemp: made in the private folder" ;; *) fail "mktemp: made in the private folder" "$f" ;; esac; rm -f "$f"

# One rule for the characters of a key.
ks() { ( DEPLOYS_LIB=1 . ./deploys; key_shape_ok "$1" && echo yes || echo no ); }
expect "key_shape_ok: a token" "$(ks 'abcDEF123._-+/=')" yes
expect "key_shape_ok: FlyV1 header value" "$(ks 'FlyV1 fm2_abc')" yes
for bad in 'a b' "a'b" 'a"b' 'a\b' 'a;b' 'a#b' ''; do expect "key_shape_ok: [$bad] is refused" "$(ks "$bad")" no; done
expect "key_shape_ok: a control character is refused" "$(ks "$(printf 'a\tb')")" no
out="$(printf 'tok#en\n' | bash deploys render set-key 2>&1)"; case "$out" in *"does not look like a Render API key"*) ok "set-key: uses the rule" ;; *) fail "set-key: uses the rule" "$out" ;; esac

# Fuzz: 1000 random lines, long "a.a.a." runs and non-ASCII text. A pattern that backtracks quadratically takes
# minutes here; the planted token still has to come out masked, and no line may get lost.
awk -v seed=4711 'BEGIN { srand(seed); c = "abcXYZ019._=:\" -/"; n = length(c)
  for (l = 0; l < 1000; l++) { s = ""; m = int(rand() * 200); for (i = 0; i < m; i++) s = s substr(c, 1 + int(rand() * n), 1); print s }
  r = ""; for (i = 0; i < 2000; i++) r = r "a."
  for (l = 0; l < 50; l++) { print r; print "token" r "="; print "password: " r " ü€✓" } }' > "$tmp/fuzz.txt"
printf 'VERCEL_TOKEN=%s\n' fuzzplanted123 >> "$tmp/fuzz.txt"
t0=$SECONDS
( DEPLOYS_LIB=1 . ./deploys; af_mask ) < "$tmp/fuzz.txt" > "$tmp/fuzz.out"
took=$((SECONDS - t0))
[ "$took" -lt 30 ] && ok "fuzz: af_mask stays fast" || fail "fuzz: af_mask stays fast" "${took}s"
expect "fuzz: no line is lost" "$(wc -l < "$tmp/fuzz.out" | tr -d ' ')" "$(wc -l < "$tmp/fuzz.txt" | tr -d ' ')"
expect "fuzz: the planted token is masked" "$(grep -c fuzzplanted123 "$tmp/fuzz.out")" 0

echo; [ "$fails" = 0 ] && echo "hardening tests: all ok" || { echo "hardening tests: $fails failed"; exit 1; }
