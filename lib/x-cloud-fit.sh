# shellcheck shell=bash
# lib/x-cloud-fit.sh — `deploys cloud-fit [--json]`: which Claude Code sessions on this Mac need nothing of it and could
# run as cloud sessions instead (Claude Code on the web), so the Mac keeps its memory and cores for the work that needs
# it. Read-only: nothing is moved, ended or started.
#
# A session needs this Mac when its repo has an Xcode project or workspace or a Swift package (a Mac or iPhone build),
# a local database (a compose file with postgres, mysql, mariadb, mongo, redis ..., a local Supabase, or a database
# URL to localhost in .env, .env.local or .env.development: only matched, never printed), when something under the
# session runs a simulator, an Xcode build or a local service (xcodebuild, simctl, Simulator, postgres, docker ...),
# or when the repo has no GitHub remote (a cloud session clones from GitHub). Every other session is a cloud fit.
# The sessions come from `deploys local-sessions` (lib/localsessions.sh). `perf status` and `deploys morning` show the
# count as a hint. Sourced by deploys. Bash 3.2.
# x-command: cloud-fit | the Claude Code sessions on this Mac that need nothing of it (no Xcode, simulator, local database) and could run in the cloud | deploys cloud-fit [--json]

CLOUDFIT_DB_IMAGES='postgres|postgis|mysql|mariadb|mongo|redis|valkey|clickhouse|elasticsearch|opensearch|cockroach|timescale|neo4j|cassandra|rabbitmq|kafka|minio|localstack'

# cloudfit_repo <dir>: why the repo at <dir> needs this Mac, one reason a line; nothing when it does not.
cloudfit_repo() {
  local d="$1" url f
  [ -d "$d" ] || { echo "folder is gone"; return 0; }
  git -C "$d" rev-parse --git-dir >/dev/null 2>&1 || { echo "not a git repo"; return 0; }
  url="$(git -C "$d" remote get-url origin 2>/dev/null)" || url=""
  case "$url" in *github.com[:/]*) ;; *) echo "no GitHub remote" ;; esac
  find "$d" -maxdepth 3 \( -name node_modules -o -name .git -o -name Pods -o -name .build -o -name DerivedData \) -prune \
    -o \( -name '*.xcodeproj' -o -name '*.xcworkspace' \) -print 2>/dev/null | grep -q . && echo "Xcode project"
  find "$d" -maxdepth 2 \( -name node_modules -o -name .git -o -name .build \) -prune -o -name Package.swift -print 2>/dev/null \
    | grep -q . && echo "Swift package"
  f="$(find "$d" -maxdepth 2 \( -name node_modules -o -name .git \) -prune -o \( -name 'docker-compose*.yml' -o -name 'docker-compose*.yaml' \
        -o -name 'compose.yml' -o -name 'compose.yaml' -o -name 'compose.*.yml' -o -name 'compose.*.yaml' \) -print 2>/dev/null)"
  if [ -n "$f" ] && printf '%s\n' "$f" | while IFS= read -r x; do cat "$x" 2>/dev/null; done \
       | grep -Eiq "^[[:space:]]*image:[[:space:]]*[\"']?([a-z0-9.-]+/)*($CLOUDFIT_DB_IMAGES)([:@\"' ]|$)"; then
    echo "local database (compose)"
  fi
  [ ! -f "$d/supabase/config.toml" ] || echo "local Supabase"
  for f in .env .env.local .env.development .env.development.local; do
    [ -f "$d/$f" ] || continue
    if grep -Eq '^[[:space:]]*(export[[:space:]]+)?[A-Z_]*(DATABASE|DB|POSTGRES|PG|MYSQL|MONGO|REDIS)[A-Z_]*=.*(localhost|127\.0\.0\.1|host\.docker\.internal|\.orb\.local)' "$d/$f" 2>/dev/null; then
      echo "local database ($f)"; break
    fi
  done
  return 0
}

