# shellcheck shell=bash
# lib/completion.sh - `deploys completion zsh|bash|fish`, moved out of the script. The commands are read from the case
# labels of $SELF; the second words and the flags come from two tables below. Sourced by deploys.

# completion_install [zsh|bash|fish] [--yes]: the one line that loads the completion, added to the shell's start file
# (~/.zshrc, ~/.bashrc; fish gets its completions file). Without --yes it only says what it would add (IDEEN-4 #35).
completion_install() {
  local sh="" yes=0 rc line
  while [ "$#" -gt 0 ]; do
    case "$1" in zsh|bash|fish) sh="$1" ;; --yes) yes=1 ;; *) die_usage "Usage: deploys completion install [zsh|bash|fish] [--yes]" ;; esac
    shift
  done
  [ -n "$sh" ] || case "${SHELL:-}" in */bash) sh=bash ;; */fish) sh=fish ;; *) sh=zsh ;; esac
  case "$sh" in
    zsh) rc="$HOME/.zshrc"; line='eval "$(deploys completion zsh)"' ;;
    bash) rc="$HOME/.bashrc"; line='eval "$(deploys completion bash)"' ;;
    fish) rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions/deploys.fish"; line='deploys completion fish | source' ;;
  esac
  if [ -f "$rc" ] && grep -qF "$line" "$rc" 2>/dev/null; then echo "Already there: $rc loads the completion."; return 0; fi
  if [ "$yes" != 1 ]; then
    echo "Would add to $rc:"
    echo "  $line"
    echo "Add it: deploys completion install $sh --yes  (then open a new terminal)"
    return 0
  fi
  mkdir -p "$(dirname "$rc")" || die "Could not create $(dirname "$rc")"
  { [ ! -s "$rc" ] || [ -z "$(tail -c 1 "$rc")" ] || echo; echo "# Tab completion of deploys (deploys completion install)"; echo "$line"; } >> "$rc" || die "Could not write $rc"
  echo "Added to $rc. Open a new terminal to use it."
}

# completion_uninstall [zsh|bash|fish] [--yes]: the line `completion install` added (and its comment) taken out of the start file.
# Only those two exact lines go; the rest of the file is kept as it is. Without --yes it only says what it would remove.
completion_uninstall() {
  local sh="" yes=0 rc line cm="# Tab completion of deploys (deploys completion install)" t
  while [ "$#" -gt 0 ]; do
    case "$1" in zsh|bash|fish) sh="$1" ;; --yes) yes=1 ;; *) die_usage "Usage: deploys completion uninstall [zsh|bash|fish] [--yes]" ;; esac
    shift
  done
  [ -n "$sh" ] || case "${SHELL:-}" in */bash) sh=bash ;; */fish) sh=fish ;; *) sh=zsh ;; esac
  case "$sh" in
    zsh) rc="$HOME/.zshrc"; line='eval "$(deploys completion zsh)"' ;;
    bash) rc="$HOME/.bashrc"; line='eval "$(deploys completion bash)"' ;;
    fish) rc="${XDG_CONFIG_HOME:-$HOME/.config}/fish/completions/deploys.fish"; line='deploys completion fish | source' ;;
  esac
  if [ ! -f "$rc" ] || ! grep -qxF "$line" "$rc" 2>/dev/null; then echo "Nothing to remove: $rc does not load the completion."; return 0; fi
  if [ "$yes" != 1 ]; then
    echo "Would remove from $rc:"; echo "  $line"
    echo "Remove it: deploys completion uninstall $sh --yes"
    return 0
  fi
  local rcl="$rc"; rc="$(real_path "$rc")"   # a linked file (dotfiles repo) is written at its target, the link stays
  t="$(mktemp "$rc.XXXXXX")" || die "Could not write next to $rc"
  awk -v line="$line" -v cm="$cm" 'BEGIN { held = 0 }
    { if (held) { if ($0 == line) { held = 0; next } print cm; held = 0 }
      if ($0 == cm) { held = 1; next }
      if ($0 == line) next
      print }
    END { if (held) print cm }' "$rc" > "$t" || { rm -f "$t"; die "Could not write $rc"; }
  chmod --reference="$rc" "$t" 2>/dev/null || chmod "$(stat -c %a "$rc" 2>/dev/null || stat -f %Lp "$rc")" "$t" 2>/dev/null || true
  if [ "$sh" = fish ] && [ ! -s "$t" ]; then rm -f "$t" "$rc"; else mv -f "$t" "$rc" || { rm -f "$t"; die "Could not write $rc"; }; fi
  echo "Removed from $rcl. Open a new terminal."
}

