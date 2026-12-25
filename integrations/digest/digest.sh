#!/bin/bash
# digest.sh — one daily digest of what waits to be deployed, per project: how many commits came
# from agents and how many from people, the pull requests, and what to check first. Deploys nothing.
#
#   integrations/digest/digest.sh                       print the digest (Markdown)
#   integrations/digest/digest.sh --out digest.md       also write it to a file
#   integrations/digest/digest.sh --json                print it as JSON instead
#   integrations/digest/digest.sh --issue               open or update the issue "Deploys waiting – <date>"
#   integrations/digest/digest.sh --post                send it to DEPLOYS_NOTIFY_URL, with an approve button
#   integrations/digest/digest.sh --issue --post --dry-run    show what would be sent, change nothing
#
# Env:
#   DEPLOYS_DIGEST_REPO      owner/repo that holds approve-deploy.yml (and gets the issue). Without
#                            it the message has no button and --issue refuses.
#   DEPLOYS_DIGEST_WORKFLOW  the workflow file in that repo (default approve-deploy.yml)
#   DEPLOYS_NOTIFY_URL, DEPLOYS_NOTIFY_URL_FILE, DEPLOYS_NOTIFY_FORMAT   as for notify.sh (the URL is a secret)
#   DEPLOYS_AGENT_AUTHORS, DEPLOYS_AGENT_LABELS who counts as an agent (see classify.sh)
#   DEPLOYS                  the CLI to call (default: deploys on PATH)
#   DEPLOYS_LANG=de          German texts (the issue title stays English: it is how older digests are found)
#   GH_TOKEN                 for gh: reads pull requests, writes the issue
#   glab                     reads merge requests of GitLab repos (logged in, or GITLAB_TOKEN)
#
# "Today" is the day in DEPLOYS_TZ (default UTC). The approval list is the projects waiting when the digest was made;
# a deploy starts each of them at its branch head at the moment of approval.
set -euo pipefail
DEPLOYS="${DEPLOYS:-deploys}"
here="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=classify.sh
. "$here/classify.sh"
# shellcheck source=../lib/post.sh
. "$here/../lib/post.sh"

out="" json=0 issue=0 post=0 dry=0
de=false; case "${DEPLOYS_LANG:-}" in de*) de=true ;; esac
say() { if [ "$de" = true ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }  # say <english> <german>
while [ $# -gt 0 ]; do
  case "$1" in
    --out) out="${2:?--out <file>}"; shift ;;
    --json) json=1 ;;
    --issue) issue=1 ;;
    --post) post=1 ;;
    --dry-run) dry=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option $1 (see --help)" >&2; exit 1 ;;
  esac
  shift
