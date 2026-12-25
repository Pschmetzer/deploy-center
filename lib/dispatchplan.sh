# shellcheck shell=bash
# lib/dispatchplan.sh — `deploys dispatch plan`: a list of tasks becomes 1 to 3 bundles, each with a model and a ready
# session brief. It only writes text: nothing is started, sent or saved (starting is up to you, or a Claude session).
#
#   deploys dispatch plan [<file>|-] [--task "text"]... [--repo <owner/name>] [--bundles 1|2|3] [--out <dir>] [--json]
#
# The list: a file, stdin ("-", or nothing and a pipe) or --task, one task each. In a file a task is a "## " or "### "
# section (heading and text), else a list item ("- ", "* ", "1. ", "- [ ] "; indented lines belong to it), else a
# paragraph (blank lines between), else a line. Done items ("- [x]", ~~struck~~) are left out; 30 tasks at most.
# Each task gets its kind (lib/x-checklist.sh: migration, auth, build-fix, api, ui, docs, small; "other" when nothing
# points to a kind, or a hard task looks small) and an id
# ([dc-task:<id>], from the repo and its text, the same as the backlog items of `dispatch list`). Each bundle says where
# it would run (local or cloud, the rule of `dispatch list`) and, with --repo, which open pull requests may be the same
# work (GitHub, read only); a cloud bundle comes with the `dispatch start` line that would start it.
# Bundles: tasks of related kinds go together (migration, api and auth: backend; ui and docs: interface; build-fix;
# small); with more groups than --bundles (default 3) the small tasks join the smallest bundle, then the two smallest
# bundles merge. The model of a bundle: opus when a task names architecture or a hard bug (race, deadlock, leak, data
# loss, an unclear root cause), haiku when every task is small, else sonnet. A suggestion: change it as you like.
# Each brief: the tasks with their markers, the rule "start from origin/main, full type check before each push, push
# the branch and open a pull request", and the checklist of each kind in the bundle. --out writes brief-<n>.md files
# into a folder (created; existing briefs there are replaced). The pull requests that come of it: deploys prs, deploys
# sessions (the markers are in their titles or bodies). Sourced by lib/x-dispatch.sh; uses checklist_kind_of,
# checklist_brief, dispatch_places, trap_fn, exit_rm, die, die_usage, json.

DISPATCH_HARD_RE='\b(architect\w*|architektur\w*|redesign|rewrite|neu schreiben|race conditions?|races?|deadlocks?|memory leaks?|speicherleck\w*|data loss|datenverlust|corrupt\w*|concurrency|nebenläufig\w*|heisenbug|intermittent\w*|sporadisch\w*|unclear (root )?cause|root cause unknown|ursache unklar|security hole|sicherheitslücke|multi-tenant\w*|sharding|scaling strategy|migration strategy)\b'

# dispatch_plan_split: stdin is the list as text; one task a line out (JSON strings). Pure.
dispatch_plan_split() {
  jq -Rsc '
    def clean: gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "");
    def done: test("^\\s*([-*]|[0-9]+[.)])\\s+\\[[xX]\\]") or test("^\\s*([-*]|[0-9]+[.)])\\s+~~") or test("✅");
    split("\n") | map(sub("\r$"; "")) as $l
    | if any($l[]; test("^#{2,3} +\\S")) then
        reduce $l[] as $x ([]; if ($x | test("^#{2,3} +\\S")) then . + [[$x | sub("^#+ +"; "")]] elif length > 0 then .[-1] += [$x] else . end)
        | map(select((.[0] | done) | not) | map(select(test("^\\s*(#|<!--)") | not)) | join(" ") | clean)
      elif any($l[]; test("^\\s{0,3}([-*]|[0-9]+[.)])\\s+\\S")) then
        reduce $l[] as $x ([]; if ($x | test("^\\s{0,3}([-*]|[0-9]+[.)])\\s+\\S")) then . + [[$x]]
                               elif length > 0 and ($x | test("^\\s{2,}\\S")) then .[-1] += [$x] else . + [[]] end)
        | map(select(length > 0) | select((.[0] | done) | not) | map(sub("^\\s*([-*]|[0-9]+[.)])\\s+(\\[ \\]\\s+)?"; "")) | join(" ") | clean)
      elif any(($l | join("\n") | split("\n\n")[]); (split("\n") | map(select(test("\\S"))) | length) > 1) and ($l | join("\n") | test("\n\\s*\n")) then
        ($l | join("\n") | split("\n") | reduce .[] as $x ([[]]; if ($x | test("^\\s*$")) then . + [[]] else .[-1] += [$x] end))
        | map(select(length > 0) | join(" ") | clean)
      else $l | map(select(test("^\\s*#") | not) | select((. | done) | not) | clean) end
    | map(select(length >= 3) | gsub("~~"; "") | .[0:2000]) | .[0:30][]'
}