# completion_main completion <zsh|bash|fish|install|uninstall> ...: the script is made once and kept in
# $CONFIG_DIR/completions (a line in ~/.zshrc runs `deploys completion zsh` in every new terminal, and making it takes two
# seconds). The copy is used while deploys, lib/completion.sh and the lib/x-*.sh are not newer than it and the version and
# the providers are the same; otherwise it is made again. Without a place to keep it, it is made each time, as before.
completion_main() {
  local sh="${2:-}" dir="$CONFIG_DIR/completions" key f t
  case "$sh" in zsh|bash|fish) ;; *) completion_gen "$@"; return $? ;; esac
  # The sizes of the sources are part of the key too: a checkout that sets the same modification time (git) still changes it.
  key="$(printf '%s %s %s' "$(deploys_version)" "${PROVIDERS[*]}" "$(wc -c "$SELF" "$LIB_DIR/completion.sh" "$LIB_DIR"/x-*.sh 2>/dev/null | tr -s ' ' | tr '\n' ' ')" | cksum | cut -d' ' -f1)"; f="$dir/$sh.$key"
  if [ -s "$f" ] && [ -z "$(find "$SELF" "$LIB_DIR/completion.sh" "$LIB_DIR"/x-*.sh -newer "$f" 2>/dev/null | head -n 1)" ]; then cat "$f"; return 0; fi
  if ! ( umask 077; mkdir -p "$dir" ) 2>/dev/null; then completion_gen "$@"; return $?; fi
  t="$(mktemp "$dir/.tmp.XXXXXX")" || { completion_gen "$@"; return $?; }
  # Only the copies of other keys go: the file another run has just made for this key stays.
  if completion_gen "$@" > "$t"; then
    local o; for o in "$dir/$sh".*; do [ "$o" = "$f" ] || rm -f "$o"; done
    mv -f "$t" "$f" && cat "$f"; return 0
  fi
  rm -f "$t"; return 1
}

