# shellcheck shell=bash
# lib/x-ci-minutes.sh — `deploys ci-minutes`: how many minutes GitHub Actions ran for your projects' repos, per workflow.
#
#   deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]
#
# The workflow runs of each project's GitHub repo (or of the --repo given) started in the last --days days are read
# with gh (repos/<repo>/actions/runs, at most 500 per repo). A run's minutes are from its start to its last update,
# rounded up per run, as GitHub bills: a close estimate, not the bill (public repos and the free minutes of a plan are
# not charged). Per repo and per workflow: runs, failed runs, minutes, the average run, the most expensive first.
# --price turns minutes into US dollars (GitHub's Linux runner: 0.008) and applies GitHub's factors per runner (Linux 1,
# Windows 2, macOS 10, self-hosted 0). The run list does not say the OS, so the jobs of ONE run per workflow (the newest
# successful one, the workflows with the most minutes first, at most 30 calls in all) give its runner labels and are
# taken for all runs of that workflow: an estimate; a workflow not looked at counts as Linux. Reads only: nothing is
# cancelled or re-run.
# Sourced by deploys; uses all_json, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: ci-minutes | how many minutes GitHub Actions ran for your projects' repos, per workflow, the most first | deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]

# cim_runs <owner/repo> <since YYYY-MM-DD>: the runs since then, shortened, as one JSON list; nothing when unreadable.
cim_runs() {
  local page=1 out="[]" got n cut=1 cutoff="${3:-0}"
  while [ "$page" -le 10 ]; do   # GitHub lists at most 1000 runs of a filtered search
    got="$(gh api "repos/$1/actions/runs?created=%3E%3D$2&per_page=100&page=$page" 2>/dev/null)" || { [ "$page" -gt 1 ] && break; return 0; }
    got="$(jq -c '[.workflow_runs[]? | {id, name: (.name // "?"), conclusion, started: (.run_started_at // .created_at), updated: .updated_at, event}]' <<<"$got" 2>/dev/null)" || break
    n="$(jq length <<<"$got")"
    got="$(jq -c --argjson c "$cutoff" '[.[] | select(((.started // "") | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch 0) >= $c)]' <<<"$got")"
    out="$(jq -c --argjson g "$got" '. + $g' <<<"$out")"
    [ "$n" -eq 100 ] || { cut=0; break; }
    page=$((page + 1))
  done
  [ "$cut" = 0 ] || out="$(jq -c '. + [{truncated: true}]' <<<"$out")"
  echo "$out"
}

CIM_JQ='def t: (. // "" | sub("\\.[0-9]+"; "") | try fromdateiso8601 catch null);
  def mins: ((.updated | t) as $u | (.started | t) as $s | if $u == null or $s == null or $u < $s then 0 else (($u - $s) / 60 | ceil) end);'

