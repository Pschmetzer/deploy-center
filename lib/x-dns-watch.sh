# shellcheck shell=bash
# lib/x-dns-watch.sh — `deploys dns-watch`: did a DNS record change that nobody meant to change?
#
#   deploys dns-watch [<domain>...] [--save] [--json]
#
# Asks dig for A, AAAA, CNAME, MX, TXT and NS of each domain (without one: the custom domains of all projects) and
# compares with the copy in dns-watch.json. A new domain is saved on first sight; a change is reported on every run
# until --save accepts it. Reads only. Exit 1 on a change or a failed lookup. Sourced by deploys; uses all_json, die,
# die_usage, atomic_write, json, CONFIG_DIR.
# x-command: dns-watch | the DNS records of every domain against the saved copy, before and after (exit 1: changed) | deploys dns-watch [<domain>...] [--save] [--json]

x_dns_watch_main() {
  local usage="Usage: deploys dns-watch [<domain>...] [--save] [--json]" save=0 names=() all d t r rows rec f old new out changes="[]" failed="[]" n=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --save) save=1 ;;
      -*) die_usage "$usage" ;;
      *) [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9.-]+$ ]] || die_usage "$usage"; names+=("$1") ;;
    esac
    shift
  done
  command -v dig >/dev/null 2>&1 || die "deploys dns-watch needs dig (it comes with macOS)"
  if [ "${#names[@]}" = 0 ]; then
    all="$(all_json 2>/dev/null)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    while IFS= read -r d; do
      [[ "$d" =~ ^[A-Za-z0-9][A-Za-z0-9.-]+$ ]] && names+=("$d")
    done < <(jq -r '[.[] | .domain // "" | sub("^https?://"; "") | sub("/.*$"; "") | select(. != "" and (test("\\.(vercel\\.app|onrender\\.com|netlify\\.app|pages\\.dev)$") | not))] | unique[]' <<<"$all")
    [ "${#names[@]}" -gt 0 ] || die "No custom domain found. Name one: deploys dns-watch <domain>"
  fi
  f="$CONFIG_DIR/dns-watch.json"
  old="$(jq -c 'if type == "object" then . else {} end' "$f" 2>/dev/null)" || old=""
  [ -n "$old" ] || old="{}"
  new="$old"
  for d in "${names[@]}"; do
    rows=""
    # A name with a CNAME has no record of its own: dig would follow it and give the target's addresses, which a CDN
    # changes from one query to the next. The CNAME alone is kept.
    for t in CNAME A AAAA MX TXT NS; do
      # dig exits 0 with a ";;" line on some failures
      if ! r="$(dig +short +time=3 +tries=2 "$t" "$d" 2>/dev/null)" || grep -q '^;;' <<<"$r"; then rows=FAILED; break; fi
      rows+="$(sed -n "s/^\(..*\)/$t \1/p" <<<"$r")"$'\n'
      [ "$t" != CNAME ] || [ -z "$r" ] || break
    done
    if [ "$rows" = FAILED ]; then failed="$(jq -c --arg d "$d" '. + [$d]' <<<"$failed")"; continue; fi
    n=$((n+1))
    rec="$(printf '%s' "$rows" | jq -Rnc '[inputs | select(length > 0)] | unique')"
    # A copy saved before holds the target's addresses beside the CNAME: only its CNAME counts.
    changes="$(jq -c --arg d "$d" --argjson r "$rec" --argjson o "$old" '
      ($o[$d] | if . != null and any(.[]; startswith("CNAME ")) then map(select(startswith("CNAME "))) else . end) as $was
      | if $was and $was != $r then . + [{domain: $d, removed: ($was - $r), added: ($r - $was)}] else . end' <<<"$changes")"
    new="$(jq -c --arg d "$d" --argjson r "$rec" --argjson s "$save" 'if $s == 1 or (has($d) | not) then . + {($d): $r} else . end' <<<"$new")"
  done
  [ "$new" = "$old" ] || { mkdir -p "$CONFIG_DIR" && atomic_write "$f" <<<"$new"; }
  out="$(jq -nc --argjson n "$n" --argjson c "$changes" --argjson f "$failed" --argjson s "$save" '{checked: $n, accepted: ($s == 1), changes: $c, failed: $f}')"
  if [ "${json:-0}" = 1 ]; then printf '%s\n' "$out"
  else
    jq -r '(if .changes == [] then "\(.checked) domain(s): no DNS change." else .changes[] | "\(.domain):", (.removed[] | "  - \(.)"), (.added[] | "  + \(.)") end),
      (.failed[] | "\(.): lookup failed, not checked"), (if .accepted and .changes != [] then "Accepted as the new copy." else empty end)' <<<"$out"
  fi
  [ "$(jq '(.failed | length) + (if .accepted then 0 else (.changes | length) end)' <<<"$out")" = 0 ] || return 1
}
