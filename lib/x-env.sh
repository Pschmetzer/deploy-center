# shellcheck shell=bash
# lib/x-env.sh — `deploys env`: the environment variables of a project at its host, and a .env file (pull and push: lib/envfile.sh).
#
#   deploys env <p> list [--json]                  the names and where each applies, never a value
#   deploys env <p> diff [<file>]                  without a file: production against preview (env-diff); with an
#                                                  .env file: the names the host lacks, and those only the host has
#   deploys env <p> set <NAME> [--target <t>]...   [--yes]   the value from stdin (or asked for, not shown)
#   deploys env <p> rm  <NAME> [--target <t>]...   [--yes]
#   deploys env pull <p> [--target preview] [--out <file>]   a .env file (0600) from the host
#   deploys env push <p> <file> --target production|preview [--yes]
#
# Hosts: Vercel, Render, Netlify, Coolify; DigitalOcean lists and compares only (changing a variable there through the
# API starts a deployment). set and rm ask first (without a terminal they need --yes) and start no deploy: the change
# counts from the next one. A value is never printed, journaled, cached or put on a command line.
# Sourced by deploys; uses die, die_usage, require_write, confirm_live, resolve, safe_name, journal_cli, the providers' *_call.
# x-command: env | list, compare, set and remove a project's environment variables (never shows a value); pull and push a .env file (0600) | deploys env <project> list [--json] | diff [<file>] | set <NAME> [--target <t>] [--yes] | rm <NAME> [--target <t>] [--yes] | pull <project> [--target preview] [--out <file>] | push <project> <file> --target production|preview [--yes]

ENVC_USAGE="Usage: deploys env <project> list [--json] | diff [<file>] | set <NAME> [--target production|preview|development]... [--yes] | rm <NAME> [--target <t>]... [--yes] | pull <project> [--target preview] [--out <file>] | push <project> <file> --target production|preview [--yes]"

# shellcheck source=lib/envfile.sh
. "${BASH_SOURCE[0]%/*}/envfile.sh"

# envc_netlify_base <site id>: the account the site's variables live under.
envc_netlify_base() {
  local a; a="$(netlify_call GET "/sites/$1" | jq -r '.account_id // .account_slug // empty')" || return 1
  case "$a" in ''|*[!A-Za-z0-9._-]*) die "Netlify: the account of this site could not be read" ;; esac
  echo "/accounts/$a/env"
}

