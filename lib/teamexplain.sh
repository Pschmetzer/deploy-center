# shellcheck shell=bash
# lib/teamexplain.sh — `deploys team explain [<key>]`: what a key of deploy-center.json means and what it takes, read
# from the descriptions in docs/deploy-center.schema.json (shipped next to the script). Offline, changes nothing.
# Sourced by deploys for that command; uses DEPLOYS_DIR, die, die_usage and json from deploys.

team_explain() {  # team_explain [<key>]; a nested key with dots: iphone.allowDeploy
  local key="${1:-}" schema="${DEPLOYS_DIR:-}/docs/deploy-center.schema.json" out
  [ -f "$schema" ] || die "The schema is not installed next to deploys ($schema); see docs/TEAM.md on GitHub."
  case "$key" in -*) die_usage "Usage: deploys team explain [<key>] [--json]" ;; esac
  out="$(jq -c --arg key "$key" '
    . as $s | ."$defs" as $D
    # A $ref with its own words next to it: the shared words first, then the own ones.
    | def full: if type == "object" and has("$ref") then . as $own | ($D[."$ref" | split("/")[-1]] | full) as $d
          | $d + ($own | del(."$ref"))
          + (([$d.description, $own.description] | map(select(. != null)) | join(" ")) as $t | if $t == "" then {} else {description:$t} end)
        else . end;
      def takes: full
        | if .enum then "one of: \(.enum | map(tostring) | join(", "))"
          elif has("const") then "only \(.const | tojson)"
          elif .oneOf or .anyOf then [(.oneOf // .anyOf)[] | takes] | unique | join(", or ")
          elif .type == "boolean" then "true or false"
          elif .type == "integer" or .type == "number" then (if .type == "integer" then "a whole number" else "a number" end)
            + (if has("minimum") and has("maximum") then " from \(.minimum) to \(.maximum)" elif has("minimum") then ", at least \(.minimum)" else "" end)
          elif .type == "string" then "a text"
          elif .type == "array" then "a list" + (if .items then " (each: \(.items | takes))" else "" end)
          elif .properties then "an object with: \(.properties | keys_unsorted | join(", "))"
          else "an object" end;
      # The keys under a value: of an object, of each entry of a list, or of either form of "one or a list of them".
      def inner: full | (.properties // {}), (.items // empty | inner), ((.oneOf // .anyOf // [])[] | inner);
      $s.properties as $top | $D.project.properties as $proj
    | if $key == "" then
        [ (($top | keys_unsorted) + ($proj | keys_unsorted) | unique)[] | select(. != "$schema") as $k
          | {key:$k, top:($top | has($k)), perProject:($proj | has($k)),
             description:(($top[$k] // $proj[$k]) | full | .description // "")} ]
      else ($key | split(".")) as $p
        | (reduce $p[1:][] as $seg ($top[$p[0]] // $proj[$p[0]]; if . == null then null else ([inner | .[$seg] // empty] | .[0]) end)) as $v
        | if $v == null then null
          else {key:$key, top:($top | has($p[0])), perProject:($proj | has($p[0])),
                description:($v | full | .description // ""), takes:($v | takes)} end
      end' "$schema")" || die "Could not read $schema"
  [ "$out" != null ] || die "deploy-center.json has no key \"$key\". All keys: deploys team explain"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"; return 0; fi
  if [ -z "$key" ]; then
    # The first sentence each; the whole text with the key.
    jq -r '(.[] | "\(.key)\(if .top | not then " (per project)" else "" end): \(.description | split("(?<=[.!?]) (?=[A-Z\"])"; "") | .[0] // "")"),
      "", "One key in full: deploys team explain <key>"' <<< "$out"
  else
    jq -r '"\(.key)  (\(if .top and .perProject then "at the top and per project" elif .top then "at the top of the file" else "per project" end))",
      (.description | select(. != "")), "Takes: \(.takes)"' <<< "$out"
  fi
}