# completion_described <command>...: "<command>\t<one line about it>" for each, the line empty where there is none. From
# the x-command lines of lib/x-*.sh, the help at the top of the script (the line of the command itself, not of one of its
# subcommands) and the providers' labels. Nothing a shell would read in a quoted word stays in a description.
completion_described() {
  local p
  { printf '%s\n' "$@" | sed 's/^/w\t/'
    printf 'd\tdeploy-changed\tdeploy every project with waiting commits\n'   # its help line refers to the line above it
    if declare -F more_rows >/dev/null; then more_rows | awk -F'\t' '{ print "d\t" $1 "\t" $2 }'; fi
    for p in "${PROVIDERS[@]}"; do "${p}_meta"; done | jq -r '"d\t\(.id)\t\(.label): its own commands"' 2>/dev/null
    awk '/^set -/ { exit }
      /^#   deploys [a-z][a-z-]*( |$)/ {
        line = substr($0, 13); cmd = line; sub(/ .*/, "", cmd); rest = substr(line, length(cmd) + 1); want = ""
        if (rest != "" && rest !~ /^  / && rest !~ /^ [\[<-]/) next
        if (match(rest, /   +[^ ]/)) print "d\t" cmd "\t" substr(rest, RSTART + RLENGTH - 1); else want = cmd
        next
      }
      want != "" && /^#          +[^ \[<|-]/ { sub(/^# +/, ""); print "d\t" want "\t" $0 }
      { want = "" }' "$SELF" 2>/dev/null
  } | awk -F'\t' '
      $1 == "w" { if (!($2 in seen)) { seen[$2] = 1; order[++n] = $2 }; next }
      !($2 in d) {
        s = $3; gsub(/["\047`$\\]/, "", s)
        i = index(s, " ("); if (i > 12) s = substr(s, 1, i - 1)
        i = index(s, ";"); if (i > 20) s = substr(s, 1, i - 1)
        if (length(s) > 72) { s = substr(s, 1, 72); sub(/ [^ ]*$/, "", s); s = s " ..." }
        d[$2] = s
      }
      END { for (i = 1; i <= n; i++) print order[i] "\t" d[order[i]] }'
}

completion_gen() {
    if [ "${2:-}" = install ]; then completion_install "${@:3}"; return $?; fi
    if [ "${2:-}" = uninstall ]; then completion_uninstall "${@:3}"; return $?; fi
    # Tab completion: eval "$(deploys completion zsh)" in ~/.zshrc, or bash in ~/.bashrc.
    # Per provider: the verbs every provider has, plus its own commands (<p>_cli_<verb>).
    # The commands are read from the case labels of this script, every alternative of a label line (the same source as the typo hint), so a new
    # command is completed the day it exists; the providers and the flags are added.
    cmds="$( { grep -E '^  "[a-z][a-z -]*"\*?(\|"[a-z][a-z -]*"\*?)*\)' "$SELF" 2>/dev/null | sed 's/).*//' | tr '|' '\n' | sed -n 's/^ *"\([a-z][a-z-]*\)[ "].*/\1/p'; printf '%s\n' "${PROVIDERS[@]}" completion --help --version; if declare -F more_rows >/dev/null; then more_rows | cut -f1; fi; } | sort -u | paste -sd' ' -)"
    # The case labels cannot be read when this script is not a readable file (a pipe, a different layout): then the
    # built-in list is what is completed, so a completion is never empty.
    [ "$(printf '%s\n' $cmds | wc -l | tr -d ' ')" -ge 30 ] || cmds="$cmds $(printf '%s ' list deploy deploy-changed rollback status cancel logs watch verify risk history diff notes open details doctor config guard freeze digest journal idle certs creds secrets plan rules team scan check autofix autodeploy autoship schedule readonly price budget hooks hook ignore metrics explain simulate triggers where window providers ai github gitlab completion | tr ' ' '\n' | sort -u | paste -sd' ' -)"
    # The words that follow a command (second place), one line per command: "<command>:<words>". The one place for
    # them: zsh, bash and fish read this table (a word listed three times drifts apart).
    subs_table="autodeploy:allow allowed revoke
control:list count show send abort unsend log history clean watch alert limit
window:next test
video:list show open check
settings:export import list
logins:list check open mark watch schedule request page click type test
guard:status schedule
schedule:daily every off status skip skip-next skip-clear
prs:run schedule set allow deny unlist claude check cloud
repos:status sync last unpushed schedule stranded rescue clean
sessions:add remove repos set
desktop-sessions:list close archive nudge warn wake config --json --idle-hours
morning:schedule
env-diff:warn
evening:schedule last
codex:last schedule
autoship:on off status run
project-budget:set off status
completion:zsh bash fish install
hooks:install uninstall status
team:add remove list refresh journal init ask whoami ack validate doctor invite
policy:explain decide codes export diff exceptions template
changes:--days --json
hygiene:--online --min-score --json
scan:start status list log
check:start show
autofix:set-token routine list forget-token prompt status sync schedule engine stats
rules:check
price:set unset
nightly:on off review status
budget:set off
journal:verify export report prune backup restore head
audit:verify import imports list summary gaps approvals retention export --from --to --names --json --csv --ecs --days --since --until --by --project --action --source --month --exit-zero
idle:--days --json
local-sessions:stop set config --json --yes
creds:--max-age --json
certs:--days --json
domains:--warn --json
forecast:--warn --json
prepare:on off status show run --weekdays --when-green --no-freeze --yes --only --exclude --platform --max --json
group:list add remove run --yes --preview --json
env-diff:--json --cached
perf:status gate wait history export usage commands causes at builds gate-stats balance calibrate metrics advice selftest warn bench battery stacks cloud brake clean reap shed finished maint mcp consumers docker stop wake resume install uninstall hook
secrets:--stdin --json
plan:--only-green-risk --when-green --skip-failed --since --only --exclude --platform --max --json
list:--platform --auto --manual --repo --format --fields --json
ignore:--list --undo --json
readonly:on off
config:--refresh export import
doctor:--text --fix --json
compact:status set off apply --json
freeze:status add import remove clear ics --json
lock:list --json
digest:--days --since --until --json --no-savings --format
morning:--hours --json --no-notify --no-file --offline
evening:--hours --json --no-notify --no-file --offline
codex:--only --full --dry-run --json --no-notify
autoship:--dry-run --yes --json
preview:--json
timeline:--days --since --until --project --limit --platform --tz --json
recovery:--days --project --json
health:--days --project --no-ci --json
weeks:--days --project --by-project --json
export:--format --what --days --since --until --project --check --out
streak:--days --project --json
outages:--days --project --limit --open --csv --json
quiet-days:--days --project --json
slowbuilds:--days --recent --threshold --project --json
settings:--out --yes
when:--days --by --json
savings:--format --json
ai:explain notes ship ask slow risk set-key forget-key verify model cap status
gitlab:set-token forget-token
env:pull push
github:host
providers:enable disable
completion:zsh bash fish
self-update:--check --install --json
exit-codes:"
    # The flags of a command or provider verb (third place on): "<verb>:<flags>". Offered after a word that starts with -.
    flags_table="deploy:--preview --sha --ref --wait --timeout --dry-run --force --on-success --on-failure --json
deploy-changed:--yes --dry-run --when-green --wait --strict --by-rules --skip-failed --between --only --exclude --platform --max --max-concurrent --wait-for-window --force --json
watch:--preview --timeout --interval --quiet --json --and --notify --then
verify:--path --expect --follow --tries --every --need --max-time --match --header --cert-days --warmup --retry-connrefused --watch-timeout --rollback-after --no-rollback --url --notify --json
audit:--from --to --project --days --since --until --by --action --source --json --csv --ecs --names --month --exit-zero --prune --yes
logs:--id --runtime --follow --grep --errors --component --json
env:--target --out --force --yes --json
prune:--older-than --keep --max --yes --json
rollback:--yes --dry-run --to --json
promote:--yes --dry-run
unpause:--yes
cancel:--yes --json
status:--json --no-github --watch --interval
history:--failed --json
open:--dashboard --repo --print
risk:--json
autodeploy-off:--yes --dry-run
autodeploy-on:--yes --dry-run
ai:--question --lang --json
autofix:--dry-run --only --again --preview --json --days
ci:--wait --exit-code --json
changed:--watch --every --why --platform --min-age --since --sort --fields --json
notes:--format --since --json
diff:--files --stat --only --json
costs:--json
scan:--findings --json
check:--findings --json
desktop-sessions:--json --idle-hours --yes --finished --status --prompt
failing:--unacked --json
flaky:--days --within --min --json
pairs:--days --within --json
schedule:--name --weekdays --when-green --skip-failed --only-green-risk
sessions:--hours --repo --summary --json
clean:--root --days --worktrees --docker --min-free --yes --json
zones:--zones --days --at --date --json
agenda:--zones --json
control:--waiting-min --json
digest:--by-owner --min-group --days --json
video:--dir --json --exit-zero
disk:--dry-run --top --include-yellow --min-free --refresh --yes --json
perf:--since --days --today --csv --summary --day --out --lang --stop-finished --pause-checks --clean --docker --shed --yes --json"
    # Flags that take a value, with what to offer after them (the provider names for --platform). A word after such a
    # flag is its value, not a project: "--platform <TAB>" offers platforms, "--sort <TAB>" age, commits, name.
    pnames="${PROVIDERS[*]}"
    vals_table="--platform:$pnames
--sort:age commits name
--format:markdown text json csv sql md tsv table slack html plain tmux zsh starship atom
--lang:en de
--path:/ /health /healthz /api/health
--expect:200 2xx 301 404"
    # The list of functions is asked for once: thousands of lines, and asking per provider took three of four seconds.
    local fns; fns="$(declare -F | grep _cli_ || true)"
    verbs_of() {
      local v="list deploy rollback status cancel autodeploy-off json" x
      for x in ${fns//declare -f /}; do case "$x" in "${1}_cli_"*) x="${x#"${1}_cli_"}"; x="${x//_/-}"; [[ " $v " == *" $x "* ]] || v="$v $x" ;; esac; done
      case "$("${1}_meta")" in *'"keychain":"'*) v="$v set-key" ;; esac
      echo "$v"
    }
    # Where the command word is: after the global options (--json, --quiet, --debug, --no-color, --color=…), so
    # `deploys --json list <TAB>` completes like `deploys list <TAB>`. cmd is the command, pos 2 its first argument.
    zpre='local sub=2 cmd pos; while [[ $words[sub] == --* && sub -lt CURRENT ]]; do (( sub++ )); done; cmd=$words[sub]; pos=$(( CURRENT - sub + 2 ))'
    bpre='local sub=1 cmd pos; while [[ ${COMP_WORDS[sub]} == --* && $sub -lt $COMP_CWORD ]]; do sub=$((sub + 1)); done; cmd=${COMP_WORDS[sub]}; pos=$((COMP_CWORD - sub + 1))'
    zv=""; bv=""
    for p in "${PROVIDERS[@]}"; do
      zv="$zv  elif [[ \$cmd == $p && \$pos == 3 ]]; then compadd $(verbs_of "$p")"$'\n'
      bv="$bv  elif [ \$pos -eq 2 ] && [ \"\$cmd\" = $p ]; then COMPREPLY=(\$(compgen -W \"$(verbs_of "$p")\" -- \"\$cur\"))"$'\n'
    done
    while IFS=: read -r _c _w; do
      [ -n "$_w" ] || continue
      zv="$zv  elif [[ \$cmd == $_c && \$pos == 3 ]]; then compadd -- $_w"$'\n'
      bv="$bv  elif [ \$pos -eq 2 ] && [ \"\$cmd\" = $_c ]; then COMPREPLY=(\$(compgen -W \"$_w\" -- \"\$cur\"))"$'\n'
    done <<< "$subs_table"
    # Flags: for a word that starts with "-", whatever command it follows (a provider verb takes the flags of the verb).
    zfl=""; bfl=""
    # --no-cache is a flag of `deploys <provider> deploy` only; `deploys deploy` rejects it (Unknown option).
    zfl="    [[ \$cmd != deploy && \$words[sub+1] == deploy ]] && [[ \$PREFIX == --n* ]] && compadd -- --no-cache"$'\n'
    bfl="    [ \"\$cmd\" != deploy ] && [ \"\${COMP_WORDS[sub+1]}\" = deploy ] && case \"\$cur\" in --n*) COMPREPLY=(--no-cache); return ;; esac"$'\n'
    while IFS=: read -r _c _w; do
      [ -n "$_w" ] || continue
      zfl="$zfl    [[ \$cmd == $_c || \$words[sub+1] == $_c || \$words[sub+2] == $_c ]] && { compadd -- $_w; return; }"$'\n'
      bfl="$bfl    [ \"\$cmd\" = $_c ] || [ \"\${COMP_WORDS[sub+1]}\" = $_c ] || [ \"\${COMP_WORDS[sub+2]}\" = $_c ] && { COMPREPLY=(\$(compgen -W \"$_w\" -- \"\$cur\")); return; }"$'\n'
    done <<< "$flags_table"
    zvl=""; bvl=""
    while IFS=: read -r _f _w; do
      [ -n "$_w" ] || continue
      zvl="$zvl  if [[ \$words[CURRENT-1] == $_f ]]; then compadd -- $_w; return; fi"$'\n'
      bvl="$bvl  if [ \"\${COMP_WORDS[COMP_CWORD-1]}\" = $_f ]; then COMPREPLY=(\$(compgen -W \"$_w\" -- \"\$cur\")); return; fi"$'\n'
    done <<< "$vals_table"
    # The names file, written so a folder with a space or a quote in its name still works (printf %q).
    nq="$(printf '%q' "$CONFIG_DIR/names")"; wq="$(printf '%q' "$CONFIG_DIR/waiting")"
    # zsh and fish show a line about each command; bash has no place for one.
    local described="" zdesc="" fdesc="" fbare="" _n _d
    case "${2:-zsh}" in zsh|fish)
      local _all; read -r -a _all <<< "$cmds"   # one word per command
      described="$(completion_described "${_all[@]}")"
      while IFS=$'\t' read -r _n _d; do
        if [ -n "$_d" ]; then zdesc="$zdesc '$_n:$_d'"; fdesc="$fdesc"$'\n'"complete -c deploys -n __fish_use_subcommand -a '$_n' -d '$_d'"
        else zdesc="$zdesc '$_n'"; fbare="$fbare $_n"; fi
      done <<< "$described" ;;
    esac
    case "${2:-zsh}" in
      zsh) cat <<ZSH
_deploys() {
  local -a names; names=(\${(f)"\$(cat $nq 2>/dev/null)"})
  $zpre
$zvl  if [[ \$PREFIX == -* ]]; then
$zfl    compadd -- --json --jq --fields --output-file --plain --quiet --debug --no-color --force; return
  fi
  if [[ \$cmd == deploy && \$pos == 3 && -s $wq ]]; then
    # What waits comes first, with its commit count.
    local -a w wd; local l
    for l in \${(f)"\$(cat $wq 2>/dev/null)"}; do w+=("\${l%%\$'\\t'*}"); wd+=("\${l%%\$'\\t'*} (\${l##*\$'\\t'} commits waiting)"); done
    compadd -V waiting -ld wd -a w; compadd -a names
  elif (( pos == 2 )); then local -a dcmds; dcmds=($zdesc); _describe -t commands 'deploys command' dcmds
${zv}  elif [[ \$cmd == completion ]]; then compadd zsh bash fish install
  else
    # "vercel:web" (a name two hosts share): after the colon the names go on.
    [[ \$PREFIX == *:* ]] && compset -P '*:'
    compadd -a names
  fi
}
# compdef exists only after compinit; load it if ~/.zshrc has not.
(( \$+functions[compdef] )) || { autoload -Uz compinit && compinit; }
compdef _deploys deploys
ZSH
      ;;
      bash) cat <<BASH
_deploys() {
  local cur=\${COMP_WORDS[COMP_CWORD]}
  [ "\$cur" = : ] && cur=""   # bash splits "platform:name" at the colon: right after it, every name fits
  $bpre
$bvl  if [[ \$cur == -* ]]; then
$bfl    COMPREPLY=(\$(compgen -W "--json --jq --fields --output-file --plain --quiet --debug --no-color --force" -- "\$cur")); return
  fi
  if [ \$COMP_CWORD -eq \$sub ]; then COMPREPLY=(\$(compgen -W "$cmds" -- "\$cur"))
${bv}  else
    # Matched by hand, not with compgen -W: that expands each word, and a name is data.
    local n; COMPREPLY=()
    while IFS= read -r n; do [[ \$n == "\$cur"* ]] && COMPREPLY+=("\$n"); done 2>/dev/null < $nq
  fi
}
complete -F _deploys deploys
BASH
      ;;
      fish)
        # deploys completion fish | source  (or save it as ~/.config/fish/completions/deploys.fish).
        # Names are read line by line by fish itself: nothing in them is run.
        echo "complete -c deploys -f"
        echo "complete -c deploys -n __fish_use_subcommand -a '${fbare# }'${fdesc}"
        for p in "${PROVIDERS[@]}"; do echo "complete -c deploys -n '__fish_seen_subcommand_from $p' -a '$(verbs_of "$p")'"; done
        while IFS=: read -r _c _w; do
          [ -n "$_w" ] && echo "complete -c deploys -n '__fish_seen_subcommand_from $_c' -a '$_w'"
        done <<< "$subs_table"
          _nl=$'\n'
          _rflags=" --days --limit --sort --format --platform --lang --timeout --interval --min-age --path --expect --sha --ref --to --id --out --root --top --max --since --between --only --exclude --name --when --tries --every --need --max-time --match --header --url --zones --at --date --hours --repo --status --grep --runtime --tz --threshold --question --within --min --weekdays --min-free --idle-hours "
        while IFS=: read -r _c _w; do
          [ -n "$_w" ] && for _f in $_w; do
            # A flag that takes a value is -r (the value is required): fish then offers the value, not the next word.
            _r=""; case "$_rflags" in *" $_f "*) _r=" -r" ;; esac
            _v=""; case "$_nl$vals_table" in *"$_nl$_f:"*) _line="$_nl$vals_table"; _line="${_line#*"$_nl$_f:"}"; _v=" -a '${_line%%"$_nl"*}'" ;; esac
            echo "complete -c deploys -n '__fish_seen_subcommand_from $_c' -l ${_f#--}$_r$_v"
          done
        done <<< "$flags_table"
        echo "complete -c deploys -n '__fish_seen_subcommand_from ${PROVIDERS[*]}; and __fish_seen_subcommand_from deploy' -l no-cache"
        printf "complete -c deploys -n '__fish_seen_subcommand_from deploy' -k -a '(cat %s 2>/dev/null)'\n" "$wq"
        printf "complete -c deploys -n 'not __fish_use_subcommand' -a '(cat %s 2>/dev/null)'\n" "$nq" ;;
      *) die_usage "zsh, bash or fish" ;;
    esac
}
