# shellcheck shell=bash
# lib/x-claude-quality.sh — `deploys claude-quality`: how the pull requests of Claude Code sessions fared, by model and by
# kind of task.
#
#   deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--sessions] [--json]
#
# The pull requests of the last --days days whose branch starts with the prefix of `deploys sessions` (claude/), in its
# watched repos and the --repo ones. Per pull request (GitHub, read only):
#   model      the Co-Authored-By line of its commits: "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>" is
#              "Opus 5.5"; without a name "Claude", without such a line "unknown"
#   task       the kind of task, from its title: fix, feature, docs, test, refactor, chore, revert or other
#   merged     merged, closed without a merge, or open
#   red        the build after it was red: the checks of its merge commit failed (check runs and commit statuses), or a
#              build in the journal that took it live failed
#   reverted   a commit on the default branch says "This reverts commit <its merge commit>", or a pull request is titled
#              'Revert "<its title>"' or says "Reverts <repo>#<n>"
#   autofix    Deploy Center's Autofix was handed a failed build of its merge commit, or of a deploy that took it live
#   fixups     commits pushed more than two minutes after the pull request was opened (fixes after red checks or a review)
# --sessions sums up by session instead (the "Claude-Session: <url>" line of the commits): merged, live, rolled back,
# reverted, and the build minutes and cost (lib/x-cost-per-pr.sh) per delivered change. Live and rolled back: the journal.
# Summed up by model and by kind of task: how many, merged (and the share of the decided ones), red after, reverted,
# needed Autofix, and the follow-up commits per pull request. The model of a closed pull request and the checks of a
# merge commit that ended are kept in claude-quality-cache.json in the config folder (they do not change).
# Reads only: nothing is merged, reverted or started. Sourced by deploys; uses sessions_conf (lib/sessions.sh), af_state,
# journal_file, bp_ci (lib/x-bot-prs.sh), cpp_from (lib/x-cost-per-pr.sh), sv_rates_by_host, atomic_write, die, die_usage, json.
# x-command: claude-quality | Claude pull requests by model and kind of task: merged, red build after, reverted, Autofix, follow-up commits (last 30 days) | deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--sessions] [--json]

CQ_USAGE="Usage: deploys claude-quality [--days 30] [--repo <owner/name>]... [--prs] [--sessions] [--json]"

# The model in the commit messages (a JSON array of strings): the most frequent Co-Authored-By Claude line. Pure (jq).
CQ_JQ='
def cq_model: [.[] | scan("(?im)^co-authored-by:[ \\t]*claude\\b[ \\t]*([^<\\n]*?)[ \\t]*<[^>\\n]*anthropic[^>\\n]*>") | .[0]
    | sub("^[ \\t]+"; "") | if . == "" then "Claude" else . end]
  | if length == 0 then "unknown" else group_by(.) | max_by(length) | .[0] end;
# the session that wrote it: the last "Claude-Session: <url>" trailer of its commits
def cq_session: [.[] | scan("(?im)^claude-session:[ \\t]*(https://claude\\.ai/[A-Za-z0-9_/-]+)") | .[0]] | last // "";
def cq_task: ascii_downcase as $t
  | if ($t | test("^revert\\b")) then "revert"
    elif ($t | test("\\b(fix|fixes|fixed|bug|bugs|hotfix|repair|crash|behebe|fehler)\\b")) then "fix"
    elif ($t | test("^(docs?)(\\(|:|\\b)|\\b(readme|documentation|doku|dokumentation)\\b")) then "docs"
    elif ($t | test("^tests?(\\(|:|\\b)|\\b(tests|coverage|spec|specs)\\b")) then "test"
    elif ($t | test("\\b(refactor|refactoring|cleanup|clean up|tidy|rename|simplify|aufräumen)\\b")) then "refactor"
    elif ($t | test("^(chore|ci|build)(\\(|:)|\\b(bump|deps|dependency|dependencies|upgrade)\\b")) then "chore"
    elif ($t | test("^feat(\\(|:)|\\b(add|adds|new|support|implement|introduce|neu|neue)\\b")) then "feature"
    else "other" end;
'