# envc_read <platform> <id>: [{key, targets, ref, branch}] sorted by name. ref is the host's id of the entry (not secret).
# Only these fields are taken, inside the same pipe as the request: a value never leaves it.
envc_read() {
  case "$1" in
    vercel) vercel_project_ok "$2"; vercel_call "/v10/projects/$2/env" | jq -ce '(.envs | if type == "array" then . else error("no envs") end)
        | [.[] | {key, targets:((.target // []) | if type == "array" then . else [.] end), ref:.id, branch:(.gitBranch // null)}] | sort_by(.key)' ;;
    render) render_env_names "$2" | jq -c '[.[] | {key, targets, ref:null, branch:null}] | sort_by(.key)' ;;
    netlify) local base; base="$(envc_netlify_base "$2")" || return 1
      netlify_call GET "$base?site_id=$2" | jq -ce 'if type == "array" then . else error("no list") end
        | [.[] | .key as $k | (.values // [])[] | {key:$k, targets:[(.context // "all") | if . == "deploy-preview" then "preview" elif . == "dev" then "development" else . end], ref:.id, branch:(.context_parameter // null)}] | sort_by(.key)' ;;
    coolify) coolify_call GET "/applications/$2/envs" | jq -ce 'if type == "array" then . else error("no list") end
        | [.[] | {key, targets:[if .is_preview then "preview" else "production" end], ref:.uuid, branch:null}] | sort_by(.key)' ;;
    digitalocean) digitalocean_call GET "/v2/apps/$2" | jq -ce '.app.spec | if type == "object" then . else error("no spec") end
        | [ (.envs // [] | .[] | {key, component:null}),
            ((.services, .static_sites, .workers, .jobs, .functions) // [] | .[] | .name as $c | (.envs // [])[] | {key, component:$c}) ]
        | [.[] | {key, targets:["production"], ref:null, branch:.component}] | sort_by(.key, .branch // "")' ;;
    *) die "$(meta_str "$1" label) has no environment variables deploys can read (Vercel, Render, Netlify, Coolify, DigitalOcean)" ;;
  esac
}

# envc_body <jq filter> [jq args...]: the value on stdin becomes "." of the filter; it is never an argument.
envc_body() { local f="$1"; shift; jq -Rsc "$@" "$f"; }

# envc_vercel <method> <path> <body>: through a 0600 file, like every body.
envc_vercel() {
  local f rc=0; f="$(umask 077; mktemp)"; trap_fn exit_rm "$f"; printf '%s' "$3" > "$f"
  vercel_call "$2" --method "$1" --input "$f" >/dev/null || rc=$?
  rm -f "$f"; return "$rc"
}

# envc_set <platform> <id> <name> <entries of that name> <targets JSON>: the value on stdin.
envc_set() {
  local plat="$1" id="$2" name="$3" have="$4" t="$5" v body hit n base x
  v="$(cat; printf x)"; v="${v%x}"
  case "$plat" in
    vercel)
      # The entries that already hold one of the asked targets. One entry only for them is changed; an entry that
      # also serves another target is not: its value there would change too.
      hit="$(jq -c --argjson t "$t" '[.[] | select(.branch == null and ((.targets - (.targets - $t)) | length) > 0)]' <<<"$have")"
      n="$(jq length <<<"$hit")"
      if [ "$n" = 0 ]; then
        body="$(printf '%s' "$v" | envc_body '{key:$k, value:., type:"encrypted", target:$t}' --arg k "$name" --argjson t "$t")"
        envc_vercel POST "/v10/projects/$id/env" "$body"
      elif [ "$n" = 1 ] && jq -e --argjson t "$t" '(.[0].targets - $t) | length == 0' <<<"$hit" >/dev/null; then
        body="$(printf '%s' "$v" | envc_body '{value:., target:$t}' --argjson t "$t")"
        x="$(jq -r '.[0].ref' <<<"$hit")"; case "$x" in ''|*[!A-Za-z0-9_-]*) die "Vercel: unexpected id of $name" ;; esac
        envc_vercel PATCH "/v9/projects/$id/env/$x" "$body"
      else die "$name is set for $(jq -r '[.[].targets[]] | unique | join(", ")' <<<"$hit"): name those targets with --target (one value for all), or split the variable in the Vercel dashboard. Nothing was changed."
      fi ;;
    render)
      body="$(printf '%s' "$v" | envc_body '{value:.}')"
      render_call PUT "/services/$id/env-vars/$name" "$body" >/dev/null ;;
    netlify)
      base="$(envc_netlify_base "$id")" || return 1
      if [ "$(jq length <<<"$have")" = 0 ]; then
        body="$(printf '%s' "$v" | envc_body '. as $v | [{key:$k, values:($t | map({context:(if . == "preview" then "deploy-preview" elif . == "development" then "dev" else . end), value:$v}))}]' --arg k "$name" --argjson t "$t")"
        netlify_call POST "$base?site_id=$id" "$body" >/dev/null
      else
        for x in $(jq -r '.[] | if . == "preview" then "deploy-preview" elif . == "development" then "dev" else . end' <<<"$t"); do
          body="$(printf '%s' "$v" | envc_body '{context:$c, value:.}' --arg c "$x")"
          netlify_call PATCH "$base/$name?site_id=$id" "$body" >/dev/null || return 1
        done
      fi ;;
    coolify)
      for x in $(jq -r '.[]' <<<"$t"); do
        body="$(printf '%s' "$v" | envc_body '{key:$k, value:., is_preview:$p}' --arg k "$name" --argjson p "$([ "$x" = preview ] && echo true || echo false)")"
        if jq -e --arg x "$x" 'any(.targets == [$x])' <<<"$have" >/dev/null; then x=PATCH; else x=POST; fi
        coolify_call "$x" "/applications/$id/envs" "$body" >/dev/null || return 1
      done ;;
  esac
}

