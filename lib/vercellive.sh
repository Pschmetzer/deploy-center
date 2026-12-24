# shellcheck shell=bash
# lib/vercellive.sh — the Vercel actions beside the deploy itself: finished builds that are not live (promote), paused
# projects (unpause) and when retention removes a deploy. Called by providers/vercel.sh and lib/verify.sh.
# Sourced by deploys; uses die, vercel_call, vuri, confirm_live, journal_cli, team_on, team_gate, repos_json.

# Deployment Checks can keep a finished build off the domain. vchecks: "failed", "pending" or "" for one deployment
# object; vheld: the same for a production build that does not serve (yet).
VERCEL_CHECKS='def vchecks: (.checks["deployment-alias"].state // "") as $a
  | if $a == "failed" or .checksConclusion == "failed" or .checksConclusion == "canceled" then "failed"
    elif $a == "pending" or ((.checksState == "registered" or .checksState == "running") and .checksConclusion == null) then "pending"
    else "" end;
def vheld: if (.readyState // .status) == "READY" and .target == "production" and (.readySubstate // "STAGED") == "STAGED" then vchecks else "" end;
# "phase<TAB>state" of one deployment: checks still running keep it building, a failed one is named.
def vline($ph): vheld as $h | (if $h == "pending" then "building" else $ph end) + "\t" + (.readyState // .status // "?")
  + (if $h == "pending" then ", waiting for deployment checks" elif $h == "failed" then ", not live: a deployment check failed" else "" end);
# The list row of $n takes the id and the checks vercel_staged_of found ($w: the id the list knew, or "?").
def vstaged($n; $w; $d; $c): map(if .name != $n then . elif $w == "?" and $d == "" then del(.staged) elif $w != "?" and $w != $d then .
  else .staged = $d | if $c == "" then . else .stagedChecks = $c end end);
'

# vercel_staged_of <project>: "id<TAB>checks" of its newest ready production deployment when production does not
# serve it (readySubstate STAGED, /v7/deployments), else nothing. checks as vchecks says.
vercel_staged_of() {
  vercel_call "/v7/deployments?projectId=$(vuri "$1")&target=production&state=READY&limit=1" \
    | jq -r "$VERCEL_CHECKS"'(.deployments // [])[0] // {} | select(.readySubstate == "STAGED" and .uid != null) | "\(.uid)\t\(vchecks)"'
}

# `deploys vercel promote <project> [<deployment>]`: a finished production build goes live without a rebuild
# (POST /v10/projects/{id}/promote/{deploymentId}). After an Instant Rollback this also turns the automatic domain
# assignment back on. Asks first; without a terminal it needs --yes.
vercel_cli_promote() {
  local p="${1:?project}" d="" yes="" dry="" a pid err
  local usage="Usage: deploys vercel promote <project> [<deployment>] [--yes] [--dry-run]"
  shift
  for a in "$@"; do
    case "$a" in --yes) yes=1 ;; --dry-run) dry=1 ;; "") ;; -*) die "Unknown option $a. $usage" ;; *) d="$a" ;; esac
  done
  if [ -z "$d" ]; then
    d="$(vercel_staged_of "$p")" || die "Vercel: could not read the deployments of $p"
    d="${d%%$'\t'*}"
    [ -n "$d" ] || die "No finished production build of $p is waiting to be promoted"
  fi
  case "$d" in *[!A-Za-z0-9_-]*) die "Vercel: \"$d\" is not a deployment id" ;; esac
  pid="$(vercel_call "/v9/projects/$p" | jq -r '.id // empty')" || pid=""
  [ -n "$pid" ] || die "Could not read the Vercel project $p"
  # Only a warning: whether this call skips the checks as "Force Promote" does is not documented.
  local ck
  ck="$(vercel_call "/v7/deployments?projectId=$(vuri "$p")&ids=$d&limit=1" 2>/dev/null \
    | jq -r --arg d "$d" "$VERCEL_CHECKS"'(.deployments // [])[] | select(.uid == $d) | vchecks' 2>/dev/null)" || ck=""
  case "$ck" in
    failed) echo "Warning: a deployment check of $d failed; promoting may put it live anyway." >&2 ;;
    pending) echo "Warning: the deployment checks of $d have not finished; promoting may not wait for them." >&2 ;;
  esac
  if [ -n "$dry" ]; then echo "Would promote $d to production of $p. Nothing was changed."; return 0; fi
  if team_on; then
    local repos sha
    repos="$(repos_json)"
    sha="$(vercel_call "/v13/deployments/$d" | jq -r "$VERCEL_META"'.gitSource.sha // (.meta // {} | vsha) // empty')" || sha=""
    local ok
    ok="$(team_gate vercel "$p" "$(jq -r --arg p "$p" '.[$p] // {} | if .type == "gitlab" or (.org | not) then "" else "\(.org)/\(.repo)" end' <<<"$repos")" \
      "$(jq -r --arg p "$p" '.[$p].ref // "main"' <<<"$repos")" "$sha")" || exit 1
    # Approvals asked for, but the build's commit is unknown: the gate would have checked the branch head instead.
    [ -n "$sha" ] || [ -z "$ok" ] || die "Vercel: could not read the commit of $d, so its approvals cannot be checked; nothing was promoted"
  fi
  confirm_live "Put $d live as $p?" "$yes" "deploys vercel promote $p $d" || return 1
  err="$(vercel_call "/v10/projects/$pid/promote/$d" --method POST 2>&1 >/dev/null)" || die "Vercel: promote of $p failed${err:+ ($err)}"
  journal_cli vercel "$p" live "Promoted $d from the terminal"
  echo "Asked Vercel to put $d live as $p; production moves over in a moment."
}

# `deploys vercel unpause <project>`: a paused project serves again (POST /v1/projects/{id}/unpause). Asks first.
vercel_cli_unpause() {
  local p="${1:?project}" yes="" a info pid err
  shift
  for a in "$@"; do case "$a" in --yes) yes=1 ;; "") ;; *) die "Unknown option $a. Usage: deploys vercel unpause <project> [--yes]" ;; esac; done
  info="$(vercel_call "/v9/projects/$p")" || die "Could not read the Vercel project $p"
  pid="$(jq -r '.id // empty' <<<"$info")"
  [ -n "$pid" ] || die "Could not read the Vercel project $p"
  [ "$(jq -r '.paused // false' <<<"$info")" = true ] || { echo "$p is not paused; nothing to do."; return 0; }
  confirm_live "Resume $p, so its production serves again?" "$yes" "deploys vercel unpause $p" || return 1
  err="$(vercel_call "/v1/projects/$pid/unpause" --method POST 2>&1 >/dev/null)" || die "Vercel: resuming $p failed${err:+ ($err)}"
  journal_cli vercel "$p" live "Resumed the paused project from the terminal"
  echo "Resumed $p."
}

# vercel_expires <project> <deployment>: when the project's retention removes it (Unix seconds; `expiration` of
# /v7/deployments), else nothing.
vercel_expires() {
  vercel_call "/v7/deployments?projectId=$(vuri "$1")&ids=$2&limit=1" \
    | jq -r --arg d "$2" '(.deployments // [])[] | select(.uid == $d and (.expiration | type) == "number") | .expiration / 1000 | floor'
}

