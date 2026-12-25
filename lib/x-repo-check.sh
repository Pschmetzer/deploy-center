# shellcheck shell=bash
# lib/x-repo-check.sh — `deploys repo-check`: the seven checks of the projects' GitHub repos in one run.
#
#   deploys repo-check [--markdown] [--exit-zero] [--json]
#
# Runs `deploys vulns`, `scan-alerts`, `branch-protection`, `actions-audit`, `runtimes`, `repo-hygiene` and `bot-prs`
# side by side and prints one line per check with what needs a look. Problems are what each check exits 1 on: open
# security alerts, a leaked secret or a critical or high code alert, an unprotected default branch, a risky workflow,
# a runtime past or near its end of support; hygiene and bot pull requests only inform. A repo a check could not read is
# named in its line. --markdown: the same as a
# Markdown list to paste. --json: {vulns, scan, branches, actions, runtimes, hygiene, botPrs, problems, failed}, each
# the check's own JSON (null when it could not run). Exit 1 when one found a problem, else 3 when a check could not run
# (--exit-zero: 0 all the same).
# Reads only. Sourced by deploys; uses SELF, die_usage, json.
# x-command: repo-check | the security-alert, secret and code scanning, branch-protection, Actions, runtime, hygiene and bot pull request checks of the repos in one run | deploys repo-check [--markdown] [--exit-zero] [--json]

