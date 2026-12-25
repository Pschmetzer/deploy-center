# shellcheck shell=bash
# lib/x-cab.sh — `deploys cab`: what is merged but not live, sorted into change classes as a Change Advisory Board
# reads them (ITIL): emergency, normal, standard. Read only; nothing is deployed.
#
#   deploys cab [--markdown] [--json]
#
# The class of a waiting change (the same rules as ios/App/ChangeClass.swift; both are tested against
# ios/Tests/fixtures/change-class/cases.json):
#   emergency  a waiting title says hotfix, emergency, urgent, incident, SEV-1/2 or P0 (whole words)
#   normal     the risk is not known, or the diff touches more than dependencies (migrations, config, environment files,
#              runtime, workflows, API descriptions, a revert, a large diff), or more than 50 files
#   standard   everything else: green, or only dependencies changed with their manifest
# A team sets its own size limits with "changeClasses": {"maxFiles": 80, "maxLines": 2000} in deploy-center.json (top or
# per project). Then these two decide what is too large (generated files and lockfiles do not count as lines), in place
# of the risk reason "size"; a limit left out is 30 files or 500 lines, as that reason has it.
# Each line also says how many approvals the team config asks for before a production deploy (deploy-center.json).
# One `deploys changed --json` for all projects. Sourced by deploys; uses SELF, team_effective, die, die_usage, json.
# x-command: cab | what waits to go live, sorted into emergency, normal and standard changes with the approvals they need, for a CAB meeting (read only) | deploys cab [--markdown] [--json]

# The jq definition: a project of `deploys changed --json` -> {class, why: [text]}.
CAB_CLASS_JQ='def change_class($t):
  ([(.pendingList // [])[] | (.title // "") | tostring
     | select(test("(^|[^A-Za-z0-9])(hot-?fix|emergency|urgent|incident|sev[ -]?[12]|p0)([^A-Za-z0-9]|$)"; "i"))] | .[0:3]) as $em
  | ((.risk // {}) | if type == "object" then . else {} end) as $r
  | ([($r.reasons // [])[] | (.kind // "") | tostring] | unique) as $kinds
  | ($kinds | map(select(. != "lockfile" and ($t == null or . != "size")))) as $more
  | (($r.files // 0) | tonumber? // 0) as $files
  | (($r.sized // $r.lines // 0) | tonumber? // 0) as $lines
  | (if $t == null then $files > 50 else $files > ($t.maxFiles // 30) end) as $many
  | ($t != null and $lines > ($t.maxLines // 500)) as $long
  | if ($em | length) > 0 then {class:"emergency", why:($em | map("title: " + .[0:120]))}
    elif ($r.level // null) == null or $r.level == "unknown" then {class:"normal", why:["risk not known"]}
    elif ($more | length) > 0 or $many or $long then
      {class:"normal", why:(($more | map("touches: " + .)) + (if $many then ["\($files) files"] else [] end)
        + (if $long then ["\($lines) changed lines"] else [] end))}
    else {class:"standard", why:(if any($kinds[]; . == "lockfile") then ["dependencies only"] else ["low risk"] end)} end;
def change_class: change_class(null);'

# cab_from <effective team config JSON>: stdin is `deploys changed --json`; stdout {total, counts, changes:[...]}.
cab_from() {
  jq -c --argjson eff "$1" "$CAB_CLASS_JQ"'
    ($eff.projects // {}) as $team
    | [ .[] | select(type == "object") | select(((.pendingCommits // 0) > 0) or (.pendingCommits == null and .changed == true))
        | . as $p | change_class($team[$p.name // ""].changeClasses.value // null) as $c
        | {name, platform:(.platform // ""), repo:(.repo // ""), commits:(.pendingCommits // null),
           risk:(.risk.level // "unknown"), class:$c.class, why:$c.why,
           approvals:((($team[.name] // {}).approvals.value // 0) | tonumber? // 0),
           titles:[(.pendingList // [])[] | {n:(.n // null), title:((.title // "") | tostring | .[0:200])}][0:10]} ]
    | sort_by({emergency:0, normal:1, standard:2}[.class], .name)
    | {total:length, counts:(group_by(.class) | map({key:.[0].class, value:length}) | from_entries), changes:.}'
}

cab_text() {   # cab_text [markdown]: the JSON above as lines or as Markdown to paste (titles of others defused)
  jq -r --arg md "${1:-}" '
    def safe: tostring | gsub("[\\x00-\\x1f\\x7f]+"; " ") | .[0:200]
      | gsub("&"; "&amp;") | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("(?<c>[\\[\\]`*_|~\\\\])"; "\\\(.c)")
      | gsub("@"; "@​") | gsub("#"; "#​") | gsub("://"; ":​//") | gsub("www\\."; "www​.");
    def t: if $md == "1" then safe else tostring | gsub("[\\x00-\\x1f\\x7f]+"; " ") end;
    def cls_name: {emergency:"Emergency", normal:"Normal", standard:"Standard"}[.] // .;
    def n($c; $w): "\($c) \($w)\(if $c == 1 then "" else "s" end)";
    def line: "\(.name | t)\(if .platform != "" then " (\(.platform | t))" else "" end): "
      + (if .commits == null then "commits not counted" else n(.commits; "commit") end)
      + ", risk \(.risk)"
      + (if .approvals > 0 then ", needs \(n(.approvals; "approval"))" else "" end)
      + " — \(.why | map(t) | join("; "))";
    . as $all
    | if $md == "1" then
        "# Change Advisory Board", "",
        (if .total == 0 then "Nothing is waiting." else
          "\(n(.total; "change")) waiting: \(.counts.emergency // 0) emergency, \(.counts.normal // 0) normal, \(.counts.standard // 0) standard.",
          (["emergency", "normal", "standard"][] as $k | [$all.changes[] | select(.class == $k)] | select(length > 0)
            | "", "## \($k | cls_name) (\(length))", "", (.[] | "- " + line,
                (.repo as $repo | .titles[0:5][] | "  - \(.title | t)\(if .n then " (\($repo | t)#\(.n))" else "" end)"))) end)
      else
        (if .total == 0 then "Nothing is waiting." else
          "Change Advisory Board: \(n(.total; "change")) waiting (\(.counts.emergency // 0) emergency, \(.counts.normal // 0) normal, \(.counts.standard // 0) standard)",
          (["emergency", "normal", "standard"][] as $k | [$all.changes[] | select(.class == $k)] | select(length > 0)
            | "\($k | cls_name):", (.[] | "  " + line)),
          "Reads only: nothing was deployed." end)
      end'
}

x_cab_main() {
  local md="" rows rc=0 eff r
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --markdown) md=1 ;;
      *) die_usage "Unknown option $1. Usage: deploys cab [--markdown] [--json]" ;;
    esac
    shift
  done
  # changed exits 1 when a project could not be read: the report says so and keeps that code.
  rows="$("$SELF" changed --json </dev/null)" || rc=$?
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$rows" || die "deploys changed did not answer with a list"
  eff="$(DEPLOYS_NO_GITHUB=1 team_effective 2>/dev/null)" || eff=""
  jq -e 'type == "object"' >/dev/null 2>&1 <<<"$eff" || eff='{}'
  r="$(cab_from "$eff" <<<"$rows")" || die "Could not sort the changes"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$r"
  else cab_text "$md" <<<"$r"; [ "$rc" = 0 ] || printf '\nSome projects could not be read and are missing here.\n'; fi
  return "$rc"
}
