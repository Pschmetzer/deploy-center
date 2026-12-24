# shellcheck shell=bash
# lib/x-deps-drift.sh — `deploys deps-drift`: the npm packages your projects' repos use at different major versions.
#
#   deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]
#
# For every project with a GitHub repo (`deploys list`), package.json on the default branch is read once with gh and
# kept a day in deps-cache.json (--refresh asks again). A version range is reduced to its major (^18.2.0 → 18; 0.x
# keeps its minor, 0.14, since that is where 0.x breaks); workspace:, file:, git and "*"/latest are left out. Shown:
# each package two or more repos use on more than one major, the widest spread first, with the repos behind the newest.
# --dev counts devDependencies too, --package shows one package wherever it is (even on one major). Reads only.
# Sourced by deploys; uses all_json, CONFIG_DIR, atomic_write, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: deps-drift | the npm packages your projects' repos use at different major versions, the widest spread first | deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]

# ddrift_deps <package.json>: {dependencies, devDependencies} with only string versions. Pure.
ddrift_deps() {
  jq -c 'def strs: (. // {}) | if type == "object" then with_entries(select(.value | type == "string")) else {} end;
    {dependencies: (.dependencies | strs), devDependencies: (.devDependencies | strs)}' <<<"$1" 2>/dev/null
}