# cq_from <rows> <days>: the report. A row: {repo, number, title, url, created, state, model, task, red, reverted, autofix,
# fixups}. Pure.
cq_from() {
  jq -c --argjson days "$2" '
    def r1: . * 10 | round / 10;
    def agg: (map(select(.state == "merged")) | length) as $m | (map(select(.state == "closed")) | length) as $c
      | {prs: length, merged: $m, closed: $c, open: (length - $m - $c),
         mergedShare: (if $m + $c == 0 then null else ($m * 100 / ($m + $c) | round) end),
         red: map(select(.red)) | length, reverted: map(select(.reverted)) | length, autofix: map(select(.autofix)) | length,
         fixupsPerPR: (if length == 0 then 0 else (map(.fixups) | add) / length | r1 end)};
    def by($k): group_by(.[$k]) | map({($k): .[0][$k]} + agg) | sort_by([-.prs, .[$k]]);
    {days: $days, repos: (map(.repo) | unique), total: agg, models: by("model"), tasks: by("task"),
     modelTasks: (group_by([.model, .task]) | map({model: .[0].model, task: .[0].task} + agg) | sort_by([.model, -.prs])),
     prs: sort_by(.created) | reverse}' <<<"$1"
}

# cq_sessions <rows> <cost list [{repo, number, minutes, usd}]>: one entry per session (the pull requests without a
# trailer together, session null). Delivered = merged and neither reverted nor rolled back; the cost per delivered change
# is what all builds of the session's pull requests took, the ones that came to nothing included. Pure.
cq_sessions() {
  jq -n --argjson rows "$1" --slurpfile c <(printf '%s' "$2") '
    def r2: . * 100 | round / 100;
    ($c[0] | map({key: "\(.repo | ascii_downcase)#\(.number)", value: {minutes, usd}}) | from_entries) as $cost
    | [$rows[] | . + {cost: ($cost["\(.repo | ascii_downcase)#\(.number)"] // {minutes: 0, usd: 0})}]
    | group_by(.session) | map(
        ([.[] | select(.state == "merged" and (.reverted | not) and (.rolledBack | not))] | length) as $d
        | (map(.cost.minutes) | add) as $min | (if any(.[]; .cost.usd == null) then null else (map(.cost.usd) | add) end) as $usd
        | {session: .[0].session, repos: (map(.repo) | unique), prs: length, merged: map(select(.state == "merged")) | length,
           live: map(select(.live)) | length, rolledBack: map(select(.rolledBack)) | length, reverted: map(select(.reverted)) | length,
           delivered: $d, minutes: ($min | r2), usd: (if $usd == null or $usd == 0 then null else ($usd | r2) end),
           minutesPerDelivered: (if $d == 0 then null else ($min / $d | r2) end),
           usdPerDelivered: (if $d == 0 or $usd == null or $usd == 0 then null else ($usd / $d | r2) end),
           numbers: (map("\(.repo)#\(.number)") | sort), last: (map(.created) | max)})
    | sort_by(.last) | reverse'
}

cq_sessions_print() {
  jq -r '
    def money: if . == null then "" else " · $\(.)" end;
    if .total.prs == 0 then "No pull request from a Claude branch in the last \(.days) days (\(.repos | join(", ")))."
    else
      "Claude sessions, last \(.days) days (\(.repos | join(", "))):",
      (.sessions[] | "", "  \(.session // "without a Claude-Session line in its commits")",
        "    \(.prs) pull request\(if .prs == 1 then "" else "s" end): \(.merged) merged, \(.live) live, \(.rolledBack) rolled back, \(.reverted) reverted",
        "    builds \(.minutes) min\(.usd | money)" + (if .minutesPerDelivered == null then " · nothing delivered" else " · per delivered change \(.minutesPerDelivered) min\(.usdPerDelivered | money)" end),
        "    \(.numbers | join(", "))"),
      "", "Delivered: merged, not reverted, not rolled back. Live and build time come from the journal of this Mac. Reads only."
    end' <<<"$1"
}

cq_print() {
  local list="$2"
  jq -r --argjson list "$list" '
    def pct: if . == null then "-" else "\(.) %" end;
    def pad($n): tostring | (. + (" " * $n)) | .[0:$n];
    def line($k): "  \(.[$k] | pad(18)) \(.prs | tostring | pad(4)) merged \(.merged) (\(.mergedShare | pct))  red after \(.red)  reverted \(.reverted)  Autofix \(.autofix)  follow-up commits \(.fixupsPerPR)/PR";
    if .total.prs == 0 then "No pull request from a Claude branch in the last \(.days) days (\(.repos | join(", ")))."
    else
      "Claude pull requests, last \(.days) days (\(.repos | join(", "))): \(.total.prs), \(.total.merged) merged, \(.total.closed) closed, \(.total.open) open",
      "", "By model:", (.models[] | line("model")),
      "", "By kind of task:", (.tasks[] | line("task")),
      (if $list then "", "Pull requests:", (.prs[] | "  \(.repo)#\(.number)  \(.state | pad(6))  \(.model | pad(12)) \(.task | pad(8)) "
         + ([(if .red then "red after" else empty end), (if .reverted then "reverted" else empty end), (if .autofix then "Autofix" else empty end),
             (if .fixups > 0 then "\(.fixups) follow-up" else empty end)] | join(", ") | if . == "" then "" else "[\(.)] " end) + (.title | .[0:60])) else empty end),
      "", "Merged share: of the decided ones (merged or closed). Reads only."
    end' <<<"$1"
}

# cq_journal <journal> [<fires JSON>]: {red: ["repo#n"], autofix: ["repo#n"]} from the journal: the pull requests a start
# names whose build then failed, and those of a start at a commit Autofix was handed. Pure (stdin: the journal).
cq_journal() {
  jq -cRs --argjson fires "${1:-[]}" '
    def ts: (.at // "" | tostring | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch null);
    [split("\n")[] | fromjson? | select(type == "object") | . + {t: ts} | select(.t != null)] | sort_by(.t) as $all
    | [$all[] | select((.prs | type) == "array" and (.repo | type) == "string")] as $starts
    # a pull request is live when its start ended live, and rolled back when a rollback of that project came next
    | [$starts[] | . as $s
        | ([$all[] | select(.name == $s.name and .t > $s.t and .t <= $s.t + 6 * 3600 and (.prs | type) != "array"
            and (.result == "live" or .result == "failed" or .result == "forced" or .result == "cancelled"))] | first) as $e
        | select($e != null and ($e.result == "live" or $e.result == "forced"))
        | ([$all[] | select(.name == $s.name and .t > $e.t and (.result == "rollback" or .result == "live" or .result == "forced"))] | first) as $next
        | {keys: [$s.prs[] | "\($s.repo | ascii_downcase)#\(.n)"], back: (($next // {}).result == "rollback")}] as $shipped
    | {live: ([$shipped[].keys[]] | unique), rolledBack: ([$shipped[] | select(.back) | .keys[]] | unique),
       red: [$starts[] | . as $s
          | ([$all[] | select(.name == $s.name and .t > $s.t and .t <= $s.t + 6 * 3600 and (.prs | type) != "array"
              and (.result == "live" or .result == "failed" or .result == "forced" or .result == "cancelled"))] | first) as $e
          | select($e != null and $e.result == "failed") | .prs[] | "\($s.repo | ascii_downcase)#\(.n)"] | unique,
       autofix: ([$fires[] | select((.repo | type) == "string" and (.sha | type) == "string" and (.sha | length) >= 7) | . as $f
          | ($starts[] | select((.repo | ascii_downcase) == ($f.repo | ascii_downcase) and ((.sha // "") | tostring | . as $x | $x != "" and (($x | startswith($f.sha)) or ($f.sha | startswith($x)))))
             | .prs[] | "\($f.repo | ascii_downcase)#\(.n)"),
          ($fires[] | select((.repo | type) == "string" and (.sha | type) == "string") | "\(.repo | ascii_downcase)@\(.sha)")] | unique)}'
}

# cq_repo <owner/name> <prefix> <since epoch> <journal facts> <cache JSON>: the rows of one repo (and the cache entries to keep
# as {rows, cache}); {error} when its pull requests cannot be read.
cq_repo() {
  local r="$1" prefix="$2" since="$3" facts="$4" cache="$5" page=1 list='[]' p reverts main n sha key c msgs model fixups ci rows='[]' newc='{}'
  while [ "$page" -le 5 ]; do
    p="$(gh api "repos/$r/pulls?state=all&sort=created&direction=desc&per_page=100&page=$page" --jq '[.[] | {number, title: (.title // ""), url: .html_url,
        branch: .head.ref, created: .created_at, mergedAt: .merged_at, closedAt: .closed_at, sha: .merge_commit_sha, body: ((.body // "") | .[0:4000])}]' 2>/dev/null)" \
      || { [ "$page" -gt 1 ] || { jq -cn --arg r "$r" '{error: "\($r): the pull requests could not be read"}'; return 0; }; break; }
    list="$(jq -c --argjson p "$p" '. + $p' <<<"$list")"
    jq -e --argjson s "$since" 'length == 100 and ((last.created // "") | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) >= $s' <<<"$p" >/dev/null || break
    page=$((page + 1))
  done
  main="$(gh api "repos/$r" --jq '.default_branch' 2>/dev/null)" || main=""
  reverts="$( { gh api --paginate "repos/$r/commits?since=$(jq -rn --argjson s "$since" '$s | todate')&per_page=100${main:+&sha=$main}" --jq '.[].commit.message' 2>/dev/null || true; } \
    | grep -Eo 'This reverts commit [0-9a-f]{7,40}' | awk '{print $4}' | jq -Rsc 'split("\n") | map(select(length > 0))')"
  while IFS=$'\t' read -r n sha; do
    [ -n "$n" ] || continue
    local ok=1 runs stat session
    key="$(printf '%s#%s' "$r" "$n" | tr '[:upper:]' '[:lower:]')"
    c="$(jq -c --arg k "$key" '.[$k] // empty | select(has("session"))' <<<"$cache")"   # one kept before sessions were: read again
    if [ -n "$c" ]; then model="$(jq -r .model <<<"$c")"; fixups="$(jq -r .fixups <<<"$c")"; ci="$(jq -r '.ci // ""' <<<"$c")"; session="$(jq -r .session <<<"$c")"
    else
      msgs="$(gh api "repos/$r/pulls/$n/commits?per_page=100" --jq '[.[] | {m: .commit.message, d: .commit.committer.date}]' 2>/dev/null)" || { msgs='[]'; ok=0; }
      [ -n "$msgs" ] || msgs='[]'
      model="$(jq -r "$CQ_JQ"' [.[].m] | cq_model' <<<"$msgs")"
      session="$(jq -r "$CQ_JQ"' [.[].m] | cq_session' <<<"$msgs")"
      fixups="$(jq -r --argjson l "$list" --argjson n "$n" '($l[] | select(.number == $n) | .created | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) as $o
        | [.[] | select((.d // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) > $o + 120)] | length' <<<"$msgs")"
      ci=""
    fi
    if [ -z "$ci" ] && [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]]; then
      if runs="$(gh api "repos/$r/commits/$sha/check-runs?per_page=100" --jq '.check_runs[] | (.conclusion // .status // "pending")' 2>/dev/null)" \
        && stat="$(gh api "repos/$r/commits/$sha/status" --jq '.statuses[]?.state' 2>/dev/null)"; then ci="$(bp_ci "$runs"$'\n'"$stat")"
      else ok=0; fi
    fi
    rows="$(jq -c --argjson l "$list" --argjson n "$n" --arg model "$model" --argjson fx "${fixups:-0}" --arg ci "$ci" --arg r "$r" --arg sess "$session" \
      --argjson f "$facts" --argjson rv "${reverts:-[]}" "$CQ_JQ"'
      . + [$l[] | select(.number == $n) | . as $p | "\($r | ascii_downcase)#\($n)" as $k
        | {repo: $r, number: $n, title, url, created, model: $model, task: (.title | cq_task),
           state: (if .mergedAt != null then "merged" elif .closedAt != null then "closed" else "open" end),
           ci: (if $ci == "" then null else $ci end), session: (if $sess == "" then null else $sess end),
           live: (($f.live // []) | index($k) != null), rolledBack: (($f.rolledBack // []) | index($k) != null),
           red: ($ci == "failing" or ($f.red | index($k)) != null),
           reverted: (.mergedAt != null and (
             ((.sha // "") as $s | $s != "" and any($rv[]; . as $x | ($x | startswith($s)) or ($s | startswith($x)))) or
             any($l[]; (.title | ascii_downcase) == ("revert \"\($p.title | ascii_downcase)\"") or (.body | test("Reverts [^ ]*" + $r + "#\($n)\\b"; "i"))))),
           autofix: (($f.autofix | index($k)) != null or ((.sha // "") as $s | $s != "" and any($f.autofix[]; startswith("\($r | ascii_downcase)@") and (.[($r | length) + 1:] as $fs | ($s | startswith($fs)) or ($fs | startswith($s)))))),
           fixups: $fx}]' <<<"$rows")"
    # A closed pull request keeps its commits; a merge commit whose checks ended keeps its result. A failed read is not kept.
    if [ "$ok" = 1 ] && jq -e --argjson l "$list" --argjson n "$n" --arg ci "$ci" 'any($l[]; .number == $n and .closedAt != null) and ($ci != "pending")' <<<'{}' >/dev/null; then
      newc="$(jq -c --arg k "$key" --arg m "$model" --argjson fx "${fixups:-0}" --arg ci "$ci" --arg se "$session" '. + {($k): {model: $m, fixups: $fx, ci: $ci, session: $se}}' <<<"$newc")"
    fi
  done < <(jq -r --arg pre "$prefix" --argjson s "$since" '.[] | select((.branch // "") | startswith($pre))
      | select((.created | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) >= $s) | [.number, (.sha // "")] | @tsv' <<<"$list")
  jq -cn --argjson rows "$rows" --argjson c "$newc" '{rows: $rows, cache: $c}'
}

x_claude_quality_main() {
  local days=30 list=false bysession=false cost='[]' rates='{}' repos=() conf prefix now since jf fires facts cf cache r out rows='[]' newc='{}' errors='[]' all
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--days takes 1 to 999"; days="$2"; shift ;;
      --repo|-r) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repos+=("$2"); shift ;;
      --prs) list=true ;;
      --sessions) bysession=true ;;
      --json) json=1 ;;
      -h|--help) echo "$CQ_USAGE"; return 0 ;;
      *) die_usage "Unknown option $1. $CQ_USAGE" ;;
    esac
    shift
  done
  conf="$(sessions_conf 2>/dev/null)" || conf='{"repos":[],"prefix":"claude/"}'
  prefix="$(jq -r '.prefix // "claude/"' <<<"$conf")"; [ -n "$prefix" ] || prefix="claude/"
  all="$( { [ "${#repos[@]}" -eq 0 ] || printf '%s\n' "${repos[@]}"; jq -r '.repos[]?' <<<"$conf"; } | awk 'NF && !seen[tolower($0)]++')"
  [ -n "$all" ] || die "No repo to read: watch one with deploys sessions add <owner/name>, or pass --repo <owner/name>."
  command -v gh >/dev/null 2>&1 || die "claude-quality reads the pull requests with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  since=$((now - days * 86400))
  fires="$( { af_state 2>/dev/null || echo '{}'; } | jq -c '[.fires[]? | select((.kind // "") != "codex") | {repo, sha}]' 2>/dev/null)" || fires='[]'
  jf="$(journal_all_file)"
  facts="$( { [ ! -s "$jf" ] || cat "$jf"; } | cq_journal "${fires:-[]}")" || facts=""
  [ -n "$facts" ] || facts='{"red":[],"autofix":[]}'
  cf="$CONFIG_DIR/claude-quality-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache='{}'; [ -n "$cache" ] || cache='{}'
  while IFS= read -r r; do
    out="$(cq_repo "$r" "$prefix" "$since" "$facts" "$cache")"
    if jq -e '.error' >/dev/null 2>&1 <<<"$out"; then errors="$(jq -c --argjson o "$out" '. + [$o.error]' <<<"$errors")"; continue; fi
    rows="$(jq -c --argjson o "$out" '. + $o.rows' <<<"$rows")"; newc="$(jq -c --argjson o "$out" '. + $o.cache' <<<"$newc")"
  done <<<"$all"
  [ "$newc" = '{}' ] || { mkdir -p "$CONFIG_DIR"; jq --argjson n "$newc" '. + $n | to_entries | .[-5000:] | from_entries' <<<"$cache" | atomic_write "$cf" 2>/dev/null || true; }
  out="$(cq_from "$rows" "$days" | jq -c --argjson e "$errors" --arg all "$all" '. + {errors: $e, repos: ($all | split("\n") | map(select(length > 0)))}')" || die "Could not sum up the pull requests."
  if [ "$bysession" = true ]; then
    declare -F sv_rates_by_host >/dev/null || ! declare -F load_savings >/dev/null || load_savings 2>/dev/null
    ! declare -F sv_rates_by_host >/dev/null || rates="$(sv_rates_by_host)"
    cost="$( { [ ! -s "$jf" ] || cat "$jf"; } | cpp_from "$now" "$days" "" "$rates" 0 | jq -c .list)" || cost='[]'
    [ -n "$cost" ] || cost='[]'
    out="$(jq -c --slurpfile s <(cq_sessions "$rows" "$cost") '. + {sessions: $s[0]}' <<<"$out")" || die "Could not sum up the sessions."
  fi
  if [ "${json:-0}" = 1 ]; then echo "$out"; return 0; fi
  if [ "$bysession" = true ]; then cq_sessions_print "$out"; else cq_print "$out" "$list"; fi
  jq -r '.errors[] | "Not read: \(.)"' <<<"$out"
}
