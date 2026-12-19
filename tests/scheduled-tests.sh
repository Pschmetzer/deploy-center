#!/bin/bash
# tests/scheduled-tests.sh — examples/scheduled (all off, read-only) and examples/claude-session-start.sh (context only).
set -u
. "$(dirname "$0")/isolate.sh"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"; trap 'rm -rf "$T" "$HOME"' EXIT
fail=0; ok() { echo "ok: $1"; }; bad() { echo "FAIL: $1"; fail=1; }
S="$ROOT/examples/scheduled"
for f in "$S"/*.plist; do
  grep -q '<key>Disabled</key><true/>' "$f" && ok "$(basename "$f"): Disabled" || bad "$(basename "$f") is not disabled"
done
[ "$(ls "$S"/*.plist | wc -l | tr -d ' ')" -ge 4 ] && ok "the launchd templates" || bad "plist count"
for f in "$S"/*.sh "$ROOT/examples/claude-session-start.sh"; do bash -n "$f" && ok "$(basename "$f"): syntax" || bad "$(basename "$f"): syntax"; done
# nothing in them can delete, end or deploy: no rm, kill, --yes, deploy, rollback outside comments
code="$(cat "$S"/*.sh "$ROOT/examples/claude-session-start.sh" | grep -v '^[[:space:]]*#')"
if printf '%s' "$code" | grep -Eq '(^|[^a-z-])(rm|kill|pkill|killall)[[:space:]]+-|--yes|dc (deploy|rollback)|deploy-changed|git push'; then bad "a script holds a deleting, ending or deploying command"; else ok "no deleting, ending or deploying command in the scripts"; fi
# a run with a stand-in deploys: the calls it makes
mkdir -p "$T/bin" "$T/cfg"; : > "$T/calls"
cat > "$T/bin/deploys" <<D
#!/bin/bash
echo "\$*" >> "$T/calls"
case "\$1" in
  sys-watch) if [ "\${2:-}" = --json ] || [ "\${3:-}" = --json ]; then echo '{"status":"warn","suggestions":[{"text":"x"}]}'; else echo "Computer: WARN"; fi ;;
  stuck-checks) if [ "\${2:-}" = --json ]; then echo '{"limitMin":30,"stuck":[{"pid":5}]}'; else echo "stuck 5"; fi ;;
  evening) echo "evening report" ;;
esac
D
chmod +x "$T/bin/deploys"
export PATH="$T/bin:$PATH" DEPLOYS_CONFIG="$T/cfg"
bash "$S/nightly-check.sh" && ok "nightly-check runs" || bad "nightly-check failed"
ls "$T/cfg/reports"/nightly-*.txt >/dev/null 2>&1 && ok "it wrote its report" || bad "no report"
grep -q '^notify Nightly check: computer warn, 1 stuck' "$T/calls" && ok "a not-ok computer and a stuck run: one notice" || bad "calls: $(cat "$T/calls")"
grep -q '^notify check' "$T/calls" && ok "notify check is called" || bad "no notify check"
! grep -q -- '--yes' "$T/calls" && ok "no --yes anywhere" || bad "--yes was passed"
: > "$T/calls"; bash "$S/approvals-watch.sh"; grep -qx 'approvals --notify' "$T/calls" && ok "approvals-watch: approvals --notify, nothing else" || bad "approvals-watch: $(cat "$T/calls")"
: > "$T/calls"; bash "$S/cleanup-proposal.sh"; grep -q '^notify Cleanup proposal: 1 suggestion' "$T/calls" && ok "cleanup-proposal: a proposal, one notice" || bad "cleanup: $(cat "$T/calls")"
: > "$T/calls"; bash "$S/daily-report.sh"; grep -q '^evening' "$T/calls" && ls "$T/cfg/reports"/day-*.txt >/dev/null 2>&1 && ok "daily-report: report file" || bad "daily-report"
: > "$T/calls"; bash "$S/overlap-watch.sh"; grep -qx 'overlap --notify' "$T/calls" && ok "overlap-watch: overlap --notify, nothing else" || bad "overlap-watch: $(cat "$T/calls")"
# the session-start hook
H="$ROOT/examples/claude-session-start.sh"
git init -q "$T/up" && git -C "$T/up" -c user.email=a@users.noreply.github.com -c user.name=a commit -q --allow-empty -m one
git clone -q "$T/up" "$T/work" 2>/dev/null; git -C "$T/up" branch -M main 2>/dev/null; git -C "$T/work" fetch -q origin 2>/dev/null
git -C "$T/work" checkout -q -b feature origin/main 2>/dev/null || git -C "$T/work" checkout -q -b feature
git -C "$T/up" -c user.email=a@users.noreply.github.com -c user.name=a commit -q --allow-empty -m two
git -C "$T/work" fetch -q origin
printf '#!/bin/bash\n[ "$1 $2" = "perf status" ] && echo "Mac: ok"\n[ "$1" = prs ] && echo "{\\"summary\\":{\\"conflicts\\":2}}"\nexit 0\n' > "$T/bin/deploys"
out="$(cd "$T/work" && bash "$H" </dev/null)"; rc=$?
[ "$rc" = 0 ] && ok "session-start exits 0" || bad "rc $rc"
case "$out" in *"1 commit(s) behind origin/main"*) ok "behind origin/main is said" ;; *) bad "behind: $out" ;; esac
case "$out" in *"Mac: ok"*) ok "perf status is in the context" ;; *) bad "perf: $out" ;; esac
case "$out" in *conflicts*) bad "conflicts asked without the switch" ;; *) ok "conflicts only when asked for (network)" ;; esac
out="$(cd "$T/work" && DEPLOYS_SESSION_CONFLICTS=1 bash "$H" </dev/null)"
case "$out" in *"merge conflicts: 2"*) ok "conflicts with DEPLOYS_SESSION_CONFLICTS=1" ;; *) bad "conflicts: $out" ;; esac
before="$(git -C "$T/work" status --porcelain; git -C "$T/work" rev-parse HEAD)"
(cd "$T/work" && bash "$H" </dev/null >/dev/null); [ "$before" = "$(git -C "$T/work" status --porcelain; git -C "$T/work" rev-parse HEAD)" ] && ok "git state unchanged" || bad "git state changed"
out="$(cd "$T" && PATH=/usr/bin:/bin bash "$H" </dev/null)"; [ $? = 0 ] && ok "outside a repo, without deploys: silent, exit 0 ($out)" || bad "outside repo"
exit "$fail"