# cloudfit_procs <pids>: per session pid what runs under it that needs this Mac: lines "pid<TAB>reason".
cloudfit_procs() {
  lsess_ps | awk -v want=" $1 " '
    { pid = $1; par[pid] = $2; a = $0; for (i = 1; i <= 5; i++) sub(/^[ \t]*[^ \t]+/, "", a); sub(/^[ \t]+/, "", a); A[pid] = a; seen[++n] = pid }
    END {
      for (i = 1; i <= n; i++) { p = seen[i]; a = A[p]; r = ""
        if (a ~ /xcodebuild|simctl|Simulator\.app|iOS Simulator|xcrun/) r = "simulator or Xcode build running"
        else if (a ~ /(^|\/)(postgres|mysqld|mariadbd|mongod|redis-server|valkey-server|clickhouse)( |$)|(^|\/)docker( |$)|(^|\/)orb(ctl)?( |$)/) r = "local service running"
        if (r == "") continue
        q = par[p]; for (k = 0; k < 64 && q != "" && q != 0; k++) { if (index(want, " " q " ")) { print q "\t" r; break }; q = par[q] } } }' | sort -u
}

# cloudfit_snapshot: JSON {count, fit, mb, sessions: [{pid, title, folder, repo, mb, cpu, idleMin, fit, needs}]}.
cloudfit_snapshot() {
  local snap pids procs repos r top needs='{}' line
  declare -F lsess_snapshot >/dev/null || { echo "cloud-fit needs lib/localsessions.sh" >&2; return 1; }
  snap="$(lsess_snapshot)" || return 1
  pids="$(jq -r '[.sessions[].pid] | join(" ")' <<<"$snap")"
  procs="$(cloudfit_procs "$pids" | jq -Rsc 'split("\n") | map(select(length > 0) | split("\t")) | group_by(.[0]) | map({key: .[0][0], value: map(.[1]) | unique}) | from_entries')"
  [ -n "$procs" ] || procs='{}'
  repos="$(jq -r '.sessions[].cwd' <<<"$snap" | sort -u)"
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    top="$(git -C "$r" rev-parse --show-toplevel 2>/dev/null)" || top="$r"
    line="$(cloudfit_repo "$top" | jq -Rsc 'split("\n") | map(select(length > 0))')"
    needs="$(jq -c --arg k "$r" --argjson v "$line" '. + {($k): $v}' <<<"$needs")"
  done <<<"$repos"
  jq -c --argjson procs "$procs" --argjson needs "$needs" '
    [.sessions[] | (($needs[.cwd] // []) + ($procs[(.pid | tostring)] // [])) as $n
      | {pid, title, folder, repo, cwd, mb, cpu, idleMin, fit: (($n | length) == 0), needs: $n}] as $s
    | {count: ($s | length), fit: ([$s[] | select(.fit)] | length), mb: ([$s[] | select(.fit) | .mb] | add // 0),
       sessions: ($s | sort_by((.fit | not), -.mb))}' <<<"$snap"
}

cloudfit_print() {  # stdin: cloudfit_snapshot
  jq -r '
    def mb: if . >= 1024 then "\(. / 1024 * 10 | round / 10) GB" else "\(.) MB" end;
    def name: if .title == "" then "(no title)" else .title end;
    if .count == 0 then "No Claude Code session runs on this Mac." else
    "Claude Code sessions on this Mac that need nothing of it: \(.fit) of \(.count)" + (if .fit > 0 then " (\(.mb | mb))" else "" end),
    (.sessions[] | select(.fit) | "  cloud  \(name) — \(.folder) (\(.mb | mb))"),
    (.sessions[] | select(.fit | not) | "  here   \(name) — \(.folder): \(.needs | join(", "))"),
    (if .fit > 0 then "Move one: let it finish its turn, then give the task to a cloud session (Claude Code on the web) and close the local one (deploys local-sessions stop <pid> --yes)." else empty end)
    end'
}

# For perf status and the morning report: {count, fit, mb, titles (the first 3 that fit)}; nothing when it cannot be read.
cloudfit_summary() {
  local s; s="$(cloudfit_snapshot 2>/dev/null)" || return 1
  jq -c '{count, fit, mb, titles: [.sessions[] | select(.fit) | if .title == "" then .folder else .title end][:3]}' <<<"$s"
}

x_cloud_fit_main() {
  local a s
  for a in "$@"; do case "$a" in --json) json=1 ;; *) die_usage "Usage: deploys cloud-fit [--json]" ;; esac; done
  s="$(cloudfit_snapshot)" || return 1
  if [ "${json:-0}" = 1 ]; then echo "$s"; else cloudfit_print <<<"$s"; fi
}
