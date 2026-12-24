#!/bin/bash
# deploys-rollback.sh — an Alfred Script Filter: what a rollback would do, from `deploys rollback <p> --dry-run --json`
# (where the CLI knows it) and `deploys history --json`.
# Read-only: it rolls nothing back. A rollback is done in Deploy Center (or the CLI), which asks first.
#
#   integrations/alfred/deploys-rollback.sh [query]
#
# Type part of a name: the matching projects, Tab completes "name ". With the name and a space
# ("web "), the first item is "Live now: <commit> · <state>" (the newest production deploy that went live), the second
# "Would go back to: …" (named by the platform, or the newest earlier production deploy of another commit that went
# live), then the newest deploys. ↵ shows the project in Deploy Center.
#
# Env: DEPLOYS  the CLI (default: the app bundle, then deploys on PATH)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
raw="${1:-}"
query="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | sed 's/^[[:space:]]*//')"

# shellcheck source=find-cli.sh
. "$(dirname "$0")/find-cli.sh"
bin="$(alfred_cli)"
say() { jq -nc --arg t "$1" --arg s "$2" '{items:[{title:$t, subtitle:$s, valid:false}]}'; exit 0; }
command -v jq >/dev/null 2>&1 || { printf '{"items":[{"title":"jq is missing","subtitle":"brew install jq","valid":false}]}\n'; exit 0; }
if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
  say "deploys not found" "Install Deploy Center, or set DEPLOYS in the workflow's environment"
fi

# Only names and platforms are needed: status --no-github asks the hosts alone, not GitHub for every project.
list="$("$bin" status --json --no-github </dev/null 2>/dev/null)"
jq -e 'type == "array"' >/dev/null 2>&1 <<<"$list" || say "Could not read the projects" "Run deploys status in a terminal to see why"

# "web " (a name and a space): the preview of that project. A name on two platforms is shown as platform:name.
name="${query%% }"
if [ "$name" != "$query" ] && [[ "$name" =~ ^[a-z0-9._:-]+$ ]]; then
  ref="$(jq -r --arg n "$name" '
    (map(select((.name | ascii_downcase) == $n or ("\(.platform):\(.name)" | ascii_downcase) == $n))) as $m
    | if ($m | length) == 1 then "\($m[0].platform):\($m[0].name)" else empty end' <<<"$list")"
  [ -n "$ref" ] || say "No single project called $name" "Use platform:name when a name is on two platforms"
  hist="$("$bin" history "$ref" 20 --json </dev/null 2>/dev/null)"
  jq -e 'type == "array"' >/dev/null 2>&1 <<<"$hist" || hist='[]'
  # The platform's own answer (Vercel and Render name the deploy their rollback picks). --dry-run goes only to a
  # CLI whose help names it: before 0.17.0 `deploys rollback` passed every argument on to the real rollback.
  dry='null'; dryerr=""
  if "$bin" help </dev/null 2>/dev/null | grep -Eq '^[[:space:]]*deploys rollback <p>.*--dry-run'; then
    errf="$(mktemp)"
    d="$("$bin" rollback "$ref" --dry-run --json </dev/null 2>"$errf")"; rc=$?
    if [ "$rc" = 0 ]; then
      jq -e 'type == "object" and .started == false and (.known | type == "boolean")' >/dev/null 2>&1 <<<"$d" && dry="$d"
    else
      dryerr="$(sed 's/^Error: *//' "$errf" | awk 'NF' | tail -n 1 | cut -c1-200)"
    fi
    rm -f "$errf"
  fi
  [ "$hist" != '[]' ] || [ "$dry" != 'null' ] || [ -n "$dryerr" ] \
    || say "No deploys to show for $ref" "Run deploys history $ref in a terminal to see why"
  jq -c --arg ref "$ref" --argjson dry "$dry" --arg err "$dryerr" '
    def line: [((.commit // "") | .[0:7]), (.state // ""), (.when // "")] | map(select(. != "")) | join(" · ");
    def live: (.state // "") | test("^(ready|live|succe|success|active|deactivated|finished|healthy|finalized|superseded)"; "i");
    # Vercel marks a preview in target, Cloudflare and Coolify in env (preview, pr-12), Netlify in trigger.
    def production: ((.target // "production") == "production") and ((.env // "") | test("^(preview|pr-[0-9]+)$") | not)
      and (.trigger != "deploy-preview") and (.trigger != "branch-deploy");
    # Only production deploys that went live: a preview, a failed or a running build is neither live nor a target.
    (map(select(production and live))) as $prod
    | ($prod[0]) as $cur
    | (if $cur then ($prod[1:] | map(select(($cur.commit // "") == "" or .commit != $cur.commit)) | .[0]) else null end) as $tgt
    | "deploycenter://select?project=\($ref | @uri)" as $url
    | (if $dry != null and $dry.known and ($dry.target.id // "") != "" then $dry.target else null end) as $named
    | {items: (
        (if $err != "" then [{title: "The platform says: \($err)", subtitle: "Read only; nothing was rolled back", arg: $url}] else [] end)
        + (if $cur then [{title: "Live now: \($cur | line)\(if $named.liveId then " · \($named.liveId)" else "" end)", subtitle: "The newest production deploy of \($ref) that went live", arg: $url}] else [] end)
        + (if $named then [{title: "Would go back to: \([(($named.sha // "") | .[0:7]), $named.id] | map(select(. != "")) | join(" · "))",
              subtitle: "Named by the platform\(if $named.wasLive == false then " (never live in production)" else "" end). Nothing is rolled back here; ↵ shows it in Deploy Center", arg: $url}]
           elif $err != "" then []
           elif $tgt then [{title: "Would go back to: \($tgt | line)", subtitle: "A guess from the history. Nothing is rolled back here; ↵ shows it in Deploy Center, which asks first", arg: $url}]
           else [{title: "No earlier production deploy that went live", subtitle: "In the newest 20 deploys; a rollback has nothing to go back to", arg: $url}] end)
        + (map({title: line, subtitle: ("Newest deploys" + (if (.target // "production") != "production" then " · \(.target)" else "" end)), arg: $url})) )}' <<<"$hist"
  exit 0
fi

jq -c --arg q "$query" '
  {cache: {seconds: 30, loose_reload: true}, items: (map(select($q == "" or (.name | ascii_downcase | contains($q)) or ("\(.platform):\(.name)" | ascii_downcase | contains($q))))
    | map({
        uid: "\(.platform)/\(.name)",
        title: .name,
        subtitle: "\(.platform) · Tab, then see what a rollback would do",
        arg: "deploycenter://select?project=\("\(.platform):\(.name)" | @uri)",
        skipknowledge: true,
        autocomplete: "\(.name) " }))}' <<<"$list"
