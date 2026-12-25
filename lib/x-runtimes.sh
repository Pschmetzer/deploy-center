# shellcheck shell=bash
# lib/x-runtimes.sh — `deploys runtimes`: which Node and Python version each project builds with, and when it runs out.
#
#   deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]
#
# For every project with a GitHub repo (`deploys list`), the pinned version is read from the repo's default branch
# with gh: .nvmrc, .node-version, package.json (engines.node), .tool-versions, .python-version and runtime.txt, the
# first that names one per runtime. Answers are kept for a day in runtimes-cache.json (--refresh asks again). The
# major version is checked against the end of support of Node.js and Python (a table below; a version newer than the
# table is "ok"). For a Vercel project the Node.js version set in its settings (nodeVersion of GET /v9/projects, kept a
# day too) is compared with what the repo pins: engines.node overrides the setting, and Vercel does not build from
# .nvmrc and the like, so another major there is named. Ends of support that have passed come first; exit 1 when one has passed or comes within --warn days
# (90), --exit-zero ends with 0 all the same (what the Mac app reads). Reads only: nothing is changed or deployed.
# Sourced by deploys; uses all_json, vercel_call, valid_project, CONFIG_DIR, atomic_write, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: runtimes | the Node and Python version each project's repo pins, and when its support ends; exit 1 within --warn | deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]

# The end of support of each major version (Node.js release schedule, Python's devguide).
RT_EOL_NODE='{"10":"2021-04-30","12":"2022-04-30","14":"2023-04-30","15":"2021-06-01","16":"2023-09-11","17":"2022-06-01","18":"2025-04-30","19":"2023-06-01","20":"2026-04-30","21":"2024-06-01","22":"2027-04-30","23":"2025-06-01","24":"2028-04-30","25":"2026-06-01","26":"2029-04-30"}'
RT_EOL_PYTHON='{"3.6":"2021-12-23","3.7":"2023-06-27","3.8":"2024-10-07","3.9":"2025-10-31","3.10":"2026-10-31","3.11":"2027-10-31","3.12":"2028-10-31","3.13":"2029-10-31","3.14":"2030-10-31"}'

# rt_pins <file name> <content>: "node<TAB>spec" and/or "python<TAB>spec" lines from one file. Pure.
rt_pins() {
  case "$1" in
    .nvmrc|.node-version) printf '%s\n' "$2" | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;s/[[:space:]#].*$//;p;q;}' | awk '{ print "node\t" $0 }' ;;
    package.json) jq -r '(.engines.node // empty) | strings | "node\t\(.)"' <<<"$2" 2>/dev/null ;;
    .tool-versions) printf '%s\n' "$2" | awk '$1 == "nodejs" || $1 == "node" { print "node\t" $2 } $1 == "python" { print "python\t" $2 }' ;;
    .python-version) printf '%s\n' "$2" | sed -n '/[^[:space:]]/{s/^[[:space:]]*//;s/[[:space:]#].*$//;p;q;}' | awk '{ print "python\t" $0 }' ;;
    runtime.txt) printf '%s\n' "$2" | sed -n 's/^[[:space:]]*python-\([0-9][0-9.]*\).*/python'$'\t''\1/p' | head -1 ;;
  esac
}

# rt_fetch <owner/repo>: {node:{spec, source}|null, python:{spec, source}|null, engines: spec|null} from the repo's
# files (gh). engines is package.json's engines.node even when another file names the version first.
rt_fetch() {
  local r="$1" f body line rt spec errf out='{"node":null,"python":null,"engines":null}'
  errf="$(mktemp "${TMPDIR:-/tmp}/deploys-rt.XXXXXX")" || return 1
  for f in .nvmrc .node-version package.json .tool-versions .python-version runtime.txt; do
    # A missing file is fine (404); anything else (network, rate limit, no access) is not "no version pinned".
    if ! body="$(gh api -H 'Accept: application/vnd.github.raw+json' "repos/$r/contents/$f" 2>"$errf")"; then
      grep -q 'HTTP 404' "$errf" && continue
      rm -f "$errf"; return 1
    fi
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      rt="${line%%$'\t'*}"; spec="${line#*$'\t'}"
      out="$(jq -c --arg rt "$rt" --arg s "$spec" --arg f "$f" 'if $f == "package.json" then .engines = $s else . end
        | if .[$rt] == null then .[$rt] = {spec:$s, source:$f} else . end' <<<"$out")"
    done < <(rt_pins "$f" "$body")
  done
  rm -f "$errf"
  echo "$out"
}

# rt_setting <vercel project>: the major of the Node.js version set in its settings ("22"); fails when it was not read.
rt_setting() {
  local v
  declare -F vercel_call >/dev/null && valid_project "$1" || return 1
  v="$(vercel_call "/v9/projects/$1" 2>/dev/null | jq -r '.nodeVersion // empty | strings | select(test("^[0-9]+\\.x$")) | rtrimstr(".x")' 2>/dev/null)" || return 1
  [ -n "$v" ] && printf '%s' "$v"
}