# dispatch_plan_id <repo key> <text>: the 10-digit id, as dispatch_items makes it.
dispatch_plan_id() {
  jq -rn --arg r "$1" --arg t "$2" '"\($r)\u0000\($t)" | @base64 | explode | reduce .[] as $c (5381; (. * 33 + $c) % 4294967296)
    | tostring | ("0000000000" + .) | .[-10:]'
}

# dispatch_plan_bundle <max>: stdin [{id, text, kind, hard}]; out [[task, ...], ...], 1 to <max> bundles. Pure.
dispatch_plan_bundle() {
  jq -c --argjson max "$1" '
    def fam: {migration: "backend", api: "backend", auth: "backend", ui: "interface", docs: "interface", "build-fix": "build", small: "small"}[.kind] // "other";
    def order: fam as $f | ["build", "backend", "interface", "other", "small"] | index($f) // 9;
    (group_by(fam) | sort_by(.[0] | order)) as $g
    | (if ($g | length) > $max and any($g[]; .[0] | fam == "small") and ($g | length) > 1 then
         ([$g[] | select(.[0] | fam != "small")] | sort_by(length)) as $rest | ([$g[] | select(.[0] | fam == "small")] | add) as $s
         | [$rest[0] + $s] + $rest[1:]
       else $g end)
    | until(length <= $max; sort_by(length) | [.[0] + .[1]] + .[2:])
    | sort_by(-length)'
}

# dispatch_plan_model <bundle>: {model, why}. Pure.
dispatch_plan_model() {
  jq -c 'if any(.[]; .hard) then {model: "opus", why: "names architecture or a hard bug: \([.[] | select(.hard) | .hardWord] | unique | join(", "))"}
    elif all(.[]; .kind == "small") then {model: "haiku", why: "only small tasks"}
    else {model: "sonnet", why: "implementation work"} end' <<<"$1"
}

