#!/bin/bash
# deploys-call.sh — sourced by before-deploy.sh and after-failure.sh. Reads only; prints nothing itself.
#
# shellcheck disable=SC2034 # the DC_* variables are read by the scripts that source this file
# deploys_call "<the Bash command Claude ran>" looks for a `deploys` call that changes something and sets:
#   DC_SUB      deploy | deploy-changed | rollback | weaken | write   (empty: the command only reads)
#   DC_PROJECT  the project word that follows, only when it is one plain name (letters, digits, . _ : -), else empty
#   DC_YES      1 when the call has --yes
#   DC_DRY      1 when the call is a dry run that the CLI honours for that command (it only shows what would happen)
#   DC_WEAKEN   a text when DC_SUB is "weaken" (the call switches a safeguard off: autodeploy allow, freeze clear, ...),
#               or the command's first words when DC_SUB is "write" (anything else `deploys readonly` would refuse)
# The write commands mirror require_write in `deploys` and lib/*.sh: a new one there belongs in deploys_write_cmd.
# The command is split at && || ; | & and newlines, so `cd app && deploys deploy web` is found. `deploys vercel deploy web`
# and `deploys render rollback api` count too. `deploys deploy-changed` without --yes only lists, so it is not a deploy.
# Not found: another word that merely contains "deploy", `git stash push`, `echo deploys deploy`.

deploys_call() {
  local words="$1" sep w seg=() dry_sub="" dry_project="" dry_yes=0
  DC_SUB="" DC_PROJECT="" DC_YES=0 DC_DRY=0 DC_WEAKEN="" DC_PREVIEW=0
  # The app bundle's path has a space: as one word, it is still `deploys` behind it.
  words="${words//Deploy\\ Center.app/DeployCenter.app}"
  words="${words//Deploy Center.app/DeployCenter.app}"
  case "$words" in
    *sh\ -*c\ *) words="$(printf '%s' "$words" | sed -E "s/(^|[[:space:];&|])(ba|z|da)?sh +-[a-z]*c +/ ; /g; s/[\"']/ /g")" ;;
  esac
  for sep in '&&' '||' ';' '|' $'\n'; do words="${words//"$sep"/ ; }"; done
  set -f   # split into words on purpose, without expanding globs
  # shellcheck disable=SC2086  # split into words on purpose
  set -- $words
  set +f
  # A dry run is the one thing that makes the gate stay quiet, so only a real `--dry-run` or `-n` word counts:
  # not one in a comment (`deploys deploy web # --dry-run` deploys), not one inside quotes (`--force "x -n"`).
  # Such a word is kept as a marker that matches no flag; everything else (--yes, the project) is read as before.
  local q="" quoted c i comment=0
  for w in "$@" ";"; do
    if [ "$w" = ";" ] || { [ "$w" = "&" ] && [ -z "$q" ]; }; then
      deploys_segment
      if [ -n "$DC_SUB" ]; then
        [ "$DC_DRY" = 1 ] || return 0
        # A dry run does not end the search: `deploys deploy web -n && deploys deploy web` deploys.
        dry_sub="$DC_SUB"; dry_project="$DC_PROJECT"; dry_yes="$DC_YES"
      fi
      DC_SUB="" DC_PROJECT="" DC_YES=0 DC_DRY=0 DC_WEAKEN="" DC_PREVIEW=0
      seg=(); comment=0; q=""; continue
    fi
    quoted=0; [ -z "$q" ] || quoted=1
    [ -n "$q" ] || [ "${w#\#}" = "$w" ] || comment=1
    for ((i = 0; i < ${#w}; i++)); do
      c="${w:$i:1}"
      case "$c" in \"|\') quoted=1; if [ -z "$q" ]; then q="$c"; elif [ "$q" = "$c" ]; then q=""; fi ;; esac
    done
    w="${w//[\"\']/}"
    if [ "$comment" = 1 ] || [ "$quoted" = 1 ]; then
      case "$w" in -n|--dry-run|--preview|--no-rollback|-h|--help) w="(not-a-flag)$w" ;; esac
      [ "$comment" = 0 ] || continue
    fi
    seg+=("$w")
  done
  [ -z "$dry_sub" ] || { DC_SUB="$dry_sub" DC_PROJECT="$dry_project" DC_YES="$dry_yes" DC_DRY=1; }
  return 0
}

# A word that may stand before `deploys` in a command of its own: a wrapper, a shell keyword, an option, a variable
# assignment, a number (nice -n 5, timeout 30). `echo deploys deploy web` has `echo` before it: not a call.
deploys_prefix_word() {  # deploys_prefix_word <word> <previous word>
  case "$1" in
    command|builtin|exec|env|nohup|time|sudo|doas|xargs|nice|ionice|caffeinate|stdbuf|timeout|gtimeout|setsid|eval|then|do|else|elif|if|while|until|!|'('|'{'|'&') return 0 ;;
    -*|[A-Za-z_]*=*|[0-9]*) return 0 ;;
  esac
  case "$2" in -*) return 0 ;; esac   # the value of an option: sudo -u root deploys deploy web
  return 1
}