# cim_pick <rows> <cap>: "repo\x1fworkflow\x1frun id" of the run to ask the jobs of, per workflow, most minutes first.
cim_pick() {
  jq -r --argjson cap "$2" "$CIM_JQ"'
    [ .[] | select(.runs != null) | .repo as $r
      | ([.runs[] | select(.truncated != true and .id != null) | . + {minutes: mins}] | group_by(.name)[]
         | {r: $r, n: .[0].name, m: ([.[].minutes] | add // 0), id: ((map(select(.conclusion == "success")) | first // first).id)}) ]
    | sort_by(-.m) | .[0:$cap][] | [.r, .n, (.id | tostring)] | join("\u001f")' <<<"$1"
}

# cim_factor <owner/repo> <run id>: the price factor of that run's jobs by their runner labels (minutes-weighted), or nothing.
cim_factor() {
  gh api "repos/$1/actions/runs/$2/jobs?per_page=100" 2>/dev/null | jq -r "$CIM_JQ"'
    [.jobs[]? | select(.started_at != null and .completed_at != null)
      | {l: ((.labels // []) | map(ascii_downcase)), m: ((((.completed_at | t) - (.started_at | t)) / 60) | ceil)}
      | . + {f: (if (.l | index("self-hosted")) then 0 elif any(.l[]; startswith("macos")) then 10 elif any(.l[]; startswith("windows")) then 2 else 1 end)}]
    | (map(.m) | add // 0) as $t | if $t <= 0 then empty else ((map(.f * .m) | add) / $t * 100 | round / 100) end' 2>/dev/null
}

# cim_from <rows: [{repo, projects, runs:[…]|null}]> <days> <price or ""> [<factors: {"repo\x1fworkflow": factor}>]: the report. Pure.
cim_from() {
  local fac="${4:-}"; [ -n "$fac" ] || fac='{}'
  jq -c --argjson days "$2" --arg price "$3" --argjson fac "$fac" "$CIM_JQ"'
    def usd: if $price == "" then null else (. * ($price | tonumber) * 100 | round / 100) end;
    def tenth: . * 10 | round / 10;
    [ .[] | select(.runs != null) | . as $r
      | ([.runs[] | select(.truncated != true) | . + {minutes: mins}]) as $runs
      | {repo, projects, runs: ($runs | length), failed: ([$runs[] | select(.conclusion == "failure" or .conclusion == "timed_out")] | length),
         minutes: ([$runs[].minutes] | add // 0),
         workflows: ($runs | group_by(.name) | map({name: .[0].name, runs: length,
                       failed: ([.[] | select(.conclusion == "failure" or .conclusion == "timed_out")] | length),
                       minutes: ([.[].minutes] | add // 0)}
                       | . + {factor: ($fac["\($r.repo)\u001f\(.name)"] // null)}
                       | . + {average: (if .runs > 0 then (.minutes / .runs * 10 | round / 10) else 0 end), billedMinutes: (.minutes * (.factor // 1) | tenth)}
                       | . + {usd: (.billedMinutes | usd)})
                     | sort_by([-.minutes, .name]))}
      | . + {billedMinutes: ([.workflows[].billedMinutes] | add // 0 | tenth)} | . + {usd: (.billedMinutes | usd)} + (if any($r.runs[]; .truncated == true) then {truncated: true} else {} end) ] as $repos
    | {days: $days, pricePerMinute: (if $price == "" then null else ($price | tonumber) end),
       repos: ($repos | sort_by([-.minutes, .repo])),
       minutes: ([$repos[].minutes] | add // 0), runs: ([$repos[].runs] | add // 0),
       billedMinutes: ([$repos[].billedMinutes] | add // 0 | tenth),
       usd: (([$repos[].billedMinutes] | add // 0) | usd),
       osLooked: ([$repos[].workflows[] | select(.factor != null)] | length), osNot: ([$repos[].workflows[] | select(.factor == null)] | length),
       unreadable: [.[] | select(.runs == null) | .repo]}' <<<"$1"
}

cim_print() {
  jq -r 'def money: if . == null then "" else "  $\(. * 100 | round / 100)" end;
    if (.repos | length) == 0 and (.unreadable | length) > 0 then "GitHub Actions minutes unknown: no repo could be read."
    elif (.repos | length) == 0 then "No GitHub Actions runs in the last \(.days) day\(if .days == 1 then "" else "s" end)."
    else "GitHub Actions, last \(.days) day\(if .days == 1 then "" else "s" end): \(.minutes) min in \(.runs) run\(if .runs == 1 then "" else "s" end)\(.usd | money)",
      (.repos[] | "  \(.repo)  \(if .truncated then "at least " else "" end)\(.minutes) min, \(.runs) run\(if .runs == 1 then "" else "s" end)\(if .failed > 0 then ", \(.failed) failed" else "" end)\(.usd | money)",
        (.workflows[0:5][] | "    \(.name)  \(.minutes) min, \(.runs) run\(if .runs == 1 then "" else "s" end), \(.average) min each\(if .failed > 0 then ", \(.failed) failed" else "" end)\(.usd | money)"))
    end,
    (if (.unreadable | length) > 0 then "Not readable (Actions off, or no access): \(.unreadable | join(", "))" else empty end),
    (if any(.repos[]; .truncated) then "Not all runs could be read (GitHub lists 1000 per repo): those sums are too small. A shorter --days reads them all." else empty end),
    (if .pricePerMinute != null and (.repos | length) > 0 then "Dollars use GitHub'"'"'s factors (Linux 1, Windows 2, macOS 10, self-hosted 0) from the runner labels of one run per workflow: an estimate.\(if .osNot > 0 then " \(.osNot) workflow(s) could not be looked at and count as Linux." else "" end)" else empty end),
    (if (.repos | length) > 0 then "Minutes from start to end of each run, rounded up: an estimate; public repos and the free minutes of a plan are not billed." else empty end)' <<<"$1"
}

x_ci_minutes_main() {
  local days=30 price="" repos="" all rows="[]" r ps since now runs out fac="{}" wn wi f usage="Usage: deploys ci-minutes [--days 30] [--repo <owner/repo>]... [--price <usd per minute>] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --days) days="${2:-}"; [[ "$days" =~ ^[0-9]+$ ]] && [ "$days" -ge 1 ] && [ "$days" -le 400 ] || die_usage "--days takes 1 to 400"; days=$((10#$days)); shift ;;
      --repo) [[ "${2:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die_usage "--repo takes owner/repo"; repos="$repos$2 "; shift ;;
      --price) price="${2:-}"; [[ "$price" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die_usage "--price takes US dollars per minute, like 0.008"; shift ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "deploys ci-minutes reads the runs with gh: install it and run gh auth login"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  since="$(jq -rn --argjson t "$((now - days * 86400))" '$t | strftime("%Y-%m-%d")')"
  if [ -n "$repos" ]; then
    all="$(tr ' ' '\n' <<<"$repos" | jq -Rnc '[inputs | select(length > 0) | {repo: ., projects: []}] | unique_by(.repo | ascii_downcase)')"
  else
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    all="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$all")"
  fi
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    runs="$(cim_runs "$r" "$since" "$((now - days * 86400))")"; [ -n "$runs" ] || runs="null"
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson runs "$runs" '. + [{repo: $r, projects: $ps, runs: $runs}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$all")
  if [ -n "$price" ]; then   # the OS of each workflow: at most 30 calls, the most expensive workflows first
    while IFS=$'\x1f' read -r r wn wi; do
      [ -n "$r" ] || continue
      f="$(cim_factor "$r" "$wi")"
      [ -z "$f" ] || fac="$(jq -c --arg k "$r"$'\x1f'"$wn" --argjson f "$f" '. + {($k): $f}' <<<"$fac")"
    done < <(cim_pick "$rows" 30)
  fi
  out="$(cim_from "$rows" "$days" "$price" "$fac")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else cim_print "$out"; fi
  jq -e '(.repos | length) > 0 or (.unreadable | length) == 0' <<<"$out" >/dev/null   # nothing read: exit 1
}
