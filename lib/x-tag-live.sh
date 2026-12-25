# shellcheck shell=bash
# lib/x-tag-live.sh — after a deploy, two things on GitHub that say what went live (IDEEN-4 #123, #124, IDEEN-9 #44).
# Both read the newest deploy of a project from the journal (its repository, commit and the pull requests it took live,
# lib/x-shipped.sh) and change nothing without --yes; observer mode refuses them. A journal line can be only the start of
# a build that failed later, so both first ask the host whether it serves that commit.
#
#   deploys tag-live <project> [--name <tag>] [--yes]    a Git tag on the commit that went live (deploy-<project>-<UTC time>)
#   (deploys comment-live, lib/x-comment-live.sh: "Live since …" on each pull request it took live)
#
# A comment is written once per pull request and commit (comment-live.json remembers them), so a second run adds none.
# Sourced by deploys; uses journal_file, CONFIG_DIR, INSIGHTS_JQ (lib/insights.sh), require_write, atomic_write, die,
# die_usage, json, SELF, is_provider, pin_id (lib/x-pin.sh).
# x-command: tag-live | a Git tag on GitHub for the commit a project's newest deploy took live (only with --yes) | deploys tag-live <project> [--name <tag>] [--yes]

# live_last <project> <now>: stdin is the journal. The newest deploy of that project with a repository and a commit:
# {at, platform, name, repo, sha, prs:[{n, title}]}, or nothing.
live_last() {  # optional 3rd argument "live": only lines that recorded a confirmed live result, not a start
  jq -cRs --arg p "$1" --argjson now "$2" --arg only "${3:-}" "$INSIGHTS_JQ"'
    [ lines($now; 36500)[] | select((if $only == "live" then .result == "live" and (started or .followUp == true) else started end) and .name == $p
        and ((.repo // "") | tostring | test("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$"))
        and ((.sha // "") | tostring | test("^[0-9a-f]{7,40}$"))) ]
    | sort_by(.t) | last
    | if . == null then empty else {at, platform: (.platform // "?"), name, repo, sha, prs: [(.prs // [])[] | select((.n | type) == "number")]} end'
}

live_last_or_die() {  # <project> [live]: live_last from the journal, or the reason there is none
  local j l
  j="$(journal_all_file)"; [ -f "$j" ] || j=/dev/null
  l="$(live_last "$1" "$(date +%s)" "${2:-}" < "$j")" || die "Could not read the journal"
  [ -n "$l" ] || die "The journal has no deploy of $1 with a repository and a commit (deploy it with deploys deploy, or see deploys shipped $1)."
  [ "${2:-}" = live ] || live_confirm "$l"  # "live" lines are confirmed already
  echo "$l"
}

# live_confirm <live_last json>: dies unless the host says it serves that commit.
live_confirm() {
  local plat name sha now=""
  plat="$(jq -r .platform <<<"$1")"; name="$(jq -r .name <<<"$1")"; sha="$(jq -r .sha <<<"$1")"
  # The journal names the host by its label ("Vercel", "Cloudflare Pages"). Not through resolve: its names may hold no "/".
  if is_provider "$(pin_id "$plat")"; then
    now="$(DEPLOYS_ONLY="$name" "$SELF" "$(pin_id "$plat")" json </dev/null \
      | jq -r --arg n "$name" '[.[] | select(.name == $n or .id == $n)][0].lastSha // empty')" || now=""
  fi
  [ -n "$now" ] || die "$plat does not say which commit of $name is live, so nothing was tagged or commented."
  [[ "$now" == "$sha"* || "$sha" == "$now"* ]] \
    || die "$plat/$name serves ${now:0:7}, not ${sha:0:7} of the newest deploy in the journal (it failed, still builds, or another one followed). Nothing was tagged or commented."
}

x_tag_live_main() {
  local p="" name="" yes=0 l repo sha full at
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --name) [ -n "${2:-}" ] || die_usage "--name takes a tag name"; name="$2"; shift ;;
      --yes) yes=1 ;;
      -*) die_usage "Usage: deploys tag-live <project> [--name <tag>] [--yes]" ;;
      *) [ -z "$p" ] || die_usage "Usage: deploys tag-live <project> [--name <tag>] [--yes]"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "Usage: deploys tag-live <project> [--name <tag>] [--yes]"
  l="$(live_last_or_die "$p")" || exit 1
  repo="$(jq -r .repo <<<"$l")"; sha="$(jq -r .sha <<<"$l")"; at="$(jq -r .at <<<"$l")"
  if [ -z "$name" ]; then name="deploy-$p-$(jq -rn --arg a "$at" '$a | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601 | strftime("%Y%m%d-%H%M")')"; fi
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]{0,99}$ ]] && [[ "$name" != *..* ]] && [[ "$name" != */ ]] || die_usage "Not a tag name: $name"
  if [ "$yes" != 1 ]; then
    echo "Would tag $repo at ${sha:0:7} (live on $(jq -r .platform <<<"$l")/$p since $at) as $name."
    echo "Do it: deploys tag-live $p${name:+ --name $name} --yes"
    return 0
  fi
  require_write "tag-live"
  command -v gh >/dev/null 2>&1 || die "tag-live needs the GitHub CLI (gh) and its login"
  full="$sha"
  [ "${#full}" = 40 ] || full="$(gh api "repos/$repo/commits/$sha" --jq .sha 2>/dev/null)" || full=""
  [[ "$full" =~ ^[0-9a-f]{40}$ ]] || die "GitHub did not name the commit ${sha:0:7} of $repo"
  gh api -X POST "repos/$repo/git/refs" -f "ref=refs/tags/$name" -f "sha=$full" >/dev/null 2>&1 \
    || die "GitHub did not create the tag $name (does it exist already? may this login write to $repo?)"
  echo "Tagged $repo at ${full:0:7} as $name."
}
