# shellcheck shell=bash
# lib/x-unsigned.sh — `deploys unsigned`: which of the commits that wait to go live GitHub does not show as verified.
#
#   deploys unsigned <project> [--json]     exit 1: some are unsigned, 3: not all could be read
#
# `requireSignedCommits` in deploy-center.json looks at the commit that goes live; this looks at every one between the live commit
# and the branch. As a gate for one project: call it from a pre-deploy hook. Reads only. Sourced by deploys; uses twin_side
# (lib/x-twin-check.sh), die, die_usage, json.
# x-command: unsigned | the waiting commits GitHub does not show as verified (exit 1: some; a gate for a pre-deploy hook) | deploys unsigned <project> [--json]

# unsigned_from <compare JSON>: pure.
unsigned_from() {
  jq -c '[.commits[]? | select(.commit.verification.verified != true) | {sha:.sha[0:7], author:(.commit.author.name // "" | .[0:60]), title:((.commit.message // "") | split("\n")[0] | .[0:80]), reason:(.commit.verification.reason // "unknown")}] as $u
    | {waiting:(.total_commits // ((.commits // []) | length)), read:((.commits // []) | length), unsigned:$u}' <<<"$1"
}

x_unsigned_main() {
  local s n r b ref c out usage="Usage: deploys unsigned <project> [--json]"
  [ "$#" = 1 ] || die_usage "$usage"; case "$1" in -*) die_usage "$usage" ;; esac
  s="$(twin_side "$1")" || exit 1; IFS=$'\t' read -r n r b ref <<<"$s"
  c="$(gh api "repos/$r/compare/$b...$ref" 2>/dev/null)" || die "GitHub could not compare what is live with $ref for $n"
  out="$(unsigned_from "$c")" || die "The waiting commits could not be read."
  if [ "${json:-0}" = 1 ]; then jq --arg p "$n" '{project:$p} + .' <<<"$out"
  else jq -r --arg p "$n" '(if .waiting == 0 then "Nothing waits for \($p)." elif (.unsigned | length) == 0 then "\(.read) waiting commit(s) of \($p): all verified." else "\(.unsigned | length) of \(.read) waiting commit(s) of \($p) are not verified:", (.unsigned[] | "  \(.sha)  \(.title)  (\(.author), \(.reason))") end),
    (if .waiting > .read then "\(.waiting - .read) more could not be read." else empty end)' <<<"$out"; fi
  jq -e '(.unsigned | length) == 0' <<<"$out" >/dev/null || return 1
  jq -e '.waiting <= .read' <<<"$out" >/dev/null || return 3
}