# ddrift_from <rows: [{repo, projects, deps:{dependencies, devDependencies}|null}]> <dev 0|1> <package or "">: the report. Pure.
ddrift_from() {
  jq -c --arg dev "$2" --arg pkg "$3" '
    def major: if test("^(workspace:|file:|link:|git|github:|gitlab:|bitbucket:|https?:|npm:)") or test("^[^@/:]+/[^/]+") or . == "*" or . == "latest" or . == "" then null
      else ([match("[0-9]+(\\.[0-9]+)?"; "g").string][0] // null)
        | if . == null then null else (split(".")) as $p | if $p[0] == "0" and ($p | length) > 1 then "0.\($p[1])" else $p[0] end end end;
    def num: split(".") | map(tonumber);
    . as $all | [ .[] | select(.deps != null) | . as $r
      | ((.deps.dependencies // {}) + (if $dev == "1" then (.deps.devDependencies // {}) else {} end)) | to_entries[]
      | {package: .key, spec: .value, major: (.value | major), repo: $r.repo, projects: $r.projects} | select(.major != null) ]
    | group_by(.package)
    | map({package: .[0].package,
           majors: (group_by(.major) | map({major: .[0].major, repos: (map(.repo) | unique), specs: (map(.spec) | unique)}) | sort_by(.major | num) | reverse)}
          | . + {newest: .majors[0].major, repos: ([.majors[].repos[]] | unique | length),
                 behind: ([.majors[1:][].repos[]] | unique)})
    | map(select(if $pkg != "" then .package == $pkg else (.repos >= 2 and (.majors | length) >= 2) end))
    | sort_by([-(.majors | length), -(.behind | length), .package])
    | {dev: ($dev == "1"), packages: ., drifting: ([.[] | select((.majors | length) >= 2)] | length),
      unreadable: [$all[] | select(.unreadable == true) | .repo]}' <<<"$1"
}

ddrift_print() {
  if [ "$(jq '.unreadable | length' <<<"$1")" -gt 0 ]; then
    echo "Could not read package.json of: $(jq -r '.unreadable | join(", ")' <<<"$1") (run again; nothing was saved for them)."
  fi
  if [ "$(jq '.packages | length' <<<"$1")" = 0 ]; then
    if [ "$(jq '.unreadable | length' <<<"$1")" -gt 0 ]; then echo "No drift among the repos that could be read; the list is incomplete, so this is no all-clear."
    else echo "No drift: every package your repos share is on the same major version."; fi
    return 0
  fi
  # With --package a package on one major is shown too: then the header does not call it drift.
  if [ "$(jq '[.packages[] | select((.majors | length) < 2)] | length' <<<"$1")" = 0 ]; then
    echo "Packages on more than one major version, the widest spread first:"
  else echo "Major versions across the repos:"; fi
  jq -r '.packages[] | "  \(.package)  newest \(.newest)",
    (.majors[] | "    \(.major)  \(.repos | join(", "))  (\(.specs | join(", ")))")' <<<"$1"
}

ddrift_markdown() {
  jq -r '"## Dependency drift", "",
    (if (.unreadable | length) > 0 then "Could not read package.json of: \(.unreadable | join(", ")). The list is incomplete.", "" else empty end),
    if (.packages | length) == 0 then (if (.unreadable | length) > 0 then "No drift among the repos that could be read; no all-clear." else "Every package the repos share is on the same major version." end) else
    "| Package | Newest | Behind |", "| --- | --- | --- |",
    (.packages[] | "| `\(.package)` | \(.newest) | \([.majors[1:][] | "\(.major): \(.repos | join(", "))"] | join("; ") | if . == "" then "–" else . end) |") end' <<<"$1"
}

x_deps_drift_main() {
  local un raw ghe pkg="" dev=0 refresh=0 md=0 all repos rows="[]" r ps d cache cf now out usage="Usage: deploys deps-drift [--package <name>] [--dev] [--refresh] [--markdown] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --package) pkg="${2:-}"; [[ "$pkg" =~ ^(@[a-z0-9._~-]+/)?[a-z0-9._~-]+$ ]] || die_usage "--package takes an npm package name"; shift ;;
      --dev) dev=1 ;;
      --refresh) refresh=1 ;;
      --markdown) md=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  repos="$(jq -c '[map(select((.repo // "") | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))) | group_by(.repo | ascii_downcase)[] | {repo: .[0].repo, projects: (map("\(.platform):\(.name)") | unique)}]' <<<"$all")"
  if [ "$(jq length <<<"$repos")" -gt 0 ] && ! command -v gh >/dev/null 2>&1; then
    die "deploys deps-drift reads package.json with gh: install it and run gh auth login"
  fi
  cf="$CONFIG_DIR/deps-cache.json"
  cache="$(jq -c 'if type == "object" then . else {} end' "$cf" 2>/dev/null)" || cache=""
  [ -n "$cache" ] || cache="{}"
  while IFS=$'\x1f' read -r r ps; do
    [ -n "$r" ] || continue
    un=""
    d="$(jq -c --arg r "$r" --argjson now "$now" --arg re "$refresh" '.[$r] | select(type == "object" and ((.at // 0) | type) == "number" and ((.deps | type) == "object" or (.deps == null and .none == true))
      and $re == "0" and ($now - (.at // 0)) < 86400) | .deps' <<<"$cache" 2>/dev/null)" || d=""  # an entry of the wrong shape is asked again
    if [ -z "$d" ]; then
      # Only a real answer is kept: package.json, or a 404 (the repo has none). A network, rate-limit or login error is not.
      ghe="$(mktemp 2>/dev/null)" || ghe=/dev/null
      if raw="$(gh api -H 'Accept: application/vnd.github.raw+json' "repos/$r/contents/package.json" 2>"$ghe")"; then
        d="$(ddrift_deps "$raw")"; if [ -z "$d" ]; then d="null"; un=1; else cache="$(jq -c --arg r "$r" --argjson d "$d" --argjson now "$now" '. + {($r): {deps: $d, at: $now}}' <<<"$cache")"; fi
      elif grep -q 'HTTP 404\|Not Found' "$ghe" 2>/dev/null; then
        d="null"; cache="$(jq -c --arg r "$r" --argjson now "$now" '. + {($r): {deps: null, none: true, at: $now}}' <<<"$cache")"
      else d="null"; un=1; fi
      [ "$ghe" = /dev/null ] || rm -f "$ghe"
    fi
    rows="$(jq -c --arg r "$r" --argjson ps "$ps" --argjson d "$d" --arg un "${un:-}" '. + [{repo: $r, projects: $ps, deps: $d, unreadable: ($un == "1")}]' <<<"$rows")"
  done < <(jq -r '.[] | [.repo, (.projects | tojson)] | join("\u001f")' <<<"$repos")
  mkdir -p "$CONFIG_DIR" 2>/dev/null && printf '%s\n' "$cache" | atomic_write "$cf" 2>/dev/null || true
  out="$(ddrift_from "$rows" "$dev" "$pkg")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; elif [ "$md" = 1 ]; then ddrift_markdown "$out"; else ddrift_print "$out"; fi
}
