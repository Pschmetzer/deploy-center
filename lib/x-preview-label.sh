# shellcheck shell=bash
# lib/x-preview-label.sh — `deploys preview-label`: your open pull requests with the label `preview` get a preview build each, for
# projects whose automatic previews went off with auto-deploy.
#
#   deploys preview-label [--label preview] [--json]             which pull requests ask for one and have none for their newest commit
#   deploys preview-label --yes [--max 5] [--comment]            builds them; --comment writes the address into the pull request
#
# A build costs minutes: nothing starts without --yes, --max holds for one run, and the same commit is built once (kept in
# preview-label.json). Only your own pull requests from the same repo: a fork's code is never built. Production is not touched.
# Sourced by deploys; uses SELF, CONFIG_DIR, prs_fetch_query (lib/prs.sh), x_all_json, require_write, atomic_write, die, die_usage, json.
# x-command: preview-label | your open pull requests with the label preview: builds a preview of each newest commit, only with --yes | deploys preview-label [--label preview] [--yes [--max 5] [--comment]] [--json]

# preview_label_from <projects JSON> <done JSON>: stdin is the answer of prs_fetch_query. The builds that are missing. Pure.
preview_label_from() {
  jq -c --argjson all "$1" --argjson built "$2" '[.search.nodes[]? | select(.isCrossRepository != true) | . as $p
    | $all[] | select((.repo // "" | ascii_downcase) == ($p.repository.nameWithOwner | ascii_downcase))
    | {key:"\(.platform):\(.name) \($p.repository.nameWithOwner)#\($p.number)", project:"\(.platform):\(.name)", repo:$p.repository.nameWithOwner, pr:$p.number, title:$p.title, branch:$p.headRefName, sha:$p.headRefOid}
    | select($built[.key] != .sha)] | unique_by(.key)'
}

x_preview_label_main() {
  local label=preview yes=0 max=5 comment=0 f built raw all rows n=0 row p sha out url rc=0 usage="Usage: deploys preview-label [--label <name>] [--yes [--max 1 to 20] [--comment]] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --label) label="${2:-}"; [[ "$label" =~ ^[A-Za-z0-9\ ._:/-]{1,50}$ ]] || die_usage "$usage"; shift ;;
      --yes) yes=1 ;;
      --max) max="${2:-}"; [[ "$max" =~ ^[0-9]{1,2}$ ]] && max=$((10#$max)) && [ "$max" -ge 1 ] && [ "$max" -le 20 ] || die_usage "$usage"; shift ;;
      --comment) comment=1 ;;
      *) die_usage "$usage" ;;
    esac
    shift
  done
  [ "$yes" = 0 ] || require_write "preview-label --yes"
  f="$CONFIG_DIR/preview-label.json"; built='{}'
  if [ -s "$f" ]; then built="$(jq -ce 'if type == "object" then . else error end' "$f" 2>/dev/null)" || die "$f could not be read; without it a commit could be built twice (fix or remove it)."; fi
  raw="$(prs_fetch_query "is:pr is:open author:@me archived:false label:\"$label\"")"
  jq -e '.error == null and (.search.nodes | type) == "array"' <<<"$raw" >/dev/null 2>&1 || die "The pull requests could not be read: $(jq -r '.error // "no answer"' <<<"$raw" 2>/dev/null)"
  all="$(x_all_json)" || true; jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  rows="$(preview_label_from "$(jq -c 'map({platform, name, repo})' <<<"$all")" "$built" <<<"$raw")" || die "The pull requests could not be matched with the projects."
  if [ "$yes" = 0 ]; then
    if [ "${json:-0}" = 1 ]; then jq 'map(del(.key))' <<<"$rows"
    else jq -r 'if length == 0 then "No pull request asks for a preview that is not built yet." else (.[] | "  \(.project)  \(.repo)#\(.pr)  \(.title)"), "Build them (costs minutes): deploys preview-label --yes" end' <<<"$rows"; fi
    return 0
  fi
  while IFS= read -r row <&3; do
    [ -n "$row" ] || continue
    [ "$n" -lt "$max" ] || { echo "Stopped after $max; the rest: deploys preview-label --yes again."; break; }
    n=$((n + 1)); p="$(jq -r .project <<<"$row")"; sha="$(jq -r .sha <<<"$row")"
    if ! out="$("$SELF" --json deploy "$p" --preview --sha "$sha" --yes </dev/null)"; then echo "$p: the preview of ${sha:0:7} did not start." >&2; rc=1; continue; fi
    built="$(jq -c --argjson r "$row" '. + {($r.key): $r.sha}' <<<"$built")"; atomic_write "$f" <<<"$built" || die "Could not write $f"
    url="$(jq -r 'if type == "object" then .url // "" else "" end | if . == "" or test("^https?://") then . else "https://" + . end' <<<"$out" 2>/dev/null)" || url=""
    echo "$p: a preview of ${sha:0:7} started${url:+: $url}"
    if [ "$comment" = 1 ] && [ -n "$url" ]; then
      gh api -X POST "repos/$(jq -r .repo <<<"$row")/issues/$(jq -r .pr <<<"$row")/comments" -f "body=Preview of \`${sha:0:7}\` (${p#*:}): $url" >/dev/null 2>&1 </dev/null || { echo "$p: the address could not be written into the pull request." >&2; rc=1; }
    fi
  done 3< <(jq -c '.[]' <<<"$rows")
  [ "$n" -gt 0 ] || echo "No pull request asks for a preview that is not built yet."
  return "$rc"
}
