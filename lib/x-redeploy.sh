# shellcheck shell=bash
# lib/x-redeploy.sh — `deploys redeploy <project>`: build what is live once more, without a new commit.
#
#   deploys redeploy <p> [--no-cache] [--wait] [--timeout 30m] [--dry-run] [--yes] [--force "reason"]
#
# The live commit is read from the host and started with `deploys deploy --sha`, so the freeze, the team gates and
# the journal apply as for every start. --no-cache (Render, Coolify) builds without the build cache; it goes
# through `deploys <host> deploy`. Hosts that can only build the newest commit are refused. It asks first
# (without a terminal it needs --yes).
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, resolve, safe_name, meta_flag, meta_str, all_json, SELF.
# x-command: redeploy | build the live commit once more (--no-cache: without the build cache); asks first | deploys redeploy <project> [--no-cache] [--wait] [--timeout 30m] [--dry-run] [--yes]

REDEPLOY_USAGE="Usage: deploys redeploy <project> [--no-cache] [--wait [--timeout 30m]] [--dry-run] [--yes] [--force \"reason\"]"

x_redeploy_main() {
  local name="" nocache="" wait_="" wto="" dry="" yes="" label sha out did f=()
  while [ $# -gt 0 ]; do
    case "$1" in
      --no-cache|--clear-cache) nocache=1 ;;
      --wait) wait_=1 ;;
      --timeout) [ -n "${2:-}" ] || die_usage "$REDEPLOY_USAGE"; wto="$2"; shift ;;
      --dry-run|-n) dry=1 ;;
      --yes) yes=1 ;;
      -*) die_usage "Unknown option $1. $REDEPLOY_USAGE" ;;
      *) [ -z "$name" ] || die_usage "$REDEPLOY_USAGE"; name="$1" ;;
    esac
    shift
  done
  [ -n "$name" ] || die_usage "$REDEPLOY_USAGE"
  [ -z "$wto" ] || duration_s "$wto" >/dev/null || die_usage "--timeout takes a time: 90s, 30m or 2h, not \"$wto\". Nothing was started."
  safe_name "$name"
  [ -n "$dry" ] || require_write "redeploy $name"
  resolve "$name"
  label="$(meta_str "$PLAT" label)"
  meta_flag "$PLAT" sha || die "$label can only build the newest commit, so the live one cannot be built again from here. The newest: deploys deploy $name"
  [ -z "$nocache" ] || case "$PLAT" in render|coolify) ;; *) die "$label cannot build without the build cache from here (Render and Coolify can). Nothing was started." ;; esac
  # all_json fails when any host cannot be listed; the rows of the others are still there.
  out="$(all_json)" || true
  sha="$(printf '%s' "$out" | jq -r --arg p "$PLAT" --arg n "$PNAME" --arg i "$PID" \
    '[.[]? | select(.platform == $p and (.name == $n or .id == $i)) | .lastSha // empty] | first // empty' 2>/dev/null)" || sha=""
  [[ "$sha" =~ ^[0-9a-fA-F]{7,40}$ ]] || die "No live commit is known for $name at $label: nothing was started."
  if [ -n "$dry" ]; then
    if [ "${json:-0}" = 1 ]; then
      jq -nc --arg p "$PLAT" --arg n "$PNAME" --arg s "$sha" --argjson c "$([ -n "$nocache" ] && echo true || echo false)" \
        '{platform:$p, name:$n, wouldDeploy:true, sha:$s, noCache:$c}'
    else echo "Would redeploy $label: $PNAME at ${sha:0:7}${nocache:+ without the build cache}. Nothing was started."; fi
    return 0
  fi
  confirm_live "Build $PNAME ($label) at ${sha:0:7} again${nocache:+, without the build cache}?" "$yes" "deploys redeploy $name${nocache:+ --no-cache}" || return 1
  # shellcheck disable=SC2154  # set by the caller (deploys)
  [ "${forced:-0}" != 1 ] || f=(--force "$force_reason")
  [ "${json:-0}" != 1 ] || f+=(--json)
  if [ -z "$nocache" ]; then
    "$SELF" deploy "$PLAT:$PNAME" --sha "$sha" ${wait_:+--wait} ${wto:+--timeout "$wto"} ${f[@]+"${f[@]}"}
    return
  fi
  if [ -z "$wait_" ]; then "$SELF" "$PLAT" deploy "$PNAME" --sha "$sha" --no-cache ${f[@]+"${f[@]}"}; return; fi
  out="$("$SELF" "$PLAT" deploy-json "$PNAME" --sha "$sha" --no-cache ${f[@]+"${f[@]}"})" || return
  printf '%s\n' "$out"
  did="$(printf '%s' "$out" | jq -r '.id // empty' 2>/dev/null)"
  [ -n "$did" ] || die "Started, but $label named no deploy id, so it cannot be followed: deploys watch $name"
  "$SELF" watch "$PLAT:$PNAME" "$did" ${wto:+--timeout "$wto"}
}
