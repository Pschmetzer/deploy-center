# shellcheck shell=bash
# lib/vercelteams.sh — which Vercel team a command asks: the chosen one and, side by side, further ones
# (`deploys vercel team`). Sourced by providers/vercel.sh; uses die, CONFIG_DIR, mtime, file times and
# the provider's vercel_api_raw, vercel_call, vercel_projects and vercel_json_team.

# The team the commands act on. Detected once and remembered; a personal account has none.
# A team id goes into every API query string: letters, digits, _ and - only.
vercel_cfg() { printf '%s' "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}"; }
valid_team() { case "$1" in *[!A-Za-z0-9_-]*) return 1;; esac; }
vercel_team() {
  if [ -n "${DEPLOYS_VERCEL_TEAM:-}" ]; then
    valid_team "$DEPLOYS_VERCEL_TEAM" || die "DEPLOYS_VERCEL_TEAM is not a team id"
    echo "$DEPLOYS_VERCEL_TEAM"; return
  fi
  # A team is remembered for good. "No team" (a personal account) only for a day: one joined
  # later is then found without anyone deleting the file.
  if [ -s "$(vercel_cfg)/vercel-team" ]; then
    valid_team "$(cat "$(vercel_cfg)/vercel-team")" || die "$(vercel_cfg)/vercel-team does not hold a team id. Set it: deploys vercel team <id>"
    cat "$(vercel_cfg)/vercel-team"; return
  fi
  if [ -f "$(vercel_cfg)/vercel-team" ] && [ $(( $(date +%s) - $(mtime "$(vercel_cfg)/vercel-team") )) -lt 86400 ]; then echo ""; return; fi
  local teams n ef e
  # The CLI's own words go along: "fetch failed" is not "not logged in", and must not send
  # people to `vercel login`. Only a login problem does.
  ef="$(mktemp)"
  if ! teams="$(vercel_api_raw /v2/teams 2>"$ef")"; then
    e="$(grep -v '^[[:space:]]*$' "$ef" | tail -n 1 | cut -c1-200)"; rm -f "$ef"
    case "$e" in ""|*[Ll]ogin*|*"logged in"*|*[Cc]redentials*|*[Tt]oken*|*401*|*403*) die "The vercel CLI is not logged in. Run: vercel login" ;; esac
    die "Could not ask Vercel for your teams ($e)"
  fi
  rm -f "$ef"
  # Only a real team list is remembered: an error body without .teams is not "no team" for a day.
  echo "$teams" | jq -e '.teams | type == "array"' >/dev/null 2>&1 || die "Vercel answered without a team list: $(printf '%s' "$teams" | head -c 200)"
  n="$(echo "$teams" | jq '.teams | length')"
  if [ "$n" = "0" ]; then
    : > "$(vercel_cfg)/vercel-team"; echo ""
  elif [ "$n" = "1" ]; then
    echo "$teams" | jq -r '.teams[0].id' | tr -d '\n' | tee "$(vercel_cfg)/vercel-team"
  else
    echo "$teams" | jq -r '.teams[] | "  \(.id)  \(.slug)"' >&2
    die "Several Vercel teams. Choose one: deploys vercel team <id>"
  fi
}

# More teams side by side (`deploys vercel team add <id>`): vercel-teams holds the extra ids, one a
# line; the list shows their projects too, and vercel-project-teams.json {name: team id} says which
# extra team a project belongs to, so that a command on it asks that team. Without extra teams
# nothing below does anything.
vercel_extra_teams() {
  local f="$(vercel_cfg)/vercel-teams" main t
  [ -s "$f" ] || return 0
  main="$(cat "$(vercel_cfg)/vercel-team" 2>/dev/null)" || main=""
  while IFS= read -r t || [ -n "$t" ]; do
    { [ -n "$t" ] && valid_team "$t" && [ "$t" != "$main" ]; } || continue
    echo "$t"
  done < "$f"
}
# vercel_team_of <project>: the extra team it was last seen in, or nothing (the chosen team).
vercel_team_of() {
  local t f="$(vercel_cfg)/vercel-project-teams.json"
  [ -n "${1:-}" ] && [ -s "$f" ] || return 0
  t="$(jq -r --arg p "$1" '.[$p] // empty' "$f" 2>/dev/null)" || return 0
  [ -n "$t" ] || return 0
  # A team that was removed since counts no more.
  if vercel_extra_teams | grep -qxF -- "$t"; then echo "$t"; fi
}
# vercel_teams_note <{name: team id}> [<team whose entries it replaces>]
vercel_teams_note() {
  local f="$(vercel_cfg)/vercel-project-teams.json" tmp old
  old="$(jq -c 'objects' "$f" 2>/dev/null)" || old=""; [ -n "$old" ] || old='{}'
  tmp="$(mktemp "$f.XXXXXX")" || return 0
  { jq -n --argjson o "$old" --slurpfile n <(printf '%s' "$1") --arg gone "${2:-}" \
      '($o | with_entries(select(.value != $gone))) + $n[0]' > "$tmp" && mv "$tmp" "$f"; } || rm -f "$tmp"
}

# Query string for the team, empty for a personal account. A failure (several teams, not logged
# in) is the caller's failure: never quietly ask the personal account instead.
team_q() { local t; t="$(vercel_team)" || return 1; if [ -n "$t" ]; then echo "teamId=$t"; else echo ""; fi; }
with_team() {
  local q; q="$(team_q)" || return 1
  case "$1" in *\?*) echo "$1${q:+&$q}";; *) echo "$1${q:+?$q}";; esac
}