# rt_from <rows: [{platform, name, repo, node, python, engines?, setting?}]> <now> <warn>: {warnDays, projects:[…], problems, noRepo}. Pure.
rt_from() {
  jq -c --argjson now "$2" --argjson w "$3" --argjson en "$RT_EOL_NODE" --argjson ep "$RT_EOL_PYTHON" '
    def lts: {argon:"4", boron:"6", carbon:"8", dubnium:"10", erbium:"12", fermium:"14", gallium:"16", hydrogen:"18", iron:"20", jod:"22", krypton:"24"};
    # One alternative of a range: {max: highest major it allows} or {open: lowest major} when there is no upper bound.
    def alt:
      if test("[0-9x*]\\s+-\\s+v?[0-9]") then {max: (capture("\\s-\\s+v?(?<m>[0-9]+)").m | tonumber)}
      elif test("<") then (capture("<(?<eq>=?)\\s*v?(?<m>[0-9]+)(?<rest>(\\.[0-9x*]+)*)")
        | {max: ((.m | tonumber) - (if .eq == "" and (.rest | test("[1-9]") | not) then 1 else 0 end))})
      else ([match("[0-9]+"; "g").string][0] // null) as $n
        | if $n == null then empty elif test(">") then {open: ($n | tonumber)} else {max: ($n | tonumber)} end end;
    # The newest major the spec allows ("18+" when it has no upper bound): a host picks the newest one that matches.
    def nodemajor: ascii_downcase | ltrimstr("v")
      | if startswith("lts/") then (ltrimstr("lts/") as $n | lts[$n] // null)
        else [split("||")[] | alt] as $a
        | if any($a[]; .open) then "\([$a[] | .open // empty] | min)+"
          else ([$a[].max] | max | if . == null then null else tostring end) end end;
    def pymajor: ([match("3\\.[0-9]+"; "g").string][0] // null);
    def check($rt; $pin):
      if $pin == null then empty else
      (if $rt == "node" then ($pin.spec | nodemajor) else ($pin.spec | pymajor) end) as $v
      | ($v != null and ($v | endswith("+"))) as $open
      | (if $v == null or $open then null elif $rt == "node" then $en[$v] else $ep[$v] end) as $eol
      | (if $rt == "node" then ($en | keys | map(tonumber) | min | tostring) else "3.6" end) as $oldest
      | (if $eol == null then null else (($eol + "T00:00:00Z" | fromdateiso8601) - $now) / 86400 end) as $raw
      # whole days ago once it has ended; a part day still ahead counts as one ("in 0 days" never)
      | (if $raw == null then null elif $raw < 0 then -(-$raw | floor) else ($raw | ceil) end) as $days
      | {runtime: $rt, version: $v, spec: $pin.spec, source: $pin.source, eol: $eol, daysLeft: $days,
         state: (if $v == null then "unknown" elif $open then "ok"
                 elif $eol == null then (if $rt == "node" and ($v | tonumber) < ($oldest | tonumber) then "ended" else "ok" end)
                 elif $raw < 0 then "ended" elif $days < $w then "warn" else "ok" end)} end;
    # What Vercel builds with: engines.node when the repo has it, else the setting. A Node row gets {setting, builds}
    # when the two or the pin disagree; an open range ("18+") is not compared, Vercel picks its newest match.
    def vsset($p):
      if .runtime != "node" or ($p.setting // null) == null then . else
        ($p.engines // (if .source == "package.json" then .spec else null end)) as $en_spec
        | (if $en_spec == null then $p.setting else ($en_spec | nodemajor) end) as $builds
        | . + {setting: $p.setting,
               differs: (if .version != null and $builds != null and ([.version, $builds] | any(endswith("+")) | not) and .version != $builds
                         then {builds: $builds, from: (if $en_spec == null then "setting" else "engines" end)} else null end)} end;
    ([.[] | select((.repo // "") == "")] | length) as $norepo
    | [ .[] | select((.repo // "") != "") | . as $p
        | ([check("node"; $p.node), check("python"; $p.python)]) as $c
        | if ($c | length) == 0 then {platform, name, repo, runtime: null, version: null, spec: null, source: null, eol: null, daysLeft: null, state: "unknown"}
          else $c[] | {platform: $p.platform, name: $p.name, repo: $p.repo} + . | vsset($p) end ]
    | sort_by([({ended: 0, warn: 1, ok: 2, unknown: 3}[.state]), (.daysLeft // 999999), .name, (.runtime // "")])
    | {warnDays: $w, projects: ., problems: ([.[] | select(.state == "ended" or .state == "warn")] | length), noRepo: $norepo,
       differences: ([.[] | select(.differs != null)] | length)}' <<<"$1"
}

rt_print() {
  if [ "$(jq '(.projects | length) + ((.unreadable // []) | length)' <<<"$1")" = 0 ]; then
    echo "No project with a GitHub repo$(jq -r 'if .noRepo > 0 then " (\(.noRepo) without one: deploys repo-match --all)" else "" end' <<<"$1")."
    return 0
  fi
  echo "Runtimes, ended first:"
  jq -r 'def rtlabel: if .runtime == "node" then "Node \(.version)" elif .runtime == "python" then "Python \(.version)" else "?" end;
    .projects[] | "  \(.platform):\(.name)  " + (if .runtime == null then "no version pinned in \(.repo)"
      elif .version == null then "\(.runtime) \"\(.spec)\" (\(.source)): version not read"
      else "\(rtlabel) (\(.source): \(.spec))  " + (if .state == "ended" then "SUPPORT ENDED\(if .eol then " \(.eol), \(if .daysLeft == 0 then "today" else "\(-.daysLeft) day\(if .daysLeft == -1 then "" else "s" end) ago" end)" else "" end)"
        elif .state == "warn" then "support ends \(.eol), in \(.daysLeft) day\(if .daysLeft == 1 then "" else "s" end)" elif .eol then "until \(.eol)" elif (.version | endswith("+")) then "open range, newer versions allowed" else "newer than the table" end) end)
      + (if (.differs // null) == null then "" else "\n      DIFFERS: Vercel builds with Node \(.differs.builds) (" + (if .differs.from == "setting" then "the project setting; it does not read \(.source)" else "engines.node, which overrides the setting \(.setting).x" end) + ")" end)' <<<"$1"
  jq -r 'if ((.settingUnread // []) | length) > 0 then "Vercel Node.js setting not read: \(.settingUnread | join(", "))" else empty end' <<<"$1"
  jq -r 'if ((.unreadable // []) | length) > 0 then "Not readable: \(.unreadable | join(", "))" else empty end' <<<"$1"
  [ "$(jq .problems <<<"$1")" = 0 ] || echo "Move to a supported version in the repo (and the host's setting); nothing was changed here."
}

x_runtimes_main() {
  local unread="" noset="" key setting again warn=90 refresh=0 zero=0 fetched=" " all rows="[]" cache cf now r pl nm pins out usage="Usage: deploys runtimes [--warn 90] [--refresh] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --warn) warn="${2:-}"; [[ "$warn" =~ ^[0-9]+$ ]] && [ "$warn" -ge 1 ] || die_usage "--warn takes a number of days, 1 or more"; shift ;;
      --refresh) refresh=1 ;;
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  cf="$CONFIG_DIR/runtimes-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  if jq -e 'any(.[]; (.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))' <<<"$all" >/dev/null && ! command -v gh >/dev/null 2>&1; then
    die "deploys runtimes reads the repos with gh: install it and run gh auth login"
  fi
  while IFS=$'\x1f' read -r pl nm r; do
    [ -n "$nm" ] || continue
    pins='{"node":null,"python":null,"engines":null}'
    if [[ "$r" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
      # not a case inside "$(…)": bash 3.2 ends the substitution at the pattern's ")"
      again="$refresh"; case "$fetched" in *" $r "*) again=0 ;; esac
      pins="$(jq -c --arg r "$r" --argjson now "$now" --arg re "$again" '.[$r] | select(. != null and $re == "0" and has("engines") and ($now - (.at // 0)) < 86400) | {node, python, engines}' <<<"$cache")"
      if [ -z "$pins" ]; then
        fetched="$fetched$r "
        if pins="$(rt_fetch "$r")"; then
          cache="$(jq -c --arg r "$r" --argjson p "$pins" --argjson now "$now" '. + {($r): ($p + {at: $now})}' <<<"$cache")"
        else
          # What was read before is better than nothing; else the repo is named as not readable.
          pins="$(jq -c --arg r "$r" '.[$r] | select(. != null) | {node, python, engines}' <<<"$cache")"
          [ -n "$pins" ] || { unread="$unread$r "; continue; }
        fi
      fi
    else r=""
    fi
    setting=""
    if [ "$pl" = vercel ] && [ -n "$r" ]; then
      key="vercel:$nm"
      [ "$refresh" = 1 ] || setting="$(jq -r --arg k "$key" --argjson now "$now" '.[$k] | select(. != null and ($now - (.at // 0)) < 86400) | .setting' <<<"$cache")"
      if [ -z "$setting" ]; then
        if setting="$(rt_setting "$nm")"; then
          cache="$(jq -c --arg k "$key" --arg s "$setting" --argjson now "$now" '. + {($k): {setting: $s, at: $now}}' <<<"$cache")"
        else setting=""; noset="$noset$nm "
        fi
      fi
    fi
    rows="$(jq -c --arg p "$pl" --arg n "$nm" --arg r "$r" --arg s "$setting" --argjson pins "$pins" \
      '. + [{platform:$p, name:$n, repo:$r} + $pins + (if $s == "" then {} else {setting:$s} end)]' <<<"$rows")"
  done < <(jq -r '.[] | [.platform // "", .name // "", .repo // ""] | join("\u001f")' <<<"$all")
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" | atomic_write "$cf" 2>/dev/null || true
  out="$(rt_from "$rows" "$now" "$warn")"
  out="$(jq -c --arg u "$unread" --arg s "$noset" 'def names: split(" ") | map(select(. != "")) | unique;
    . + {unreadable: ($u | names), settingUnread: ($s | names)}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else rt_print "$out"; fi
  [ "$zero" = 1 ] || [ "$(jq '.problems + (.unreadable | length)' <<<"$out")" = 0 ] || return 1
}
