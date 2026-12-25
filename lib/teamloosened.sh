# shellcheck shell=bash
# lib/teamloosened.sh - a shared team file (lib/team.sh, which sources this) that asks less than the one read before is
# said once and kept for `team doctor`. A notice, never a gate: the rules of the new file count. Uses cache_name, TEAM_CACHE.

# team_loosened <old cached file> <new cached file>: one line per protection the new shared file has given up against the one
# read before: fewer approvals (top and per project), observers or a deploy window gone, a window changed, projects newly
# ignored, the file gone. Whoever may write the file may do that (GitHub's branch protection is what stops it); this only
# makes sure it is not done unseen. Nothing when the old or the new one could not be read.
team_loosened() {
  jq -r --slurpfile old "$1" '
    . as $new | $old[0] as $o
    | if ($o | has("config") | not) or ($new | has("error")) or ((($new.config | type) != "object") and ($new.none != true)) then empty
      else $o.config as $a | ($new.config // {}) as $b
      | def num($x): if ($x | type) == "number" then $x else 0 end;
        def eff($c; $p): num($c.projects[$p].approvals // $c.approvals);
        def obs($c): [$c.observers[]? | if type == "string" then . else .login? // empty end | ascii_downcase];
        def ign($c): [$c.ignored[]?] + [($c.projects // {}) | to_entries[] | select(.value.ignored == true) | .key];
        (if $new.none == true then "the file is gone" else empty end),
        (num($a.approvals) as $x | num($b.approvals) as $y | select($y < $x) | "approvals \($x) -> \($y)"),
        (num($a.approvalsFromGroups) as $x | num($b.approvalsFromGroups) as $y | select($y < $x) | "approvalsFromGroups \($x) -> \($y)"),
        (($a.approvalsByDay // {}) | to_entries[] | select(.key != "tz") | .key as $d | num(.value) as $x
          | num($b.approvalsByDay[$d]) as $y | select($y < $x) | "approvalsByDay.\($d) \($x) -> \($y)"),
        (([($a.projects // {}), ($b.projects // {}) | keys[]] | unique)[] as $p | eff($a; $p) as $x | eff($b; $p) as $y
          | select($y < $x and ($x != num($a.approvals) or $y != num($b.approvals))) | "\($p): approvals \($x) -> \($y)"),
        ((obs($a) - obs($b))[] | "observer \(.) removed"),
        (if $a.window != null and $a.window != $b.window then "the deploy window \(if $b.window == null then "was removed" else "changed" end)" else empty end),
        (($a.projects // {}) | to_entries[] | .key as $p | select(.value.window != null and .value.window != ($b.projects[$p].window))
          | "\($p): the deploy window \(if $b.projects[$p].window == null then "was removed" else "changed" end)"),
        ((ign($b) - ign($a))[] | "\(.) is now ignored")
      end' "$2" 2>/dev/null || true
}
# team_note_loosened <cached file> <the new answer>: what was given up goes to <cached file>.new-loosened; team_sources says it.
team_note_loosened() {
  [ -f "$1" ] || return 0
  local l; l="$(team_loosened "$1" "$2")"
  [ -z "$l" ] || printf '%s\n' "$l" | sed "s/^/$(date -u +%Y-%m-%dT%H:%MZ)	/" >> "$1.new-loosened"
}
# team_say_loosened <repos, one a line>: warns once about what team_note_loosened found, and keeps it.
team_say_loosened() {
  local r f
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    f="$TEAM_CACHE/$(cache_name "$r").json"
    [ -s "$f.new-loosened" ] || continue
    mv "$f.new-loosened" "$f.said.$$" 2>/dev/null || continue
    cut -f2- "$f.said.$$" | sed "s|^|Warning: the team file of $r now asks less: |" >&2
    cat "$f.said.$$" >> "$f.loosened"; rm -f "$f.said.$$"
  done <<< "$1"
}
# team_loosened_lines <repo>: the last ten, for `team doctor`.
team_loosened_lines() {
  local lf; lf="$TEAM_CACHE/$(cache_name "$1").json.loosened"
  [ ! -s "$lf" ] || tail -n 10 "$lf" | awk -F '\t' -v r="$1" '{ print r ": asks less since " $1 ": " $2 }'
}
