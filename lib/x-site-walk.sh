# shellcheck shell=bash
# lib/x-site-walk.sh — `deploys site-walk`: opens the pages of the live sites on a desktop and a phone screen, clicks what can be
# clicked and puts what is broken into `deploys live-errors`. The walk itself is lib/site-walk.mjs. See docs/LIVE-ERRORS.md.
#
#   deploys site-walk setup                         the browser driver (playwright-core from npm, into <config>/site-walk); uses your Chrome
#   deploys site-walk run [<project>…] [--pages N]  one walk, all sites or these (N pages each, default 40)
#   deploys site-walk schedule [on [HH:MM]|off]     every day (off by default)
#   deploys site-walk skip|unskip <project>         leave a site out
#
# Nothing on a site is changed: requests that are not GET, HEAD or OPTIONS never leave the browser, and buttons that buy, send,
# delete or log out are not pressed. It signs in nowhere, so pages behind a login are not seen.
# Sourced by deploys; uses LIB_DIR, job_on, job_off, job_lock, le_projects, le_merge, le_news, le_open_ids, LE_JQ (lib/x-live-errors.sh).
# x-command: site-walk | open every page of the live sites, click everything, find what is broken (goes to live-errors) | deploys site-walk setup|run [<project>…] [--pages N]|schedule [on [HH:MM]|off]|skip|unskip <project>

SW_DIR="$CONFIG_DIR/site-walk"
SW_LABEL="app.deploycenter.site-walk"
sw_skip() { jq -c 'if type == "array" then . else [] end' "$SW_DIR/skip.json" 2>/dev/null || echo '[]'; }

# sw_groups: a walk's answer on stdin -> its line for le_merge. "hold": listed, but not for Claude, because it may be meant that way
# or its text is free text of the page.
sw_groups() {
  jq -c --arg k "$1" --arg now "$2" "$LE_JQ"'{key:$k, walked:.pages, groups:([.issues[] | (if .kind == "crash" then (.title | sub(" after a click on \".*$"; "") | engine) else .sure end) as $ok
    | {shape:"site|\(.kind)|\(.title | shape)", title:(.title + (if (.views | length) == 1 then " [\(.views[0])]" else "" end)), source:"site", engine:$ok, hold:($ok | not), where, stack:[], n, first:$now, last:$now, days:{($now[0:10]):.n}}]
    | group_by(.shape) | map(.[0] + {n:(map(.n) | add)}))}'
}