# repo_check_from <vulns> <scan> <branches> <actions> <runtimes> <hygiene> <botprs>: the combined JSON (each may be
# "null"). incomplete: a check did not run or a repo could not be read, so "no problem" is no all-clear. Pure.
repo_check_from() {
  jq -nc --argjson v "$1" --argjson s "$2" --argjson b "$3" --argjson a "$4" --argjson r "$5" --argjson h "$6" --argjson p "$7" \
    '{vulns: $v, scan: $s, branches: $b, actions: $a, runtimes: $r, hygiene: $h, botPrs: $p,
      problems: (($v.open // 0) + ($s.secrets // 0) + ($s.high // 0) + ($b.unprotected // 0) + ($a.problems // 0) + ($r.problems // 0)),
      failed: [("vulns", $v), ("scan-alerts", $s), ("branch-protection", $b), ("actions-audit", $a), ("runtimes", $r), ("repo-hygiene", $h), ("bot-prs", $p)]
        | [range(0; length; 2) as $k | select(.[$k + 1] == null) | .[$k]]}
    | .incomplete = ((.failed | length) > 0 or ([$v, $b, $a, $r, $h, $p | .unreadable // [] | length] | add) > 0
        or ($s != null and $s.readable == 0 and (($s.secretsOff // []) + ($s.codeOff // []) | length) > 0))'
}

# repo_check_lines <combined>: [{title, text, problem}] one per check. Pure.
repo_check_lines() {
  jq -c '
    def n($w): "\(.) \($w)\(if . == 1 then "" else "s" end)";
    def off($c): "could not run (deploys \($c))";
    # the repos a check could not read are named, and its line needs a look: what it says is about the others only
    def unread($repos; $why): ($repos // [] | unique) as $u | if ($u | length) == 0 then .
      else .problem = true | .text = "\($why): \($u | join(", ")); the rest: \(.text)" end;
    . as $all |
    [ ({title: "Security alerts", problem: ((.vulns.open // 0) > 0), text: (if .vulns == null then off("vulns") elif .vulns.open == 0 then "none open" else
          "\(.vulns.open) open (\([.vulns.repos[].counts.critical] | add // 0) critical, \([.vulns.repos[].counts.high] | add // 0) high): \([.vulns.repos[].repo] | join(", "))" end)} | unread($all.vulns.unreadable; "not readable")),
      ({title: "Scanning", problem: (((.scan.secrets // 0) + (.scan.high // 0)) > 0), text: (if .scan == null then off("scan-alerts") elif .scan.secrets + .scan.code == 0 then "no leaked secret, no code alert" else
          "\(.scan.secrets | n("leaked secret")), \(.scan.code | n("code alert"))\(if .scan.high > 0 then " (\(.scan.high) critical or high)" else "" end): \([.scan.repos[].repo] | join(", "))" end)} | unread(($all.scan.secretsOff // []) + ($all.scan.codeOff // []); "off or not readable")),
      ({title: "Branch protection", problem: ((.branches.unprotected // 0) > 0), text: (if .branches == null then off("branch-protection") elif .branches.unprotected == 0 then "every default branch protected" + (if .branches.partial > 0 then " (\(.branches.partial) without required reviews or checks)" else "" end) else
          "\(.branches.unprotected) unprotected: \([.branches.repos[] | select(.state == "unprotected") | .repo] | join(", "))" end)} | unread($all.branches.unreadable; "not readable")),
      ({title: "Actions", problem: ((.actions.problems // 0) > 0), text: (if .actions == null then off("actions-audit") elif .actions.problems == 0 then "no risky pattern\(if .actions.warnings > 0 then ", \(.actions.warnings | n("warning"))" else "" end)" else
          "\(.actions.problems | n("problem")), \(.actions.warnings | n("warning")): \([.actions.repos[] | select(.problems > 0) | .repo] | join(", "))" end)} | unread($all.actions.unreadable; "not readable")),
      ({title: "Runtimes", problem: ((.runtimes.problems // 0) > 0), text: (if .runtimes == null then off("runtimes") elif .runtimes.problems == 0 then "every pinned runtime supported" else
          "\(.runtimes.problems) past or near end of support" end)} | unread($all.runtimes.unreadable; "not readable")),
      ({title: "Hygiene", problem: false, text: (if .hygiene == null then off("repo-hygiene") elif (.hygiene.repos | length) == 0 then "no readable repo" else
          "\(.hygiene.complete) of \(.hygiene.repos | length) repo\(if (.hygiene.repos | length) == 1 then "" else "s" end) \(if (.hygiene.repos | length) == 1 then "has" else "have" end) README, LICENSE, SECURITY.md, CODEOWNERS, update config and .gitignore" end)} | unread($all.hygiene.unreadable; "not readable")),
      ({title: "Bot pull requests", problem: false, text: (if .botPrs == null then off("bot-prs") elif .botPrs.open == 0 then "none open" else
          "\(.botPrs.open) open, \(.botPrs.green) green\(if .botPrs.stale > 0 then ", \(.botPrs.stale) stale" else "" end)" end)} | unread($all.botPrs.unreadable; "not readable")) ]' <<<"$1"
}

repo_check_print() {
  repo_check_lines "$1" | jq -r '"Repo checks:", (.[] | "  \(.title | . + ("                   "[0:(18 - length)]))\(if .problem then "! " else "  " end)\(.text)")'
  [ "$(jq .incomplete <<<"$1")" != true ] || echo "Not everything could be read: this is no all-clear."
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Details: deploys vulns, scan-alerts, branch-protection, actions-audit, runtimes, repo-hygiene, bot-prs. Nothing was changed."
}

repo_check_markdown() {
  { jq -r '"## Repo checks: \(if .problems == 0 and .incomplete then "not everything could be read"
        else "\(.problems) problem\(if .problems == 1 then "" else "s" end)\(if .incomplete then ", not everything could be read" else "" end)" end)", ""' <<<"$1"
    repo_check_lines "$1" | jq -r '.[] | "- **\(.title)**\(if .problem then " (needs a look)" else "" end): \(.text)"'; }
}

x_repo_check_main() {
  local zero=0 md=0 t out v s b a r h p usage="Usage: deploys repo-check [--markdown] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --markdown) md=1 ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  t="$(mktemp -d)"
  trap_fn exit_rmrf "$t"
  x_share_all_json "$t"
  "$SELF" vulns --json --exit-zero > "$t/v" 2>"$t/v.err" &
  "$SELF" scan-alerts --json --exit-zero > "$t/s" 2>"$t/s.err" &
  "$SELF" branch-protection --json --exit-zero > "$t/b" 2>"$t/b.err" &
  "$SELF" actions-audit --json --exit-zero > "$t/a" 2>"$t/a.err" &
  "$SELF" runtimes --json --exit-zero > "$t/r" 2>"$t/r.err" &
  "$SELF" repo-hygiene --json > "$t/h" 2>"$t/h.err" &
  "$SELF" bot-prs --json > "$t/p" 2>"$t/p.err" &
  wait
  v="$(jq -c 'select(type == "object")' "$t/v" 2>/dev/null | head -n 1)" || true; [ -n "$v" ] || v=null
  s="$(jq -c 'select(type == "object")' "$t/s" 2>/dev/null | head -n 1)" || true; [ -n "$s" ] || s=null
  b="$(jq -c 'select(type == "object")' "$t/b" 2>/dev/null | head -n 1)" || true; [ -n "$b" ] || b=null
  a="$(jq -c 'select(type == "object")' "$t/a" 2>/dev/null | head -n 1)" || true; [ -n "$a" ] || a=null
  r="$(jq -c 'select(type == "object")' "$t/r" 2>/dev/null | head -n 1)" || true; [ -n "$r" ] || r=null
  h="$(jq -c 'select(type == "object")' "$t/h" 2>/dev/null | head -n 1)" || true; [ -n "$h" ] || h=null
  p="$(jq -c 'select(type == "object")' "$t/p" 2>/dev/null | head -n 1)" || true; [ -n "$p" ] || p=null
  # A platform one of them could not read: its repos are in none of the answers.
  if grep -h '^Error: could not read' "$t"/*.err 2>/dev/null | sort -u | grep . >&2; then x_partial; fi
  rm -rf "$t"; trap_pop
  out="$(repo_check_from "$v" "$s" "$b" "$a" "$r" "$h" "$p")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then repo_check_markdown "$out"; else repo_check_print "$out"; fi
  [ "$zero" = 1 ] && return 0
  [ "$(jq .problems <<<"$out")" = 0 ] || return 1
  # only a check that did not run: "alerts off" reads as unreadable for good on many repos, and is named in its line
  [ "$(jq '.failed | length' <<<"$out")" = 0 ] || return 3
}
