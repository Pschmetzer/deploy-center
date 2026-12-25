# shellcheck shell=bash
# lib/x-build-steps.sh — `deploys build-steps`: how long the steps of a build took (clone, install, build, upload, cache), from the
# times in its log, and which one is the longest.
#
#   deploys build-steps <vercel project> [--id <deployment>] [--json]     the newest production build, or that one
#   deploys build-steps --file <log>|- [--json]                           a saved log whose lines start with an ISO time (Render, CI)
#
# A step starts at a line known from Vercel's, Render's and the package managers' logs and lasts until the next one; what comes
# before the first is "prepare". Reads only. Sourced by deploys; uses vercel_call, vuri (lib/vercellive.sh), lock_name, die,
# die_usage, json.
# x-command: build-steps | how long clone, install, build and upload of a build took, from its log, longest marked | deploys build-steps <vercel project> [--id <deployment>] | --file <log>|- [--json]

# build_steps_from: stdin is [{t: seconds, s: text}]; {total, steps:[{step, seconds, percent, line}], longest} in order. Pure.
build_steps_from() {
  jq -c 'def kind: if test("^(==> )?(Cloning |Cloned |Checking out commit)"; "i") then "clone"
      elif test("(^|\\s)(Restored build cache|Downloading cache|Previous build caches)"; "i") then "clone"
      elif test("Running \"?install\"? command|Installing dependencies|Running \"(npm|yarn|pnpm|bun) (ci|install)|^> ?(npm|yarn|pnpm|bun) (ci|install)|Collecting [a-z].*requirements"; "i") then "install"
      elif test("Running \"(npm|yarn|pnpm|bun|npx|next|vite|turbo)[^\"]*build|Running build command|^> .*(next|vite|astro|nuxt|tsc|turbo).* build|Creating an optimized production build|Detected Next\\.js"; "i") then "build"
      elif test("Build Completed|Deploying outputs|Uploading build|Uploading static|Pushing image"; "i") then "upload"
      elif test("Creating build cache|Created build cache|Uploading build cache|Uploading cache"; "i") then "cache" else null end;
    [.[] | select((.t | type) == "number")] | sort_by(.t) as $l
    | if ($l | length) < 2 then {total:null, steps:[], longest:null}
      else $l[0].t as $a | $l[-1].t as $z
        | (reduce $l[] as $x ([{step:"prepare", t:$a, line:null}]; ($x.s | kind) as $k
            | if $k == null or .[-1].step == $k then . else . + [{step:$k, t:$x.t, line:($x.s | .[0:100])}] end)) as $m
        | [range($m | length) as $i | $m[$i] + {seconds:((($m[$i + 1].t // $z) - $m[$i].t) * 10 | round / 10)}]
        | group_by(.step) | map({step:.[0].step, t:(map(.t) | min), line:.[0].line, seconds:(map(.seconds) | add)}) | sort_by(.t)
        | map(select(.step != "prepare" or .seconds > 0)) | (($z - $a) * 10 | round / 10) as $sum
        | {total:$sum, steps:map({step, seconds, percent:(if $sum > 0 then .seconds * 100 / $sum | round else 0 end), line}), longest:(if length > 0 then max_by(.seconds).step else null end)} end'
}

# build_steps_lines: stdin is a log whose lines start with an ISO time; [{t, s}].
build_steps_lines() {
  jq -Rnc '[inputs | capture("^\\[?(?<d>[0-9]{4}-[0-9]{2}-[0-9]{2})[T ](?<h>[0-9]{2}:[0-9]{2}:[0-9]{2})(?<f>[.,][0-9]+)?(Z|[+-][0-9:]+)?\\]?\\s*(?<s>.*)$")?
    | {t:(("\(.d)T\(.h)Z" | fromdateiso8601) + ("0" + ((.f // ".0") | sub(","; ".")) | tonumber)), s}]'
}

x_build_steps_main() {
  local p="" id="" file="" out usage="Usage: deploys build-steps <vercel project> [--id <deployment>] | --file <log>|- [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --id) id="${2:-}"; [[ "$id" =~ ^[A-Za-z0-9_-]+$ ]] || die_usage "$usage"; shift ;;
      --file) file="${2:-}"; [ -n "$file" ] || die_usage "$usage"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  if [ -n "$file" ]; then
    [ -z "$p$id" ] || die_usage "$usage"
    [ "$file" = - ] || [ -r "$file" ] || die "$file could not be read."
    out="$( { if [ "$file" = - ]; then cat; else cat "$file"; fi; } | build_steps_lines | build_steps_from)" || die "The log could not be read."
  else
    [ -n "$p" ] || die_usage "$usage"
    case "$p" in vercel:*) p="${p#vercel:}" ;; *:*) die "Only Vercel's log has a time on every line here. Save the log and use: deploys build-steps --file <log>" ;; esac
    is_enabled vercel || die "Vercel is off here (deploys providers enable vercel)."
    if [ -z "$id" ]; then
      id="$(vercel_call "/v6/deployments?app=$(vuri "$p")&limit=1&target=production&state=READY" | jq -r '.deployments[0].uid // empty')" || die "Vercel: could not read the deployments of $p"
      [ -n "$id" ] || die "No finished production build of $p"
    fi
    out="$(vercel_call "/v3/deployments/$id/events?builds=1&direction=forward&limit=2000" \
      | jq -c '[.[]? | {t:((.created // .date // empty) / 1000), s:(.payload.text // .text // "")}]' | build_steps_from)" && [ -n "$out" ] || die "Vercel: could not read the log of $id"
  fi
  jq -e '.total != null' <<<"$out" >/dev/null || die "No line with a time in this log."
  if [ "${json:-0}" = 1 ]; then jq --arg p "$p" --arg id "$id" '{project:(if $p == "" then null else $p end), id:(if $id == "" then null else $id end)} + .' <<<"$out"
  else jq -r --arg p "${p:-$file}" '"\($p): \(.total) s", (.longest as $l | .steps[] | "  \(.step)\(" " * (8 - (.step | length)))  \(.seconds) s  \(.percent)%\(if .step == $l then "  <- longest" else "" end)")' <<<"$out"; fi
}
