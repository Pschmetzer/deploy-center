# shellcheck shell=bash
# lib/x-new-deps.sh — `deploys new-deps <project>`: which packages does the waiting code add?
#
#   deploys new-deps <project> [--json]
#
# Compares every changed package.json between the live commit and the branch head and asks the public npm registry for
# each new direct dependency: licence and age of the wanted line. Flagged: released less than 7 days ago, or a licence
# that is missing or copyleft. Transitive packages are not looked at. The package names go to registry.npmjs.org.
# A lockfile that changed while no package.json did is flagged too: nothing says why those versions moved.
# Exit 1 with a flagged package or such a lockfile, 3 when the registry could not be asked. Sourced by deploys; uses twin_side
# (lib/x-twin-check.sh), die, die_usage, json.
# x-command: new-deps | new npm packages in the waiting code, with licence and age (exit 1: very new or risky licence) | deploys new-deps <project> [--json]

# new_deps_names <old package.json> <new package.json>: "<name>\t<range>" per added dependency
new_deps_names() {
  jq -rn --argjson a "${1:-null}" --argjson b "${2:-null}" '
    def deps: (.dependencies // {}) + (.devDependencies // {}) + (.optionalDependencies // {});
    (($a // {}) | deps) as $old | (($b // {}) | deps) | to_entries[] | select($old[.key] == null)
    | select(.key | test("^(@[a-z0-9._~-]+/)?[a-z0-9._~-]+$"))
    | select(.value | test("^(workspace|file|link|git|https?):") | not) | "\(.key)\t\(.value)"'
}

# new_deps_judge <name> <range> <registry document> <now, epoch>
# new_deps_lock_only: stdin the changed files, one per line; the lockfiles, when no package.json is among them. One
# package.json is enough to explain a lockfile: in a workspace it sits at the root while a package below changed.
new_deps_lock_only() {
  jq -Rnc '[inputs | select(test("(^|/)node_modules/") | not)]
    | if any(.[]; test("(^|/)package\\.json$")) then [] else map(select(test("(^|/)(package-lock\\.json|npm-shrinkwrap\\.json|yarn\\.lock|pnpm-lock\\.yaml|bun\\.lockb?)$"))) end'
}

new_deps_judge() {
  printf '%s\n' "$3" | jq -c --arg n "$1" --arg r "$2" --argjson now "$4" '
    ($r | [scan("[0-9]+(?:\\.[0-9]+){0,2}(?:-[0-9A-Za-z.]+)?")][0]) as $want
    | (.["dist-tags"].latest // "") as $latest
    # the newest release inside the major the range names is what an install would take
    | ($want // $latest | split(".")[0]) as $major
    | ([.time // {} | to_entries[] | select(.key | test("^" + $major + "\\.[0-9]+\\.[0-9]+$"))] | sort_by(.value) | last) as $v
    | (.versions[$v.key // $latest].license // .license // null) as $l
    | (if ($l | type) == "object" then $l.type else $l end) as $lic
    | (if $v then (($now - ($v.value | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601)) / 86400 | floor) else null end) as $age
    | {name: $n, range: $r, version: ($v.key // $latest), license: $lic, ageDays: $age,
       warnings: [ (if $age != null and $age < 7 then "released \($age) day(s) ago" else empty end),
         (if $lic == null then "no licence" elif ($lic | test("GPL|SSPL|BUSL|UNLICENSED|SEE LICENSE"; "i")) then "licence \($lic)" else empty end) ]}'
}

x_new_deps_main() {
  local usage="Usage: deploys new-deps <project> [--json]" p="" s n r b ref files path old new name range doc list="" miss=0 now out changed locks
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  s="$(twin_side "$p")" || exit 1; IFS=$'\t' read -r n r b ref <<<"$s"
  changed="$(gh api --cache 5m "repos/$r/compare/$b...$(ref_enc "$ref")" --jq '.files[] | select(.status != "removed") | .filename' 2>/dev/null)" \
    || die "GitHub could not compare what is live with $ref for $n"
  files="$(grep -E '(^|/)package\.json$' <<<"$changed" | grep -vE '(^|/)node_modules/' || true)"
  locks="$(new_deps_lock_only <<<"$changed")"
  now="$(date +%s)"
  while IFS= read -r path; do
    [ -n "$path" ] || continue
    path="$(jq -rn --arg p "$path" '$p | split("/") | map(@uri) | join("/")')"
    new="$(gh api "repos/$r/contents/$path?ref=$(ref_enc "$ref")" -H 'Accept: application/vnd.github.raw' 2>/dev/null)" || die "GitHub did not give $path"
    # a package.json that is new has no old side: then every package in it is new
    old="$(gh api "repos/$r/contents/$path?ref=$b" -H 'Accept: application/vnd.github.raw' 2>/dev/null)" || old=null
    while IFS=$'\t' read -r name range; do
      [ -n "$name" ] || continue
      doc="$(curl -fsS --max-time 20 "https://registry.npmjs.org/$name" 2>/dev/null)" || { miss=$((miss+1)); continue; }
      list+="$(new_deps_judge "$name" "$range" "$doc" "$now")"$'\n' || miss=$((miss+1))
    done < <(new_deps_names "$old" "$new")
  done <<<"$files"
  out="$(printf '%s' "$list" | jq -sc --arg p "$n" --argjson miss "$miss" --argjson locks "$locks" '{project: $p, packages: unique_by(.name), unread: $miss, lockOnly: $locks}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '(.lockOnly[] | "WARNING: \(.) changed, but no package.json did"),
      if .packages == [] and .unread == 0 then "No new packages in the waiting code of \(.project)."
      else (.packages[] | "\(.name)@\(.version)  \(.license // "?")" + (if .warnings != [] then "  WARNING: " + (.warnings | join(", ")) else "" end)),
        (if .unread > 0 then "\(.unread) package(s) could not be looked up." else empty end) end' <<<"$out"
  fi
  [ "$(jq '([.packages[].warnings[]] + .lockOnly) | length' <<<"$out")" = 0 ] || return 1
  [ "$miss" = 0 ] || return 3
}
