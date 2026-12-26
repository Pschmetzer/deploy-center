# shellcheck shell=bash
# Deploy Center — savings: what auto-deploy would cost (simulate) and what turning it off saved (ledger).
# Sourced by `deploys` for `deploys simulate` and `deploys ledger`; it uses the script's helpers
# (all_json, vercel_call, render_call, $REPOS, $CONFIG_DIR).
#
# Everything here is an ESTIMATE, and the JSON says how it was made:
#   pushes to the deploy branch (GitHub)  x  the average build of that project.
# Pushes come from GitHub's activity list; where that cannot be read, commits on the branch stand
# in (one push may carry several commits, so that count is an upper bound). The average build is
# the mean duration of the project's recent finished builds. A price per build comes from Vercel's
# billing (`deploys costs`), else from the team's price per build minute, else from a rate you set:
#   DEPLOYS_VERCEL_USD_PER_MIN   price of one Vercel build minute (only used without billing data)
#   DEPLOYS_RENDER_USD_PER_MIN   price of one Render pipeline minute (Render has no billing API)
# or, without those, from prices.json (`deploys price set vercel 0.008`).
#
# The calculations are pure jq on one "facts" document (sv_simulate_from, sv_ledger_from), so the
# tests feed them fixtures; only sv_facts talks to GitHub, Vercel and Render.

SV_MAX_JOBS=6

# prices.json: {"vercelUsdPerMinute":0.0, "<provider id>UsdPerMinute":0.0, …}, written by `deploys price`.
PRICES="$CONFIG_DIR/prices.json"

# The price of one build minute you set: DEPLOYS_<P>_USD_PER_MIN (dashes become underscores), else prices.json, else empty.
sv_rate() {  # sv_rate <provider id>
  local env up
  case "$1" in ''|*[!a-z0-9-]*) return 0 ;; esac
  up="$(printf '%s' "$1" | tr 'a-z-' 'A-Z_')"; env="$(printenv "DEPLOYS_${up}_USD_PER_MIN" 2>/dev/null || true)"
  if [ -n "$env" ]; then echo "$env"; return 0; fi
  [ -f "$PRICES" ] || return 0
  jq -r --arg k "${1}UsdPerMinute" '.[$k] // empty | numbers' "$PRICES" 2>/dev/null || true
}

# Every price you set, as {<id>UsdPerMinute: usd}: all keys of prices.json and DEPLOYS_<P>_USD_PER_MIN (the variables win);
# vercel and render are always there (null when unset).
sv_rates_json() {
  local ids id r out
  ids="$({ echo vercel; echo render; [ -f "$PRICES" ] && jq -r 'keys[] | select(endswith("UsdPerMinute")) | sub("UsdPerMinute$"; "")' "$PRICES" 2>/dev/null
    printenv | sed -nE 's/^DEPLOYS_([A-Z0-9_]+)_USD_PER_MIN=.*/\1/p' | tr 'A-Z_' 'a-z-'; } | sort -u)"
  out='{}'
  for id in $ids; do
    r="$(sv_rate "$id")"
    out="$(jq -c --arg k "${id}UsdPerMinute" --arg v "$r" '. + {($k): ($v | tonumber? // null)}' <<<"$out")"
  done
  echo "$out"
}

# sv_rates_by_host: {<id or name of the host in lower case>: usd} for every price you set: the journal writes the host's name
# ("Cloudflare Pages"), prices.json its id.
sv_rates_by_host() {
  local id r label out='{}'
  while IFS="$(printf '\t')" read -r id r; do
    label=""; ! declare -F "${id//-/_}_meta" >/dev/null || label="$("${id//-/_}_meta" | jq -r '.label // "" | ascii_downcase')"
    out="$(jq -c --arg i "$id" --arg l "$label" --argjson r "$r" '. + {($i): $r} + (if $l == "" then {} else {($l): $r} end)' <<<"$out")"
  done < <(sv_rates_json | jq -r 'to_entries[] | select((.value | type) == "number" and .value >= 0) | [(.key | sub("UsdPerMinute$"; "")), .value] | @tsv')
  echo "$out"
}


# The last answers of GitHub and the hosts, kept for an hour (DEPLOYS_SAVINGS_TTL seconds, 0 reads
# everything again): the app asks often, and each project costs several calls.
SV_CACHE="$CONFIG_DIR/savings-cache"
SV_TTL="${DEPLOYS_SAVINGS_TTL:-3600}"
case "$SV_TTL" in ''|*[!0-9]*) SV_TTL=3600 ;; esac
# Days of Vercel billing the price of one build comes from, whatever --days says (costBasisDays).
SV_COST_DAYS=7

