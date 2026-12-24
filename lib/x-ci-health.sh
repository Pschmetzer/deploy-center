# shellcheck shell=bash
# lib/x-ci-health.sh — `deploys ci-health`: how the GitHub Actions workflows on each repo's default branch are doing.
#
#   deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]
#
# For each project's GitHub repo (or each --repo), the workflow runs on the default branch of the last --days days are
# read with gh (at most 300). Per workflow: its state now (the last finished run), since when it is red, the share of
# finished runs that passed, and flaky runs (a failure on a commit that later passed on the same commit, or a passed run that needed a re-run: run_attempt > 1).
# Red workflows first, then the lowest pass rate. Exit 1 when one is red now or a repo cannot be read
# (--exit-zero: 0 all the same). --json with --markdown: the JSON report with the table in "markdown".
# Reads only: nothing is re-run or cancelled. `deploys ci` gives the verdict of one commit, `ci-minutes` the time.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: ci-health | the GitHub Actions workflows on each repo's default branch: red now, pass rate, flaky re-runs | deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]

# cih_runs <owner/repo> <since YYYY-MM-DD>: {default, runs:[…]}; nothing when the repo cannot be read.
cih_runs() {
  local def page=1 out="[]" got e partial=false
  def="$(gh api "repos/$1" --jq .default_branch 2>/dev/null)" || return 0
  [ -n "$def" ] || return 0
  e="$(jq -rn --arg s "$def" '$s | @uri')"
  while [ "$page" -le 3 ]; do
    got="$(gh api "repos/$1/actions/runs?branch=$e&created=%3E%3D$2&per_page=100&page=$page" 2>/dev/null)" || { [ "$page" -gt 1 ] || return 0; partial=true; break; }
    got="$(jq -c '[.workflow_runs[]? | {name: (.name // "?"), wid: .workflow_id, status, conclusion, sha: .head_sha, attempt: (.run_attempt // 1), at: (.run_started_at // .created_at), url: .html_url}]' <<<"$got" 2>/dev/null)" || { [ "$page" -gt 1 ] || return 0; partial=true; break; }
    out="$(jq -c --argjson g "$got" '. + $g' <<<"$out")"
    [ "$(jq length <<<"$got")" -eq 100 ] || break
    page=$((page + 1))
    [ "$page" -le 3 ] || partial=true
  done
  jq -c --arg d "$def" --argjson p "$partial" '{default: $d, partial: $p, runs: .}' <<<"$out"
}

