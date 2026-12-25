# shellcheck shell=bash
# lib/sessions.sh — `deploys sessions`: which Claude Code cloud sessions finished, wait or seem stuck.
#
#   deploys sessions [--hours 6] [--repo <owner/name>] [--json]   the sessions of the watched repos
#   deploys sessions add|remove <owner/name>                      watch a repo (or stop)
#   deploys sessions repos                                        the watched repos and the settings
#   deploys sessions set prefix|wait|idle|hours|orphan <value>    branch prefix (claude/), minutes, hours
#
# There is no public interface for the state of a cloud session, so GitHub is the signal: a cloud session pushes a
# branch (claude/… by default) and opens a pull request, and its commits carry a "Claude-Session: <url>" trailer.
# The commit dates are rewritten when it pushes, so the time a branch was last pushed says little; the authored
# date of its first commit is when the work began. GraphQL, one call per repo and 100 more per further call: the pull
# requests updated within the window, and the branches (up to 10 calls).
# States of a row:
#   merged   the pull request was merged: the session is done, a slot is free
#   closed   closed without a merge
#   open     a pull request opened less than `wait` minutes ago (sessions that merge themselves do it in seconds)
#   waiting  a pull request open for `wait` minutes or more: it waits for someone
#   stuck    no change for `idle` minutes: an open pull request nobody touches, or a branch pushed without one
#   pushed   a branch without a pull request, pushed less than `idle` minutes ago
#   orphaned a branch that never had a pull request and has no commit for `orphan` hours (24): a session that ended
#            without one, or one that died. Listed also when it is older than the window (the newest 50 a repo)
# Each row also has lastActivity (the newest of its commit, the pull request's change and its end) and local: true when
# a Claude Code session on this Mac has that branch checked out (`deploys local-sessions`). A row that is not local is a
# session only in the cloud: summary.cloudOnly counts the running ones (open, waiting, stuck, pushed) of those.
# Settings in sessions.json in the config folder (never in the repo): {"repos":[…],"prefix":"claude/","wait":3,
# "idle":20,"hours":6,"orphan":24} (wait, idle, hours, orphan: at least 1). "bundle" in the answer names repos where more sessions than
# bundleTo (deploys local-sessions) have an open pull request. Read only: nothing here pushes, merges or closes anything.

SESSIONS_FILE="${CONFIG_DIR:-$HOME/.config/deploys}/sessions.json"

