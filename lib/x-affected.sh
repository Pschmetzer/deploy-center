# shellcheck shell=bash
# lib/x-affected.sh — `deploys affected <package>[@version]`: which live project holds this npm package?
#
#   deploys affected <package>[@version] [--json]
#
# For every project (`deploys list`) with a GitHub repo, the npm or pnpm lockfile is read with gh at the commit that is
# live: in the project's folder, else the nearest one above it (a monorepo's root lockfile counts as a whole). Listed
# are the resolved versions, and whether the project names the package itself (direct) or gets it through another one.
# A Node project that could not be read this way (yarn, bun, no lockfile, no live commit) is named, never counted as
# clean. Exit 1 when a project has it, 3 when none does but something was not checked. Reads only.
# Sourced by deploys; uses x_all_json, die, die_usage, json.
# x-command: affected | which live projects hold an npm package (a version, direct or through another), from the lockfile at the live commit (exit 1: found) | deploys affected <package>[@version] [--json]

# affected_npm <name> <folder below the lockfile, "" for its own> [<package.json, lockfile 1 only>]: stdin is a
# package-lock.json or npm-shrinkwrap.json. Prints [{version, direct}]. Pure.
affected_npm() {
  jq -c --arg n "$1" --arg d "$2" --argjson pj "${3:-null}" '
    def deps: (.dependencies // {}) + (.devDependencies // {}) + (.optionalDependencies // {}) + (.peerDependencies // {});
    def old($top): (.dependencies // {}) | to_entries[] | .key as $k | .value
      | ((.version // "") | tostring) as $v
      | (if ($v | startswith("npm:")) then ($v[4:] | capture("^(?<n>.+)@(?<v>[^@]+)$")) else {n:$k, v:$v} end) as $r
      | (if $r.n == $n then {version:$r.v, direct:($top and (($pj // {}) | deps | has($k)))} else empty end), old(false);
    if .packages then .packages as $p
      | (($p[""] // {}) | deps) as $root | (if $d == "" then {} else (($p[$d] // {}) | deps) end) as $own
      | [ $p | to_entries[] | .key as $k | select($k | test("(^|/)node_modules/")) | ($k | split("node_modules/") | last) as $a
          | .value | select((.name // $a) == $n and .version != null)
          | {version, direct:(($k == "node_modules/\($a)" and (($root | has($a)) or (($own | has($a)) and ($p["\($d)/node_modules/\($a)"] == null))))
                              or ($d != "" and $k == "\($d)/node_modules/\($a)" and ($own | has($a))))} ]
    else [ old(true) ] end'
}

# affected_pnpm <name> <importer: "." or the folder>: stdin is a pnpm-lock.yaml (lockfile 5, 6 or 9). Prints
# [{version, direct}]. Pure; no YAML tool: pnpm writes two spaces per level.
affected_pnpm() {
  awk -v want="$1" -v imp="$2" '
    function unq(s) { sub(/^ +/, "", s); sub(/ +$/, "", s); if (s ~ /^\047.*\047$/ || s ~ /^".*"$/) s = substr(s, 2, length(s) - 2); return s }
    # "name@1.0.0(peer)", "/name@1.0.0" or, in lockfile 5, "/name/1.0.0_peer": sets N and V
    function cut(k,   a, i, c) {
      sub(/\(.*/, "", k); sub(/^\//, "", k); N = ""; V = ""
      if (five) { c = split(k, a, "/"); i = (k ~ /^@/) ? 3 : 2; if (c < i) return; N = (i == 3) ? a[1] "/" a[2] : a[1]; V = a[i]; sub(/_.*/, "", V); return }
      i = index(substr(k, 2), "@"); if (i == 0) return; N = substr(k, 1, i); V = substr(k, i + 2)
    }
    # what an importer resolved <dep> to: a version, or "other@version" for an alias
    function took(d, v) {
      v = unq(v); sub(/\(.*/, "", v)
      if (v ~ /^(link|workspace):/) return
      if (v ~ /^\// || v ~ /^@?[^@0-9][^@]*@/) { cut(v); if (N == want) print V "\tdirect" }
      else if (d == want) { if (five) sub(/_.*/, "", v); print v "\tdirect" }
    }
    /^lockfileVersion:/ { v = $0; sub(/^[^:]*: */, "", v); five = (unq(v) ~ /^5/) }
    /^[^ ]/ { top = $0; sub(/:.*/, "", top); mine = (top ~ /^(dependencies|devDependencies|optionalDependencies)$/); dep = ""; sec = 0; next }
    { match($0, /^ */); ind = RLENGTH; line = substr($0, ind + 1) }
    line == "" { next }
    top == "packages" && ind == 2 { k = line; sub(/:( .*)?$/, "", k); cut(unq(k)); if (N == want) print V "\t"; next }
    top == "importers" && ind == 2 { k = line; sub(/:( .*)?$/, "", k); k = unq(k); mine = (k == "." || k == imp); dep = ""; sec = 0; next }
    # of an importer only its dependency blocks count: lockfile 5 also has "specifiers" (the ranges) at this depth
    top == "importers" && ind == 4 { sec = (line ~ /^(dependencies|devDependencies|optionalDependencies):/); dep = ""; next }
    mine && ((top == "importers" && sec && ind == 6) || (top != "importers" && top != "packages" && ind == 2)) {
      k = line; sub(/:( .*)?$/, "", k); dep = unq(k); if (line ~ /: +[^ ]/) { v = line; sub(/^.*: +/, "", v); took(dep, v) } next }
    mine && dep != "" && line ~ /^version:/ { v = line; sub(/^version: */, "", v); took(dep, v) }
  ' | jq -Rnc '[inputs | split("\t") | {version:.[0], direct:(.[1] == "direct")}]
      | group_by(.version) | map({version:.[0].version, direct:any(.[]; .direct)})'
}

affected_get() {  # affected_get <owner/repo> <path> <sha> <accept>
  local path
  path="$(jq -rn --arg p "$2" '$p | split("/") | map(select(. != "") | @uri) | join("/")')"
  gh api "repos/$1/contents${path:+/$path}?ref=$3" -H "Accept: $4" 2>/dev/null
}

# affected_project <name> <owner/repo> <sha> <folder> <package>: one JSON line per lockfile that holds the package,
# {unread: why} for a Node project that could not be checked, nothing for one that is clean or not a Node project.
affected_project() {
  local repo="$2" sha="$3" dir="$4" pkg="$5" at files f raw below pj hits found="" node=0
  at="$dir"
  while :; do
    files="$(affected_get "$repo" "$at" "$sha" application/vnd.github+json | jq -r '.[] | select(.type == "file") | .name')" \
      || { echo '{"unread":"GitHub did not list the files of the live commit"}'; return; }
    found="$(grep -xE 'package-lock\.json|npm-shrinkwrap\.json|pnpm-lock\.yaml' <<<"$files")" && break
    if grep -qxE 'yarn\.lock|bun\.lockb?' <<<"$files"; then echo '{"unread":"a yarn or bun lockfile, which is not read"}'; return; fi
    ! grep -qx 'package.json' <<<"$files" || node=1
    [ -n "$at" ] || break
    case "$at" in */*) at="${at%/*}" ;; *) at="" ;; esac
  done
  if [ -z "$found" ]; then [ "$node" = 0 ] || echo '{"unread":"no lockfile"}'; return; fi
  below="${dir#"$at"}"; below="${below#/}"
  # npm uses the shrinkwrap when both are there
  ! grep -qx 'npm-shrinkwrap.json' <<<"$found" || found="$(grep -vx 'package-lock.json' <<<"$found")"
  while IFS= read -r f; do
    raw="$(affected_get "$repo" "$at/$f" "$sha" application/vnd.github.raw)" || { jq -nc --arg f "$f" '{unread:"GitHub did not give \($f)"}'; continue; }
    if [ "$f" = pnpm-lock.yaml ]; then hits="$(affected_pnpm "$pkg" "${below:-.}" <<<"$raw")" || hits=""
    else
      pj=null
      # Lockfile 1 does not say what the project names itself: its package.json does.
      if jq -e '.packages == null' >/dev/null 2>&1 <<<"$raw"; then
        pj="$(affected_get "$repo" "$at/package.json" "$sha" application/vnd.github.raw | jq -c .)" || pj=null
      fi
      hits="$(affected_npm "$pkg" "$below" "${pj:-null}" <<<"$raw" 2>/dev/null)" || hits=""
    fi
    [ -n "$hits" ] || { jq -nc --arg f "$f" '{unread:"\($f) could not be read"}'; continue; }
    jq -c --arg f "${at:+$at/}$f" 'select(length > 0) | {lockfile:$f, versions:.}' <<<"$hits"
  done <<<"$found"
}

x_affected_main() {
  local usage="Usage: deploys affected <package>[@version] [--json]" spec="" pkg ver="" all partial=0 pl n repo sha dir line out rows=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$spec" ] || die_usage "$usage"; spec="$1" ;;
    esac
    shift
  done
  [[ "$spec" =~ ^(@[A-Za-z0-9._~-]+/)?[A-Za-z0-9._~-]+(@[0-9A-Za-z.+-]+)?$ ]] || die_usage "$usage"
  pkg="$spec"
  case "${spec#?}" in *@*) pkg="${spec%@*}"; ver="${spec##*@}" ;; esac
  command -v gh >/dev/null 2>&1 || die "deploys affected reads lockfiles with gh: install it and run gh auth login"
  all="$(x_all_json)" || partial=1
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  while IFS=$'\x1f' read -r pl n repo sha dir; do
    [ -n "$n" ] || continue
    if ! [[ "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then line='{"unread":"no GitHub repo known"}'
    elif ! [[ "$sha" =~ ^[0-9a-f]{7,40}$ ]]; then line='{"unread":"the live commit is not known"}'
    else
      dir="${dir#./}"; dir="${dir%/}"; [ "$dir" != . ] || dir=""
      line="$(affected_project "$n" "$repo" "$sha" "$dir" "$pkg" </dev/null)"
    fi
    [ -z "$line" ] || rows+="$(jq -c --arg p "$n" --arg pl "$pl" --arg s "$sha" '{project:$p, platform:$pl, sha:$s} + .' <<<"$line")"$'\n'
  done < <(jq -r '.[] | [.platform, .name, (.repo // ""), (.lastSha // ""), (.rootDir // "")] | map(tostring) | join("\u001f")' <<<"$all")
  out="$(printf '%s' "$rows" | jq -sc --arg p "$pkg" --arg v "$ver" --argjson partial "$partial" '
    {package:$p, version:(if $v == "" then null else $v end),
     projects:[.[] | select(.versions) | .versions |= map(select($v == "" or .version == $v)) | select(.versions != [])],
     unread:([.[] | select(.unread) | {project, platform, why:.unread}]
             + (if $partial == 1 then [{project:null, platform:null, why:"not every platform could be listed"}] else [] end))}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '(.package + (if .version then "@" + .version else "" end)) as $w
      | if .projects == [] then "No live lockfile that was read holds \($w)."
        else (.projects[] | "\(.project) (\(.platform), live \(.sha[0:7])): "
          + ([.versions[] | "\(.version) \(if .direct then "direct" else "indirect" end)"] | join(", ")) + "  [\(.lockfile)]") end,
      (.unread[] | "Not checked: \(if .project then "\(.project) (\(.platform)): " else "" end)\(.why)")' <<<"$out"
  fi
  [ "$(jq '.projects | length' <<<"$out")" = 0 ] || return 1
  [ "$(jq '.unread | length' <<<"$out")" = 0 ] || return 3
}