# The projects with their repo, branch and the moment auto-deploy was first turned off (or null).
sv_projects() {
  local roff="$CONFIG_DIR/render-off.json" off='{}' list
  # Only read here: simulate and ledger write nothing into the config for it (observers, read-only folders).
  [ ! -f "$roff" ] || off="$(jq -c 'if type == "object" then . else {} end' "$roff" 2>/dev/null)" || off='{}'
  [ -n "$off" ] || off='{}'
  # Without GitHub: the heads and open PRs are not needed here, and cost many calls.
  local rc=0 repos='{}'
  list="$(DEPLOYS_NO_GITHUB=1 all_json 2>/dev/null)" || rc=$?
  # Nothing read is not "nothing saved". A part of the platforms that answered still counts.
  if [ "$rc" != 0 ] && { [ -z "$list" ] || [ "$list" = '[]' ]; }; then die "No project could be read from any platform (see: deploys doctor)"; fi
  # No vercel-repos.json is normal (no Vercel); a damaged one hides when auto-deploy was turned off.
  if [ -s "$REPOS" ]; then repos="$(jq -ce 'objects' "$REPOS" 2>/dev/null)" || die "$REPOS is damaged (no JSON object): fix it or move it away"; fi
  echo "${list:-[]}" | jq -c --argjson r "$repos" --argjson o "$off" 'map({platform, name, id:(.id // .name),
      repo:(.repo // null), ref:(.ref // null), auto:(.auto // false),
      # render-off.json is for Render only; another provider counts only with an offAt of its own.
      offAt:(if .platform == "vercel" then ($r[.name].offAt // null)
             elif .platform == "render" then ($o[.id // ""] // null) else (.offAt // null) end)})' 2>/dev/null || echo '[]'
}

# Pushes to <branch> since <epoch>, as {basis, list:[{at, sha}]}; {error} when GitHub cannot be read.
# A "push" is anything that moves the branch: a push, a force push, a PR merge or a merge-queue merge.
# Most changes reach main through PR merges, which GitHub lists as pr_merge, not push.
sv_pushes() {  # sv_pushes <owner/repo> <branch> <since epoch>
  local repo="$1" ref="$2" since="$3" age period raw basis=pushes
  if declare -F githost_of >/dev/null && [ "$(githost_of "$repo")" = gitlab ]; then
    sv_gitlab_pushes "$repo" "$ref" "$since"; return 0
  fi
  type -P gh >/dev/null 2>&1 || { echo '{"error":"counting pushes on GitHub needs gh: install it and run gh auth login"}'; return 0; }
  age=$(( ($(date +%s) - since) / 86400 ))
  if [ "$age" -lt 1 ]; then period=day; elif [ "$age" -lt 7 ]; then period=week
  elif [ "$age" -lt 30 ]; then period=month; elif [ "$age" -lt 90 ]; then period=quarter; else period=year; fi
  if ! raw="$(gh api --paginate "repos/$repo/activity?ref=refs/heads/$(ref_enc "$ref")&time_period=$period&per_page=100" 2>/dev/null)" \
     || ! echo "$raw" | jq -e 'type == "array"' >/dev/null 2>&1; then
    basis=commits
    raw="$(gh api --paginate "repos/$repo/commits?sha=$ref&since=$(jq -rn --argjson s "$since" '$s | todate')&per_page=100" 2>/dev/null \
      | jq -c '.[] | {timestamp:.commit.committer.date, after:.sha}' 2>/dev/null | jq -sc .)" \
      || raw=""
    [ -n "$raw" ] && [ "$raw" != "null" ] || { echo '{"error":"GitHub could not be read (is gh logged in?)"}'; return 0; }
  fi
  # The activity list goes back a year at most (time_period=year): older pushes are not in it.
  local partial=false
  [ "$basis" != pushes ] || [ $(( $(date +%s) - since )) -le 31536000 ] || partial=true
  # --paginate prints one array per page: jq reads them as a stream.
  echo "$raw" | jq -sc --arg b "$basis" --argjson since "$since" --argjson partial "$partial" '[.[][] | select(.timestamp and .after)
      | select((.activity_type // "push") | IN("push", "force_push", "pr_merge", "merge_queue_merge"))
      | {at:(.timestamp | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601), sha:.after}]
      | map(select(.at >= $since)) | unique_by(.sha) | sort_by(.at) | {basis:$b, list:.}
      + (if $partial then {partial:true, why:"GitHub lists pushes of the last year only; older ones may be missing"} else {} end)' 2>/dev/null \
    || echo '{"error":"unreadable answer from GitHub"}'
}

# The same from GitLab: the project's push events (a merged merge request is one too), newest first,
# 100 a page and 20 pages at most; more than that is marked partial.
sv_gitlab_pushes() {  # sv_gitlab_pushes <gitlab slug> <branch> <since epoch>
  local host id after page=1 chunk list="" partial=false
  read -r host id < <(gitlab_project "$1")
  # "after" takes a day and leaves that day out: ask from the day before, then filter by time.
  after="$(jq -rn --argjson s "$3" '$s - 86400 | strftime("%Y-%m-%d")')"
  while :; do
    if ! chunk="$(gitlab_api "$host" "projects/$id/events?action=pushed&after=$after&per_page=100&page=$page" 2>/dev/null)" \
       || ! printf '%s' "$chunk" | jq -e 'type == "array"' >/dev/null 2>&1; then
      echo '{"error":"GitLab could not be read (glab auth login, or deploys gitlab set-token)"}'; return 0
    fi
    list="$list$(printf '%s' "$chunk" | jq -c .)"$'\n'
    [ "$(printf '%s' "$chunk" | jq length)" -ge 100 ] || break
    [ "$page" -lt 20 ] || { partial=true; break; }
    page=$((page + 1))
  done
  printf '%s' "$list" | jq -sc --arg ref "$2" --argjson since "$3" --argjson partial "$partial" "$GITLAB_JQ"'
      [.[][] | select(.push_data.ref_type == "branch" and .push_data.ref == $ref and .push_data.commit_to != null)
       | {at:(.created_at | gldate), sha:.push_data.commit_to}]
      | map(select(.at >= $since)) | unique_by(.sha) | sort_by(.at)
      | {basis:"pushes", list:.} + (if $partial then {partial:true} else {} end)' 2>/dev/null \
    || echo '{"error":"unreadable answer from GitLab"}'
}

# Recent builds of one project: the minutes of finished builds, and which commits were built when.
sv_builds() {  # sv_builds <platform> <name> <id>
  if [ "$1" = vercel ]; then
    # Production only: a preview of the same commit is no proof the push was built for production.
    vercel_call "/v6/deployments?app=$(jq -rn --arg s "$2" '$s | @uri')&limit=100&target=production" 2>/dev/null | jq -sc '.[0].deployments | if type != "array" then error("no list") else . end |
      {minutes:(map(select(.state == "READY" and .buildingAt and .ready) | (.ready - .buildingAt) / 60000) | .[0:20]),
       built:map({at:((.buildingAt // .created) / 1000 | floor), sha:(.meta | (.githubCommitSha // .gitlabCommitSha // .bitbucketCommitSha) // null)}),
       full:(length < 100), oldestAt:(map((.buildingAt // .created) / 1000 | floor) | min)}' 2>/dev/null \
      || echo '{"error":"Vercel deployments could not be read"}'
  elif [ "$1" != render ]; then
    # Another provider: its own <p>_builds <id> when it has one (the same {minutes, built}),
    # else said plainly. Asking Render for a Netlify id gave wrong or empty numbers.
    if declare -F "${1}_builds" >/dev/null; then
      "${1}_builds" "$3" 2>/dev/null || echo '{"error":"the builds could not be read"}'
    else
      jq -nc --arg p "$1" '{error:"build history is not read for \($p) yet", unsupported:true}'
    fi
  else
    render_call GET "/services/$3/deploys?limit=100" 2>/dev/null | jq -sc 'def t: sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601;
      .[0] | if type != "array" then error("no list") else . end | [.[].deploy] | {minutes:(map(select(.status == "live" or .status == "deactivated") | select(.createdAt and .finishedAt)
                                 | ((.finishedAt | t) - (.createdAt | t)) / 60) | .[0:20]),
                       built:map(select(.createdAt) | {at:(.createdAt | t), sha:(.commit.id // null),
                                   min:(if .finishedAt then ((.finishedAt | t) - (.createdAt | t)) / 60 else null end)}),
                       full:(length < 100), oldestAt:(map(select(.createdAt) | .createdAt | t) | min)}' 2>/dev/null \
      || echo '{"error":"Render deploys could not be read"}'
  fi
}

# Vercel billing per project (SV_COST_DAYS days); null without Vercel or when it cannot be read.
sv_costs() {
  local c; c="$("${DEPLOYS_SELF:-${SELF:-$0}}" costs "$SV_COST_DAYS" 2>/dev/null)" || c=""
  echo "$c" | jq -c '{buildsComplete, projects:[.projects[]? | {name, build, builds}]}' 2>/dev/null || echo null
}

# sv_cached <out file of the age> <key> <command...>: the command's JSON, from the cache while it is
# younger than SV_TTL. An answer with .error is not kept.
sv_cached() {
  local age="$1" key="$2" f out; shift 2
  if [ "$SV_TTL" = 0 ]; then "$@"; return; fi
  key="$(printf '%s' "$key" | cksum)"; f="$SV_CACHE/${key// /-}.json"
  if [ -s "$f" ] && [ $(( $(date +%s) - $(mtime "$f") )) -lt "$SV_TTL" ]; then mtime "$f" >> "$age"; cat "$f"; return 0; fi
  out="$("$@")"
  if [ -n "$out" ] && printf '%s' "$out" | jq -e 'type == "object" and (has("error") | not)' >/dev/null 2>&1 \
     && mkdir -p "$SV_CACHE" 2>/dev/null; then
    printf '%s\n' "$out" 2>/dev/null > "$f.$$.$key" && mv -f "$f.$$.$key" "$f" 2>/dev/null || rm -f "$f.$$.$key"
  fi
  printf '%s\n' "$out"
}

# Everything the estimate needs, in one document. <mode> is simulate or ledger. SV_ONLY_PROJECT and
# SV_ONLY_PLATFORM narrow it (--project, --platform): the pushes of the others are not read; the
# Vercel builds still are, because the team's price per build minute comes from all of them.
sv_facts() {  # sv_facts <mode> <days>
  local mode="$1" days="$2" now t projects costs=null i=0 since p cached=""
  local op="${SV_ONLY_PROJECT:-}" opl="${SV_ONLY_PLATFORM:-}"
  now="$(date +%s)"; t="$(mktemp -d)"
  trap_fn exit_rmrf "$t"
  # set -e does not reach into $( ): a failed read is passed on by hand.
  projects="$(sv_projects)" || { rm -rf "$t"; return 1; }
  if [ -n "$op$opl" ]; then
    projects="$(echo "$projects" | jq -c --arg n "$op" --arg pl "$opl" \
      'map(. + {selected:(($n == "" or .name == $n) and ($pl == "" or .platform == $pl))})')"
  fi
  if [ "$(echo "$projects" | jq 'any(.[]; .platform == "vercel")')" = true ]; then costs="$(sv_costs)"; fi
  [ ! -d "$SV_CACHE" ] || find "$SV_CACHE" -type f -mmin +1440 -exec rm -f {} + 2>/dev/null || true
  # The list on a descriptor of its own: gh or a host's client in a job must not eat it from stdin.
  while IFS= read -r p <&3; do
    while [ "$(jobs -r | wc -l)" -ge "$SV_MAX_JOBS" ]; do sleep 0.1; done
    (
      # A separator that is not white space: an empty repo must stay an empty field.
      IFS=$'\x1f' read -r plat name id repo ref off sel < <(echo "$p" \
        | jq -r '[.platform, .name, .id, (.repo // ""), (.ref // ""), (.offAt // "" | tostring), (.selected != false | tostring)] | join("\u001f")')
      if [ "$mode" = ledger ]; then since="$off"; else since=$((now - days * 86400)); fi
      pushes=null; builds=null
      if [ "$sel" = false ]; then
        [ "$plat" != vercel ] || [ -z "$repo" ] || [ -z "$ref" ] \
          || builds="$(sv_cached "$t/$i.age" "builds $plat $name $id" sv_builds "$plat" "$name" "$id")"
      elif [ "$mode" = ledger ] && [ -z "$since" ]; then :
      elif [ -z "$repo" ] || [ -z "$ref" ]; then pushes='{"error":"no GitHub repo and branch known"}'
      else
        # A window of days moves with the clock: the key names its length, not its start.
        local span="$days"; [ "$mode" != ledger ] || span="since $since"
        pushes="$(sv_cached "$t/$i.age" "pushes $repo $ref $span" sv_pushes "$repo" "$ref" "$since")"
        builds="$(sv_cached "$t/$i.age" "builds $plat $name $id" sv_builds "$plat" "$name" "$id")"
      fi
      echo "$p" | jq -c --argjson pu "${pushes:-null}" --argjson bu "${builds:-null}" '. + {pushes:$pu, builds:$bu}' > "$t/$i.json"
    ) 3<&- </dev/null &
    i=$((i + 1))
  done 3< <(echo "$projects" | jq -c '.[]')
  wait
  cached="$(cat "$t"/*.age 2>/dev/null | sort -n | head -n 1)"
  cat_all "$t"/*.json | jq -sc --argjson now "$now" --argjson days "$days" --argjson costs "${costs:-null}" \
    --argjson rates "$(sv_rates_json)" --argjson cd "$SV_COST_DAYS" --arg cached "$cached" \
    --arg op "$op" --arg opl "$opl" \
    '{now:$now, days:$days, costs:$costs, costBasisDays:(if $costs then $cd else null end),
      cachedAt:($cached | tonumber? // null), projects:sort_by(.name | ascii_downcase),
      rates:$rates}
     + (if $op + $opl == "" then {} else {filter:{project:(if $op == "" then null else $op end), platform:(if $opl == "" then null else $opl end)}} end)'
  rm -rf "$t"
}

# Shared jq: averages, rounding, and the price of one build of a project.
SV_JQ_LIB='
def avg: if length == 0 then null else add / length end;
def r2: if . == null then null else (. * 100 | round) / 100 end;
def r1: if . == null then null else (. * 10 | round) / 10 end;
def day: strflocaltime("%Y-%m-%d");   # a day people see: local, not UTC
def mins($p): ($p.builds.minutes // []) | avg;
# The price of one Vercel build minute across the team: billed build dollars over billed build minutes.
def teamrate($f): [ $f.projects[] | select(.platform == "vercel") | . as $p
    | (($f.costs.projects // []) | map(select(.name == $p.name)) | .[0]) as $c
    | select($c != null and ($c.builds // 0) > 0 and (mins($p) // 0) > 0)
    | {usd:$c.build, min:($c.builds * mins($p))} ]
  | if length > 0 and (map(.min) | add) > 0 then (map(.usd) | add) / (map(.min) | add) else null end;
def price($f; $p; $team): mins($p) as $m
  | if $p.platform == "vercel" then
      (($f.costs.projects // []) | map(select(.name == $p.name)) | .[0]) as $c
      | if $f.costs.buildsComplete == true and $c != null and ($c.builds // 0) > 0
          then {usd:($c.build / $c.builds), source:"vercel-billing"}
        elif $m != null and $team != null then {usd:($m * $team), source:"vercel-team-rate"}
        elif $m != null and $f.rates.vercelUsdPerMinute != null then {usd:($m * $f.rates.vercelUsdPerMinute), source:"rate-setting"}
        else {usd:null, source:null} end
    elif $m != null and ($f.rates[$p.platform + "UsdPerMinute"] // null) != null then {usd:($m * $f.rates[$p.platform + "UsdPerMinute"]), source:"rate-setting"}
    else {usd:null, source:null} end;
def unit($p): if $p.platform == "vercel" then "build minutes" else "pipeline minutes" end;
def unread($p): $p.builds == null or $p.builds.error != null;
def problem($p): if $p.pushes == null then null
  elif $p.pushes.error then $p.pushes.error
  elif unread($p) then $p.builds.error // "the builds could not be read"
  elif $p.pushes.partial then $p.pushes.why // "only the newest 2000 push events were read; pushes may be too low"
  elif ($p.builds.minutes // []) | length == 0 then "no finished build to measure"
  else null end;
'

SV_METHOD_SIM='Estimate. Pushes to the deploy branch in the window (GitHub activity or GitLab push events; on GitHub, commits where pushes cannot be read, an upper bound) are each counted as one build. Each build is priced at the project'"'"'s average: minutes from its last finished builds (up to 20), dollars from Vercel billing per build over 7 days, else the team'"'"'s price per build minute, else DEPLOYS_VERCEL_USD_PER_MIN / DEPLOYS_RENDER_USD_PER_MIN. "Once a day" counts one build on each day that had a push. Per month = window scaled to 30 days.'
SV_METHOD_LEDGER='Estimate. Since auto-deploy was turned off, every push to the deploy branch whose commit was never built counts as a skipped build (GitHub activity or GitLab push events; on GitHub, commits where pushes cannot be read, an upper bound). Only production builds count as built. Each skipped build is priced at the project'"'"'s average: minutes from its last finished builds (up to 20), dollars from Vercel billing per build over 7 days, else the team'"'"'s price per build minute, else DEPLOYS_VERCEL_USD_PER_MIN / DEPLOYS_RENDER_USD_PER_MIN.'

# The same in German, for the app's German texts (methodDe in the JSON).
SV_METHOD_SIM_DE='Schätzung. Jeder Push auf den Deploy-Branch im Zeitraum (GitHub-Aktivität oder GitLab-Push-Ereignisse; bei GitHub, wo Pushes nicht lesbar sind, Commits als Obergrenze) zählt als ein Build. Jeder Build kostet den Durchschnitt des Projekts: Minuten aus den letzten fertigen Builds (bis 20), Dollar aus der Vercel-Abrechnung je Build über 7 Tage, sonst der Minutenpreis des Teams, sonst der eingestellte Minutenpreis. „Einmal am Tag“ zählt einen Build an jedem Tag mit Push. Pro Monat = Zeitraum auf 30 Tage hochgerechnet.'
SV_METHOD_LEDGER_DE='Schätzung. Seit Auto-Deploy aus ist, zählt jeder Push auf den Deploy-Branch, dessen Commit nie gebaut wurde, als übersprungener Build (GitHub-Aktivität oder GitLab-Push-Ereignisse; bei GitHub, wo Pushes nicht lesbar sind, Commits als Obergrenze). Gebaut zählt nur Production. Jeder übersprungene Build kostet den Durchschnitt des Projekts: Minuten aus den letzten fertigen Builds (bis 20), Dollar aus der Vercel-Abrechnung je Build über 7 Tage, sonst der Minutenpreis des Teams, sonst der eingestellte Minutenpreis.'

# What auto-deploy would cost per month, next to deploying once a day.
sv_simulate_from() {  # stdin: facts
  jq -c --arg method "$SV_METHOD_SIM" --arg methodDe "$SV_METHOD_SIM_DE" "$SV_JQ_LIB"'
  . as $f | teamrate($f) as $team | ($f.now - $f.days * 86400) as $from | (30 / $f.days) as $k
  | [ $f.projects[] | select(.selected != false) | . as $p | problem($p) as $why | price($f; $p; $team) as $pr | mins($p) as $m
      | (($p.pushes.list // []) | map(select(.at >= $from))) as $pu
      | ($pu | map(.at | day) | unique | length) as $active
      | {platform, name, auto, unit:unit($p), basis:($p.pushes.basis // null), problem:$why,
         pushes:($pu | length), activeDays:$active, pushesPerDay:(($pu | length) / $f.days | r1),
         avgBuildMinutes:($m | r1), buildsMeasured:(($p.builds.minutes // []) | length),
         usdPerBuild:($pr.usd | r2), priceSource:$pr.source}
      | . + {auto_:{builds:(.pushes * $k)}, daily_:{builds:(.activeDays * $k)}}
      | .autoMonth = {builds:(.auto_.builds | r1), minutes:(if $m then .auto_.builds * $m | round else null end),
                      usd:(if $pr.usd then .auto_.builds * $pr.usd | r2 else null end)}
      | .dailyMonth = {builds:(.daily_.builds | r1), minutes:(if $m then .daily_.builds * $m | round else null end),
                       usd:(if $pr.usd then .daily_.builds * $pr.usd | r2 else null end)}
      | .savingMonth = {builds:((.autoMonth.builds - .dailyMonth.builds) | r1),
                        minutes:(if $m then .autoMonth.minutes - .dailyMonth.minutes else null end),
                        usd:(if $pr.usd then (.autoMonth.usd - .dailyMonth.usd) | r2 else null end)}
      | del(.auto_, .daily_) ] as $rows
  | def sum($k1; $k2; $plat): [ $rows[] | select($plat == null or .platform == $plat) | .[$k1][$k2] | numbers ] | add // 0;
    def tot($k): {usd:(sum($k; "usd"; null) | r2), vercelMinutes:sum($k; "minutes"; "vercel"),
                  renderMinutes:sum($k; "minutes"; "render"), builds:(sum($k; "builds"; null) | r1)};
  {estimate:true, kind:"simulate", currency:"USD", days:$f.days, generatedAt:$f.now, method:$method, methodDe:$methodDe,
   teamUsdPerBuildMinute:($team | if . then (. * 1000 | round) / 1000 else null end),
   projects:$rows,
   total:{autoMonth:tot("autoMonth"), dailyMonth:tot("dailyMonth"), savingMonth:tot("savingMonth"),
          usdComplete:([ $rows[] | select(.pushes > 0) | .usdPerBuild ] | all(. != null))}}
  + ($f | {costBasisDays, cachedAt, filter} | with_entries(select(.value != null)))'
}

# What turning auto-deploy off saved: pushes that did not build, priced at the average build.
sv_ledger_from() {  # stdin: facts
  jq -c --arg method "$SV_METHOD_LEDGER" --arg methodDe "$SV_METHOD_LEDGER_DE" "$SV_JQ_LIB"'
  . as $f | teamrate($f) as $team
  | [ $f.projects[] | select(.offAt != null and .selected != false) | . as $p | price($f; $p; $team) as $pr | mins($p) as $m
      | (($p.pushes.list // []) | map(select(.at >= $p.offAt))) as $pu
      | (($p.builds.built // []) | map(select(.at >= $p.offAt))) as $bu
      | ($bu | map(.sha) | map(select(. != null))) as $shas
      # Without the build history nobody knows what was skipped: none is counted.
      | (if unread($p) then [] else $pu | map(select(.sha as $s | $shas | index($s) | not)) end) as $sk
      | {platform, name, unit:unit($p), offAt, offDay:($p.offAt | day), basis:($p.pushes.basis // null),
         # Only the newest 100 builds are read: when they do not reach back to the day it went off,
         # older pushes would count as skipped although they were built.
         problem:(problem($p) // (if ($p.builds.full == false) and (($p.builds.oldestAt // 0) > $p.offAt)
                    then "only the newest 100 builds were read; skipped may be too high" else null end)),
         pushes:($pu | length), builds:($bu | length), skipped:($sk | length),
         avgBuildMinutes:($m | r1), buildsMeasured:(($p.builds.minutes // []) | length),
         usdPerBuild:($pr.usd | r2), priceSource:$pr.source,
         savedMinutes:(if $m then ($sk | length) * $m | round else null end),
         savedUsd:(if $pr.usd then ($sk | length) * $pr.usd | r2 else null end),
         builtUsd:(if $pr.usd then ($bu | length) * $pr.usd | r2 else null end),
         skippedPushes:($sk | sort_by(-.at) | .[0:20] | map({day:(.at | day), sha:((.sha // "")[0:7])})),
         # Every skipped push counted by day: a report over a period needs more than the 20 listed.
         skippedDays:($sk | map(.at | day) | group_by(.) | map({day:.[0], n:length}))} ] as $rows
  | ([ $rows[].offAt ] | min) as $first
  | def sum($k; $plat): [ $rows[] | select($plat == null or .platform == $plat) | .[$k] | numbers ] | add // 0;
    # Unknown, not 0, when a project skipped builds whose length is not known yet.
    def msum($plat): if any($rows[]; .platform == $plat and .skipped > 0 and .savedMinutes == null) then null
      else sum("savedMinutes"; $plat) end;
  {estimate:true, kind:"ledger", currency:"USD", generatedAt:$f.now, method:$method, methodDe:$methodDe,
   minutesComplete:([ $rows[] | select(.skipped > 0) | .savedMinutes ] | all(. != null)),
   since:(if $first then $first | day else null end),
   days:(if $first then (($f.now - $first) / 86400 | r1) else 0 end),
   projects:($rows | sort_by(-(.savedUsd // 0), -.skipped)),
   total:{skipped:sum("skipped"; null), pushes:sum("pushes"; null), builds:sum("builds"; null),
          usd:(sum("savedUsd"; null) | r2), builtUsd:(sum("builtUsd"; null) | r2),
          vercelMinutes:msum("vercel"), renderMinutes:msum("render"),
          usdComplete:([ $rows[] | select(.skipped > 0) | .usdPerBuild ] | all(. != null))}}
  + ($f | {costBasisDays, cachedAt, filter} | with_entries(select(.value != null)))'
}

# For a person at a terminal: the same numbers in a few lines.
sv_print() {  # stdin: simulate or ledger JSON
  jq -r 'def usd: if . == null then "?" else "$\(. * 100 | round / 100)" end;
    # A total that leaves out projects without a price is a lower bound, and with no price at all it is unknown.
    def tusd($v; $ok): $v | if $ok then usd elif (. // 0) > 0 then "at least \(usd) (some projects have no price: deploys price set)" else "?" end;
    if .kind == "simulate" then
      "Estimate over the last \(.days) days, per month:",
      (.projects[] | "  \(.name) (\(.platform)): \(.pushes) push\(if .pushes == 1 then "" else "es" end); auto-deploy ≈ \(.autoMonth.usd | usd), \(.autoMonth.minutes // "?") \(.unit); once a day ≈ \(.dailyMonth.usd | usd)\(if .problem then "  [\(.problem)]" else "" end)"),
      "Auto-deploy would cost ≈ \(tusd(.total.autoMonth.usd; .total.usdComplete)) a month; deploying once a day ≈ \(tusd(.total.dailyMonth.usd; .total.usdComplete)).",
      "", .method
    else
      (if .since then "Since \(.since): ≈ \(tusd(.total.usd; .total.usdComplete)) saved, \(.total.skipped) builds skipped (\(.total.vercelMinutes // "?") Vercel build minutes, \(.total.renderMinutes // "?") Render pipeline minutes)."
       else "Auto-deploy was not turned off here yet: nothing saved so far. Try: deploys simulate" end),
      (.projects[] | "  \(.name) (\(.platform)), off since \(.offDay): \(.skipped) of \(.pushes) push\(if .pushes == 1 then "" else "es" end) not built, ≈ \(.savedUsd | usd), \(.savedMinutes // "?") \(.unit)\(if .problem then "  [\(.problem)]" else "" end)"),
      "", .method
    end'
}

# The same numbers as Markdown: a heading, a table per project, the method as a note.
sv_markdown() {  # stdin: simulate or ledger JSON
  jq -r 'def usd: if . == null then "?" else "$\(. * 100 | round / 100)" end;
    # A total that leaves out projects without a price is a lower bound, and with no price at all it is unknown.
    def tusd($v; $ok): $v | if $ok then usd elif (. // 0) > 0 then "at least \(usd) (some projects have no price: deploys price set)" else "?" end;
    def cell: tostring | gsub("[|]"; "\\|") | gsub("[\r\n]"; " ");
    if .kind == "simulate" then
      "## Estimate over the last \(.days) days, per month", "",
      "| Project | Platform | Pushes | Auto-deploy | Once a day |", "|---|---|---:|---:|---:|",
      (.projects[] | "| \(.name | cell) | \(.platform | cell) | \(.pushes) | \(.autoMonth.usd | usd) | \(.dailyMonth.usd | usd) |"),
      "", "Auto-deploy would cost about \(tusd(.total.autoMonth.usd; .total.usdComplete)) a month; deploying once a day about \(tusd(.total.dailyMonth.usd; .total.usdComplete)).",
      "", "_\(.method | cell)_"
    else
      "## Saved since auto-deploy went off", "",
      (if .since then "Since \(.since): about **\(tusd(.total.usd; .total.usdComplete))** saved, \(.total.skipped) builds skipped." else "Auto-deploy was not turned off here yet: nothing saved so far." end),
      "", "| Project | Platform | Off since | Pushes not built | Saved |", "|---|---|---|---:|---:|",
      (.projects[] | "| \(.name | cell) | \(.platform | cell) | \(.offDay) | \(.skipped) of \(.pushes)\(if .problem then " (\(.problem | cell))" else "" end) | \(.savedUsd | usd) |"),
      "", "_\(.method | cell)_"
    end'
}

# A card to share (IDEEN-12 E #56): the ledger's totals as an SVG, 1200×630 (a social preview size), without a project,
# repo or team name. SVG, not PNG, so it needs no renderer here; any browser or `rsvg-convert` turns it into a PNG.
sv_card() {  # stdin: ledger JSON
  jq -r 'def usd: if . == null then "?" else "$\(. * 100 | round / 100)" end;
    (if .since then "about \(.total.usd | usd) saved" else "Nothing saved yet" end) as $big
    | (if .since then "\(.total.skipped) builds skipped since \(.since)" else "Auto-deploy is still on everywhere" end) as $small
    | ((.total.vercelMinutes // 0) + (.total.renderMinutes // 0)) as $min
    | "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"1200\" height=\"630\" viewBox=\"0 0 1200 630\" role=\"img\" aria-label=\"\($big), \($small)\">",
      "<rect width=\"1200\" height=\"630\" fill=\"#0f172a\"/>",
      "<text x=\"80\" y=\"140\" font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\" font-size=\"40\" fill=\"#94a3b8\">Auto-deploy off</text>",
      "<text x=\"80\" y=\"300\" font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\" font-size=\"104\" font-weight=\"700\" fill=\"#f8fafc\">\($big)</text>",
      "<text x=\"80\" y=\"390\" font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\" font-size=\"44\" fill=\"#e2e8f0\">\($small)</text>",
      (if $min > 0 then "<text x=\"80\" y=\"460\" font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\" font-size=\"36\" fill=\"#94a3b8\">\($min) build minutes not used</text>" else empty end),
      "<text x=\"80\" y=\"560\" font-family=\"-apple-system,Segoe UI,Helvetica,Arial,sans-serif\" font-size=\"30\" fill=\"#64748b\">An estimate by Deploy Center · deploycenter.app</text>",
      "</svg>"'
}

savings_main() {  # savings_main simulate|ledger [--days N] [--project NAME] [--platform P] [--format markdown]
  local mode="$1" days=30 out gotdays="" fmt="" card="" SV_ONLY_PROJECT="" SV_ONLY_PLATFORM=""
  shift
  while [ $# -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; gotdays=1; shift ;;
      --project) SV_ONLY_PROJECT="${2:-}"; [ -n "$SV_ONLY_PROJECT" ] || die_usage "--project needs a project name"; shift ;;
      --platform) SV_ONLY_PLATFORM="${2:-}"; [ -n "$SV_ONLY_PLATFORM" ] || die_usage "--platform needs a platform, e.g. vercel"; shift ;;
      --card) card="${2:-}"; [ -n "$card" ] || die_usage "--card needs a file name, e.g. saved.svg"; [ "$mode" = ledger ] || die_usage "--card is for deploys ledger"; shift ;;
      --format) fmt="${2:-}"; shift; case "$fmt" in markdown|text|json) ;; *) die_usage "--format is markdown, text or json" ;; esac ;;
      *) die "Unknown option $1. Usage: deploys simulate [--days N] [--project NAME] [--platform P] [--json | --format markdown] | deploys ledger [--project NAME] [--platform P] [--json | --format markdown] [--card saved.svg]" ;;
    esac
    shift
  done
  case "$days" in ''|*[!0-9]*) die_usage "--days must be a number from 1 to 90";; esac
  days="$((10#$days))"   # 08 is eight, not a bad octal number
  [ "$days" -ge 1 ] && [ "$days" -le 90 ] || die_usage "--days must be a number from 1 to 90"
  # The ledger counts from the day auto-deploy went off; a --days there would be ignored in silence.
  [ "$mode" != ledger ] || [ -z "$gotdays" ] || die_usage "--days is for simulate; the ledger counts from the day auto-deploy went off"
  # gh is asked for per GitHub project (sv_pushes): projects on GitLab alone need none.
  local facts; facts="$(sv_facts "$mode" "$days")" || return 1
  # A name nobody has would read as "nothing to save": said instead.
  [ -z "$SV_ONLY_PROJECT$SV_ONLY_PLATFORM" ] || echo "$facts" | jq -e 'any(.projects[]; .selected != false)' >/dev/null \
    || die "No project matches${SV_ONLY_PROJECT:+ --project $SV_ONLY_PROJECT}${SV_ONLY_PLATFORM:+ --platform $SV_ONLY_PLATFORM}"
  if [ "$mode" = simulate ]; then out="$(echo "$facts" | sv_simulate_from)"
  else out="$(echo "$facts" | sv_ledger_from)"; fi
  if [ -n "$card" ]; then
    case "$card" in *.svg) ;; *) die_usage "--card writes an SVG: give a name that ends in .svg" ;; esac
    echo "$out" | sv_card > "$card.$$" && mv "$card.$$" "$card" || { rm -f "$card.$$"; die "Could not write $card."; }
    echo "Wrote $card (totals only, no project names)."; return 0
  fi
  [ "$fmt" != json ] || json=1
  if [ "${json:-0}" = 1 ]; then echo "$out"
  elif [ "$fmt" = markdown ]; then echo "$out" | sv_markdown
  else echo "$out" | sv_print; fi
}
