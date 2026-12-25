# shellcheck shell=bash
# lib/teampin.sh — `deploys team pin`: one repo's deploy-center.json is read from one commit (team-pins, "owner/repo <sha>"),
# so a push to the default branch changes no rule on this Mac until the pin is moved. Sourced by lib/team.sh.

# The commit this Mac pinned <owner/repo> to, or nothing. 1: team-pins cannot be read or this repo's line is damaged, which
# must never count as "not pinned".
team_pin_of() {  # team_pin_of <config dir> <owner/repo>
  [ -e "$1/team-pins" ] || return 0
  [ -f "$1/team-pins" ] && [ -r "$1/team-pins" ] || return 1
  awk -v r="$2" '$1 == r { if (NF == 2 && $2 ~ /^[0-9a-f]+$/ && length($2) == 40) s = $2; else bad = 1 } END { if (bad) exit 1; print s }' "$1/team-pins" 2>/dev/null
}

# team_pin <owner/repo> <commit|""|--remove>: write or drop the pin, and drop the cached copy so the next read asks again.
team_pin() {
  local r="$1" c="${2:-}" sha="" lk="" kept="" grc=0
  if [ "$c" != --remove ]; then
    case "$c" in *[!0-9a-fA-F]*) die "A commit is given as its hash (7 to 40 hex digits), not a branch or tag name." ;; esac
    [ -z "$c" ] || [ "${#c}" -ge 7 ] || die "A commit hash needs at least 7 characters."
    sha="$(gh api "repos/$r/commits/${c:-HEAD}" --jq .sha 2>/dev/null)" || sha=""
    case "$sha" in *[!0-9a-f]*) sha="" ;; esac
    [ "${#sha}" = 40 ] || die "GitHub did not give the commit ${c:-at the head of the default branch} of $r (gh auth login? a typo?): nothing was pinned."
  fi
  config_lock "$CONFIG_DIR/team-pins"; lk=1
  [ ! -f "$CONFIG_DIR/team-pins" ] || kept="$(awk -v r="$r" '$1 != r' "$CONFIG_DIR/team-pins")" || grc=$?
  [ "$grc" = 0 ] || { file_unlock "$CONFIG_DIR/team-pins"; die "Could not read $CONFIG_DIR/team-pins; nothing was changed."; }
  [ -z "$sha" ] || kept="${kept:+$kept
}$r $sha"
  { [ -z "$kept" ] || printf '%s\n' "$kept"; } | atomic_write "$CONFIG_DIR/team-pins" || die "Could not write $CONFIG_DIR/team-pins."
  [ -z "$lk" ] || file_unlock "$CONFIG_DIR/team-pins"
  rm -f "$TEAM_CACHE/$(cache_name "$r").json"*
  team_eff_forget
  if [ -n "$sha" ]; then echo "$r is pinned to ${sha:0:12}: its deploy-center.json is read from that commit. A newer one counts after: deploys team pin $r"
  else echo "$r is not pinned: its deploy-center.json is read from the default branch."; fi
}

# team_pin_cmd <owner/repo> <commit|""|--remove>: the words of `deploys team pin`, checked.
team_pin_cmd() {
  local r="$1" c="$2" use="Usage: deploys team pin <owner/repo> [<commit> | --remove]"
  [ -n "$r" ] || die_usage "$use"
  case "$r" in */*/*|*[!A-Za-z0-9._/-]*) die "Give the repo as owner/name";; */*) ;; *) die "Give the repo as owner/name";; esac
  # As with "team remove": an older commit must not shed the list that makes this Mac an observer.
  # Any team file that makes this Mac read-only (observers, roles) counts, whatever repo is named.
  local o=""; ! declare -F team_observer_from >/dev/null || o="$(team_observer_from)"
  [ -z "$o" ] || die "Observer mode ($o): \"deploys team pin\" could change what makes it so, and is refused."
  case "$c" in -*) [ "$c" = --remove ] || die_usage "Unknown option $c. $use" ;; esac
  team_pin "$r" "$c"
}