# envc_rm <platform> <id> <name> <entries to remove> <all entries of that name>
envc_rm() {
  local plat="$1" id="$2" name="$3" hit="$4" have="$5" ref base
  case "$plat" in
    render) render_call DELETE "/services/$id/env-vars/$name" >/dev/null; return ;;
    netlify) base="$(envc_netlify_base "$id")" || return 1
      # Every value of the name goes: the variable itself, else one value after the other.
      if [ "$(jq length <<<"$hit")" = "$(jq length <<<"$have")" ]; then netlify_call DELETE "$base/$name?site_id=$id" >/dev/null; return; fi ;;
  esac
  for ref in $(jq -r '.[].ref' <<<"$hit"); do
    case "$ref" in ''|*[!A-Za-z0-9_-]*) die "$(meta_str "$plat" label): unexpected id of $name" ;; esac
    case "$plat" in
      vercel) vercel_call "/v9/projects/$id/env/$ref" --method DELETE >/dev/null || return 1 ;;
      netlify) netlify_call DELETE "$base/$name/value/$ref?site_id=$id" >/dev/null || return 1 ;;
      coolify) coolify_call DELETE "/applications/$id/envs/$ref" >/dev/null || return 1 ;;
    esac
  done
}

# envc_file_names <file>: the variable names of an .env file, one a line. Values are not read into anything.
envc_file_names() { sed -n -E 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)=.*/\2/p' "$1" | sort -u; }