sessions_conf() {  # the settings with their defaults
  { cat "$SESSIONS_FILE" 2>/dev/null || echo '{}'; } | jq -c 'def n($d): if type == "number" and . >= 1 then floor else $d end;
    (if type == "object" then . else {} end)
    | {repos: ([.repos[]? | strings] | unique), prefix: (.prefix // "claude/"), wait: (.wait | n(3)), idle: (.idle | n(20)), hours: (.hours | n(6)),
       orphan: (.orphan | n(24))}' 2>/dev/null \
    || echo '{"repos":[],"prefix":"claude/","wait":3,"idle":20,"hours":6,"orphan":24}'
}
sessions_save() { json_keep "$SESSIONS_FILE"; jq . | atomic_write "$SESSIONS_FILE"; }

sessions_query() {
  cat <<'GRAPHQL'
query($owner:String!,$name:String!,$refs:String!,$prs:Boolean!,$heads:Boolean!,$prAfter:String,$refAfter:String){repository(owner:$owner,name:$name){
 defaultBranchRef{name}
 pullRequests(first:100,after:$prAfter,orderBy:{field:UPDATED_AT,direction:DESC}) @include(if:$prs){pageInfo{hasNextPage endCursor} nodes{number title url state headRefName createdAt updatedAt mergedAt closedAt
  first:commits(first:1){nodes{commit{authoredDate}}} last:commits(last:1){nodes{commit{committedDate message}}}}}
 refs(refPrefix:$refs,first:100,after:$refAfter,orderBy:{field:TAG_COMMIT_DATE,direction:DESC}) @include(if:$heads){pageInfo{hasNextPage endCursor} nodes{name associatedPullRequests{totalCount} target{... on Commit{committedDate authoredDate message}}}}}}
GRAPHQL
}

# sessions_fetch <owner/name> <prefix> <window start, epoch>: GitHub's answer for one repo, the pages joined, or
# {"error": "…"}. Pull requests are read until one is older than the window; GitHub does not order branches by date, so
# those are read to the end (10 calls at most).
sessions_fetch() {
  local out err refs="refs/heads/$2" all='{}' prs=true heads=true prc="" refc="" page=0 next
  case "$refs" in */) ;; *) refs="refs/heads/" ;; esac   # GitHub takes only a prefix that ends with /
  while [ "$page" -lt 10 ] && { [ "$prs" = true ] || [ "$heads" = true ]; }; do
    page=$((page + 1))
    if ! { out="$(gh api graphql -f query="$(sessions_query)" -f owner="${1%%/*}" -f name="${1#*/}" -f refs="$refs" \
             -F prs="$prs" -F heads="$heads" ${prc:+-f prAfter="$prc"} ${refc:+-f refAfter="$refc"} 2>&1)" \
           && jq -e '.data.repository' >/dev/null 2>&1 <<<"$out"; }; then
      err="${out:0:300}"   # no pipe: a long answer would end printf with SIGPIPE, and set -e this function
      jq -cn --arg e "$err" '{error: (if $e == "" then "no answer from gh" else $e end)}'
      return
    fi
    # both through stdin: hundreds of commit messages do not fit on a command line
    all="$(printf '%s\n%s\n' "$all" "$out" | jq -sc '.[0] as $a | .[1].data.repository as $n
      | {defaultBranchRef: ($n.defaultBranchRef // $a.defaultBranchRef),
         pullRequests: {nodes: (($a.pullRequests.nodes // []) + ($n.pullRequests.nodes // []))},
         refs: {nodes: (($a.refs.nodes // []) + ($n.refs.nodes // []))}}')"
    next="$(jq -r --argjson from "$3" '.data.repository
      | (.pullRequests | if .pageInfo.hasNextPage == true
            and ((.nodes | last | .updatedAt // "" | sub("\\.[0-9]+Z$"; "Z") | (try fromdateiso8601 catch 0)) >= $from)
          then .pageInfo.endCursor else "-" end),
        (.refs | if .pageInfo.hasNextPage == true then .pageInfo.endCursor else "-" end)' <<<"$out")"
    prc="${next%%$'\n'*}" refc="${next#*$'\n'}"
    [ "$prc" != - ] || { prs=false; prc=""; }
    [ "$refc" != - ] || { heads=false; refc=""; }
  done
  jq -c --arg refs "${refs#refs/heads/}" '. + {refsPrefix: $refs}' <<<"$all"
}

# jq: the rows of one repo. In: {repo, data, now, conf}. A pull request or branch outside the window is left out.
sessions_jq() {
  cat <<'JQ'
def t: if . == null then null else (sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) end;
def link: (tostring | [scan("https://claude\\.ai/code/session_[A-Za-z0-9]+")][0]);
.now as $now | .conf as $c | .repo as $repo | .data as $d
| ($d.defaultBranchRef.name // "main") as $main
| [$d.pullRequests.nodes[]? | select(($c.prefix == "") or (.headRefName | startswith($c.prefix)))] as $prs
| ($prs | map(.headRefName)) as $withPr
| ($now - $c.hours * 3600) as $from
| ([ $prs[] |
      (.last.nodes[0].commit.committedDate | t) as $pushed
      | ([.createdAt, .updatedAt, .mergedAt, .closedAt] | map(t) | max) as $touched
      | select($touched >= $from)
      | (.first.nodes[0].commit.authoredDate | t) as $began
      | (if .state == "MERGED" then "merged" elif .state == "CLOSED" then "closed"
         elif ($now - ([(.updatedAt | t), $pushed] | max)) >= $c.idle * 60 then "stuck"
         elif ($now - (.createdAt | t)) >= $c.wait * 60 then "waiting" else "open" end) as $s
      | {repo: $repo, branch: .headRefName, state: $s, title, pr: .number, url, session: (.last.nodes[0].commit.message | link),
         began: .first.nodes[0].commit.authoredDate, pushed: .last.nodes[0].commit.committedDate, opened: .createdAt,
         ended: (.mergedAt // .closedAt),
         minutes: (if $began == null then null else ((((.mergedAt // .closedAt) | t) // $now) - $began) / 60 | floor end),
         idleMinutes: (if $s == "merged" or $s == "closed" then null else (($now - ([(.updatedAt | t), $pushed] | max)) / 60 | floor) end),
         lastActivity: ([(.updatedAt | t), $pushed, ((.mergedAt // .closedAt) | t)] | map(select(. != null)) | max | todate)} ]
  + [ $d.refs.nodes[]? | ($d.refsPrefix + .name) as $b
      | select($b != $main and (($withPr | index($b)) | not))
      | (.target.committedDate | t) as $pushed | select($pushed != null and $pushed >= $from)
      | (($now - $pushed) / 60 | floor) as $idle
      | ((.associatedPullRequests.totalCount // null) == 0 and $idle >= $c.orphan * 60) as $orphan
      | {repo: $repo, branch: $b, state: (if $orphan then "orphaned" elif $idle >= $c.idle then "stuck" else "pushed" end), title: (.target.message | split("\n")[0]),
         pr: null, url: null, session: (.target.message | link), began: .target.authoredDate, pushed: .target.committedDate,
         opened: null, ended: null, minutes: ((($now - ((.target.authoredDate | t) // $pushed)) / 60) | floor), idleMinutes: $idle,
         lastActivity: ($pushed | todate)} ]
  # Orphaned before the window: never a pull request (GitHub counts every state), no commit for `orphan` hours.
  + ([ $d.refs.nodes[]? | ($d.refsPrefix + .name) as $b
      | select($b != $main and (($withPr | index($b)) | not) and (.associatedPullRequests.totalCount // null) == 0)
      | (.target.committedDate | t) as $pushed | select($pushed != null and $pushed < $from and ($now - $pushed) >= $c.orphan * 3600)
      | {repo: $repo, branch: $b, state: "orphaned", title: (.target.message | split("\n")[0]), pr: null, url: null,
         session: (.target.message | link), began: .target.authoredDate, pushed: .target.committedDate, opened: null, ended: null,
         minutes: null, idleMinutes: ((($now - $pushed) / 60) | floor), lastActivity: ($pushed | todate)} ]
     | sort_by(.pushed) | reverse | .[0:50]))
JQ
}

# sessions_local: ["owner/name#branch"] (lower-case repo) of the branches Claude Code sessions on this Mac have checked out.
# Tests (DEPLOYS_TESTING=1): DEPLOYS_SESSIONS_LOCAL is that array as JSON.
sessions_local() {
  if [ "${DEPLOYS_TESTING:-}" = 1 ] && [ -n "${DEPLOYS_SESSIONS_LOCAL+x}" ]; then printf '%s\n' "${DEPLOYS_SESSIONS_LOCAL:-[]}"; return; fi
  declare -F lsess_snapshot >/dev/null || { echo '[]'; return 0; }
  local cwd repo b
  { lsess_snapshot 2>/dev/null | jq -r '.sessions[]?.cwd // empty' | sort -u | while IFS= read -r cwd; do
      repo="$(git -C "$cwd" remote get-url origin 2>/dev/null | sed -E -n "s#^(https://|git@|ssh://git@)${GITHUB_WEB_HOST:-github.com}[:/]([^/]+/[^/]+)\$#\2#p" | sed 's/\.git$//')"
      b="$(git -C "$cwd" rev-parse --abbrev-ref HEAD 2>/dev/null)" || continue
      [ -n "$repo" ] && [ "$b" != HEAD ] && printf '%s#%s\n' "$(printf '%s' "$repo" | tr '[:upper:]' '[:lower:]')" "$b"
    done; } | jq -Rsc 'split("\n") | map(select(length > 0)) | unique'
}

sessions_report() {  # sessions_report <hours or ""> <repo or "">: the whole answer as JSON
  local conf now repos r data from bundle=3 rows='[]' errors='[]'
  conf="$(sessions_conf)"; now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  [ -z "$1" ] || conf="$(jq -c --argjson h "$1" '.hours = $h' <<<"$conf")"
  from=$((now - $(jq -r .hours <<<"$conf") * 3600))
  ! declare -F lsess_conf >/dev/null || bundle="$(lsess_conf | jq -r .bundleTo)"
  if [ -n "$2" ]; then repos="$2"; else repos="$(jq -r '.repos[]' <<<"$conf")"; fi
  # All of them at the same time (at most 6), then judged in their order.
  local t i=0 prefix; t="$(mktemp -d)"; prefix="$(jq -r .prefix <<<"$conf")"
  for r in $repos; do
    i=$((i + 1))
    while [ "$(jobs -r | wc -l)" -ge 6 ]; do sleep 0.1; done
    sessions_fetch "$r" "$prefix" "$from" > "$t/$i" </dev/null &
  done
  wait
  i=0
  for r in $repos; do
    i=$((i + 1)); data="$(cat "$t/$i")"
    [ -n "$data" ] || data='{"error":"the repo could not be read"}'
    if jq -e '.error' >/dev/null <<<"$data"; then
      errors="$(jq -c --arg r "$r" --argjson d "$data" '. + [{repo: $r, error: $d.error}]' <<<"$errors")"; continue
    fi
    rows="$(printf '%s\n%s\n' "$rows" "$data" | jq -sc --arg r "$r" --argjson now "$now" --argjson c "$conf" \
      ".[0] + (.[1] | {repo: \$r, data: ., now: \$now, conf: \$c} | $(sessions_jq))")"
  done
  rm -rf "${t:?}"
  rows="$(jq -c --argjson l "$(sessions_local)" 'map(. + {local: (((.repo | ascii_downcase) + "#" + .branch) as $k | ($l | index($k)) != null)})' <<<"$rows")"
  printf '%s\n' "$rows" | jq --argjson errors "$errors" --argjson conf "$conf" --argjson now "$now" --argjson bundle "$bundle" '
    (sort_by(.ended // .pushed // .opened // "") | reverse) as $r
    | {at: ($now | todate), settings: ($conf | del(.repos)), repos: $conf.repos, errors: $errors,
       bundle: ([$r[] | select(.pr != null and (.state == "open" or .state == "waiting" or .state == "stuck"))]
         | group_by(.repo) | map({repo: .[0].repo, sessions: (map(.session // .branch) | unique | length), bundleTo: $bundle})
         | map(select(.sessions > $bundle))),
       summary: {merged: ([$r[] | select(.state == "merged")] | length),
                 mergedLastHour: ([$r[] | select(.state == "merged" and ((.ended | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601) >= $now - 3600))] | length),
                 open: ([$r[] | select(.state == "open" or .state == "pushed")] | length),
                 waiting: ([$r[] | select(.state == "waiting")] | length), stuck: ([$r[] | select(.state == "stuck")] | length),
                 closed: ([$r[] | select(.state == "closed")] | length),
                 orphaned: ([$r[] | select(.state == "orphaned")] | length),
                 cloudOnly: ([$r[] | select((.local | not) and (.state == "open" or .state == "waiting" or .state == "stuck" or .state == "pushed"))] | length)},
       sessions: $r}'
}

sessions_print() {  # stdin: the JSON of sessions_report
  jq -r '
    def ago: if . == null then "" else "\(.) min" end;
    def quiet: if . < 2880 then "\(.) min" else "\(. / 1440 | floor) days" end;
    if (.repos | length) == 0 and (.sessions | length) == 0 then
      "No repo is watched. Add one: deploys sessions add <owner/name>"
    else
      "Cloud sessions of the last \(.settings.hours) h (\(.repos | join(", "))):",
      "  \(.summary.mergedLastHour) merged in the last hour, \(.summary.waiting) waiting, \(.summary.stuck) stuck, \(.summary.open) open"
        + (if (.summary.cloudOnly // 0) > 0 then ", \(.summary.cloudOnly) running only in the cloud" else "" end)
        + (if (.summary.orphaned // 0) > 0 then ", \(.summary.orphaned) orphaned (no pull request, no commit for \(.settings.orphan) h)" else "" end),
      (.errors[] | "  \(.repo): not read (\(.error | split("\n")[0]))"),
      (.bundle[]? | "  \(.repo): \(.sessions) sessions have open pull requests; bundle tasks into \(.bundleTo) at most"),
      (if (.sessions | length) == 0 then "  No session branch or pull request in this time." else empty end),
      (.sessions[] | "  \(.state | ("         " + .)[-8:])  \(.branch)\(if .pr then "  #\(.pr)" else "" end)  \(.minutes | ago)\(if .idleMinutes then ", quiet \(.idleMinutes | quiet)" else "" end)\(if .local then "  (on this Mac)" else "" end)  \(.title // "" | .[0:60])")
    end'
}

# sessions_summary <report JSON>: what today's cloud sessions brought: started, with a pull request, merged, live
# (their pull request is in a deploy of the journal).
# sessions_midnight: the epoch of this day's local midnight (the offset from UTC via date +%z, so no GNU or BSD
# date parsing). DEPLOYS_NOW fixes the clock in tests.
sessions_midnight() {
  local now z off
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  z="$(date +%z 2>/dev/null)"; case "$z" in [+-][0-9][0-9][0-9][0-9]) ;; *) z="+0000" ;; esac
  off=$(( (10#${z:1:2} * 3600 + 10#${z:3:2} * 60) * ${z:0:1}1 ))
  echo $(( now - (now + off) % 86400 - ( (now + off) % 86400 < 0 ? 86400 : 0 ) ))
}

sessions_summary() {
  local live='[]' jf today out
  jf="$(journal_all_file)"; today="$(sessions_midnight)"
  [ ! -s "$jf" ] || live="$(jq -cRs '[split("\n")[] | fromjson? | objects | select((.prs | type) == "array" and (.repo | type) == "string" and .result != "failed") | .repo as $r | .prs[].n | "\($r | ascii_downcase)#\(.)"] | unique' < "$jf" 2>/dev/null)" || live='[]'
  [ -n "$live" ] || live='[]'
  out="$(jq -c --argjson live "$live" --argjson day "$today" '
    [.sessions[] | select((.began // "" | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch 0) >= $day)] as $s
    | {started: ($s | length), withPR: ($s | map(select(.pr != null)) | length), merged: ($s | map(select(.state == "merged")) | length),
       live: ($s | map(select(.state == "merged" and ("\(.repo | ascii_downcase)#\(.pr)" as $k | $live | index($k)) != null)) | length)}' <<<"$1")"
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r '"Cloud sessions started today: \(.started), with a pull request: \(.withPR), merged: \(.merged), live: \(.live)"' <<<"$out"; fi
}

sessions_main() {
  local hours="" repo="" conf summary=""
  case "${1:-}" in
    add|remove)
      [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "deploys sessions $1 <owner/name>"
      conf="$(sessions_conf)"
      if [ "$1" = add ]; then jq --arg r "$2" '.repos = (.repos + [$r] | unique)' <<<"$conf" | sessions_save
      else jq --arg r "$2" '.repos -= [$r]' <<<"$conf" | sessions_save; fi
      echo "Watched repos: $(sessions_conf | jq -r '.repos | if length == 0 then "none" else join(", ") end')"; return ;;
    repos)
      if [ "${json:-0}" = 1 ]; then sessions_conf | jq .; else sessions_conf | jq -r '"Watched repos: \(.repos | if length == 0 then "none" else join(", ") end)",
        "Branch prefix: \(if .prefix == "" then "(every branch)" else .prefix end), waiting after \(.wait) min, stuck after \(.idle) min, window \(.hours) h, orphaned after \(.orphan) h"'; fi
      return ;;
    set)
      case "${2:-}" in
        prefix) [[ "${3-}" =~ ^([A-Za-z0-9_.-]+/)*$ ]] || die_usage "deploys sessions set prefix <name/> (empty: every branch)"
                sessions_conf | jq --arg v "${3-}" '.prefix = $v' | sessions_save ;;
        wait|idle|hours|orphan) [[ "${3:-}" =~ ^[1-9][0-9]{0,3}$ ]] || die_usage "deploys sessions set $2 <number, 1-9999>"
                sessions_conf | jq --arg k "$2" --argjson v "$3" '.[$k] = $v' | sessions_save ;;
        *) die_usage "deploys sessions set prefix|wait|idle|hours|orphan <value>" ;;
      esac
      sessions_main repos; return ;;
  esac
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --summary) summary=1 ;;
      --hours) [[ "${2:-}" =~ ^[1-9][0-9]{0,2}$ ]] || die_usage "--hours takes 1 to 999"; hours="$2"; shift ;;
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/name"; repo="$2"; shift ;;
      *) die_usage "Unknown option $1. Usage: deploys sessions [--hours 6] [--repo <owner/name>] [--summary] [--json] | add|remove <owner/name> | repos | set <key> <value>" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys sessions needs the GitHub CLI (gh), logged in: gh auth login"
  if [ -n "$summary" ]; then
    # "Today" is since local midnight: without --hours, read that far back (not only the default hours).
    if [ -z "$hours" ]; then
      local now; now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
      hours=$(( (now - $(sessions_midnight)) / 3600 + 1 ))
    fi
    sessions_summary "$(sessions_report "$hours" "$repo")"; return
  fi
  if [ "${json:-0}" = 1 ]; then sessions_report "$hours" "$repo"; else sessions_report "$hours" "$repo" | sessions_print; fi
}