# cih_from <rows: [{repo, projects, default, runs}|{repo, projects, unreadable:true}]> <now> <days>: the report. Pure.
cih_from() {
  jq -c --argjson now "$2" --argjson days "$3" '
    def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
    def bad: .conclusion == "failure" or .conclusion == "timed_out" or .conclusion == "startup_failure";
    def finished: .status == "completed" and (.conclusion == "success" or bad);
    [ .[] | select(.unreadable | not) | . as $r
      | [ .runs | map(select(((.at | t) as $a | $a == null or $a >= $now - $days * 86400))) | group_by(.wid // .name)[] | (map(select(finished)) | sort_by(.at)) as $f
          | select(($f | length) > 0)
          | ($f | last) as $last
          | ([$f | to_entries[] | select(.value | bad | not) | .key] | last) as $lastok
          | {name: .[0].name, runs: ($f | length), passed: ([$f[] | select(bad | not)] | length),
             state: (if ($last | bad) then "red" else "green" end),
             redSince: (if ($last | bad) then ($f[(if $lastok == null then 0 else $lastok + 1 end)].at) else null end),
             flaky: (([$f[] | select(bad) | .sha as $s | .at as $a | select(any($f[]; .sha == $s and .at > $a and (bad | not)))] | length)
                     + ([$f[] | select((bad | not) and ((.attempt // 1) > 1))] | length)),
             lastUrl: $last.url}
          | . + {passRate: (.passed / .runs * 1000 | round / 10),
                 redHours: (if .redSince then ((($now - (.redSince | t)) / 3600) | floor) else null end)} ]
      | select(length > 0)
      | {repo: $r.repo, projects: $r.projects, default: $r.default, red: ([.[] | select(.state == "red")] | length),
         workflows: sort_by([(if .state == "red" then 0 else 1 end), .passRate, .name])} ] as $repos
    | {days: $days, repos: ($repos | sort_by([-.red, (.workflows[0].passRate), .repo])),
       red: ([$repos[].red] | add // 0), flaky: ([$repos[].workflows[].flaky] | add // 0),
       unreadable: [.[] | select(.unreadable) | .repo], partial: [.[] | select(.partial) | .repo]}' <<<"$1"
}


cih_print() {
  jq -r 'def ago: if . == null then "" elif . < 48 then "\(.)h" else "\(. / 24 | floor)d" end;
    if (.repos | length) == 0 and (.unreadable | length) > 0 then "No repo could be read: this is not an all-clear."
    elif (.repos | length) == 0 then "No workflow runs on the default branches in the last \(.days) day\(if .days == 1 then "" else "s" end)."
    else "CI on the default branches, last \(.days) day\(if .days == 1 then "" else "s" end): \(if .red > 0 then "\(.red) red now" elif (.unreadable | length) > 0 then "no red one in the repos that could be read" else "all green" end)\(if .flaky > 0 then ", \(.flaky) flaky run\(if .flaky == 1 then "" else "s" end)" else "" end)",
      (.repos[] | "  \(.repo) (\(.default))",
        (.workflows[] | "    \(if .state == "red" then "RED  " else "green" end)  \(.name)  \(.passRate)% of \(.runs) passed\(if .flaky > 0 then ", \(.flaky) flaky" else "" end)\(if .state == "red" then ", red for \(.redHours | ago): \(.lastUrl // "")" else "" end)"))
    end,
    (if (.unreadable | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end),
    (if (.partial | length) > 0 then "Not every run was read (the newest 300 at most): \(.partial | join(", "))" else empty end)' <<<"$1"
}

cih_markdown() {
  jq -r 'def ago: if . == null then "–" elif . < 48 then "\(.)h" else "\(. / 24 | floor)d" end;
    "## CI health (last \(.days) days)", "",
    if (.repos | length) == 0 then "No workflow runs on the default branches." else
    "| Repo | Workflow | State | Passed | Flaky |", "| --- | --- | --- | --- | --- |",
    (.repos[] | .repo as $r | .workflows[] | "| \($r) | \(.name) | \(if .state == "red" then "🔴 red for \(.redHours | ago)" else "🟢 green" end) | \(.passRate)% of \(.runs) | \(.flaky) |") end' <<<"$1"
}

x_ci_health_main() {
  local days=14 md=0 zero=0 repos="" list rows="[]" r ps x since now out usage="Usage: deploys ci-health [--days 14] [--repo <owner/repo>]... [--markdown] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 90 ] || die_usage "--days takes 1 to 90"; days=$((10#$days)); shift ;;
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --markdown) md=1 ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys ci-health reads the runs with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  since="$(jq -rn --argjson t "$((now - days * 86400))" '$t | strftime("%Y-%m-%d")')"
  if [ -n "$repos" ]; then
    list="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo | ascii_downcase)')"
  else
    list="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$list" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    list="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$list")"
  fi
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    x="$(cih_runs "$r" "$since")"
    if [ -n "$x" ]; then rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson x "$x" '. + [{repo: $r, projects: $ps} + $x]' <<<"$rows")"
    else rows="$(jq -c --arg r "$r" --argjson ps "$ps" '. + [{repo: $r, projects: $ps, unreadable: true}]' <<<"$rows")"; fi
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$list")
  out="$(cih_from "$rows" "$now" "$days")"
  # --json --markdown: the table and the numbers of the same read, so nothing is asked twice (the app).
  if [ "${json:-0}" = 1 ] && [ "$md" = 1 ]; then jq -c --arg m "$(cih_markdown "$out")" '. + {markdown: $m}' <<<"$out"
  elif [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then cih_markdown "$out"; else cih_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq '.red + (.unreadable | length)' <<<"$out")" = 0 ] || return 1
}
