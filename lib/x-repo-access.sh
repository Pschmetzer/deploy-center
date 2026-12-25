# shellcheck shell=bash
# lib/x-repo-access.sh — `deploys repo-access`: who and what else can reach the projects' GitHub repos, as counts: deploy
# keys (how many, older than a year, able to write), webhooks (the host names they send to, and those not on
# "allowedWebhookHosts" of deploy-center.json), and GitHub Apps installed on the organization (how many reach every
# repository). Key titles, hook paths and secrets are never shown. The iPhone app counts the same (ProviderAccess.swift).
#
#   deploys repo-access [--repo owner/name]... [--file deploy-center.json] [--json] [--exit-zero]
#
# Without --repo: the repos of the projects (`deploys list`). Exit 1 when a webhook sends to a host not on the list, a
# deploy key can write or no repo could be read (--exit-zero: 0 all the same). What gh may not read (admin only) is "not known", never zero.
# Reads only. Sourced by deploys; uses all_json, identity_file, die, die_usage, json.
# x-command: repo-access | deploy keys, webhook hosts and installed GitHub Apps of the projects' repos, as counts; hosts not on allowedWebhookHosts | deploys repo-access [--repo owner/name]... [--file f] [--json] [--exit-zero]

# repo_access_from <repo> <keys JSON or null> <hooks JSON or null> <allowed hosts JSON or null> <now>: one row. Pure.
repo_access_from() {
  jq -nc --arg r "$1" --argjson k "$2" --argjson h "$3" --argjson ok "$4" --argjson now "$5" '
    def host: (.config.url // "") | (try (capture("^[a-z]+://(?<h>[^/:?#@]+)").h) catch null) | select(. != null) | ascii_downcase;
    ($h // null | if . == null then null else [.[] | host] | unique end) as $hosts
    | {repo:$r,
       deployKeys:(if $k == null then null else ($k | length) end),
       oldKeys:(if $k == null then null else [$k[] | select((($now - ((.created_at // "") | sub("\\.[0-9]+Z$"; "Z") | try fromdateiso8601 catch $now)) / 86400) >= 365)] | length end),
       writeKeys:(if $k == null then null else [$k[] | select(.read_only != true)] | length end),
       webhookHosts:$hosts,
       foreignHosts:(if $hosts == null or $ok == null then [] else [$hosts[] | . as $x | select([$ok[] | ascii_downcase | . as $a | ($x == $a or ($x | endswith("." + $a)))] | any | not)] end)}'
}

x_repo_access_main() {
  local repos="" file="" exit_zero="" r keys hooks rows="" allowed out now
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --repo) [ -n "${2:-}" ] || die_usage "--repo takes owner/name"; repos="$repos $2"; shift ;;
      --file) file="${2:-}"; shift ;;
      --exit-zero) exit_zero=1 ;;
      *) die_usage "Usage: deploys repo-access [--repo owner/name]... [--file f] [--json] [--exit-zero]" ;;
    esac
    shift
  done
  command -v gh >/dev/null 2>&1 || die "repo-access reads GitHub with the gh CLI: install it and run gh auth login"
  [ -n "$repos" ] || repos="$(x_all_json | jq -r '.[].repo // empty' 2>/dev/null | sort -u | tr '\n' ' ')" || true
  [ -n "${repos// /}" ] || die "No project has a GitHub repo here. Name one: deploys repo-access --repo owner/name"
  allowed="$(identity_file "$file" 2>/dev/null | jq -c '.allowedWebhookHosts // null' 2>/dev/null)" || allowed=null
  [ -n "$allowed" ] || allowed=null
  now="$(date +%s)"
  for r in $repos; do
    case "$r" in */*/*|*[!A-Za-z0-9._/-]*|[!A-Za-z0-9]*) die_usage "\"$r\" is no owner/name" ;; */*) ;; *) die_usage "\"$r\" is no owner/name" ;; esac
    keys="$(gh api "repos/$r/keys?per_page=100" 2>/dev/null | jq -c 'if type == "array" then . else null end' 2>/dev/null)" || keys=null
    hooks="$(gh api "repos/$r/hooks?per_page=100" 2>/dev/null | jq -c 'if type == "array" then . else null end' 2>/dev/null)" || hooks=null
    rows="$rows$(repo_access_from "$r" "${keys:-null}" "${hooks:-null}" "$allowed" "$now")"$'\n'
  done
  out="$(printf '%s' "$rows" | jq -cs '.')"
  local apps="" o
  for o in $(jq -r '.[].repo | split("/")[0]' <<<"$out" | sort -u); do
    apps="$apps$(gh api "orgs/$o/installations?per_page=100" 2>/dev/null | jq -c --arg o "$o" '{org:$o, apps:(.installations | length), everyRepo:([.installations[] | select(.repository_selection == "all")] | length)}' 2>/dev/null || jq -nc --arg o "$o" '{org:$o, apps:null, everyRepo:null}')"$'\n'
  done
  out="$(jq -c --argjson a "$(printf '%s' "$apps" | jq -cs '.')" '{repos:., apps:$a}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '
      def known: if . == null then "not known" else tostring end;
      (.repos[] | "\(.repo): \(.deployKeys | known) deploy key(s) (\(.oldKeys | known) older than a year, \(.writeKeys | known) can write); webhooks to \(if .webhookHosts == null then "not known (admin only)" elif (.webhookHosts | length) == 0 then "nobody" else (.webhookHosts | join(", ")) end)\(if (.foreignHosts | length) > 0 then "  NOT ALLOWED: \(.foreignHosts | join(", "))" else "" end)"),
      (.apps[] | "\(.org): \(.apps | known) GitHub App(s) installed, \(.everyRepo | known) with every repository")' <<<"$out"
    echo "Counts and host names only. Reads only: nothing was changed."
  fi
  [ -z "$exit_zero" ] || return 0
  # Neither the keys nor the webhooks of any repo could be read: nothing was checked, so it did not pass.
  if jq -e 'all(.repos[]; .deployKeys == null and .webhookHosts == null)' <<<"$out" >/dev/null; then
    echo "repo-access: no repository could be read" >&2; return 1
  fi
  [ "$(jq '[.repos[] | (.foreignHosts | length) + (.writeKeys // 0)] | add // 0' <<<"$out")" -eq 0 ]
}
