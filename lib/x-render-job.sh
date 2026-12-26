# shellcheck shell=bash
# lib/x-render-job.sh — `deploys render-job`: start a one-off job on a Render service.
#
#   deploys render-job <service> "<command>" [--yes]
#
# POST /v1/services/{id}/jobs {startCommand} (https://api-docs.render.com/reference/post-job): the command runs once in
# the service's image, billed by Render. Asks first. The job's id and status are printed; follow it in Render.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, render_id_of, render_call, journal_cli.
# x-command: render-job | start a one-off job (a command) on a Render service | deploys render-job <service> "<command>" [--yes]

x_render_job_main() {
  [ "${json:-0}" != 1 ] || die_usage "render-job has no --json output: run it without --json."
  local s="" cmd="" yes="" id out
  local usage='Usage: deploys render-job <service> "<command>" [--yes]'
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --yes) yes=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      *) if [ -z "$s" ]; then case "$1" in -*) die_usage "Unknown option $1. $usage" ;; esac; s="$1"
         # An option after the service (--dry-run) is no job command: a billed job would start. A command
         # that starts with "-" goes after --.
         elif [ "$1" = -- ] && [ -z "$cmd" ]; then cmd="${2:-}"; [ -n "$cmd" ] && shift
         elif [ -z "$cmd" ]; then case "$1" in -*) die_usage "Unknown option $1. $usage" ;; esac; cmd="$1"; else die_usage "Give the command as one argument, in quotes. $usage"; fi ;;
    esac
    shift
  done
  [ -n "$s" ] && [ -n "$cmd" ] || die_usage "$usage"
  require_write "render-job"
  id="$(render_id_of "$s")" || exit 1
  case "$id" in *[!A-Za-z0-9_-]*) die "Not a service id: $id" ;; esac
  confirm_live "Run \"$cmd\" once on $s? Render bills the job." "$yes" "deploys render-job $s \"$cmd\"" || return 1
  out="$(render_call POST "/services/$id/jobs" "$(jq -nc --arg c "$cmd" '{startCommand:$c}')")" || return 1
  # The command is not journaled: it can hold a secret.
  journal_cli render "$s" other "One-off job from the terminal"  # not "Started …": that would count as a deploy
  jq -r '"Job \(.id): \(.status // "pending")"' <<<"$out"
}