done
[ "$json" = 1 ] && { [ "$issue" = 1 ] || [ "$post" = 1 ]; } && { echo "--json prints the digest only; use it without --issue and --post" >&2; exit 1; }
repo="${DEPLOYS_DIGEST_REPO:-}"
workflow="${DEPLOYS_DIGEST_WORKFLOW:-approve-deploy.yml}"
urls="$(webhook_urls)" || exit 1
url="$(printf '%s\n' "$urls" | head -n 1)"   # only "is there one": --post goes to every target, as notify.sh does
if [ -n "$repo" ]; then
  [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || { echo "DEPLOYS_DIGEST_REPO must be owner/repo" >&2; exit 1; }
  [[ "$workflow" =~ ^[A-Za-z0-9_.-]+\.ya?ml$ ]] || { echo "DEPLOYS_DIGEST_WORKFLOW must be a file name like approve-deploy.yml" >&2; exit 1; }
fi
[ "$issue" = 0 ] || [ -n "$repo" ] || { echo "--issue needs DEPLOYS_DIGEST_REPO (owner/repo)" >&2; exit 1; }
[ "$post" = 0 ] || [ "$dry" = 1 ] || [ -n "$url" ] || { echo "--post needs DEPLOYS_NOTIFY_URL (or --dry-run)" >&2; exit 1; }

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# The day in the title: DEPLOYS_TZ (e.g. Europe/Berlin), default UTC.
tz="${DEPLOYS_TZ:-UTC}"
[[ "$tz" =~ ^[A-Za-z0-9/_+-]+$ ]] || { echo "DEPLOYS_TZ must be a zone name like Europe/Berlin" >&2; exit 1; }
today="$(TZ="$tz" date +%Y-%m-%d)"
title="Deploys waiting – $today"

# --- what waits: deploys changed, then per project its commits and pull requests ---
rc=0; list="$("$DEPLOYS" changed --json </dev/null 2>"$tmp/changed.err")" || rc=$?
echo "$list" | jq -e 'type == "array"' >/dev/null 2>&1 || { cat "$tmp/changed.err" >&2; echo "deploys changed --json did not answer a list" >&2; exit 1; }
partial=false; [ "$rc" = 0 ] || partial=true

has_gh=0; command -v gh >/dev/null 2>&1 && has_gh=1
has_glab=0; command -v glab >/dev/null 2>&1 && has_glab=1
# Does this CLI have `risk`? Asked by running it (`risk` with no project prints its usage and exits
# 2), not by reading the help text, whose layout may change. 127 or "unknown command" means no.
has_risk=0
rk_rc=0; rk="$("$DEPLOYS" risk </dev/null 2>&1)" || rk_rc=$?
if [ "$rk_rc" != 127 ] && ! grep -qiE 'unknown (command|subcommand)|no such command|not a command' <<<"$rk"; then has_risk=1; fi

# The facts of one pull request (GitHub) or merge request (GitLab), read once per repo and number.
# A repo is owner/name on GitHub and host/group[/sub]/name elsewhere, as deploys writes it. Any
# host but github.com is read as GitLab, with glab (logged in, or GITLAB_TOKEN).
pr_facts() {
  local r="$1" n="$2" f host="" path="$1"
  f="$tmp/pr_${1////_}_$2.json"
  # Projects run side by side and may share a pull request: the answer is written to a temp
  # file and moved into place, so no one reads a cache file that is still being written.
  if [ ! -s "$f" ]; then
    local t; t="$(mktemp "$f.XXXXXX")"
    case "${r%%/*}" in *.*) host="${r%%/*}"; path="${r#*/}" ;; esac
    [ "$host" != github.com ] || host=""
    if [ -z "$host" ]; then
      { [ "$has_gh" = 1 ] && gh api "repos/$path/pulls/$n" --jq '{number, title, url:.html_url, prAuthor:.user.login, prBot:(.user.type == "Bot"), prLabels:[.labels[].name], prBranch:.head.ref}' 2>/dev/null; } > "$t" || true
    else
      # GitLab labels are plain strings; few bots are marked as such, so names decide too.
      { [ "$has_glab" = 1 ] && glab api --hostname "$host" "projects/$(jq -rn --arg s "$path" '$s | @uri')/merge_requests/$n" 2>/dev/null \
          | jq -c '{number:.iid, title, url:.web_url, prAuthor:.author.username,
              prBot:((.author.bot // false) or ((.author.username // "") | test("\\[bot\\]|dependabot|renovate|^(project|group)_[0-9]+_bot"; "i"))),
              prLabels:((.labels // []) | map(if type == "object" then .name else . end)), prBranch:.source_branch}' 2>/dev/null; } > "$t" || true
    fi
    # A pull request that could not be read (rate limit, no token, 403) is marked, not taken for a person's.
    jq -e 'type == "object" and .number != null' "$t" >/dev/null 2>&1 || echo "{\"number\":$n,\"unread\":true}" > "$t"
    mv -f "$t" "$f"
  fi
  cat "$f"
}

# What `deploys risk` says, if this CLI has it: JSON (a list, or an object with a list) or lines.
risk_hints() {
  local raw
  [ "$has_risk" = 1 ] || { echo '[]'; return; }
  raw="$("$DEPLOYS" risk "$1" --json </dev/null 2>/dev/null)" || true
  printf '%s' "$raw" | jq -c '
    def str: if type == "string" then . elif type == "object" then (.hint // .message // .reason // .text // .title // tostring) else tostring end;
    if type == "array" then map(str) elif type == "object" then ((.hints // .risks // .reasons // .items // []) | map(str)) else [] end' 2>/dev/null \
    || printf '%s' "$raw" | jq -Rsc 'split("\n") | map(select(test("\\S")))'
}

# One project: its commits, their pull requests and kinds, its risk. Writes one JSON line to $2.
one_project() {
  local p="$1" outf="$2" name prepo live ref d n commits prs
  name="$(jq -r '.name' <<<"$p")"; prepo="$(jq -r '.repo // empty' <<<"$p")"
  live="$(jq -r '.lastSha // empty' <<<"$p")"; ref="$(jq -r '.ref // "main"' <<<"$p")"
  d='null'
  if [ -n "$prepo" ] && [ -n "$live" ]; then
    d="$("$DEPLOYS" details "$prepo" "$live" "$ref" </dev/null 2>/dev/null)" || d='null'
    jq -e 'type == "object"' >/dev/null 2>&1 <<<"$d" || d='null'
  fi
  # Each commit gets its pull request's facts, then a kind.
  prs="$outf.prs"; : > "$prs"
  for n in $(jq -r '.commits // [] | map(.pr // empty) | unique | .[]' <<<"$d"); do pr_facts "$prepo" "$n" >> "$prs"; done
  commits="$(jq -c --slurpfile prs "$prs" '
    ($prs | map({key:(.number | tostring), value:.}) | from_entries) as $by
    | (.commits // []) | map(. + (if .pr then ($by[.pr | tostring] // {} | {prAuthor, prBot, prLabels, prBranch, prTitle:.title, prUrl:.url} | with_entries(select(.value != null))) else {} end))' <<<"$d" | classify)"
  jq -c --argjson d "$d" --argjson c "$commits" --argjson risk "$(risk_hints "$name")" --argjson unread "$(jq -s --arg r "$prepo" 'map(select(.unread == true) | "\($r)#\(.number)")' "$prs")" '
    {name, platform:(.platform // null), repo:(.repo // null), ref:(.ref // null), head:(.headSha // null), pending:(.pendingCommits // null), unreadPrs:$unread, prsUnread:($unread | length),
     known:($d != null), compareUrl:($d.compareUrl // null),
     agent:($c | map(select(.kind == "agent")) | length), human:($c | map(select(.kind == "human")) | length),
     prs:($c | map(select(.pr)) | group_by(.pr) | map({number:.[0].pr, title:(.[0].prTitle // .[0].msg), url:(.[0].prUrl // null),
            kind:(if all(.kind == "agent") then "agent" elif all(.kind == "human") then "human" else "mixed" end),
            why:(map(select(.kind == "agent") | .why) | unique)})),
     loose:($c | map(select(.pr | not)) | map({sha, msg, author, kind, why})),
     risk:($risk + (($d.risky // []) | map("changes \(.)")) + (if ($d.checks.failed // 0) > 0 then ["CI failed on the branch head"] else [] end) | unique)}' <<<"$p" > "$outf"
}

# A few projects at a time (DEPLOYS_DIGEST_JOBS, default 4): each is a `deploys details` and a
# GitHub call per pull request, so 30 projects one by one take minutes. The lines keep the order.
jobs="${DEPLOYS_DIGEST_JOBS:-4}"; case "$jobs" in ''|*[!0-9]*|0) jobs=4 ;; esac
i=0; running=0
while IFS= read -r p; do
  i=$((i + 1)); one_project "$p" "$tmp/project_$(printf '%05d' "$i").json" &
  running=$((running + 1))
  if [ "$running" -ge "$jobs" ]; then wait; running=0; fi
done < <(jq -c '.[]' <<<"$list")
wait
: > "$tmp/projects.jsonl"
lost=0
for ((n = 1; n <= i; n++)); do
  f="$tmp/project_$(printf '%05d' "$n").json"
  if [ -s "$f" ]; then cat "$f" >> "$tmp/projects.jsonl"; else lost=$((lost + 1)); fi
done
# A project that could not be put together is left out and counted, like an unread one.
[ "$lost" = 0 ] || { echo "$lost project(s) could not be read for the digest and are left out" >&2; partial=true; }

digest="$(jq -s --arg date "$today" --arg title "$title" --argjson partial "$partial" '
  {date:$date, title:$title, partial:$partial, projects:.,
   # A name on two platforms is listed as platform:name (approve-deploy.yml reads that form), so is a project
   # named "all" (alone, "all" means everything waiting). A name
   # with other characters cannot be approved by name and is left out (said on stderr below).
   names:(. as $all | map(.name as $n | (if ((($all | map(select(.name == $n)) | length) > 1) or $n == "all") and .platform then "\(.platform):\($n)" else $n end)
            | select(test("^([a-z0-9]+:)?[A-Za-z0-9._-]+$")))
          | reduce .[] as $x ([]; if index($x) then . else . + [$x] end)),
   # The branch head each listed name was read at: approve-deploy.yml leaves a project out whose branch moved since.
   heads:(. as $all | map(select((.head | type) == "string" and (.head | test("^[0-9a-f]{7,64}$")) and (.name | test("^[A-Za-z0-9._-]+$"))) | .name as $n
            | (if ((($all | map(select(.name == $n)) | length) > 1) or $n == "all") and .platform then "\(.platform):\($n)" else $n end) + "=" + .head) | unique),
   # Distinct pull requests (two projects of one repo share them), not one per project.
   prsUnread:([.[].unreadPrs // []] | add | unique | length),
   agent:(map(.agent) | add // 0), human:(map(.human) | add // 0)}' "$tmp/projects.jsonl")"
skipped="$(jq -r '[.projects[].name] - [.names[] | sub("^[a-z0-9]+:"; "")] | join(", ")' <<<"$digest")"
[ -z "$skipped" ] || echo "Left out of the approval list (the name has characters a list cannot carry): $skipped" >&2

if [ "$json" = 1 ]; then echo "$digest"; [ -n "$out" ] && echo "$digest" > "$out"; exit 0; fi

# Commit and PR titles are written by anyone who can push: in the issue they must not ping people
# (@login gets a zero-width space), open an HTML comment (a fake deploys-approve marker), add links
# or load images (brackets and backticks are escaped, so ![](https://…) is plain text). At most 20
# pull requests per project, the rest behind the compare link.
markdown="$(jq -r --argjson de "$de" '
  def L($e; $d): if $de then $d else $e end;
  # A bare address would still become a link (GitHub links https://… and www.…): a zero-width space breaks it.
  # Bare links and #12 / owner/repo#12 in a title would link (and notify) on GitHub: a zero-width space breaks them.
  def safe: tostring | gsub("<"; "&lt;") | gsub(">"; "&gt;") | gsub("@"; "@\u200b") | gsub("!\\["; "!\u200b[") | gsub("(?<c>[\\[\\]`])"; "\\\(.c)")
    | gsub("://"; ":\u200b//") | gsub("#(?<n>[0-9])"; "#\u200b\(.n)")
    | gsub("://"; ":\u200b//") | gsub("(?<w>[Ww][Ww][Ww])\\."; "\(.w)\u200b.");
  def kindtxt: if .kind == "agent" then "agent" + (if (.why | type) == "array" and (.why | length) > 0 then " (" + (.why | map(safe) | join(", ")) + ")" elif (.why | type) == "string" then " (\(.why | safe))" else "" end) else .kind end;
  "# \(.title)", "",
  (if (.projects | length) == 0 and .partial then L("The state could not be read completely: nothing is listed, and that does not mean everything is live."; "Stand nicht vollständig lesbar: nichts ist aufgeführt, das heißt nicht, dass alles live ist.")
   elif (.projects | length) == 0 then L("Nothing waiting: every project is on its newest commit."; "Nichts wartet: jedes Projekt ist auf seinem neuesten Commit.")
   else L("\(.projects | length) project\(if (.projects | length) == 1 then "" else "s" end) waiting: \(.agent) commit\(if .agent == 1 then "" else "s" end) by agents, \(.human) by people.";
          "\(.projects | length) Projekt\(if (.projects | length) == 1 then " wartet" else "e warten" end): \(.agent) Commit\(if .agent == 1 then "" else "s" end) von Agenten, \(.human) von Menschen.") end),
  (if .partial then "", L("Some projects could not be read and are left out (see `deploys changed`)."; "Manche Projekte konnten nicht gelesen werden und fehlen (siehe `deploys changed`).") else empty end),
  (if (.prsUnread // 0) > 0 then "", L("\(.prsUnread) pull request\(if .prsUnread == 1 then "" else "s" end) could not be read (author and labels unknown); their commits count as human."; "\(.prsUnread) Pull Request\(if .prsUnread == 1 then "" else "s" end) nicht lesbar (Autor und Labels unbekannt); ihre Commits zählen als menschlich.") else empty end),
  (.projects[] |
    "", "## \(.name | safe)" + ([.platform, .repo] | map(select(.) | safe) | if length > 0 then " (\(join(", ")))" else "" end), "",
    (if .known then L("\(.agent + .human) commit\(if (.agent + .human) == 1 then "" else "s" end) waiting: \(.agent) agent, \(.human) human"; "\(.agent + .human) Commit\(if (.agent + .human) == 1 then " wartet" else "s warten" end): \(.agent) Agent, \(.human) Mensch")
     else L("Changes waiting (\(.pending // "?") commits; the commits could not be read)"; "Änderungen warten (\(.pending // "?") Commits; die Commits waren nicht lesbar)") end),
    (if (.prs | length) > 0 then "", "Pull requests:", (.prs[0:20][] | "- #\(.number) \(.title | safe) – \(kindtxt)"),
       (if (.prs | length) > 20 then L("- … and \((.prs | length) - 20) more (see all changes below)"; "- … und \((.prs | length) - 20) weitere (alle Änderungen unten)") else empty end) else empty end),
    (if (.loose | length) > 0 then "", L("Commits without a pull request:"; "Commits ohne Pull Request:"),
       (.loose[0:10][] | "- `\(.sha | safe)` \(.msg | safe) – \((.author // "?") | safe), \(.kind)"),
       (if (.loose | length) > 10 then L("- … and \((.loose | length) - 10) more"; "- … und \((.loose | length) - 10) weitere") else empty end) else empty end),
    (if (.risk | length) > 0 then "", L("Check before shipping:"; "Vor dem Ausliefern prüfen:"), (.risk[] | "- \(. | safe)") else empty end),
    (if .compareUrl then "", "[\(L("All changes"; "Alle Änderungen"))](\(.compareUrl))" else empty end))' <<<"$digest")"

approve_url=""; [ -n "$repo" ] && approve_url="https://github.com/$repo/actions/workflows/$workflow"
names_csv="$(jq -r '.names | join(",")' <<<"$digest")"
heads_csv="$(jq -r '.heads | join(",")' <<<"$digest")"
howto=""
if [ -n "$names_csv" ]; then
  howto="$(say "Nothing is deployed until a person approves." "Nichts wird deployt, bevor ein Mensch zustimmt.")"
  [ -n "$repo" ] && howto="$howto
- $(say "Add the label \`deploy-approved\` to the issue \"$title\" in $repo, or" "Setze im Issue \"$title\" in $repo das Label \`deploy-approved\`, oder")
- $(say "open [approve-deploy]($approve_url), press **Run workflow**, projects: \`$names_csv\`" "öffne [approve-deploy]($approve_url), drücke **Run workflow**, Projekte: \`$names_csv\`")"
fi
[ -n "$out" ] && printf '%s\n%s\n' "$markdown" "${howto:+
## $(say Approve Freigabe)

$howto}" > "$out"

# --- the issue: one per day, updated in place; older open digests are closed ---
# The list to approve is also posted as a comment by this token's account: approve-deploy.yml
# reads it from there (an unedited comment of that account), never from the issue body, which
# anyone with write access could change between the digest and the label.
issue_url=""
if [ "$issue" = 1 ] && [ -z "$names_csv" ] && [ "$partial" = true ]; then
  # Not all was read (an expired token): the list to approve stays.
  echo "issue: the state could not be read completely; open digests in $repo are left as they are"
elif [ "$issue" = 1 ] && [ -z "$names_csv" ]; then
  # Nothing waits now: an open digest of today (or earlier) must not approve this morning's list later.
  if [ "$dry" = 1 ]; then
    echo "issue: nothing waiting; open digests in $repo would be closed"
  else
    command -v gh >/dev/null 2>&1 || { echo "--issue needs gh (GitHub CLI)" >&2; exit 1; }
    open="$(gh issue list -R "$repo" --state open --label deploys-digest --limit 50 --json number,title,url)"
    for old in $(jq -r '.[] | select(.title | startswith("Deploys waiting – ")) | .number' <<<"$open"); do
      gh issue close "$old" -R "$repo" --comment "Nothing is waiting any more; closed so its label cannot approve an old list." >/dev/null 2>&1 || true
      echo "Closed issue #$old (nothing waiting)."
    done
  fi
elif [ "$issue" = 1 ]; then
  # GitHub takes 65,536 characters in an issue body: a longer list is cut, the approval part and
  # its marker always stay (DEPLOYS_DIGEST_MAX_BODY, for tests).
  max="${DEPLOYS_DIGEST_MAX_BODY:-60000}"; case "$max" in ''|*[!0-9]*) max=60000 ;; esac
  markdown="$(jq -rn --arg t "$markdown" --argjson n "$max" '$t | if length > $n then .[0:$n] + "\n\n… (cut: the list is longer than an issue can hold; see `deploys changed`)" else . end')"
  body="$markdown

## $(say Approve Freigabe)

$(say "Add the label \`deploy-approved\` to this issue to deploy: \`$names_csv\`." "Setze an diesem Issue das Label \`deploy-approved\`, um zu deployen: \`$names_csv\`.")
$(say "Or run [approve-deploy]($approve_url) with these projects. Nothing is deployed before." "Oder starte [approve-deploy]($approve_url) mit diesen Projekten. Vorher wird nichts deployt.")

<!-- deploys-approve: $names_csv -->"
  printf '%s\n' "$body" > "$tmp/body.md"
  if [ "$dry" = 1 ]; then
    printf 'issue: %s in %s\n%s\n' "$title" "$repo" "$body"
  else
    command -v gh >/dev/null 2>&1 || { echo "--issue needs gh (GitHub CLI)" >&2; exit 1; }
    gh label create deploys-digest -R "$repo" --color ededed --description "Daily list of deploys waiting" >/dev/null 2>&1 || true
    gh label create deploy-approved -R "$repo" --color 0e8a16 --description "A person approves the deploys listed in this issue" >/dev/null 2>&1 || true
    open="$(gh issue list -R "$repo" --state open --label deploys-digest --limit 50 --json number,title,url)"
    num="$(jq -r --arg t "$title" 'map(select(.title == $t)) | .[0].number // empty' <<<"$open")"
    if [ -n "$num" ]; then
      gh issue edit "$num" -R "$repo" --body-file "$tmp/body.md" >/dev/null
      issue_url="$(jq -r --arg t "$title" 'map(select(.title == $t)) | .[0].url' <<<"$open")"
      echo "Updated issue #$num."
    else
      issue_url="$(gh issue create -R "$repo" --title "$title" --body-file "$tmp/body.md" --label deploys-digest | tail -n 1)"
      num="${issue_url##*/}"
      echo "Opened issue $issue_url"
    fi
    # The list approve-deploy.yml deploys: the newest unedited comment of this account.
    printf 'The list a `deploy-approved` label deploys now: `%s`\n\n<!-- deploys-approve: %s -->\n<!-- deploys-approve-heads: %s -->\n' "$names_csv" "$names_csv" "$heads_csv" > "$tmp/approve.md"
    gh issue comment "$num" -R "$repo" --body-file "$tmp/approve.md" >/dev/null
    # A digest of an earlier day lists what waited then: close it, so its label cannot approve.
    for old in $(jq -r --arg t "$title" '.[] | select(.title != $t and (.title | startswith("Deploys waiting – "))) | .number' <<<"$open"); do
      gh issue close "$old" -R "$repo" --comment "Replaced by #$num." >/dev/null 2>&1 || true
    done
  fi
fi

# --- the message: a short version of the digest, with the button ---
if [ "$post" = 1 ]; then
  text="$(jq -r --argjson de "$de" '
    def L($e; $d): if $de then $d else $e end;
    # A PR title is written by whoever opened the PR: no @mentions, and no [text](url) or <url|text>
    # (a fake "Approve" link next to the real button in Discord, Teams, Matrix or Slack).
    def safe: tostring | gsub("@"; "@\u200b") | gsub("\\["; "(") | gsub("\\]"; ")") | gsub("<"; "\u2039") | gsub(">"; "\u203a") | gsub("[\u0000-\u001f\u202a-\u202e\u2066-\u2069]"; " ")
      | gsub("://"; ":\u200b//") | gsub("(?<w>[Ww][Ww][Ww])\\."; "\(.w)\u200b.");
    "\(.title)",
    (if .partial then L("(List incomplete: some projects could not be read.)"; "(Liste unvollständig: manche Projekte waren nicht lesbar.)") else empty end),
    (if (.prsUnread // 0) > 0 then L("(\(.prsUnread) PR(s) could not be read: counted as human.)"; "(\(.prsUnread) PR(s) nicht lesbar: als menschlich gezählt.)") else empty end),
    (if (.projects | length) == 0 then (if .partial then L("The state could not be read completely."; "Stand nicht vollständig lesbar.") else L("Nothing waiting."; "Nichts wartet.") end) else
      L("\(.agent) agent and \(.human) human commit\(if .human == 1 then "" else "s" end) in \(.projects | length) project\(if (.projects | length) == 1 then "" else "s" end).";
        "\(.agent) Agenten- und \(.human) menschliche\(if .human == 1 then "r Commit" else " Commits" end) in \(.projects | length) Projekt\(if (.projects | length) == 1 then "" else "en" end)."),
      (.projects[] | "• \(.name | safe): " + (if .known then L("\(.agent) agent, \(.human) human"; "\(.agent) Agent, \(.human) Mensch") else L("changes waiting"; "Änderungen warten") end)
        + (if (.prs | length) > 0 then " – " + (.prs[0:5] | map("#\(.number) \(.title | safe)") | join("; ")) + (if (.prs | length) > 5 then "; …" else "" end) else "" end)
        + (if (.risk | length) > 0 then L(" – check: "; " – prüfen: ") + (.risk[0:3] | map(safe) | join(", ")) else "" end)) end)' <<<"$digest")"
  link="" label=""
  if [ -n "$names_csv" ]; then
    text="$text
$(say "Nothing deploys until a person approves${repo:+ (projects: $names_csv)}." "Nichts wird deployt, bevor ein Mensch zustimmt${repo:+ (Projekte: $names_csv)}.")"
    [ -n "$issue_url" ] && text="$text
Issue: $issue_url (label deploy-approved)"
    [ -n "$approve_url" ] && { link="$approve_url"; label="$(say "Approve deploy" "Deploy freigeben")"; }
  fi
  # Every target (DEPLOYS_NOTIFY_URL, _URLS, _URL_FILE): one that fails does not stop the others; exit 1 at the end.
  [ -n "$urls" ] || urls="(no url)"   # a dry run without a URL: one pass with the default format
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    format="$(webhook_format "$u")"
    webhook_body "$format" "$text" "$link" "$label" || { post_rc=1; continue; }
    if [ "$dry" = 1 ]; then printf 'format: %s\n%s\n' "$format" "$WEBHOOK_BODY"; continue; fi
    if webhook_send "$u" "$format"; then echo "Posted ($format)."; else post_rc=1; fi
  done <<<"$urls"
fi

[ "$post" = 1 ] || [ "$issue" = 1 ] || printf '%s\n%s\n' "$markdown" "${howto:+
## Approve

$howto}"
# An empty list that was not read completely is a failed run, not "nothing to do".
[ "$partial" = false ] || [ -n "$names_csv" ] || exit 1
exit "${post_rc:-0}"
