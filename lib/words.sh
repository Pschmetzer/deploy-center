# shellcheck shell=bash
# Sourced by deploys; uses die_usage and is_provider.
# A command that changes or deletes something takes no word it does not know: a typo (--dryrun) or a leftover word
# used to be ignored, and the change ran. Refused here, with exit 2, before anything is called.

words_guard() {  # words_guard <the command line, without the global options>
  local max="" use="" p="${1:-}" v="${2:-}" w n=0 flags="" prev=""
  # Commands with a fixed number of words.
  case "$p $v ${3:-} ${4:-} " in
    "autodeploy allow "*) max=5; use="autodeploy allow <vercel|render|all> <project>|--all <hours|once|forever>" ;;
    "autodeploy revoke "*) max=4; use="autodeploy revoke <vercel|render|all> <project>|--all" ;;
    "speed on "*|"speed off "*) max=2; use="speed $v" ;;
    "nightly run "*|"nightly start "*) max=2; use="nightly $v" ;;
    "guard schedule on "*) max=5; use="guard schedule on [--every 10|15|30|60]" ;;   # guard_every_arg reads the rest
    "guard schedule off "*) max=3; use="guard schedule on|off" ;;
    "prepare off "*|"autoship off "*) max=2; use="$p off" ;;
    "schedule every off "*) max=3; use="schedule every off" ;;
    "morning schedule off "*|"codex schedule off "*) max=3; use="$p schedule off" ;;
    "prs schedule on "*|"prs schedule off "*) max=3; use="prs schedule on|off" ;;
    "clean schedule off "*) max=3; use="clean schedule off" ;;
    "clean schedule worktrees "*) max=4; use="clean schedule worktrees on|off" ;;
    "deploy-at cancel "*) max=3; use="deploy-at cancel <project>" ;;
    "unlock "*) max=2; use="unlock <project>" ;;
    "freeze remove --match "*|"freeze rm --match "*) max=4; use='freeze remove --match "fri 15:00"' ;;
    "freeze remove "*|"freeze rm "*) max=3; use="freeze remove <n>|--match <rule>" ;;
    "group remove "*) max=3; use="group remove <name>" ;;
    "tasks remove "*) max=3; use="tasks remove <task>" ;;
    "tasks forget-token "*) max=2; use="tasks forget-token" ;;
    "autofix forget-token "*|"ai forget-key "*) max=2; use="$p $v" ;;
  esac
  if [ -n "$max" ]; then [ $# -le "$max" ] || die_usage "Usage: deploys $use"; return 0; fi
  # deploys <host> <verb>: <max> names, and the flags that verb knows.
  is_provider "$p" || return 0
  case "${v//-/_}" in
    off|autodeploy_off)
      max=1; use="$p autodeploy-off <name>|--all"; flags="--yes"
      case "$p" in amplify) flags="--yes --all" ;; coolify) flags="--yes --previews" ;; netlify) flags="--yes --rule-added" ;; esac ;;
    on|autodeploy_on)
      max=1; use="$p autodeploy-on <name>|--all [--dry-run]"; flags="--dry-run"
      case "$p" in vercel|render) ;; *) flags="--dry-run --dry-run=*" ;; esac ;;   # theirs read only the exact word
    remove|rm) case "$p" in hook|ghpages) max=1; use="$p remove <name>"; flags="--yes" ;; *) return 0 ;; esac ;;
    add) [ "$p" = ghpages ] || return 0; max=3; use="ghpages add <owner/repo> [workflow.yml] [branch]" ;;
    unpin) [ "$p" = coolify ] || return 0; max=1; use="coolify unpin [<application>]" ;;
    forget_key) max=0; use="$p forget-key" ;;
    selftest)
      [ "$p" = cloudflare ] || return 0
      case $#:${4:-} in [23]:|4:--yes) [[ "${3:-}" != -* ]] || die_usage "Usage: deploys cloudflare selftest <project> [--yes]" ;;
        *) die_usage "Usage: deploys cloudflare selftest <project> [--yes]" ;; esac
      return 0 ;;
    deploy|deploy_json) [ "$p" = hook ] || return 0; max=1; use="hook deploy <name>"; flags="-*" ;;   # the hook refuses its own dash words
    *) return 0 ;;
  esac
  [ $# -lt 2 ] || shift 2
  for w in "$@"; do
    if [ "$prev" = --sha ]; then prev=""; continue; fi
    prev="$w"
    case "$w" in
      -*)
        local known=""
        case " $flags " in *" $w "*) known=1 ;; esac
        case "$w: $flags " in --dry-run=*:*" --dry-run=* "*) known=1 ;; esac
        [ "$flags" != "-*" ] || known=1   # hook deploy
        if [ -z "$known" ]; then
          # --all is a target of off and on, in the place of the name.
          case "$w:$use" in --all:*"|--all"*) n=$((n + 1)) ;; *) die_usage "Unknown option $w. Usage: deploys $use" ;; esac
        fi ;;
      *) n=$((n + 1)) ;;
    esac
  done
  [ "$n" -le "$max" ] || die_usage "Usage: deploys $use"
}
