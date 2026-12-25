# shellcheck shell=bash
# lib/x-claude-perms.sh — `deploys claude-perms`: did Claude Code's permissions get looser?
#
#   deploys claude-perms [--accept] [--json]
#
# Reads permissions.allow, .deny and .defaultMode (nothing else: the env block can hold keys) of Claude Code's
# settings.json and settings.local.json: the user's (~/.claude and each saved account) and those of every project Claude
# Code knows (the folders in .claude.json). Reported: a deny rule that was there at an earlier run and is gone, an allow
# rule for everything of a kind (Bash(*), mcp__*, a whole MCP server), and bypassPermissions as the default mode.
# What was seen is remembered in claude-perms.json (mode 0600, rules masked like build logs); --accept takes the
# present state as meant. Claude's files are only read. Exit 1 with a finding, 3 when there is none but a file could not
# be read. Sourced by deploys; uses CONFIG_DIR, af_mask, atomic_write, compact_dirs (lib/autocompact.sh), die,
# die_usage, json.
# x-command: claude-perms | Claude Code permissions that got looser: deny rules gone, blanket allows, bypass as default (reads only; exit 1: found) | deploys claude-perms [--accept] [--json]

cperm_state() { echo "$CONFIG_DIR/claude-perms.json"; }

# cperm_files: "<settings file>\t<folder it belongs to>" of every place Claude Code reads permissions from, there or not.
cperm_files() {
  local d j f dirs
  dirs="$(compact_dirs)" || true   # it ends non-zero with no saved account
  {
    printf '%s\n' "$dirs" | while IFS= read -r d; do
      for f in settings.json settings.local.json; do printf '%s\t%s\n' "$d/$f" "$d"; done
    done
    { echo "$HOME/.claude.json"; sed 's|$|/.claude.json|' <<<"$dirs"; } | while IFS= read -r j; do
      [ ! -f "$j" ] || jq -r '.projects // {} | keys[]' "$j" 2>/dev/null || true
    done | while IFS= read -r d; do
      for f in settings.json settings.local.json; do printf '%s\t%s\n' "$d/.claude/$f" "$d"; done
    done
  } | awk -F'\t' '!seen[$1]++'
}

# An allow rule that lets a whole tool through without asking (also used by `deploys agents setup`).
CPERM_BROAD='^(\*|Bash|Bash\((\*|:\*|\*:\*)\)|mcp__\*|mcp__(?:(?!__).)+(__\*)?)$'

# cperm_read <settings file>: {deny:[rule], broad:[rule or "bypassPermissions"]}; fails when it is no settings file.
cperm_read() {
  local raw deny
  raw="$(jq -c --arg broad "$CPERM_BROAD" 'def rules: if type == "array" then [.[] | strings | gsub("[\r\n]+"; " ")] else [] end;
      .permissions as $p | {deny:(($p.deny // []) | rules),
        broad:([ (($p.allow // []) | rules)[] | select(test($broad)) ]
               + (if $p.defaultMode == "bypassPermissions" then ["bypassPermissions"] else [] end))}' "$1" 2>/dev/null)" || return 1
  [ -n "$raw" ] || return 1
  # A rule can carry a whole command line, and with it a key.
  deny="$(jq -r '.deny[]' <<<"$raw" | af_mask)" || die "Masking is not available here (perl), so nothing is listed."
  jq -c --arg d "$deny" '.deny = ($d | split("\n") | map(select(. != "")) | unique) | .broad |= unique' <<<"$raw"
}

x_claude_perms_main() {
  local usage="Usage: deploys claude-perms [--accept] [--json]" accept=0 state old first=0 f root now rows="" out
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --accept) accept=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) die_usage "Unknown option $1. $usage" ;;
    esac
    shift
  done
  state="$(cperm_state)"
  if [ -s "$state" ]; then
    old="$(jq -c 'if (.files | type) == "object" then .files else error("no files") end' "$state" 2>/dev/null)" \
      || die "$state cannot be read. Move it away to start anew."
  else old='{}'; first=1; fi
  # Files seen before are looked at again, also when Claude Code no longer lists their project.
  while IFS=$'\t' read -r f root; do
    [ -n "$f" ] && [ -d "$root" ] || continue
    if [ ! -e "$f" ]; then
      jq -e --arg f "$f" 'has($f)' >/dev/null <<<"$old" || continue
      now='{"deny":[],"broad":[]}'
    elif ! now="$(cperm_read "$f")"; then now='{"unread":true}'; fi
    rows+="$(jq -c --arg f "$f" --arg r "$root" '. + {file:$f, root:$r}' <<<"$now")"$'\n'
  done < <({ cperm_files; jq -r 'to_entries[] | "\(.key)\t\(.value.root)"' <<<"$old"; } | awk -F'\t' '!seen[$1]++')
  out="$(printf '%s' "$rows" | jq -sc --slurpfile o <(printf '%s' "$old") --argjson accept "$accept" '
    $o[0] as $old
    | [ .[] | . as $n | ($old[.file] // {deny:[], broad:[]}) as $b
        | if .unread then {file, root, unread:true, keep:$b}
          else {file, root, unread:false,
                removed:(if $accept == 1 then [] else $b.deny - .deny end),
                broad:(if $accept == 1 then [] else .broad - $b.broad end),
                # deny rules stay remembered until they are accepted as gone; a blanket rule that went counts anew
                keep:{deny:(if $accept == 1 then .deny else ($b.deny + .deny | unique) end),
                      broad:(if $accept == 1 then .broad else ($b.broad - ($b.broad - .broad)) end)}} end ]
    | {state:{files:(map({key:.file, value:(.keep + {root:.root})}) | from_entries)},
       report:{files:map(select(.unread | not)) | length,
         findings:[ .[] | select(.unread | not) | .file as $f
           | (.removed[] | {file:$f, kind:"deny-removed", rule:.}),
             (.broad[] | {file:$f, kind:(if . == "bypassPermissions" then "bypass" else "broad-allow" end), rule:.}) ],
         unread:[ .[] | select(.unread) | .file ]}}')" || die "The settings could not be compared."
  { mkdir -p "$CONFIG_DIR" && (umask 077; jq -c .state <<<"$out" | atomic_write "$state") && chmod 600 "$state"; } \
    || die "Could not write $state"
  out="$(jq -c --argjson first "$first" --argjson accept "$accept" '.report + {first:($first == 1), accepted:($accept == 1)}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r --arg h "$HOME" '
      def short: if startswith($h + "/") then "~" + .[($h | length):] else . end;
      (if .accepted then "Accepted: the permissions of \(.files) settings files count as meant."
       elif .findings == [] then "No deny rule gone and no blanket permission in \(.files) settings files."
       else (.findings[] | "\(.file | short): " + (if .kind == "deny-removed" then "deny rule removed: \(.rule)"
             elif .kind == "bypass" then "asks for no permission by default (bypassPermissions)"
             else "allows without asking: \(.rule)" end)),
         "\(.findings | length) finding(s). Fix them in those files; meant that way: deploys claude-perms --accept" end),
      (if .first then "First run: the deny rules are remembered from now on." else empty end),
      (.unread[] | "Could not read \(. | short)")' <<<"$out"
  fi
  [ "$(jq '.findings | length' <<<"$out")" = 0 ] || return 1
  [ "$(jq '.unread | length' <<<"$out")" = 0 ] || return 3
}