x_env_main() {
  case "${1:-}" in
    pull) shift; env_pull "$@"; return ;;
    push) shift; env_push "$@"; return ;;
  esac
  local p="" verb="" arg="" yes="" t='[]' rows have hit v what
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --target) case "${2:-}" in production|preview|development) t="$(jq -c --arg t "$2" '. + [$t] | unique' <<<"$t")" ;; *) die_usage "--target is production, preview or development" ;; esac; shift ;;
      --yes) yes=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$ENVC_USAGE"; return 0 ;;
      -*) die_usage "Unknown option $1. $ENVC_USAGE" ;;
      *) if [ -z "$p" ]; then p="$1"; elif [ -z "$verb" ]; then verb="$1"; elif [ -z "$arg" ]; then arg="$1"
         else die_usage "Too many words (a value is never given on the command line, it comes from stdin). $ENVC_USAGE"; fi ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$ENVC_USAGE"
  [ -n "$verb" ] || verb=list
  case "$verb" in
    list) [ -z "$arg" ] || die_usage "$ENVC_USAGE" ;;
    diff) [ -z "$arg" ] || [ -r "$arg" ] || die "Cannot read $arg" ;;
    set|rm) [[ "$arg" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die_usage "A variable name is letters, digits and _ (the value comes from stdin). $ENVC_USAGE"
            require_write "env $verb" ;;
    *) die_usage "$ENVC_USAGE" ;;
  esac
  safe_name "$p"
  if [ "$verb" = diff ] && [ -z "$arg" ]; then envdiff_main "$p"; return; fi
  resolve "$p"
  case "$PLAT" in vercel|render|netlify|coolify|digitalocean) ;; *) die "$(meta_str "$PLAT" label): deploys env works with Vercel, Render, Netlify, Coolify and DigitalOcean" ;; esac
  if [ "$PLAT" = digitalocean ] && { [ "$verb" = set ] || [ "$verb" = rm ]; }; then
    die "DigitalOcean starts a deployment when a variable is changed through its API: change it in the dashboard. Nothing was changed."
  fi
  rows="$(envc_read "$PLAT" "$PID")" || die "The environment variables of $PNAME could not be read."
  case "$verb" in
    list)
      if [ "${json:-0}" = 1 ]; then jq -c --arg p "$PNAME" --arg pl "$PLAT" '{project:$p, platform:$pl, variables:map({name:.key, targets, branch})}' <<<"$rows"
      else jq -r 'if length == 0 then "No variables." else .[] | "\(.key)\t\(.targets | join(", "))\(if .branch then " (\(.branch))" else "" end)" end' <<<"$rows"; fi ;;
    diff)
      local names out
      names="$(envc_file_names "$arg")"
      out="$(jq -c --arg n "$names" --arg p "$PNAME" --arg f "$arg" '($n | split("\n") | map(select(. != ""))) as $l | ([.[] | select(.targets | index("production") or index("all")) | .key] | unique) as $h
        | {project:$p, file:$f, missing:($l - $h), onlyHost:($h - $l)}' <<<"$rows")"
      if [ "${json:-0}" = 1 ]; then echo "$out"
      else jq -r '(if .missing == [] then "Every name of \(.file) is set in production." else "In \(.file), missing in production:", (.missing[] | "  - \(.)") end),
          (if .onlyHost == [] then empty else "Only at the host:", (.onlyHost[] | "  - \(.)") end)' <<<"$out"; fi
      [ "$(jq '.missing | length' <<<"$out")" = 0 ] || return 1 ;;
    set|rm)
      [ "$PLAT" != render ] || jq -e '. - ["production"] == []' <<<"$t" >/dev/null || die "Render has one set of variables per service: leave --target out."
      [ "$PLAT" != coolify ] || jq -e 'index("development") | not' <<<"$t" >/dev/null || die "Coolify knows production and preview only."
      have="$(jq -c --arg k "$arg" '[.[] | select(.key == $k)]' <<<"$rows")"
      if [ "$verb" = set ]; then
        [ "$t" != '[]' ] || t='["production"]'
        what="$(jq -r 'join(", ")' <<<"$t")"
        if [ -t 0 ]; then printf 'Value of %s (not shown): ' "$arg" >&2; IFS= read -rs v || v=""; echo >&2
        else v="$(cat)"; fi
        [ -n "$v" ] || die "No value on stdin: printf %s \"\$VALUE\" | deploys env $p set $arg. Nothing was changed."
        confirm_live "Set $arg of $PNAME ($what)?" "$yes" "deploys env $p set $arg" || return 1
        printf '%s' "$v" | envc_set "$PLAT" "$PID" "$arg" "$have" "$t" || die "$arg of $PNAME was not set (or only in part): check with deploys env $p list"
        journal_cli "$PLAT" "$PNAME" other "Variable $arg set ($what) from the terminal"
        echo "$arg is set for $PNAME ($what). It counts from the next deploy; nothing was deployed."
      else
        [ "$have" != '[]' ] || die "$PNAME has no variable $arg."
        if [ "$t" = '[]' ]; then hit="$have"
        else
          hit="$(jq -c --argjson t "$t" '[.[] | select((.targets - (.targets - $t)) | length > 0)]' <<<"$have")"
          [ "$hit" != '[]' ] || die "$arg is not set for $(jq -r 'join(", ")' <<<"$t")."
          jq -e --argjson t "$t" 'all((.targets - $t) == [])' <<<"$hit" >/dev/null || die "One value of $arg serves $(jq -r '[.[].targets[]] | unique | join(", ")' <<<"$hit"): it cannot be removed from one target only. Nothing was changed."
        fi
        what="$(jq -r '[.[].targets[]] | unique | join(", ")' <<<"$hit")"
        confirm_live "Remove $arg of $PNAME ($what)? Its value cannot be read back." "$yes" "deploys env $p rm $arg" || return 1
        envc_rm "$PLAT" "$PID" "$arg" "$hit" "$have" || die "$arg of $PNAME was not removed (or only in part): check with deploys env $p list"
        journal_cli "$PLAT" "$PNAME" other "Variable $arg removed ($what) from the terminal"
        echo "$arg is removed from $PNAME ($what). It counts from the next deploy; nothing was deployed."
      fi ;;
  esac
}
