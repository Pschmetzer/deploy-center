# shellcheck shell=bash
# lib/x-repo-match.sh — `deploys repo-match`: which GitHub repo a project without a Git source most likely deploys from.
#
#   deploys repo-match <project>... [--json]   the best three of your repos (and your organisations') by name
#   deploys repo-match --all [--json]          every project the platforms list without a repo
#
# Your repos come from `deploys tasks repos` (gh). A name scores 100 when it is the repo's name, 95 when they match
# without case and punctuation, 85 when they match without a word like web, app, site, api, frontend or prod, 70 when one
# holds the other, and up to 60 for words they share. Shown from 40 up. Reads only: nothing is linked or mapped; it says
# the command for that (deploys vercel map, or the app's "Link repo"). Sourced by deploys; uses SELF, die, die_usage, json.
# x-command: repo-match | the GitHub repo a project without a Git source most likely deploys from (by name) | deploys repo-match <project>...|--all [--json]

# repo_match_from <projects JSON: [{platform, name}]> <repos JSON: ["owner/name"]>: the suggestions. Pure.
repo_match_from() {
  jq -nc --argjson ps "$1" --argjson rs "$2" '
    def norm: ascii_downcase | gsub("[^a-z0-9]"; "");
    def words: ascii_downcase | [splits("[^a-z0-9]+")] | map(select(length > 0));
    def stem: words | map(select(. as $w | ["web","app","site","www","api","frontend","front","backend","prod","production","staging","main","next","svc","service"] | index($w) | not)) | join("");
    def score($p; $r):
      if $r == $p then 100
      elif ($r | norm) == ($p | norm) then 95
      elif ($p | stem) != "" and ($r | stem) == ($p | stem) then 85
      elif (($p | norm | length) >= 3 and ($r | norm | length) >= 3) and ((($r | norm) | contains($p | norm)) or (($p | norm) | contains($r | norm))) then 70
      else (($p | words) as $a | ($r | words) as $b | ([$a[] | select(. as $x | $b | index($x))] | unique | length) as $c
            | (($a + $b) | unique | length) as $u | if $u == 0 then 0 else ($c / $u * 60 | floor) end) end;
    [$ps[] | . as $p
      | {platform:$p.platform, name:$p.name,
         matches:([$rs[] | {repo:., score:score($p.name; split("/")[1])} | select(.score >= 40)] | sort_by(-.score, .repo) | .[0:3])}]'
}

repo_match_print() {
  jq -r '
    if length == 0 then "Every project has a repo." else
    .[] | "\(if .platform then .platform + "/" else "" end)\(.name):",
      (if (.matches | length) == 0 then "  no repo of yours looks like it" else
        (.matches[] | "  \(.repo)  (\(.score))"),
        "  link it: \(if .platform == "vercel" then "deploys vercel map \(.name) \(.matches[0].repo)" else "the app'"'"'s row menu, Link repo" end)" end) end'
}

x_repo_match_main() {
  local all=0 names=() ps rs
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --all) all=1 ;;
      -*) die_usage "Unknown option $1. Usage: deploys repo-match <project>...|--all [--json]" ;;
      *) case "$1" in *[!A-Za-z0-9._:/@-]*) die_usage "A project name has letters, digits and . _ : / @ - only" ;; esac; names+=("$1") ;;
    esac
    shift
  done
  [ "$all" = 1 ] || [ "${#names[@]}" -gt 0 ] || die_usage "Usage: deploys repo-match <project>...|--all [--json]"
  if [ "$all" = 1 ]; then
    ps="$("$SELF" list --json 2>/dev/null | jq -c 'if type == "array" then map(select((.repo // "") == "") | {platform, name}) else empty end')" || ps=""
    [ -n "$ps" ] || die "Could not read the projects (deploys list)"
  else
    ps="$(printf '%s\n' "${names[@]}" | jq -Rnc '[inputs | select(length > 0) | if test("^[a-z0-9-]+:") then {platform:(split(":")[0]), name:(split(":")[1:] | join(":"))} else {platform:null, name:.} end]')"
  fi
  if [ "$(jq length <<<"$ps")" = 0 ]; then rs='[]'
  else
    rs="$("$SELF" tasks repos --json 2>/dev/null | jq -c 'if type == "array" then . else empty end')" || rs=""
    [ -n "$rs" ] || die "Could not list your repos (gh installed and logged in? deploys tasks repos)"
  fi
  if [ "${json:-0}" = 1 ]; then repo_match_from "$ps" "$rs"; else repo_match_from "$ps" "$rs" | repo_match_print; fi
}
