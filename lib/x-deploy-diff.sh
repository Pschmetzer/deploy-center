# shellcheck shell=bash
# lib/x-deploy-diff.sh — `deploys deploy-diff`: two deploys of one project against each other (IDEEN-13 #4): when each
# went out, the time between them, the commits and the files in between, with migrations and lockfiles named. For "what
# changed since the deploy that still worked?". `deploys diff` compares what is live with the branch; `deploys compare`
# puts two projects side by side.
#
#   deploys deploy-diff <project> [<a> [<b>]] [--offline] [--markdown] [--json]
#
# <a> and <b> are deploys from the journal that carry a commit: 1 is the newest, 2 the one before, or a commit prefix.
# Without them: 2 against 1. The commits and files come from GitHub (gh api, the repository the journal names);
# --offline, without a repository or without gh only the journal part is shown. Reads only.
# Sourced by deploys; uses journal_file, INSIGHTS_JQ (lib/insights.sh), RISK_DEF (lib/risk.sh), die, die_usage, json.
# x-command: deploy-diff | two deploys of one project: time between, commits and files, migrations and lockfiles named (read only) | deploys deploy-diff <project> [<a> [<b>]] [--offline] [--markdown] [--json]

# deploy_diff_list <project> <now>: stdin is the journal. The deploys of that project that name a commit, newest first:
# [{n, at, sha, repo, platform}] (n = 1 is the newest).
deploy_diff_list() {
  jq -cRs --arg p "$1" --argjson now "$2" "$INSIGHTS_JQ"'
    [ lines($now; 36500)[] | select(started and .name == $p and ((.sha // "") | tostring | test("^[0-9a-f]{7,40}$")))
      | {t, at: .at, sha: (.sha | tostring), repo: ((.repo // "") | tostring), platform: ((.platform // "") | tostring)} ]
    | sort_by(-.t) | to_entries | map(.value + {n: (.key + 1)} | del(.t))'
}

# deploy_diff_pick <list json> <spec>: the entry a spec names (a number or a commit prefix), or nothing.
deploy_diff_pick() {
  jq -c --arg s "$2" '
    if ($s | test("^[0-9]{1,4}$")) then (map(select(.n == ($s | tonumber))) | .[0] // empty)
    else (map(select(.sha | startswith($s | ascii_downcase))) | .[0] // empty) end' <<<"$1"
}

# deploy_diff_view <a> <b> <compare json or null>: {a, b, hours, commits, files, migrations, lockfiles, ahead, why}
deploy_diff_view() {
  jq -nc --argjson a "$1" --argjson b "$2" --argjson c "$3" "$RISK_DEF"'
    def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
    {a: $a, b: $b,
     hours: ((((($b.at | t) - ($a.at | t)) / 360) | round) / 10),
     commits: (if $c == null then null else [ ($c.commits // [])[] | {sha: (.sha[0:7]), title: ((.commit.message // "") | split("\n")[0] | .[0:100])} ] end),
     files: (if $c == null then null else [ ($c.files // [])[] | .filename ] end),
     migrations: (if $c == null then null else [ ($c.files // [])[] | .filename | select(test(re_mig)) ] end),
     lockfiles: (if $c == null then null else [ ($c.files // [])[] | .filename | select(test(re_lock)) ] end),
     status: (if $c == null then null else ($c.status // null) end)}'
}

deploy_diff_print() {  # stdin: deploy_diff_view
  jq -r '
    def some: .[0:5] | join(", ");
    def more($l): if ($l | length) > 5 then " and \(($l | length) - 5) more" else "" end;
    "From  #\(.a.n) \(.a.sha[0:7])  \(.a.at)  (\(.a.platform))",
    "To    #\(.b.n) \(.b.sha[0:7])  \(.b.at)  (\(.b.platform))",
    "Time between: \(if .hours < 0 then "\(-.hours) h (the second is older)" else "\(.hours) h" end)",
    (if .commits == null then "Commits and files: not read (--offline, no repository in the journal, or GitHub did not answer)"
     else
       (if .status == "behind" then "Note: the second deploy is older in Git than the first (a rollback?)." else empty end),
       "Commits: \(.commits | length)",
       (.commits[0:10][] | "  \(.sha) \(.title)"),
       (if (.commits | length) > 10 then "  … and \((.commits | length) - 10) more" else empty end),
       "Files: \(.files | length)",
       (if (.migrations | length) > 0 then "  Migrations: \(.migrations | some)\(more(.migrations))" else empty end),
       (if (.lockfiles | length) > 0 then "  Lockfiles and manifests: \(.lockfiles | some)\(more(.lockfiles))" else empty end)
     end)'
}

deploy_diff_markdown() {  # stdin: deploy_diff_view; a block to paste into a ticket or a pull request
  jq -r '
    def list($l): ($l[0:20][] | "  - `\(.)`"), (if ($l | length) > 20 then "  - … and \(($l | length) - 20) more" else empty end);
    "### Deploy #\(.a.n) `\(.a.sha[0:7])` → #\(.b.n) `\(.b.sha[0:7])`", "",
    "- From: \(.a.at) (\(.a.platform))", "- To: \(.b.at) (\(.b.platform))",
    "- Time between: \(if .hours < 0 then "\(-.hours) h (the second is older)" else "\(.hours) h" end)",
    (if .commits == null then "- Commits and files: not read"
     else
       (if .status == "behind" then "- **Note:** the second deploy is older in Git than the first (a rollback?)" else empty end),
       "- Commits: \(.commits | length)",
       (.commits[0:20][] | "  - `\(.sha)` \(.title | gsub("[|<>]"; " "))"),
       (if (.commits | length) > 20 then "  - … and \((.commits | length) - 20) more" else empty end),
       "- Files: \(.files | length)",
       (if (.migrations | length) > 0 then "- **Migrations:**", list(.migrations) else empty end),
       (if (.lockfiles | length) > 0 then "- Lockfiles and manifests:", list(.lockfiles) else empty end)
     end)'
}

x_deploy_diff_main() {
  local p="" a="" b="" offline=0 md=0 j list ea eb repo c=null out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --offline) offline=1 ;;
      --markdown|--md) md=1 ;;
      -*) die_usage "Usage: deploys deploy-diff <project> [<a> [<b>]] [--offline] [--markdown] [--json]" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$a" ]; then a="$1"; elif [ -z "$b" ]; then b="$1"; else die_usage "Usage: deploys deploy-diff <project> [<a> [<b>]] [--offline] [--markdown] [--json]"; fi ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys deploy-diff <project> [<a> [<b>]] [--offline] [--markdown] [--json]"
  for s in "$a" "$b"; do [ -z "$s" ] || [[ "$s" =~ ^([0-9]{1,4}|[0-9a-fA-F]{4,40})$ ]] || die_usage "Not a deploy: $s (a number, 1 = the newest, or a commit prefix)"; done
  [ -n "$a" ] || a=2
  [ -n "$b" ] || b=1
  [ "$a" != "$b" ] || die_usage "Deploy $a against itself shows nothing: name two deploys (deploys deploy-diff $p 2 1)"
  declare -F deploy_diff_list >/dev/null && [ -n "${RISK_DEF:-}" ] || die "deploy-diff needs lib/risk.sh next to deploys"
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  list="$(deploy_diff_list "$p" "$(date +%s)" < "$j")" || die "Could not read the journal"
  [ "$(jq length <<<"$list")" -ge 1 ] || die "The journal has no deploy of $p with a commit."
  ea="$(deploy_diff_pick "$list" "$a")"; [ -n "$ea" ] || die "No deploy $a of $p in the journal ($(jq length <<<"$list") with a commit: deploys history $p)."
  eb="$(deploy_diff_pick "$list" "$b")"; [ -n "$eb" ] || die "No deploy $b of $p in the journal ($(jq length <<<"$list") with a commit: deploys history $p)."
  repo="$(jq -r '.repo' <<<"$eb")"; [ -n "$repo" ] || repo="$(jq -r '.repo' <<<"$ea")"
  if [ "$offline" = 0 ] && [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && command -v gh >/dev/null 2>&1; then
    c="$(gh api --cache 5m "repos/$repo/compare/$(jq -r .sha <<<"$ea")...$(jq -r .sha <<<"$eb")" 2>/dev/null | jq -c 'del(.files[]?.patch)' 2>/dev/null)" || c=""
    jq -e 'type == "object"' <<<"${c:-x}" >/dev/null 2>&1 || c=null
  fi
  out="$(deploy_diff_view "$ea" "$eb" "$c")" || die "Could not compare the two deploys"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then deploy_diff_markdown <<<"$out"; else deploy_diff_print <<<"$out"; fi
}
