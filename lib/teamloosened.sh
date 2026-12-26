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

# The effective config as JSON. Arguments: extra "name=owner/repo@branch@platform" entries for
# projects this Mac knows only from the platform (a Render service), for one deploy.
# One merge per process: repos_json, team_ignored, team_group and the rest each asked for the whole merge again. Most of
# them run in $(...), where a variable set inside is lost, so the first plain call (no extra projects) writes it to
# team-cache/eff.<pid> ($$ is the same in every subshell, a child process has its own), with the environment it was made
# in as the first line; a call in another environment merges anew. Writing team or readonly config calls
# team_eff_forget; deploys removes the file on exit, and leftovers go after an hour.
# The pid alone is not enough: a later run may get the same pid and find an old file. The token
# is made once per process (subshells share it, a child process makes its own).
TEAM_EFF_TOKEN="$$.$RANDOM.${EPOCHSECONDS:-$(date +%s)}"   # EPOCHSECONDS (bash 5): no date process
team_eff_file() { echo "$TEAM_CACHE/eff.$TEAM_EFF_TOKEN"; }
team_eff_key() { printf '%s|%s|%s|%s|%s' "$(team_central)" "${DEPLOYS_NO_GITHUB:-}" "${DEPLOYS_TEAM_REFRESH:-}" "${DEPLOYS_READONLY-unset}" "$CONFIG_DIR"; }
team_eff_forget() { rm -f "$(team_eff_file)"; }
# shellcheck disable=SC2120  # the argument is optional; other files pass it
team_effective() {
  local f k out rc=0
  if [ $# = 0 ]; then
    f="$(team_eff_file)"; k="$(team_eff_key)"
    if [ -s "$f" ] && [ "$(head -n 1 "$f")" = "$k" ]; then tail -n +2 "$f"; return 0; fi
    out="$(team_merge)" || rc=$?
    if [ "$rc" = 0 ] && [ -n "$out" ] && mkdir -p "$TEAM_CACHE" 2>/dev/null; then
      find "$TEAM_CACHE" -name 'eff.*' -mmin +60 -exec rm -f {} + 2>/dev/null || true
      local t="$f.$RANDOM.t"; printf '%s\n%s\n' "$k" "$out" > "$t" 2>/dev/null && mv -f "$t" "$f" 2>/dev/null || rm -f "$t"
    fi
    [ -z "$out" ] || printf '%s\n' "$out"
    return "$rc"
  fi
  team_merge "$@"
}
# What this Mac sets differently from the shared files: [{project, key, shared, here, from}]. The same merge, once with
# and once without the files of this Mac; a looser local value that does not count is no difference.
team_config_diff() {
  local all shared
  all="$(team_effective)" && shared="$(TEAM_SHARED_ONLY=1 team_merge)" || return 1
  jq -n --argjson a "$all" --argjson s "$shared" '[$a.projects | to_entries[] | .key as $p | .value | to_entries[]
    | ($s.projects[$p][.key].value) as $was | select(.value.value != $was)
    | {project:$p, key, shared:$was, here:.value.value, from:.value.from}]'
}
team_config_diff_show() {   # $1 = 1: JSON
  local diff; diff="$(team_config_diff)" || die "Could not work out the team config (see above)"
  if [ "$1" = 1 ]; then echo "$diff"; return 0; fi
  if [ "$diff" = "[]" ]; then echo "This Mac changes nothing in the shared files."; return 0; fi
  jq -r 'def v: if . == null then "-" elif type == "string" then . else tojson end; .[] | [.project, .key, (.shared | v), (.here | v), .from] | @tsv' <<< "$diff" \
    | (printf 'PROJECT\tKEY\tSHARED\tHERE\tFROM\n'; cat) | table
}
