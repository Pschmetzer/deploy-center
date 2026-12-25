# shellcheck shell=bash
# lib/x-ignore-step.sh — `deploys ignore-step`: a Vercel project's Ignored Build Step, shown and (only with --yes) set.
#
#   deploys ignore-step <project> [--command <cmd> | --remove] [--yes] [--json]
#
# GET /v9/projects/{name}, then PATCH /v9/projects/{id} with {"commandForIgnoringBuildStep": <cmd or null>}
# (https://vercel.com/docs/rest-api/projects/update-an-existing-project). Without --command it proposes the command the
# app shows for a monorepo: skip when nothing in the project's folder changed since the last deployment. Without --yes
# nothing is written. An "ignoreCommand" in vercel.json wins over this setting. Starts no build and no deploy.
# Sourced by deploys; uses die, die_usage, json, safe_arg, require_write, journal_add, vercel_call, vercel_api_write,
# vercel_project_ok, with_team.
# x-command: ignore-step | a Vercel project's Ignored Build Step: what it is and what it would be, set only with --yes | deploys ignore-step <project> [--command <cmd>|--remove] [--yes] [--json]

# The same text as ProjectDetail.ignoredBuildStep in app/DetailViews.swift.
# shellcheck disable=SC2016  # Vercel's shell expands it, not this one
IGNORE_STEP_DEFAULT='git diff --quiet ${VERCEL_GIT_PREVIOUS_SHA:-HEAD^} HEAD -- .'

x_ignore_step_main() {
  local usage="Usage: deploys ignore-step <project> [--command <cmd>|--remove] [--yes] [--json]" p="" cmd="$IGNORE_STEP_DEFAULT" given="" remove="" yes="" raw id cur new body u state
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -h|--help) echo "$usage"; return 0 ;;
      --json) json=1 ;;
      --yes) yes=1 ;;
      --remove) remove=1 ;;
      --command) [ "$#" -gt 1 ] || die_usage "$usage"; shift; cmd="$1"; given=1 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  p="${p#vercel:}"; safe_arg "$p"; vercel_project_ok "$p"
  [ -z "$remove" ] || [ -z "$given" ] || die_usage "--remove takes no --command"
  case "$cmd" in *[[:cntrl:]]*) die_usage "--command is one line without control characters" ;; esac
  [ -n "$cmd" ] && [ "${#cmd}" -le 256 ] || die_usage "--command takes 1 to 256 characters (to take it away: --remove)"
  new="$cmd"; [ -z "$remove" ] || new=""
  raw="$(vercel_call "/v9/projects/$p")" || die "Could not read the Vercel project $p"
  id="$(jq -r '.id // empty | strings' <<<"$raw" 2>/dev/null)"
  case "$id" in ''|*[!A-Za-z0-9_-]*) die "Vercel answered without a project for $p; nothing was changed" ;; esac
  cur="$(jq -r '.commandForIgnoringBuildStep // "" | tostring' <<<"$raw")"
  if [ "$cur" = "$new" ]; then state=same
  elif [ -z "$yes" ]; then state=dry
  else
    require_write "ignore-step $p"
    body="$(mktemp)"; trap_fn exit_rm "$body"
    jq -nc --arg c "$new" '{commandForIgnoringBuildStep: (if $c == "" then null else $c end)}' > "$body"
    u="$(with_team "/v9/projects/$id")" || die "Could not tell the Vercel team; nothing was changed"
    vercel_api_write "$u" --method PATCH --input "$body" >/dev/null || die "Vercel did not confirm the change of $p. Look first: deploys ignore-step $p"
    rm -f "$body"; state=changed
    journal_add vercel "$p" other "Ignored Build Step $(if [ -n "$new" ]; then echo set; else echo removed; fi)"
  fi
  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg p "$p" --arg c "$cur" --arg n "$new" --arg s "$state" \
      'def v: if . == "" then null else . end; {project:$p, current:($c | v), new:($n | v), changed:($s == "changed"), dryRun:($s == "dry")}'
    return 0
  fi
  echo "$p, Ignored Build Step now: ${cur:-none (every push builds)}" | tr '\000-\011\013-\037\177' ' '
  case "$state" in
    same) echo "That is already so; nothing was changed." ;;
    changed) echo "Set to: ${new:-none}" ;;
    dry) echo "Would be: ${new:-none}"
      echo "Nothing was changed. To write it: the same command with --yes." ;;
  esac
  [ -z "$new" ] || [ "$state" = same ] || echo "A build is skipped when the command exits 0. An \"ignoreCommand\" in vercel.json wins over this setting."
}
