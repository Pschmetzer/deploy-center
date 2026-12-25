# shellcheck shell=bash
# lib/x-config-read.sh — `deploys config-read`: what a project's own config files already say about deploys, to take over.
#
#   deploys config-read [<dir>] [--save] [--json]
#
# vercel.json    ignoreCommand (the Ignored Build Step), git.deploymentEnabled (which branches a push builds)
# render.yaml    per service: branch, health check path, auto-deploy, whether a build filter is set
# netlify.toml   the ignore rule
# .github/workflows   the files that look as if they deploy (the rule of `deploys triggers`)
# --save puts Render's health check paths into health-paths.json, where `deploys verify` finds them; a path that is there
# already stays. Everything else is only said, with the command to use. render.yaml and netlify.toml are read as text (no
# YAML or TOML parser), so a rare layout can be missed. No network. Sourced by deploys; uses WORKFLOW_DEPLOY_RE, CONFIG_DIR,
# atomic_write, json_keep, require_write, die, die_usage, json.
# x-command: config-read | what vercel.json, render.yaml, netlify.toml and the workflows already say about deploys (branch, ignored build step, health path, auto-deploy), to take over | deploys config-read [<dir>] [--save] [--json]

# The awk function unq(s): a value without its quotes, a comment behind it and the line end of Windows files.
CREAD_AWK='function unq(s,   q, r, i, c) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); q = substr(s, 1, 1)
    if (q != "\"" && q != "\047") { sub(/^#.*$/, "", s); sub(/[ \t]+#.*$/, "", s); return s }
    if (substr(s, 1, 3) == (q q q)) { s = substr(s, 4); i = index(s, (q q q)); return i ? substr(s, 1, i - 1) : s }
    r = ""
    for (i = 2; i <= length(s); i++) { c = substr(s, i, 1)
      if (c == q) return r
      if (c == "\\" && q == "\"" && index("\"\\", substr(s, i + 1, 1))) { i++; c = substr(s, i, 1) }
      r = r c }
    return r }'

# cread_render: stdin is render.yaml; one line per service: name, branch, health path, auto-deploy, filter (split by \037).
cread_render() {
  awk "$CREAD_AWK"'
    function val(s) { sub(/^[^:]*:/, "", s); return unq(s) }
    function out() { if (n != "") printf "%s\037%s\037%s\037%s\037%s\n", n, b, h, a, f; n = b = h = a = f = "" }
    /^[ \t\r]*(#|$)/ { next }
    /^[A-Za-z]/ { out(); insvc = ($0 ~ /^services:/); item = -1; next }
    !insvc { next }
    { match($0, /^[ \t]*/); ind = RLENGTH; line = substr($0, ind + 1)
      if (line ~ /^- / && (item < 0 || ind <= item)) { out(); item = ind; sub(/^-[ \t]+/, "", line); key = ind + 2 }
      else if (ind != key) next                                  # deeper: env vars, disks, a filter'"'"'s paths
      if (line ~ /^name:/) n = val(line); else if (line ~ /^branch:/) b = val(line); else if (line ~ /^healthCheckPath:/) h = val(line)
      else if (line ~ /^autoDeployTrigger:/) a = val(line); else if (line ~ /^autoDeploy:/ && a == "") a = (val(line) ~ /^(true|yes)$/ ? "commit" : "off")
      else if (line ~ /^buildFilter:/) f = "yes" }
    END { out() }'
}

# cread_from <dir>: {files, vercel, render: [...], netlify, workflows: [...]}
cread_from() {
  local d="$1" v=null r='[]' n=null w='[]' f files='[]'
  if [ -f "$d/vercel.json" ]; then files="$(jq -c '. + ["vercel.json"]' <<<"$files")"
    v="$(jq -c '{ignoreCommand: (.ignoreCommand | strings // null), deploymentEnabled: (if (.git | type) == "object" then .git.deploymentEnabled else null end)}' "$d/vercel.json" 2>/dev/null)" \
      || die "$d/vercel.json could not be read (no valid JSON)."; fi
  if [ -f "$d/render.yaml" ]; then files="$(jq -c '. + ["render.yaml"]' <<<"$files")"
    r="$(cread_render < "$d/render.yaml" | jq -Rnc 'def v: if . == "" then null else . end;
      [inputs | split("\u001f") | {name: .[0], branch: (.[1] | v), healthPath: (.[2] | v), autoDeploy: (.[3] | v), buildFilter: (.[4] == "yes")}]')"; fi
  if [ -f "$d/netlify.toml" ]; then files="$(jq -c '. + ["netlify.toml"]' <<<"$files")"
    n="$(awk "$CREAD_AWK"' /^[ \t]*\[/ { b = ($0 ~ /^[ \t]*\[build\]/); next } b && /^[ \t]*ignore[ \t]*=/ { sub(/^[^=]*=/, ""); print unq($0); exit }' "$d/netlify.toml" | jq -Rsc '{ignore: (rtrimstr("\n") | if . == "" then null else . end)}')"; fi
  for f in "$d"/.github/workflows/*.yml "$d"/.github/workflows/*.yaml; do
    [ -f "$f" ] || continue
    ! grep -vE '^[[:space:]]*#' "$f" | grep -iE "$WORKFLOW_DEPLOY_RE" >/dev/null || w="$(jq -c --arg f ".github/workflows/${f##*/}" '. + [$f]' <<<"$w")"
  done
  jq -nc --argjson files "$files" --argjson v "$v" --argjson r "$r" --argjson n "$n" --argjson w "$w" '{files: $files, vercel: $v, render: $r, netlify: $n, workflows: $w}'
}

x_config_read_main() {
  local dir="" save=0 out f old new k
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --save) save=1 ;;
      -*) die_usage "Usage: deploys config-read [<dir>] [--save] [--json]" ;;
      *) [ -z "$dir" ] || die_usage "Usage: deploys config-read [<dir>] [--save] [--json]"; dir="$1" ;;
    esac
    shift
  done
  dir="${dir:-.}"; [ -d "$dir" ] || die "$dir is not a folder."
  out="$(cread_from "$dir")" || exit 1
  if [ "${json:-0}" = 1 ]; then echo "$out"
  else jq -r 'def shown: if . == null then "not set" else . end;
    if .files == [] and .workflows == [] then "No vercel.json, render.yaml, netlify.toml or deploying workflow here." else
      (if .vercel then "vercel.json:", "  Ignored Build Step: \(.vercel.ignoreCommand | shown)",
        "  A push builds: \(.vercel.deploymentEnabled | if . == false then "no branch" elif type == "object" then "every branch but " + ([to_entries[] | select(.value == false) | .key] | if . == [] then "none" else join(", ") end) else "every branch, while Git is connected (deploys vercel autodeploy-off <project>)" end)" else empty end),
      (if (.render | length) > 0 then "render.yaml:", (.render[] | "  \(.name): branch \(.branch | shown), health path \(.healthPath | shown), auto-deploy \(.autoDeploy // "not set (on after every commit)")\(if .buildFilter then ", with a build filter" else "" end)") else empty end),
      (if .netlify then "netlify.toml:", "  Ignore rule: \(.netlify.ignore | shown)" else empty end),
      (if (.workflows | length) > 0 then "Workflows that look as if they deploy (they go on when auto-deploy is off):", (.workflows[] | "  \(.)") else empty end) end' <<<"$out"; fi
  new="$(jq -c '[.render[] | select((.healthPath // "") | test("^/[A-Za-z0-9._~/-]{0,100}$")) | {key: "render:\(.name)", value: .healthPath}] | from_entries' <<<"$out")"
  if [ "$save" = 0 ]; then
    [ "${json:-0}" = 1 ] || [ "$new" = '{}' ] || echo "Take the health paths over for deploys verify: add --save"
    return 0
  fi
  [ "$new" != '{}' ] || { echo "No health path to save." >&2; return 0; }
  require_write "config-read"
  f="$CONFIG_DIR/health-paths.json"; json_keep "$f"
  old="$(jq -c . "$f" 2>/dev/null)" && [ -n "$old" ] || old='{}'
  jq -n --argjson o "$old" --argjson n "$new" '$n + $o' | atomic_write "$f" || die "Could not write $f."
  k="$(jq -rn --argjson o "$old" --argjson n "$new" '[$n | keys[] | select(in($o) | not)] | if . == [] then "none new" else join(", ") end')"
  echo "Health paths saved for deploys verify: $k." >&2
}
