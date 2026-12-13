#!/bin/bash
# deploys-sites.sh — an Alfred Script Filter: the fifteen site checks of the production sites in one
# list, from `deploys site-check --exit-zero --json`. Read-only: it starts and changes nothing.
#
#   integrations/alfred/deploys-sites.sh [query]
#
# The first item is the sum ("3 problems in 2 checks"), then one item per check, those with problems
# first, each with the sites that need a look. ↵ opens the guide for that check on deploycenter.app,
# ⌘C copies the command that shows the details (`deploys tls-check` …). Typing filters by check or
# site. The checks fetch every site, so Alfred keeps the answer for 10 minutes.
#
# Env: DEPLOYS  the CLI (default: the app bundle, then deploys on PATH)
set -uo pipefail
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
query="$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')"

bin="${DEPLOYS:-}"
if [ -z "$bin" ]; then
  for c in "/Applications/Deploy Center.app/Contents/Resources/deploys" "$HOME/Applications/Deploy Center.app/Contents/Resources/deploys"; do
    [ -x "$c" ] && { bin="$c"; break; }
  done
  [ -n "$bin" ] || bin="$(command -v deploys 2>/dev/null)"
fi
say() { jq -nc --arg t "$1" --arg s "$2" '{items:[{title:$t, subtitle:$s, valid:false}]}'; exit 0; }
command -v jq >/dev/null 2>&1 || { printf '{"items":[{"title":"jq is missing","subtitle":"brew install jq","valid":false}]}\n'; exit 0; }
if [ -z "$bin" ] || ! command -v "$bin" >/dev/null 2>&1; then
  say "deploys not found" "Install Deploy Center, or set DEPLOYS in the workflow's environment"
fi

out="$("$bin" site-check --exit-zero --json </dev/null 2>/dev/null)"
jq -e 'type == "object" and has("dns")' >/dev/null 2>&1 <<<"$out" \
  || say "Could not run the site checks" "Run deploys site-check in a terminal to see why (needs Deploy Center 0.17 or newer)"

jq -c --arg q "$query" '
  "https://deploycenter.app/guides/" as $g
  | [ ["dns","DNS","dns-check","problems","check-your-production-sites"],
      ["seo","Search engines","seo-check","hidden","check-your-production-sites"],
      ["headers","Security headers","headers-check","weak","check-your-production-sites"],
      ["redirects","Redirects","redirect-check","problems","check-your-production-sites"],
      ["mixed","Mixed content","mixed-content","blocked","check-your-production-sites"],
      ["cookies","Cookies","cookie-check","weak","check-your-production-sites"],
      ["cache","Caching","cache-check","problems","check-your-production-sites"],
      ["compression","Compression","compress-check","problems","check-your-production-sites"],
      ["meta","Head tags","meta-check","problems","check-your-production-sites"],
      ["tls","TLS","tls-check","problems","tls-certificate-expiry-check"],
      ["notfound","Missing pages","notfound-check","problems","find-soft-404-pages"],
      ["securitytxt","security.txt","security-txt","problems","security-txt-check-expiry-and-contact"],
      ["images","Images","image-check","problems","images-alt-text-and-size-check"],
      ["sitemap","Sitemap","sitemap-check","problems","check-your-sitemap-after-each-deploy"],
      ["a11y","Accessibility","access-check","problems","accessibility-basics-of-your-home-page"] ] as $checks
  | . as $all
  # The sites of one check that need a look, whatever shape its entries have.
  | def flagged: [ (.sites // .domains // [])[]
        | select(((.problems | numbers) // 0) > 0 or ((.problems | arrays | length) // 0) > 0 or ((.weak | numbers) // 0) > 0
                 or ((.blocked | arrays | length) // 0) > 0 or (.state | IN("hidden", "problem", "elsewhere", "none")))
        | (.project // .name // .host // empty) ] | unique;
    [ $checks[] as [$k, $label, $cmd, $field, $guide]
      | ($all[$k]) as $c
      | if $c == null then {label: $label, cmd: $cmd, guide: $guide, n: -1, sites: []}
        else {label: $label, cmd: $cmd, guide: $guide, n: ($c[$field] // 0), sites: ($c | flagged)} end ] as $rows
  | ($rows | map(select(.n > 0))) as $bad
  | {cache: {seconds: 600, loose_reload: true},
     items: (
      [ {title: (if ($all.problems // 0) == 0 then "No problems in the site checks"
                 else "\($all.problems) problem\(if $all.problems == 1 then "" else "s" end) in \($bad | length) check\(if ($bad | length) == 1 then "" else "s" end)" end),
         subtitle: ("15 checks of the production sites"
                    + (if ($all.failed // []) | length > 0 then " · \(($all.failed | length)) could not run" else "" end)),
         arg: "\($g)check-your-production-sites/", text: {copy: "deploys site-check"}} ]
      + ( $rows | sort_by(if .n > 0 then 0 elif .n < 0 then 1 else 2 end)
          | map(select($q == "" or (.label | ascii_downcase | contains($q)) or (.cmd | contains($q))
                       or any(.sites[]; ascii_downcase | contains($q))))
          | map({
              uid: "site-check/\(.cmd)",
              skipknowledge: true,
              title: (.label + (if .n > 0 then " · \(.n) to fix" elif .n < 0 then " · could not run" else " · in order" end)),
              subtitle: (if .n > 0 and (.sites | length) > 0 then (.sites | join(", ")) + " · deploys \(.cmd)"
                         elif .n < 0 then "deploys \(.cmd) in a terminal says why" else "deploys \(.cmd)" end),
              arg: "\($g)\(.guide)/",
              text: {copy: "deploys \(.cmd)"} }) ) )}' <<<"$out"
