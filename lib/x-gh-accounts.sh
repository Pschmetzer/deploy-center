# shellcheck shell=bash
# lib/x-gh-accounts.sh — `deploys gh-accounts`: repos of different GitHub organizations or users read with different
# `gh` logins (a work account and a private one, an agency with client organizations).
#
#   deploys gh-accounts [list] [--json]
#   deploys gh-accounts set <owner> <gh login>      the repos of <owner> are asked as <login>
#   deploys gh-accounts remove <owner>
#
# The list is github-accounts.json ({"owners":{"<owner in lower case>":"<login>"}}) and holds no key: the token is
# asked from gh each time (`gh auth token --user <login>`, gh 2.40 or newer) and handed to that one call in its
# environment. Every gh call of deploys goes through the gh function, which looks at the repo it names; a call that
# names none (rate_limit, user) goes with gh's active account. Each account has its own hourly budget, so one that is
# used up stops only the comparisons of its own owners (with_heads). Sourced by deploys; uses die, die_usage, json,
# CONFIG_DIR, atomic_write, require_write.
# x-command: gh-accounts | repos of different GitHub organizations asked with different gh logins | deploys gh-accounts [list] [--json] | set <owner> <login> | remove <owner>

gh_accounts_file() { printf '%s' "$CONFIG_DIR/github-accounts.json"; }
gh_accounts_load() { jq -c 'if (.owners | type) == "object" then .owners else {} end' "$(gh_accounts_file)" 2>/dev/null || echo '{}'; }

# gh_account_of <owner>: the gh login set for it, or nothing.
gh_account_of() {
  local f="${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/github-accounts.json" o="${1:-}"
  [ -n "$o" ] && [ -s "$f" ] || return 0
  case "$o" in *[A-Z]*) o="$(printf '%s' "$o" | tr '[:upper:]' '[:lower:]')" ;; esac
  jq -r --arg o "$o" '.owners[$o] // empty | select(test("^[A-Za-z0-9][A-Za-z0-9_-]*$"))' "$f" 2>/dev/null || true
}

