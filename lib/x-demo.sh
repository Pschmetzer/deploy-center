# shellcheck shell=bash
# lib/x-demo.sh — `deploys demo`: what the everyday commands show, with made-up projects.
#
#   deploys demo                     one after the other: list, changed, changed --why
#   deploys demo list|changed|why    one of them
#   --json                           the made-up data as the real command prints it with --json
#
# For a first look without an account, a screenshot or a script to try against. It asks no host and no GitHub, reads none of
# your settings and can start nothing: the projects are in this file, only the tables are drawn by the real code.
# x-command: demo | the everyday commands with made-up projects: a look without an account; asks nobody and can start nothing | deploys demo [list|changed|why] [--json]

# demo_data: five made-up projects, two of them up to date. headAt counts from now, so the ages stay the same.
demo_data() {
  jq -nc '(now | floor) as $now | [
    {platform:"vercel", name:"example-shop", repo:"example-org/shop", lastState:"READY", phase:"ready", lastSha:"a1b2c3d4e5f60718293a4b5c6d7e8f9012345678", pendingCommits:4, pendingPRs:2, headAt:($now - 7200),
      why:{code:"click", text:"waits for you", fix:"deploys deploy example-shop"}},
    {platform:"vercel", name:"example-docs", repo:"example-org/docs", lastState:"READY", phase:"ready", lastSha:"b2c3d4e5f60718293a4b5c6d7e8f901234567890", pendingCommits:0, pendingPRs:0, headAt:($now - 400000)},
    {platform:"render", name:"example-api", repo:"example-org/api", lastState:"build_failed", phase:"failed", lastSha:"c3d4e5f60718293a4b5c6d7e8f90123456789012", pendingCommits:7, pendingPRs:3, headAt:($now - 90000),
      why:{code:"failed", text:"its last build failed at this commit, automatic runs skip it", fix:"deploys logs example-api"}},
    {platform:"render", name:"example-worker", repo:"example-org/api", lastState:"live", phase:"ready", lastSha:"d4e5f60718293a4b5c6d7e8f9012345678901234", pendingCommits:7, pendingPRs:3, headAt:($now - 90000),
      why:{code:"window", text:"deploys are closed: weekend", fix:"deploys window next"}},
    {platform:"netlify", name:"example-blog", repo:"example-org/blog", lastState:"ready", phase:"ready", lastSha:"e5f60718293a4b5c6d7e8f901234567890123456", pendingCommits:0, pendingPRs:0, headAt:($now - 900000)}]'
}

demo_changed() {  # stdin: demo_data
  jq -r '.[] | select(.pendingCommits > 0) | [.platform, .name, "\(.pendingCommits) commits", "\(.pendingPRs) PRs",
      ((now - .headAt) as $s | if $s >= 86400 then "\($s / 86400 | floor) d" else "\($s / 3600 | floor) h" end)] | @tsv' \
    | (printf 'PLATFORM\tPROJECT\tWAITING\tPRS\tAGE\n'; cat) | table
}

x_demo_main() {
  local what="" d usage="Usage: deploys demo [list|changed|why] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      list|changed|why) [ -z "$what" ] || die_usage "$usage"; what="$1" ;;
      --json) json=1 ;;
      -h|--help) echo "  $usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  d="$(demo_data)" || die "Could not make the demo data"
  if [ "${json:-0}" = 1 ]; then
    case "$what" in changed|why) jq 'map(select(.pendingCommits > 0))' <<<"$d" ;; *) jq . <<<"$d" ;; esac
    return 0
  fi
  echo "Demo: made-up projects. Nothing is asked and nothing can start." >&2
  if [ -z "$what" ] || [ "$what" = list ]; then
    [ -n "$what" ] || echo '$ deploys list'
    cli_say_list <<<"$d"
  fi
  if [ -z "$what" ] || [ "$what" = changed ]; then
    [ -n "$what" ] || { echo; echo '$ deploys changed        # what is on GitHub but not live'; }
    demo_changed <<<"$d"
  fi
  if [ -z "$what" ] || [ "$what" = why ]; then
    [ -n "$what" ] || { echo; echo '$ deploys changed --why  # why it waits, and the next step'; }
    jq -c 'map(select(.why))' <<<"$d" | changed_why_print
  fi
  [ -n "$what" ] || { echo; echo "With your own projects: deploys setup"; }
}