# Every project of the chosen team and of the extra ones. A name two teams have is listed once, for the
# chosen team (else the first): names are how this tool knows a project.
vercel_all_projects() {
  local all t more dup
  all="$(vercel_projects)" || return 1
  [ -n "$(vercel_extra_teams)" ] || { printf '%s\n' "$all"; return 0; }
  for t in $(vercel_extra_teams); do
    if ! more="$(DEPLOYS_VERCEL_TEAM="$t" vercel_projects)"; then
      echo "Vercel: could not read the projects of team $t (left out of the list)" >&2; continue
    fi
    dup="$(jq -n -r --slurpfile a <(printf '%s' "$all") --slurpfile b <(printf '%s' "$more") '[$b[0][].name] - ([$b[0][].name] - [$a[0][].name]) | join(", ")')"
    [ -z "$dup" ] || echo "Vercel: team $t also has $dup; only the first one is listed (DEPLOYS_VERCEL_TEAM=$t for the other)" >&2
    all="$(jq -n --slurpfile a <(printf '%s' "$all") --slurpfile b <(printf '%s' "$more") '[$a[0][].name] as $have | $a[0] + [$b[0][] | select(.name as $n | $have | index($n) | not) | . + {dcTeam:"'"$t"'"}]')"
  done
  vercel_teams_note "$(printf '%s' "$all" | jq -c 'map(select(.dcTeam) | {key:.name, value:.dcTeam}) | from_entries')"
  printf '%s\n' "$all"
}

# The list: of the chosen team, and with extra teams theirs too, every row with its `team`.
vercel_json() {
  local extras rows more t main
  rows="$(vercel_json_team)" || return 1
  extras="$(vercel_extra_teams)"
  [ -n "$extras" ] || { printf '%s\n' "$rows"; return 0; }
  main="$(vercel_team)" || return 1
  rows="$(jq --arg t "$main" 'map(. + {team:(if $t == "" then null else $t end)})' <<<"$rows")"
  for t in $extras; do
    if ! more="$(DEPLOYS_VERCEL_TEAM="$t" vercel_json_team)"; then
      echo "Vercel: could not read team $t (its projects are left out of the list)" >&2; continue
    fi
    vercel_teams_note "$(jq -c --arg t "$t" --slurpfile a <(printf '%s' "$rows") '[$a[0][].name] as $have
      | map(select(.name as $n | $have | index($n) | not) | {key:.name, value:$t}) | from_entries' <<<"$more")" "$t"
    local dup; dup="$(jq -r --slurpfile a <(printf '%s' "$rows") '[.[].name] - ([.[].name] - [$a[0][].name]) | join(", ")' <<<"$more")"
    [ -z "$dup" ] || echo "Vercel: team $t also has $dup; only the first one is listed (DEPLOYS_VERCEL_TEAM=$t for the other)" >&2
    rows="$(jq -n --arg t "$t" --slurpfile a <(printf '%s' "$rows") --slurpfile b <(printf '%s' "$more") '[$a[0][].name] as $have
      | $a[0] + [$b[0][] | select(.name as $n | $have | index($n) | not) | . + {team:$t}] | sort_by((.name // "") | ascii_downcase)')"
  done
  printf '%s\n' "$rows"
}

# vercel team add|remove <id>: a further team shown side by side with the chosen one.
vercel_cli_team_more() {  # add|remove <id> [check: 1|""]
  local verb="$1" id="${2:-}" f="$(vercel_cfg)/vercel-teams"
  { [ -n "$id" ] && valid_team "$id"; } || die "Usage: deploys vercel team add|remove <team id> [--no-check] (letters, digits, _ and -)"
  if [ "$verb" = add ]; then
    [ "$id" != "$(cat "$(vercel_cfg)/vercel-team" 2>/dev/null)" ] || die "Vercel: $id is the chosen team already"
    ! grep -qxF -- "$id" "$f" 2>/dev/null || { echo "Vercel team $id is shown already"; return 0; }
    if [ -n "${3:-}" ]; then vercel_api_raw "/v2/teams/$id" >/dev/null 2>&1 || die "Vercel does not know team $id here (or could not be asked). Check the id (vercel teams ls), or keep it unchecked: deploys vercel team add $id --no-check"; fi
    [ "$(cat "$f" 2>/dev/null | grep -c .)" -lt 9 ] || die "Vercel: at most 9 extra teams"
    echo "$id" >> "$f"; echo "Vercel team $id is shown too"
  else
    grep -qxF -- "$id" "$f" 2>/dev/null || die "Vercel: $id is not one of the extra teams"
    grep -vxF -- "$id" "$f" > "$f.tmp" || true
    mv "$f.tmp" "$f"; vercel_teams_note '{}' "$id"; echo "Vercel team $id is no longer shown"
  fi
}

# vercel team [<id>] [--no-check]: a new id is asked of Vercel first, so a typo is not kept
# (--no-check keeps it unasked, e.g. offline).
vercel_cli_team() {
  local id="" chk=1 a sub="" t
  for a in "$@"; do case "$a" in --no-check) chk="" ;; add|remove) if [ -z "$sub$id" ]; then sub="$a"; else id="$a"; fi ;; *) id="$a" ;; esac; done
  [ -z "$sub" ] || { vercel_cli_team_more "$sub" "$id" "$chk"; return; }
  if [ -n "$id" ]; then
    valid_team "$id" || die "A team id has letters, digits, _ and - only"
    if [ -n "$chk" ]; then vercel_api_raw "/v2/teams/$id" >/dev/null 2>&1 || die "Vercel does not know team $id here (or could not be asked). Check the id (vercel teams ls), or keep it unchecked: deploys vercel team $id --no-check"; fi
    printf '%s' "$id" > "$(vercel_cfg)/vercel-team"; echo "Vercel team set to $id"
  else
    vercel_team; echo
    for t in $(vercel_extra_teams); do echo "also: $t"; done
  fi
}