# gh_owner_of <gh arguments>: the owner of the repo the call names (repos/<owner>/… or -R/--repo <owner>/…), or nothing.
gh_owner_of() {
  local a prev="" o=""
  for a in "$@"; do
    case "$prev" in -R|--repo) o="${a%%/*}"; case "$a" in */*/*) o="" ;; esac; break ;; esac
    case "$a" in repos/*/*|/repos/*/*) a="${a#/}"; a="${a#repos/}"; o="${a%%/*}"; break ;; esac
    prev="$a"
  done
  printf '%s' "$o"
}

# gh_account_token <gh arguments>: the token the call needs, or nothing when the active account is right. Status 1
# (with the reason on stderr) when a login is set for the owner but gh has no token for it: asking with another
# account instead would answer "not found" for a private repo, or spend the wrong budget.
gh_account_token() {
  local login t
  # A parallel reader is another shell: it has no CONFIG_DIR, only what the environment says.
  [ -s "${CONFIG_DIR:-${DEPLOYS_CONFIG:-$HOME/.config/deploys}}/github-accounts.json" ] || return 0
  login="$(gh_account_of "$(gh_owner_of "$@")")"
  [ -n "$login" ] || return 0
  t="$(command gh auth token --user "$login" 2>/dev/null)" || t=""
  [ -n "$t" ] || { echo "gh has no login for $login. Run: gh auth login (as $login), or: deploys gh-accounts remove <owner>" >&2; return 1; }
  printf '%s' "$t"
}
par_fn gh_account_of gh_owner_of gh_account_token

# gh_budget_of <login>: {remaining, limit, reset} of that account, or null.
gh_budget_of() {
  local t b
  t="$(command gh auth token --user "$1" 2>/dev/null)" || t=""
  [ -n "$t" ] || { echo null; return 0; }
  b="$(GH_TOKEN="$t" cli_limit gh api rate_limit --jq '.resources.core | {remaining, limit, reset}' 2>/dev/null)" || b=""
  printf '%s\n' "${b:-null}"
}

# gh_low_owners <list JSON>: the owners in the list whose own account has under 300 calls left, as a JSON array;
# each such account is said once on stderr.
gh_low_owners() {
  local o login b left seen=" " low=" " out="[]"
  [ -s "${CONFIG_DIR:-}/github-accounts.json" ] || { echo "[]"; return 0; }
  for o in $(printf '%s' "$1" | jq -r '[.[].repo // empty | split("/") | select(length == 2) | .[0]] | unique | .[]'); do
    login="$(gh_account_of "$o")"; [ -n "$login" ] || continue
    case "$seen" in *" $login "*) ;; *)
      seen="$seen$login "; b="$(gh_budget_of "$login")"; left="$(printf '%s' "$b" | jq -r '.remaining // 5000' 2>/dev/null)" || left=5000
      if [ "${left:-5000}" -lt 300 ]; then low="$low$login "; echo "GitHub API limit of $login nearly used up ($left calls left): its commits and pull requests were not compared." >&2; fi ;;
    esac
    case "$low" in *" $login "*) out="$(jq -c --arg o "$o" '. + [$o]' <<<"$out")" ;; esac
  done
  printf '%s\n' "$out"
}

# gh_mark_low <list JSON>: the list, with budgetLow on the projects of those owners.
gh_mark_low() {
  local low; low="$(gh_low_owners "$1")"
  [ "$low" != "[]" ] || { printf '%s\n' "$1"; return 0; }
  printf '%s' "$1" | jq --argjson o "$low" 'map(if (.repo // "" | split("/")[0]) as $w | $o | index($w) != null then . + {budgetLow:true} else . end)'
}

x_gh_accounts_main() {
  local usage="Usage: deploys gh-accounts [list] [--json] | set <owner> <login> | remove <owner>" verb="" a args=() f o l cur
  for a in "$@"; do case "$a" in --json) json=1 ;; -h|--help) echo "$usage"; return 0 ;; *) args+=("$a") ;; esac; done
  set -- ${args[@]+"${args[@]}"}
  verb="${1:-list}"; f="$(gh_accounts_file)"
  case "$verb" in
    list)
      [ "$#" -le 1 ] || die_usage "$usage"
      if [ "${json:-0}" = 1 ]; then gh_accounts_load; return 0; fi
      cur="$(gh_accounts_load)"
      [ "$cur" != "{}" ] || { echo "No owner has its own GitHub account: every repo is asked with gh's active one."; return 0; }
      jq -r 'to_entries | sort_by(.key)[] | "\(.key)  \(.value)"' <<<"$cur" ;;
    set|remove)
      o="${2:-}"; l="${3:-}"
      [[ "$o" =~ ^[A-Za-z0-9][A-Za-z0-9-]*$ ]] || die_usage "$usage"
      o="$(printf '%s' "$o" | tr '[:upper:]' '[:lower:]')"
      if [ "$verb" = set ]; then
        [ "$#" = 3 ] && [[ "$l" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]] || die_usage "$usage"
      else [ "$#" = 2 ] || die_usage "$usage"; fi
      require_write "gh-accounts $verb"
      [ ! -s "$f" ] || jq -e '(.owners // {}) | type == "object"' "$f" >/dev/null 2>&1 || die "$f is damaged: nothing was changed. Fix it first."
      cur="$(gh_accounts_load)"
      if [ "$verb" = set ]; then
        command gh auth token --user "$l" >/dev/null 2>&1 || die "gh has no login for $l. Run gh auth login first (gh 2.40 or newer keeps several)."
        jq -n --argjson c "$cur" --arg o "$o" --arg l "$l" '{owners:($c + {($o):$l})}' | atomic_write "$f" || die "Could not write $f"
        echo "The repos of $o are asked as $l."
      else
        jq -e --arg o "$o" 'has($o)' <<<"$cur" >/dev/null || die "No account is set for $o."
        jq -n --argjson c "$cur" --arg o "$o" '{owners:($c | del(.[$o]))}' | atomic_write "$f" || die "Could not write $f"
        echo "The repos of $o are asked with gh's active account again."
      fi ;;
    *) die_usage "$usage" ;;
  esac
}