sw_run() {
  local pages=40 want="[]" ps tmp now iso key url i=0 before bad=0 walked=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --pages) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--pages takes a number, 1 or more" ;; esac; pages="$2"; shift ;;
      -*) die_usage "Usage: deploys site-walk run [<project>…] [--pages N]" ;;
      *) want="$(jq -c --arg p "$1" '. + [$p]' <<<"$want")" ;;
    esac
    shift
  done
  [ -d "$SW_DIR/node_modules/playwright-core" ] || die "The browser driver is missing: deploys site-walk setup"
  mkdir -p "$CONFIG_DIR/locks" "$SW_DIR/seen"
  job_lock "$CONFIG_DIR/locks/site-walk" || { echo "site-walk: a walk is in progress already."; return 0; }
  tmp="$(mktemp -d)"; trap_add 'rm -rf "'"$tmp"'"; job_unlock "$CONFIG_DIR/locks/site-walk"'
  ps="$(le_projects)" || die "site-walk: could not read the project list"
  ps="$(jq -c --argjson w "$want" --argjson s "$(sw_skip)" 'map(select(.url != "" and .type != "cron_job" and (if $w == [] then (.name as $n | $s | index($n) | not) else (.name as $n | $w | index($n)) end)))' <<<"$ps")"
  [ "$ps" != "[]" ] || die "site-walk: no such site (deploys list)"
  now="$(date +%s)"; iso="$(date -u +%Y-%m-%dT%H:%M:%S)"
  # Two sites at a time: each has two pages open in its own Chrome.
  while IFS=$'\t' read -r key url; do
    i=$((i + 1)); [ -e "$SW_DIR/seen/$(sc_slug "$key").json" ] || echo '{}' > "$SW_DIR/seen/$(sc_slug "$key").json"
    node "$LIB_DIR/site-walk.mjs" "$SW_DIR" "$url" "$pages" "$SW_DIR/seen/$(sc_slug "$key").json" > "$tmp/$i.json" 2> "$tmp/$i.err" </dev/null &
    [ $((i % 2)) != 0 ] || wait
  done < <(jq -r '.[] | [.key, .url] | @tsv' <<<"$ps")
  wait
  before="$(le_open_ids)"; i=0; : > "$tmp/all"
  while IFS= read -r key; do
    i=$((i + 1))
    if ! jq -e 'type == "object"' "$tmp/$i.json" >/dev/null 2>&1; then bad=$((bad + 1)); echo "site-walk: $key: $(tail -n 1 "$tmp/$i.err" | cut -c1-200)" >&2; continue; fi
    echo "site-walk: $key: $(jq -r '"\(.pages | length) of \(.known // 0) pages, \(.clicks) clicks, \(.issues | length) finding(s)\(if .note then ", " + .note else "" end)"' "$tmp/$i.json")"
    walked=$((walked + 1)); sw_groups "$key" "$iso" < "$tmp/$i.json" >> "$tmp/all"
    jq -c --argjson t "$now" --slurpfile o "$SW_DIR/seen/$(sc_slug "$key").json" '$o[0] + (.pages | map({(.): $t}) | add // {})' "$tmp/$i.json" | atomic_write "$SW_DIR/seen/$(sc_slug "$key").json"
  done < <(jq -r '.[].key' <<<"$ps")
  le_merge "$tmp/all" "$ps" "$now" || return 1
  trap_pop; rm -rf "$tmp"; job_unlock "$CONFIG_DIR/locks/site-walk"
  echo "site-walk: $walked site(s) walked, $bad failed. $(le_news "$before")"
}

x_site_walk_main() {
  case "${1:-}" in
    setup)
      command -v node >/dev/null 2>&1 && command -v npm >/dev/null 2>&1 || die "Node.js is missing: brew install node"
      [ -d "/Applications/Google Chrome.app" ] || command -v google-chrome >/dev/null 2>&1 || die "Google Chrome is missing; the walk uses it"
      mkdir -p "$SW_DIR"; [ -s "$SW_DIR/package.json" ] || echo '{"private":true}' > "$SW_DIR/package.json"
      npm install --prefix "$SW_DIR" --ignore-scripts --no-audit --no-fund --silent playwright-core@1 >&2 || die "npm could not install playwright-core"
      echo "Ready. Next: deploys site-walk run, or deploys site-walk schedule on" ;;
    run) shift; sw_run "$@" ;;
    schedule)
      case "${2:-}" in
        on) local at="${3:-05:00}"; [[ "$at" =~ ^([01][0-9]|2[0-3]):[0-5][0-9]$ ]] || die_usage "Usage: deploys site-walk schedule on [HH:MM]"
            [ -d "$SW_DIR/node_modules/playwright-core" ] || die "The browser driver is missing: deploys site-walk setup"
            job_on "$SW_LABEL" "@$at" DeployCenter-site-walk site-walk run; echo "Every site is walked every day at $at." ;;
        off) job_off "$SW_LABEL"; echo "The sites are no longer walked by themselves." ;;
        "") le_job "$SW_LABEL" ;;
        *) die_usage "Usage: deploys site-walk schedule [on [HH:MM]|off]" ;;
      esac ;;
    skip|unskip)
      [ -n "${2:-}" ] || die_usage "Usage: deploys site-walk $1 <project>"
      mkdir -p "$SW_DIR"; sw_skip | jq -c --arg p "$2" --arg c "$1" 'if $c == "skip" then (. + [$p] | unique) else . - [$p] end' | atomic_write "$SW_DIR/skip.json"
      echo "Left out: $(sw_skip | jq -r 'if length == 0 then "nothing" else join(", ") end')" ;;
    *) die_usage "Usage: deploys site-walk setup|run [<project>…] [--pages N]|schedule [on [HH:MM]|off]|skip|unskip <project>" ;;
  esac
}