# deploys_write_cmd <words after deploys, global options left out>: for everything but deploy and rollback, what the CLI
# refuses in observer mode (require_write). Sets DC_SUB (weaken|write) and DC_WEAKEN; reading commands set nothing.
deploys_write_cmd() {
  local w1="${1:-}" w2="${2:-}" w3="${3:-}" w4="${4:-}" a prev="" yes=0 dry=0 n=0 preview=0 norb=0 text="" kind=write
  local all=" $* "
  for a in "$@"; do
    case "$prev" in --timeout|--reason|--note|--sha|--ref|--path|--expect|--question|--max|--only|--between) prev=""; continue ;; esac
    case "$a" in --help|-h) return 0 ;; --yes|-y) yes=1 ;; --dry-run) dry=1 ;; -n) n=1 ;; --preview) preview=1 ;; --no-rollback) norb=1 ;; esac
    prev="$a"
  done
  # Any platform (deploys <p> <verb>): the verbs that start, stop or switch something. No list of platforms here.
  case "$w2" in cancel|off|on|autodeploy-off|autodeploy-on|map|selftest|unpause|blueprint-off|blueprint_off) text="$w1 $w2" ;; esac
  # A host's own switches (netlify lock, render restart): without --yes they only say what they would do.
  case "$w2" in lock|unlock|restart|suspend|resume|run-cron) [ "$yes" = 0 ] || text="$w1 $w2" ;; esac
  # promote puts a finished build live (its --yes skips the CLI's own question); a dry run starts nothing.
  [ "$w2" != promote ] || [ "$dry" = 1 ] || text="$w1 $w2"
  case "$w1" in
    mcp-policy) case "$w2" in set|clear) kind=weaken; text="changes the rules of the MCP server (which projects, how many deploys, preview only)" ;; esac ;;
    autodeploy) case "$w2" in allow) kind=weaken; text="turns auto-deploy on for a while" ;; revoke) text="$w1 $w2" ;; esac ;;
    freeze) case "$w2" in clear|remove|rm) kind=weaken; text="removes a freeze" ;; esac ;;
    cancel) [ -z "$w2" ] || { kind=weaken; text="cancels a running build"; } ;;
    ignore) case "$w2" in ''|list|show|status|--list) ;; *) kind=weaken; text="changes which projects are ignored" ;; esac ;;
    guard)
      case "$w2 $w3" in
        "schedule off") kind=weaken; text="switches the scheduled guard off" ;;
        " "*|-*) [ "$dry$n$preview" != 000 ] || text="guard" ;;
      esac ;;
    autofix) case "$w2" in ''|-*) [ "$dry$n$preview" != 000 ] || text="autofix" ;; merge) [ "$dry$n" != 00 ] || text="autofix merge" ;; esac ;;
    readonly) [ "$w2" != off ] || { kind=weaken; text="switches observer mode off"; } ;;
    unlock) [ -z "$w2" ] || { kind=weaken; text="unlocks a project"; } ;;
    limit)
      case "$w3" in
        off) kind=weaken; text="removes a start limit" ;;
        */*) text="limit $w2" ;;
      esac ;;
    env) case "$w3" in set|rm) text="env $w3" ;; esac; [ "$w2" != push ] || [ "$yes" = 0 ] || text="env push" ;;   # pull only reads from the host
    verify) case "$w2" in ''|-*) ;; *) [ "$norb" = 1 ] || text="verify (it may roll back)" ;; esac ;;
    autoship)
      case "$w2" in
        on) text="autoship on" ;;
        run) [ "$yes" = 0 ] || [ "$dry$n" != 00 ] || text="autoship run" ;;
      esac ;;
    config) [ "$w2" != import ] || [ "$yes" = 0 ] || text="config import" ;;
    settings)
      case "$w2 $w3 $w4" in
        "import "*) [ "$yes" = 0 ] || text="settings import" ;;
        "backup schedule on"|"backups schedule on") text="settings backup schedule on" ;;
      esac ;;
    scan|check) case "$w2" in start|run) text="$w1 $w2" ;; esac ;;
    nightly) case "$w2" in ''|run|start) text="nightly" ;; esac ;;
    prepare) case "$w2" in on|off|run) text="prepare $w2" ;; esac ;;   # run starts when --yes is stored
    schedule) case "$w2" in daily|every|skip|skip-next|skip-clear) text="schedule $w2" ;; esac ;;
    speed)
      case "$w2 $w3" in
        "auto on") text="speed auto on" ;;
        "focus on") [ "$yes" = 0 ] || text="speed focus on" ;;
        "tick "*) text="speed tick" ;;
      esac ;;
    deploy-at) case "$w2" in ''|list) ;; cancel) [ -z "$w3" ] || text="deploy-at cancel" ;; *) [ "$yes" = 0 ] || text="deploy-at" ;; esac ;;
    group) [ "$w2" != run ] || text="group run" ;;   # without --yes it takes a "y" from stdin
    journal) [ "$w2" != restore ] || [ "$yes" = 0 ] || text="journal restore" ;;
    repos) [ "$w2" != rescue ] || [ "$yes" = 0 ] || text="repos rescue" ;;
    pin) [ "$w2" != restore ] || [ "$yes" = 0 ] || text="pin restore" ;;
    slo) case "$w2" in set|off) text="slo $w2" ;; esac ;;
    checklist) case "$w2" in add|remove) text="checklist $w2" ;; esac ;;
    jobs) case "$w3" in on|off) text="jobs $w2 $w3" ;; esac ;;
    codex)
      case "$w2" in
        last|open|explain|blame|stats|pr|ask|rules|code|diff|issue|settings) ;;   # they only read
        night) case "$w3" in on|off) text="codex night $w3" ;; esac ;;   # switches the schedule and fix-all
        schedule) [ "$w3" != on ] || text="codex schedule on" ;;
        semgrep) case "$all" in *" --save "*) text="codex semgrep --save" ;; esac ;;
        fix) [ "$preview" = 1 ] || text="codex fix" ;;
        fix-all) [ "$w3" = status ] || text="codex fix-all" ;;
        *) [ "$dry" = 1 ] || text="codex" ;;
      esac ;;
    morning|evening) [ "$w2 $w3" != "schedule on" ] || text="$w1 schedule on" ;;
    desktop-sessions) [ "$w2 $w3" != "wake on" ] || text="desktop-sessions wake on" ;;
    tasks)
      case "$w2" in
        add|remove|enable|disable|save|set-token|import) text="tasks $w2" ;;
        routine) [ -z "$w3" ] || text="tasks routine" ;;
        template) [ "$w3" != add ] || text="tasks template add" ;;
        run|tick) [ "$yes" = 0 ] || [ "$dry" = 1 ] || text="tasks $w2" ;;
        schedule) [ "$w3" != on ] || text="tasks schedule on" ;;
      esac ;;
    # These ask "y" on stdin without --yes, so --yes says nothing about whether they act.
    ci-rerun|purge|render-scale|render-job) [ -z "$w2" ] || text="$w1" ;;
    vercel-budget) case "$all" in *" --set "*|*" --set="*) text="vercel-budget --set" ;; esac ;;
    maintenance|attack-mode) case "$all" in *" on "*|*" off "*) text="$w1" ;; esac ;;
    tag-live|comment-live|comment-next|commit-status|check-run|ignore-step) [ "$yes" = 0 ] || text="$w1" ;;
    agents) case "$w2" in install|update|remove|sync|learn) [ "$yes" = 0 ] || text="agents $w2" ;; esac ;;
    balances) [ "$w2" != key ] || text="balances key" ;;
    bitbucket) case "$w2" in set-token|forget-token) text="bitbucket $w2" ;; esac ;;
    practice) [ "$yes" = 0 ] || text="practice" ;;   # makes a repository and a project
    prune) [ "$yes" = 0 ] || text="prune" ;;   # deletes old preview deployments
    build-cache) case "$w2" in setup|set-token) text="build-cache $w2" ;; esac ;;   # on|off: above
    claude)
      case "$all" in
        *" archive "*) text="claude archive" ;;
        *" cleanup "*) case "$all" in *" --test "*) ;; *) text="claude cleanup" ;; esac ;;
      esac ;;
    dispatch)
      case "$w2" in
        start) [ "$yes" = 0 ] || text="dispatch start" ;;   # starts Claude sessions
        tick) [ "$yes" = 0 ] || [ "$dry" = 1 ] || text="dispatch tick" ;;
        schedule) [ "$w3" != on ] || text="dispatch schedule on" ;;
      esac ;;
    incident) case "$w2" in start|end) [ "$yes" = 0 ] || text="incident $w2" ;; esac ;;
    keys) [ "$w2" != confirm ] || [ "$yes" = 0 ] || text="keys confirm" ;;
    leaks) [ "$w2" != mark ] || text="leaks mark" ;;
    findings) [ "$w2" != set ] || text="findings set" ;;   # a decision takes a finding off the open list
    rollback-prs) case "$all" in *" --revert "*|*" --revert="*) [ "$yes" = 0 ] || text="rollback-prs --revert" ;; esac ;;
    own-hook) case "$w2" in ""|-*) ;; *) text="own-hook" ;; esac ;;
    preview-label) [ "$yes" = 0 ] || text="preview-label --yes" ;;
    handover) case "$all" in *" --issue "*) [ "$yes" = 0 ] || text="handover --issue" ;; esac ;;
    approval-wait) [ "$yes" = 0 ] || text="approval-wait" ;;
    thanks) [ "$yes" = 0 ] || text="thanks" ;;
    trial) case "$w2" in keep) text="trial keep" ;; start|end) [ "$yes" = 0 ] || text="trial $w2" ;; esac ;;
    config-read) case "$all" in *" --save "*) text="config-read --save" ;; esac ;;
    otel) [ "$yes" = 0 ] || text="otel" ;;
    sentry) [ "$w2" != report ] || [ "$yes" = 0 ] || text="sentry report" ;;
    ticket-status) case "$w2" in set|off|list|set-token|forget-token) ;; *) [ "$yes" = 0 ] || text="ticket-status" ;; esac ;;
    logins)
      case "$w2" in
        request|click|type|handover) text="logins $w2" ;;
        account) case "$w4" in ''|--*) ;; *) text="logins account" ;; esac ;;   # one id and an account sets it
        test) case "$w3" in init|approve|create|remove) text="logins test $w3" ;; esac ;;
      esac ;;
    night-queue)
      case "$w2" in
        run) [ "$yes" = 0 ] || text="night-queue run" ;;
        schedule) [ "$w3" != on ] || text="night-queue schedule on" ;;
      esac ;;
    nightly-tests)   # on|off: above
      case "$w2" in
        sync) text="nightly-tests sync" ;;
        window) case "$w3" in ''|-*) ;; *) text="nightly-tests window" ;; esac ;;
      esac ;;
    todo)   # auto on starts Claude sessions on the open points; auto run needs --yes
      case "$w2 $w3" in "auto on") text="todo auto" ;; "auto run") [ "$yes" = 0 ] || text="todo auto" ;; esac ;;
    worklog) case "$all" in *" post "*) [ "$yes" = 0 ] || text="worklog post" ;; esac ;;
    prs)
      case "$w2" in
        run) [ "$yes" = 0 ] || [ "$dry" = 1 ] || text="prs run" ;;
        drop-check) [ "$yes" = 0 ] || text="prs drop-check" ;;
        schedule) [ "$w3" != on ] || text="prs schedule on" ;;
        check) if [ "$w3" = auto ]; then [ "$yes" = 0 ] || text="prs check auto"; elif [ "$w4" = off ]; then text="prs check off"; fi ;;
      esac ;;
  esac
  [ -n "$text" ] || return 0
  DC_SUB="$kind" DC_WEAKEN="$text"
}

# deploys_verbs <words...>: sets DC_SUB, DC_WEAKEN and DC_PROJECT from the words after `deploys`.
deploys_verbs() {
  local a prev="" args=() pos=() sub="" redirect=0
  # The words as the CLI reads them: its global options (--json, --force "why" ...) and redirections left out.
  for a in "$@"; do
    if [ "$redirect" = 1 ]; then redirect=0; continue; fi
    case "$prev" in
      --config|--profile) prev=""; continue ;;
      --force) prev=""; case "$a" in -*) ;; *) continue ;; esac ;;
    esac
    case "$a" in
      --config|--profile|--force) prev="$a"; continue ;;
      --|--json|--quiet|--debug|--no-color|--color=*|--force=*) continue ;;
      '>'|'>>'|'<'|[0-9]'>'|[0-9]'>>'|'&>') redirect=1; continue ;;
      *'>'*|'<'*) continue ;;
    esac
    a="${a%\)}"; a="${a%\}}"
    [ -n "$a" ] || continue
    args+=("$a")
  done
  for a in ${args[@]+"${args[@]}"}; do
    case "$a" in -*) continue ;; esac
    pos+=("$a"); [ "${#pos[@]}" -lt 4 ] || break
  done
  for a in ${pos[@]+"${pos[@]}"}; do
    case "$a" in deploy|deploy-json|deploy_json|deploy-changed|rollback|redeploy) sub="$a"; break ;; esac
  done
  if [ -z "$sub" ]; then
    deploys_write_cmd ${args[@]+"${args[@]}"}
    return 0
  fi
  # `deploys <p> deploy`: the CLI knows no dry run for that form.
  local platform=0; [ "${pos[0]}" = "$sub" ] || platform=1
  local verb="$sub"
  case "$sub" in deploy-json|deploy_json|redeploy) sub=deploy ;; esac
  local rest=() seen=0
  for a in "$@"; do
    if [ "$seen" = 0 ]; then [ "$a" != "$verb" ] || seen=1; continue; fi
    rest+=("$a")
  done
  # The value of an option is no flag: `deploys deploy web --timeout -n` waits "-n" and deploys.
  prev=""
  for a in ${rest[@]+"${rest[@]}"}; do
    case "$prev" in --sha|--timeout|--force|--reason|--note|--rollback-after|--max|--to|--id|--only|--exclude|--platform|--between)
      prev=""; continue ;; esac
    case "$a" in
      --yes|-y) DC_YES=1 ;;
      --preview) DC_PREVIEW=1 ;;   # a preview: no production, no deploy window
      --help|-h) DC_DRY=1 ;;   # the CLI prints help and stops
      --dry-run) [ "$platform" = 1 ] || DC_DRY=1 ;;
      -n) [ "$platform" = 1 ] || [ "$sub" = rollback ] || DC_DRY=1 ;;
    esac
    prev="$a"
  done
  # deploy-changed starts something only with --yes.
  [ "$sub" != deploy-changed ] || [ "$DC_YES" = 1 ] || { DC_YES=0; return 0; }
  prev=""
  for a in ${rest[@]+"${rest[@]}"}; do
    case "$prev" in --sha|--wait|--force|--reason|--rollback-after|--max|--to|--id) prev=""; continue ;; esac
    case "$a" in -*) prev="$a"; continue ;; esac
    a="${a%\)}"; a="${a%\}}"
    case "$a" in ''|*[!A-Za-z0-9._:-]*) ;; *) DC_PROJECT="$a" ;; esac
    break
  done
  [ "$sub" = deploy-changed ] && DC_PROJECT=""
  DC_SUB="$sub"
}

deploys_segment() {
  local i=0 n=${#seg[@]} w prev="" j k indirect=0 verb=0 a
  [ "$n" -gt 0 ] || return 0
  # Through the words in front: wrappers, keywords, assignments. The first other word decides.
  while [ "$i" -lt "$n" ]; do
    w="${seg[$i]}"
    # $D deploy web, $(which deploys) deploy web, `which deploys` deploy web: the program is not known
    # "$HOME/bin/deploys" is deploys wherever it lies; `which deploys` and $(…) are an unknown program.
    case "$w" in *\$\(*|\`*) indirect=1; break ;; esac
    w="${w#\(}"; w="${w#\{}"; w="${w%\)}"; w="${w%\}}"
    [ "${w##*/}" != deploys ] || break
    case "$w" in \$*) indirect=1; break ;; esac
    [ -n "$w" ] || { prev="${seg[$i]}"; i=$((i+1)); continue; }
    deploys_prefix_word "$w" "$prev" || return 0
    prev="${seg[$i]}"; i=$((i+1))
  done
  [ "$i" -lt "$n" ] || return 0
  if [ "$indirect" = 1 ]; then
    # Unknown program with a deploy verb among its words (or a word that names deploys): ask.
    j=$((i+1)) k=$j
    for a in "${seg[@]:$i}"; do
      case "$a" in deploy|deploy-json|deploy_json|deploy-changed|rollback) verb=1 ;; esac
    done
    case " ${seg[*]} " in *deploys*|*\$*) ;; *) return 0 ;; esac
    if [ "$verb" = 1 ]; then DC_SUB=deploy; return 0; fi
    # $(which deploys) prs run --yes: the words after the name; $D prs run --yes: after the variable.
    while [ "$k" -lt "$n" ]; do
      a="${seg[$((k-1))]}"; a="${a%\)}"; a="${a%\`}"
      if [ "${a##*/}" = deploys ]; then j=$k; break; fi
      k=$((k+1))
    done
    deploys_verbs "${seg[@]:$j}"
    return 0
  fi
  deploys_verbs "${seg[@]:$((i+1))}"
}

# deploys_bin: the CLI as the other hook finds it (DEPLOYS, then the app bundle, then PATH); empty when none.
deploys_bin() {
  local c bin=""
  if [ -n "${DEPLOYS:-}" ]; then bin="$DEPLOYS"
  else
    for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" \
             "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
      [ -x "$c" ] && { bin="$c"; break; }
    done
    [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
  fi
  [ -n "$bin" ] && command -v "$bin" >/dev/null 2>&1 && printf '%s' "$bin"
}

# run_limited <seconds> <outfile> <command...>: runs it, writes stdout to the file, stops it (and its children) at the limit.
run_limited() {
  local limit="$1" outf="$2" pid waited=0
  shift 2
  ( exec "$@" >"$outf" 2>/dev/null </dev/null ) & pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$waited" -ge $((limit * 5)) ]; then pkill -P "$pid" 2>/dev/null; kill "$pid" 2>/dev/null; return 1; fi
    sleep 0.2; waited=$((waited + 1))
  done
  wait "$pid" 2>/dev/null
  return 0
}