# dispatch_plan_overlaps <tasks JSON [{id, text}]> <open pull requests JSON [{number, title, body, files}]>: [{id, pr, why}], the
# open pull requests that may be the same work as a task: one carries its marker, changes a file the task names, or has
# a title whose words are nearly all in the task. Pure.
dispatch_plan_overlaps() {
  jq -n --argjson t "$1" --slurpfile p <(printf '%s' "$2") '
    def stop: ["the","and","for","with","from","into","that","this","fix","fixes","add","adds","update","make","use","new",
      "more","when","not","der","die","das","und","mit","für","von","bei","ein","eine","als","auf","neu"];
    def words: ascii_downcase | [scan("[a-z0-9äöüß]+")] | map(select(length >= 3)) | unique | . - stop;
    [$t[] | . as $x | ($x.text | words) as $w | ($x.text | ascii_downcase) as $low
     | $p[0][] | . as $pr | (($pr.title // "") | words) as $tw
     | ($tw - ($tw - $w) | length) as $common
     | ([($pr.files // [])[] | select(ascii_downcase as $f | $low | contains($f))]) as $files
     | (if (($pr.title // "") + "\n" + ($pr.body // "") | contains("dc-task:\($x.id)")) then "carries its marker"
        elif ($files | length) > 0 then "changes \($files[:3] | join(", "))"
        elif $common >= 2 and $common * 10 >= ($tw | length) * 6 then "similar title"
        else empty end) as $why
     | {id: $x.id, pr: $pr.number, title: (($pr.title // "") | gsub("[\u0000-\u001f\u007f]"; " ") | .[0:80]), why: $why}]'
}

# dispatch_plan_prs <owner/name> <tasks JSON>: the open pull requests (the newest 100) as [{number, title, body, files}]; the
# files of the newest 30 are read only when a task names a file. 1 when GitHub did not answer.
dispatch_plan_prs() {
  local list n files out
  command -v gh >/dev/null 2>&1 || return 1
  list="$(gh api "repos/$1/pulls?state=open&sort=created&direction=desc&per_page=100" </dev/null 2>/dev/null \
    | jq -c '[.[] | {number, title, body: ((.body // "") | .[0:4000]), files: []}]' 2>/dev/null)" || return 1
  [ -n "$list" ] || return 1
  if jq -e 'any(.[].text; test("[A-Za-z0-9_-]\\.[A-Za-z]{1,8}\\b"))' >/dev/null <<<"$2"; then
    for n in $(jq -r '.[0:30][].number' <<<"$list"); do
      files="$(gh api "repos/$1/pulls/$n/files?per_page=100" </dev/null 2>/dev/null | jq -c '[.[].filename]' 2>/dev/null)" || return 1
      [ -n "$files" ] || return 1
      out="$(jq -c --argjson n "$n" --slurpfile f <(printf '%s' "$files") 'map(if .number == $n then .files = $f[0] else . end)' <<<"$list")" || return 1
      list="$out"
    done
  fi
  printf '%s\n' "$list"
}

# dispatch_plan_brief <n> <of> <repo> <bundle JSON with model>: the brief for one session.
dispatch_plan_brief() {
  local k
  jq -r --arg n "$1" --arg of "$2" --arg r "$3" '
    "# Session brief \($n) of \($of): \(.title)", "",
    "Suggested model: \(.model) (\(.modelWhy)).",
    (if $r != "" then "Repository: \($r)." else "Work in the repository this session runs in." end), "",
    ((.overlaps // []) | if length > 0 then "Open pull requests that may be the same work (look before you start):",
       (.[] | "- #\(.pr) \(.title): \(.why) (task [dc-task:\(.id)])"), "" else empty end),
    "Do these tasks one after the other:",
    (.tasks | to_entries[] | "\(.key + 1). [dc-task:\(.value.id)] \(.value.text)"), "",
    "How to work:",
    "- Start from the newest origin/main: git fetch origin, then a new branch from origin/main.",
    "- First check main and the open pull requests: a task that is done there already is skipped; say so.",
    "- Before each push, merge the newest origin/main into your branch again and run the full type check of the project (and the tests of what you changed); push only when they are green.",
    "- Push the branch and open a pull request. Put the marker of each task (for example [dc-task:\(.tasks[0].id)]) into its commit messages and list the markers in the pull request body.",
    "- Never merge, never deploy, never force-push."' <<<"$4"
  for k in $(jq -r '[.tasks[].kind | select(. != "small")] | unique | .[]' <<<"$4"); do
    local b; b="$(checklist_brief "$k")"; [ -z "$b" ] || printf '\n%s\n' "$b"
  done
}

dispatch_plan_main() {
  local src="" tasks=() repo="" max=3 out="" t text list='[]' id kind k usage='Usage: deploys dispatch plan [<file>|-] [--task "text"]... [--repo <owner/name>] [--bundles 1|2|3] [--out <dir>] [--json]'
  declare -F checklist_kind_of >/dev/null || die "dispatch plan needs lib/x-checklist.sh next to deploys."
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --task) [ -n "${2:-}" ] || die_usage "--task takes the text of a task"; tasks+=("$2"); shift ;;
      --repo) case "${2:-}" in [A-Za-z0-9]*/[A-Za-z0-9]*) ;; *) die_usage "--repo takes owner/name" ;; esac
              case "$2" in *[!A-Za-z0-9._/-]*|*/*/*) die_usage "--repo takes owner/name" ;; esac; repo="$2"; shift ;;
      --bundles) case "${2:-}" in 1|2|3) max="$2" ;; *) die_usage "--bundles takes 1, 2 or 3" ;; esac; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "--out takes a folder"; out="$2"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      -) [ -z "$src" ] || die_usage "$usage"; src=- ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$src" ] || die_usage "$usage"; [ -f "$1" ] || die "No file $1"; src="$1" ;;
    esac
    shift
  done
  [ -n "$src" ] || [ "${#tasks[@]}" -gt 0 ] || [ -t 0 ] || src=-
  [ -n "$src" ] || [ "${#tasks[@]}" -gt 0 ] || die_usage "Give the tasks: a file, - for stdin, or --task \"text\". $usage"
  local tf; tf="$(mktemp)"; trap_fn exit_rm "$tf"
  {
    if [ "$src" = - ]; then head -c 200000; elif [ -n "$src" ]; then head -c 200000 "$src"; fi | dispatch_plan_split
    [ "${#tasks[@]}" -eq 0 ] || for t in "${tasks[@]}"; do printf '%s\n' "$t" | jq -Rsc 'gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "") | .[0:2000] | select(length >= 3)'; done
  } > "$tf" || true
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    text="$(jq -r . <<<"$t")"
    id="$(dispatch_plan_id "${repo:-plan}" "$text")"
    kind="$(jq -n --arg t "$text" '{text: $t, files: [$t | scan("[A-Za-z0-9_./-]+/[A-Za-z0-9_.-]+\\.[A-Za-z0-9]+|[A-Za-z0-9_-]+\\.(sql|tsx|jsx|css|scss|vue|svelte|graphql|proto)\\b") | if type == "array" then .[0] else . end]}' | checklist_kind_of | jq -r 'if .kind == "small" and (.why | startswith("nothing")) then "other" else .kind end')"
    k="$(jq -rn --arg t "$text" --arg re "$DISPATCH_HARD_RE" '[$t | ascii_downcase | match($re) | .string][0] // ""')"
    [ -z "$k" ] || [ "$kind" != small ] || kind=other   # hard work is never small
    list="$(jq -c --arg id "$id" --arg t "$text" --arg k "$kind" --arg h "$k" '. + [{id: $id, text: $t, kind: $k, hard: ($h != ""), hardWord: $h}]' <<<"$list")"
  done < "$tf"
  rm -f "$tf"
  [ "$(jq length <<<"$list")" -gt 0 ] || die "No task found: one a line, a list item or a \"## \" section."
  list="$(jq -c 'reduce .[] as $x ([]; if any(.[]; .id == $x.id) then . else . + [$x] end)' <<<"$list")"   # the same task twice: once
  local bundles res='[]' b m n=0 of brief
  local prs overlaps='[]' checked=false placed
  if [ -n "$repo" ]; then
    if prs="$(dispatch_plan_prs "$repo" "$list")"; then overlaps="$(dispatch_plan_overlaps "$list" "$prs")" && checked=true; fi
    [ "$checked" = true ] || { overlaps='[]'; echo "dispatch plan: GitHub did not answer, so open pull requests were not compared." >&2; }
  fi
  bundles="$(dispatch_plan_bundle "$max" <<<"$list")"
  of="$(jq length <<<"$bundles")"
  while IFS= read -r b; do
    n=$((n + 1)); m="$(dispatch_plan_model "$b")"
    b="$(jq -c --argjson m "$m" '{tasks: ., kinds: ([.[].kind] | unique), model: $m.model, modelWhy: $m.why,
      title: ([.[].kind] | unique | map({migration: "database", auth: "login and permissions", "build-fix": "build fix", api: "API", ui: "interface", docs: "docs", small: "small tasks", other: "other work"}[.]) | join(", ") | (.[0:1] | ascii_upcase) + .[1:])}' <<<"$b")"
    # where it would run, by the rule of `dispatch list`: one task that needs the Mac keeps its bundle there
    placed="$(jq -c .tasks <<<"$b" | dispatch_places "${repo:-plan/tasks}" "")" || die "Could not decide where bundle $n runs."
    b="$(jq -c --argjson p "$placed" --argjson o "$overlaps" '([$p[] | select(.place == "local")][0]) as $l
      | . + {place: (if $l then "local" else "cloud" end), placeWhy: ($l.placeWhy // "needs nothing of this Mac"),
        overlaps: [.tasks[].id as $i | $o[] | select(.id == $i)]}' <<<"$b")"
    brief="$(dispatch_plan_brief "$n" "$of" "$repo" "$b")"
    res="$(jq -c --argjson b "$b" --arg br "$brief" --argjson n "$n" '. + [$b + {n: $n, tasks: [$b.tasks[] | {id, text, kind}], brief: $br}]' <<<"$res")"
  done < <(jq -c '.[]' <<<"$bundles")
  if [ -n "$out" ]; then
    mkdir -p "$out" || die "Cannot create $out"
    rm -f "$out"/brief-[0-9].md
    for n in $(seq 1 "$of"); do jq -r --argjson n "$n" '.[$n - 1].brief' <<<"$res" > "$out/brief-$n.md" || die "Cannot write $out/brief-$n.md"; done
  fi
  res="$(jq -c --arg r "$repo" --arg o "$out" --argjson t "$(jq length <<<"$list")" --argjson c "$checked" '{repo: (if $r == "" then null else $r end), tasks: $t, overlapChecked: $c, bundles: .,
    files: (if $o == "" then [] else [range(1; length + 1) as $i | "\($o)/brief-\($i).md"] end),
    follow: "Nothing was started. The pull requests of these sessions carry the [dc-task:<id>] markers: deploys prs, deploys sessions."}' <<<"$res")"
  if [ "${json:-0}" = 1 ]; then jq . <<<"$res"; return 0; fi
  jq -r '"\(.tasks) task\(if .tasks == 1 then "" else "s" end) in \(.bundles | length) bundle\(if (.bundles | length) == 1 then "" else "s" end):",
    (.repo as $r | .bundles[] | "  \(.n). \(.title): \(.tasks | length) task\(if (.tasks | length) == 1 then "" else "s" end), \(.model) (\(.modelWhy)), \(if .place == "local" then "on this Mac: \(.placeWhy)" else "cloud" end)",
      (.overlaps[] | "     may be in #\(.pr) already: \(.why)"),
      (if $r != null and .place == "cloud" then "     start: deploys dispatch start --repo \($r) --model \(.model) --sessions 1 --yes -- \([.tasks[].text] | @sh)" else empty end)),
    (if (.files | length) > 0 then "Briefs written: \(.files | join(", "))" else (.bundles[] | "", "----", "", .brief) end),
    "", .follow' <<<"$res"
}
