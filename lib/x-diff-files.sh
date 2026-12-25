# shellcheck shell=bash
# lib/x-diff-files.sh — `deploys diff <project> --files | --stat | --only risky`: the files between what is live and the branch.
# --files prints the names, --stat with their added and removed lines, --only risky those that change how the thing runs
# (config, CI, migrations: the same rule as `risk`). GitHub lists 300 files at most; from there on stderr says so. Reads only.
# Sourced by deploys; uses resolve, RISK_DEF, SELF, githost_of, safe_repo, safe_ref, die, die_usage, json.

diff_files_main() {  # diff_files_main <project> [--files] [--stat] [--only risky]
  local p="" stat=0 only="" j repo base ref out u="Usage: deploys diff <project> [--files | --stat] [--only risky] [--json]"
  while [ $# -gt 0 ]; do
    case "$1" in
      --files) ;;
      --stat) stat=1 ;;
      --only) [ "${2:-}" = risky ] || die_usage "--only takes risky"; only=risky; shift ;;
      -*) die_usage "Unknown option $1. $u" ;;
      *) [ -z "$p" ] || die_usage "$u"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$u"
  resolve "$p"; p="$PNAME"
  j="$(DEPLOYS_ONLY="$p" DEPLOYS_ONLY_ID="$PID" "$SELF" "$PLAT" json | jq -c --arg p "$p" --arg id "$PID" '[.[] | select(.id == $id or .name == $p)][0] // empty')"
  [ -n "$j" ] || die "$p not found"
  repo="$(jq -r '.repo // empty' <<<"$j")"; base="$(jq -r '.lastSha // empty' <<<"$j")"; ref="$(jq -r '.ref // empty' <<<"$j")"
  [ -n "$repo" ] || die "$p has no known repo"
  [ -n "$base" ] || die "What is live of $p is not known, so there is nothing to compare with."
  [ "$(githost_of "$repo")" = github ] || die "The list of files works with repos on GitHub only."
  safe_repo "$repo"; safe_ref "$base"; [ -n "$ref" ] || ref="$(default_branch "$repo")"; safe_ref "$ref"
  # The same address as `details`, so the answer comes from gh's cache when it was just read.
  out="$(gh api --cache 5m "repos/$repo/compare/$base...$ref" 2>/dev/null | jq -c --arg only "$only" "$RISK_DEF"'
    (risky_files) as $r | ((.files // []) | length >= 300) as $all | [(.files // [])[] | {file:.filename, status:(.status // "modified"), additions:(.additions // 0), deletions:(.deletions // 0)}
      | .risky = (.file as $f | any($r[]; . == $f or (type == "object" and .file == $f)))] | map(select($only == "" or .risky))
    | {files:., partial:$all}' 2>/dev/null)" || out=""
  [ -n "$out" ] || die "GitHub could not compare what is live of $p with $ref."
  [ "$(jq .partial <<<"$out")" = false ] || echo "GitHub lists 300 files at most, so there may be more than these: https://github.com/$repo/compare/$base...$ref" >&2
  if [ "${json:-0}" = 1 ]; then jq -c .files <<<"$out"; return 0; fi
  if [ "$(jq '.files | length' <<<"$out")" = 0 ]; then echo "No $([ -z "$only" ] || echo "risky ")files between what is live and $ref."; return 0; fi
  # A file name is data of the repo: control characters do not reach the terminal.
  if [ "$stat" = 1 ]; then
    jq -r 'def c: gsub("[\\x00-\\x1f\\x7f]"; "?"); (.files[] | "\(.file | c)\t+\(.additions)\t-\(.deletions)"),
      "\(.files | length) file\(if (.files | length) == 1 then "" else "s" end)\t+\(.files | map(.additions) | add)\t-\(.files | map(.deletions) | add)"' <<<"$out" | table
  else jq -r '.files[].file | gsub("[\\x00-\\x1f\\x7f]"; "?")' <<<"$out"; fi
}
