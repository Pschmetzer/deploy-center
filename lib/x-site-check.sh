# shellcheck shell=bash
# lib/x-site-check.sh — `deploys site-check`: the fifteen checks of the production sites in one run.
#
#   deploys site-check [<project>...] [--exit-zero] [--json]
#
# Runs `deploys dns-check`, `seo-check`, `headers-check`, `redirect-check`, `mixed-content`, `cookie-check`,
# `cache-check`, `compress-check`, `meta-check`, `tls-check`, `notfound-check`, `security-txt`, `image-check`,
# `sitemap-check` and `access-check` side by side (the named projects for the fourteen that take them) and prints one line per check with what needs a look. --json: {dns,
# seo, headers, redirects, mixed, cookies, cache, compression, meta, tls, notfound, securitytxt, images, sitemap, a11y, problems}, each the check's own JSON (null when it could not run). Exit 1 when one of them found a problem
# (--exit-zero: 0 all the same). The Mac app's "Site checks" card in Settings → Platforms runs the same. Reads only.
# Sourced by deploys; uses SELF, die_usage, json.
# x-command: site-check | the DNS, search-engine, security-header, redirect, mixed-content, cookie, cache, compression, head-tag, TLS, missing-page, security.txt, image, sitemap and accessibility checks of the production sites in one run | deploys site-check [<project>...] [--exit-zero] [--json]

# site_check_from <dns> <seo> <headers> <redirects> [<mixed>] [<cookies>] [<cache>] [<compression>] [<meta>] [<tls>] [<notfound>] [<securitytxt>] [<images>] [<sitemap>] [<a11y>]: the combined JSON (each may be "null"). Pure.
site_check_from() {
  jq -nc --argjson d "$1" --argjson s "$2" --argjson h "$3" --argjson r "$4" --argjson m "${5:-null}" --argjson c "${6:-null}" --argjson k "${7:-null}" --argjson z "${8:-null}" --argjson g "${9:-null}" --argjson v "${10:-null}" --argjson n "${11:-null}" --argjson x "${12:-null}" --argjson i "${13:-null}" --argjson p "${14:-null}" --argjson a "${15:-null}" \
    '{dns: $d, seo: $s, headers: $h, redirects: $r, mixed: $m, cookies: $c, cache: $k, compression: $z, meta: $g, tls: $v, notfound: $n, securitytxt: $x, images: $i, sitemap: $p, a11y: $a,
      problems: (($d.problems // 0) + ($s.hidden // 0) + ($h.weak // 0) + ($r.problems // 0) + ($m.blocked // 0) + ($c.weak // 0) + ($k.problems // 0) + ($z.problems // 0) + ($g.problems // 0) + ($v.problems // 0) + ($n.problems // 0) + ($x.problems // 0) + ($i.problems // 0) + ($p.problems // 0) + ($a.problems // 0)),
      failed: [("dns-check", $d), ("seo-check", $s), ("headers-check", $h), ("redirect-check", $r), ("mixed-content", $m), ("cookie-check", $c), ("cache-check", $k), ("compress-check", $z), ("meta-check", $g), ("tls-check", $v), ("notfound-check", $n), ("security-txt", $x), ("image-check", $i), ("sitemap-check", $p), ("access-check", $a)] | [range(0; length; 2) as $i | select(.[$i + 1] == null) | .[$i]]}'
}

site_check_print() {
  # A page a check could not read never counts as in order: [line label, pages not read, the line has findings too].
  jq -r '
    [ ["  Search engines  ", ([.seo.sites[]? | select(.state == "down")] | length), (.seo.hidden // 0) > 0],
      ["  Headers         ", ([.headers.sites[]? | select(.state == "down")] | length), any(.headers.sites[]?; .grade != null)],
      ["  Redirects       ", ([.redirects.domains[]? | select(.state == "down")] | length), (.redirects.problems // 0) > 0],
      ["  Mixed content   ", ([.mixed.sites[]? | select(.reached == false)] | length), (.mixed.blocked // 0) + (.mixed.warned // 0) > 0],
      ["  Cookies         ", ([.cookies.sites[]? | select(.reached == false)] | length), (.cookies.weak // 0) > 0],
      ["  Caching         ", ([.cache.sites[]? | select(.reached == false)] | length), (.cache.problems // 0) > 0],
      ["  Compression     ", ([.compression.sites[]? | select(.reached == false)] | length), (.compression.problems // 0) > 0],
      ["  Head tags       ", ([.meta.sites[]? | select(.reached == false)] | length), (.meta.problems // 0) > 0],
      ["  TLS             ", ([.tls.sites[]? | select(.reached == false and (.problems | length) == 0)] | length), (.tls.problems // 0) > 0],
      ["  Missing pages   ", ([.notfound.sites[]? | select(.state == "unreached" or .state == "other")] | length), (.notfound.problems // 0) > 0],
      ["  security.txt    ", ([.securitytxt.sites[]? | select(.status == 0)] | length), (.securitytxt.problems // 0) + (.securitytxt.missing // 0) > 0],
      ["  Images          ", ([.images.sites[]? | select(.reached == false)] | length), (.images.problems // 0) > 0],
      ["  Sitemap         ", ([.sitemap.sites[]? | select(.state == "unreached")] | length), (.sitemap.problems // 0) + (.sitemap.without // 0) > 0],
      ["  Accessibility   ", ([.a11y.sites[]? | select(.reached == false)] | length), (.a11y.problems // 0) > 0] ] as $unread
    | ("Site checks:",
    "  DNS             " + (if .dns == null then "could not run (deploys dns-check)" else
        "\(.dns.domains | length) domain\(if (.dns.domains | length) == 1 then "" else "s" end)" + (if .dns.problems > 0 then ", \(.dns.problems) not pointing at their host: \([.dns.domains[] | select(.state == "elsewhere" or .state == "none") | .host] | join(", "))" else ", all point at their host" end) end),
    "  Search engines  " + (if .seo == null then "could not run (deploys seo-check)" else
        "\(.seo.sites | length) site\(if (.seo.sites | length) == 1 then "" else "s" end)" + (if .seo.hidden > 0 then ", \(.seo.hidden) HIDDEN: \([.seo.sites[] | select(.state == "hidden") | "\(.name) (\(.hidden | join(", ")))"] | join("; "))" else ", all indexable" end) end),
    "  Headers         " + (if .headers == null then "could not run (deploys headers-check)" else
        ([.headers.sites[] | select(.grade != null) | "\(.name) \(.grade)"] | join(", ")) + (if .headers.weak > 0 then " (\(.headers.weak) without HSTS and frame protection)" else "" end) end),
    "  Redirects       " + (if .redirects == null then "could not run (deploys redirect-check)" else
        "\(.redirects.domains | length) domain\(if (.redirects.domains | length) == 1 then "" else "s" end)" + (if .redirects.problems > 0 then ", \(.redirects.problems) redirect badly: \([.redirects.domains[] | select(.state == "problem") | .host] | join(", "))" else ", each leads to one https address" end) end),
    "  Mixed content   " + (if .mixed == null then "could not run (deploys mixed-content)" else
        (if .mixed.blocked + .mixed.warned == 0 then "no http:// resources" else "\(.mixed.blocked) blocked, \(.mixed.warned) warned: \([.mixed.sites[] | select((.blocked | length) + (.warned | length) > 0) | .project] | join(", "))" end) end),
    "  Cookies         " + (if .cookies == null then "could not run (deploys cookie-check)" else
        (if .cookies.weak == 0 then "\(.cookies.cookies) cookie\(if .cookies.cookies == 1 then "" else "s" end), none weak" else "\(.cookies.weak) of \(.cookies.cookies) weak: \([.cookies.sites[] | select(.weak > 0) | .project] | join(", "))" end) end),
    "  Caching         " + (if .cache == null then "could not run (deploys cache-check)" else
        (if .cache.problems == 0 then "a deploy reaches browsers at once" else "\(.cache.problems) cache too long: \([.cache.sites[] | select(.problems > 0) | .project] | join(", "))" end) end),
    "  Compression     " + (if .compression == null then "could not run (deploys compress-check)" else
        (if .compression.problems == 0 then "text files are sent compressed" else "\(.compression.problems) sent uncompressed: \([.compression.sites[] | select(.problems > 0) | .project] | join(", "))" end) end),
    "  Head tags       " + (if .meta == null then "could not run (deploys meta-check)" else
        (if .meta.problems == 0 then "title, viewport, canonical and preview image in order" else "\(.meta.problems) to fix: \([.meta.sites[] | select((.problems | length) > 0) | .project] | join(", "))" end) end),
    "  TLS             " + (if .tls == null then "could not run (deploys tls-check)" else
        (if .tls.problems == 0 then "no site accepts TLS 1.0 or 1.1" else "\(.tls.problems) accept TLS 1.0 or 1.1: \([.tls.sites[] | select((.problems | length) > 0) | .project] | join(", "))" end) end),
    "  Missing pages   " + (if .notfound == null then "could not run (deploys notfound-check)" else
        (if .notfound.problems == 0 then "a missing page answers 404" else "\(.notfound.problems) do not answer 404: \([.notfound.sites[] | select((.problems | length) > 0) | .project] | join(", "))" end) end),
    "  security.txt    " + (if .securitytxt == null then "could not run (deploys security-txt)" else
        (if .securitytxt.problems > 0 then "\(.securitytxt.problems) to fix: \([.securitytxt.sites[] | select((.problems | length) > 0) | .project] | join(", "))"
         elif .securitytxt.missing > 0 then "valid where there is one; \(.securitytxt.missing) \(if .securitytxt.missing == 1 then "site has" else "sites have" end) none" else "valid on every site" end) end),
    "  Images          " + (if .images == null then "could not run (deploys image-check)" else
        (if .images.problems == 0 then "\(.images.images) image\(if .images.images == 1 then "" else "s" end), each with alt text, loading, under 500 KB" else "\(.images.problems) to fix: \([.images.sites[] | select(.problems > 0) | .project] | join(", "))" end) end),
    "  Sitemap         " + (if .sitemap == null then "could not run (deploys sitemap-check)" else
        (if .sitemap.problems > 0 then "\(.sitemap.problems) to fix: \([.sitemap.sites[] | select((.problems | length) > 0) | .project] | join(", "))"
         elif .sitemap.without > 0 then "in order where there is one; \(.sitemap.without) without" else "every site has one, its addresses answer" end) end),
    "  Accessibility   " + (if .a11y == null then "could not run (deploys access-check)" else
        (if .a11y.problems == 0 then "links, buttons and form fields have names, zoom works" else "\(.a11y.problems) to fix: \([.a11y.sites[] | select((.problems | length) > 0) | .project] | join(", "))" end) end),
    (if .problems > 0 then "Details: deploys dns-check, seo-check, headers-check, redirect-check, mixed-content, cookie-check, cache-check, compress-check, meta-check, tls-check, notfound-check, security-txt, image-check, sitemap-check, access-check. Nothing was changed." else empty end))
    | . as $line | first(($unread[] | select(.[0] as $start | $line | startswith($start))), [null, 0, false]) as [$prefix, $n, $found]
    | if $n == 0 then $line elif $found then "\($line); \($n) not checked" else "\($prefix)\($n) not checked" end' <<<"$1"
}

# What the exit trap does: the checks still running end, then the folder goes.
site_check_cleanup() { local j; for j in $(jobs -p 2>/dev/null); do kill "$j" 2>/dev/null || true; done; rm -rf "$1"; }
x_site_check_main() {
  local zero=0 names=() t out usage="Usage: deploys site-check [<project>...] [--exit-zero] [--json]" d s h r m c k z g v n x i p a
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --exit-zero) zero=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  t="$(mktemp -d)"
  # Ctrl-C ends the checks that run and removes the folder (it was left, and the children kept running).
  trap_fn site_check_cleanup "$t"
  x_share_all_json "$t"
  "$SELF" dns-check --json --exit-zero > "$t/d" 2>"$t/d.err" &
  "$SELF" seo-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/s" 2>"$t/s.err" &
  "$SELF" headers-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/h" 2>"$t/h.err" &
  "$SELF" redirect-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/r" 2>"$t/r.err" &
  "$SELF" mixed-content ${names[@]+"${names[@]}"} --json --exit-zero > "$t/m" 2>"$t/m.err" &
  "$SELF" cookie-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/c" 2>"$t/c.err" &
  "$SELF" cache-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/k" 2>"$t/k.err" &
  "$SELF" compress-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/z" 2>"$t/z.err" &
  "$SELF" meta-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/g" 2>"$t/g.err" &
  "$SELF" tls-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/v" 2>"$t/v.err" &
  "$SELF" notfound-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/n" 2>"$t/n.err" &
  "$SELF" security-txt ${names[@]+"${names[@]}"} --json --exit-zero > "$t/x" 2>"$t/x.err" &
  "$SELF" image-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/i" 2>"$t/i.err" &
  "$SELF" sitemap-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/p" 2>"$t/p.err" &
  "$SELF" access-check ${names[@]+"${names[@]}"} --json --exit-zero > "$t/a" 2>"$t/a.err" &
  wait
  # A check that gave no answer (not installed, no network, a crash) is said with its last error line: "no problems" must
  # not be what a missing answer looks like.
  if grep -h '^Error: could not read' "$t"/*.err 2>/dev/null | sort -u | grep . >&2; then x_partial; fi
  local pair
  for pair in d:dns-check s:seo-check h:headers-check r:redirect-check m:mixed-content c:cookie-check k:cache-check z:compress-check \
      g:meta-check v:tls-check n:notfound-check x:security-txt i:image-check p:sitemap-check a:access-check; do
    [ -s "$t/${pair%%:*}" ] && jq -e 'type == "object" and (has("error") | not)' "$t/${pair%%:*}" >/dev/null 2>&1 && continue
    echo "Warning: ${pair#*:} gave no answer$(tail -n 1 "$t/${pair%%:*}.err" 2>/dev/null | cut -c1-160 | sed 's/^/: /;s/^: $//')" >&2
  done
  d="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/d" 2>/dev/null)"; [ -n "$d" ] || d=null
  s="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/s" 2>/dev/null)"; [ -n "$s" ] || s=null
  h="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/h" 2>/dev/null)"; [ -n "$h" ] || h=null
  r="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/r" 2>/dev/null)"; [ -n "$r" ] || r=null
  m="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/m" 2>/dev/null)"; [ -n "$m" ] || m=null
  c="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/c" 2>/dev/null)"; [ -n "$c" ] || c=null
  k="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/k" 2>/dev/null)"; [ -n "$k" ] || k=null
  z="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/z" 2>/dev/null)"; [ -n "$z" ] || z=null
  g="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/g" 2>/dev/null)"; [ -n "$g" ] || g=null
  v="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/v" 2>/dev/null)"; [ -n "$v" ] || v=null
  n="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/n" 2>/dev/null)"; [ -n "$n" ] || n=null
  x="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/x" 2>/dev/null)"; [ -n "$x" ] || x=null
  i="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/i" 2>/dev/null)"; [ -n "$i" ] || i=null
  p="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/p" 2>/dev/null)"; [ -n "$p" ] || p=null
  a="$(jq -c 'select(type == "object" and (has("error") | not))' "$t/a" 2>/dev/null)"; [ -n "$a" ] || a=null
  rm -rf "$t"; trap_pop
  out="$(site_check_from "$d" "$s" "$h" "$r" "$m" "$c" "$k" "$z" "$g" "$v" "$n" "$x" "$i" "$p" "$a")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else site_check_print "$out"; fi
  [ "$zero" = 1 ] && return 0
  [ "$(jq .problems <<<"$out")" = 0 ] || return 1
  [ "$(jq '.failed | length' <<<"$out")" = 0 ] || return 3
}

# --- deploys check <url|project>: the same run as one list, the most urgent first --------------------------------------
# `deploys check start|run|show` stay the repo scan (deploys); every other `deploys check …` comes here.

# check_urgent <site-check JSON> <group: all|security|seo> <["platform:name"] or [] for every project>: {findings:
# [{urgency (1 now, 2 soon, 3 later), check, site, text}], failed}. Pure.
check_urgent() {
  jq -c --arg g "$2" --argjson p "$3" '
    def names: [$p[] | sub("^[^:]*:"; "")];
    def site: .project // (if .platform and .name then "\(.platform):\(.name)" else .host // .name end);
    def mine: ($p | length) == 0 or (if .projects then any(.projects[]; . as $x | $p | index($x))
      else site as $s | ($p | index($s)) or (names | index($s)) end);
    def said: if type == "array" then [.[] | if type == "string" then . else (.url // tostring) end] | join("; ") else "\(.) to fix" end;
    def rows($c; $u; $a; bad; txt): $a[]? | select(mine and bad) | {urgency: $u, check: $c, site: site, text: txt};
    . as $r
    | {security: ["dns-check", "headers-check", "redirect-check", "mixed-content", "cookie-check", "tls-check", "security-txt"],
       seo: ["dns-check", "seo-check", "redirect-check", "meta-check", "notfound-check", "sitemap-check"]}[$g] as $want
    | def on($c): $want == null or ($want | index($c));
      [ rows("dns-check"; 1; $r.dns.domains; .state == "elsewhere" or .state == "none"; "DNS does not point at its host"),
        rows("seo-check"; 1; $r.seo.sites; .state == "hidden"; "hidden from search engines: \(.hidden | said)"),
        rows("seo-check"; 1; $r.seo.sites; .state == "down"; "did not answer"),
        rows("headers-check"; 1; $r.headers.sites; .state == "down"; "did not answer"),
        rows("mixed-content"; 1; $r.mixed.sites; (.blocked // [] | length) > 0; "\(.blocked | length) http:// resources the browser blocks"),
        rows("tls-check"; 2; $r.tls.sites; (.problems | length) > 0; .problems | said),
        rows("headers-check"; 2; $r.headers.sites; .state == "weak"; "weak security headers (grade \(.grade))"),
        rows("cookie-check"; 2; $r.cookies.sites; (.weak // 0) > 0; "\(.weak) cookie(s) without Secure, HttpOnly or SameSite"),
        rows("redirect-check"; 2; $r.redirects.domains; .state == "problem"; "does not redirect to one https address"),
        rows("notfound-check"; 2; $r.notfound.sites; (.problems | length) > 0; .problems | said),
        rows("sitemap-check"; 2; $r.sitemap.sites; (.problems | length) > 0; .problems | said),
        rows("mixed-content"; 3; $r.mixed.sites; (.warned // [] | length) > 0 and (.blocked // [] | length) == 0; "\(.warned | length) http:// resources the browser warns about"),
        rows("cache-check"; 3; $r.cache.sites; (.problems // 0) > 0; "\(.problems) cached too long for a deploy to arrive"),
        rows("compress-check"; 3; $r.compression.sites; (.problems // 0) > 0; "\(.problems) sent uncompressed"),
        rows("meta-check"; 3; $r.meta.sites; (.problems | length) > 0; .problems | said),
        rows("image-check"; 3; $r.images.sites; (.problems // 0) > 0; "\(.problems) image(s) to fix"),
        rows("security-txt"; 3; $r.securitytxt.sites; (.problems | length) > 0; .problems | said),
        rows("access-check"; 3; $r.a11y.sites; (.problems | length) > 0; .problems | said) ]
      | {findings: ([.[] | select(.check as $c | on($c))] | sort_by(.urgency, .site, .check)),
         failed: [($r.failed // [])[] | select(. as $c | on($c))]}' <<<"$1"
}

check_urgent_print() {
  jq -r '(.findings[] | "\({"1": "now  ", "2": "soon ", "3": "later"}[.urgency | tostring])  \(.site)  \(.check): \(.text)"),
    (.failed[] | "?      could not run: deploys \(.)"),
    (if (.findings | length) == 0 and (.failed | length) == 0 then "Nothing to fix." else empty end)' <<<"$1"
}

# check_target <url|project> <projects JSON>: ["platform:name"] of the projects meant; fails when none.
check_target() {
  local want="$1"
  jq -ce --arg w "$want" 'def host: sub("^[a-z]+://"; "") | sub("[/?#:].*$"; "") | ascii_downcase;
    [ .[] | select(.name == $w or "\(.platform):\(.name)" == $w
        or ([.domain, .url] | any(. != null and . != "" and (host == ($w | host))))) | "\(.platform):\(.name)" ]
    | unique | select(length > 0)' <<<"$2"
}

x_check_target_main() {
  local zero=0 group=all targets=() t all one only='[]' out rc=0 usage="Usage: deploys check <url|project>... [--security|--seo|--all] [--exit-zero] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --security|--sicherheit) group=security ;;
      --seo) group=seo ;;
      --all|--alles) group=all ;;
      --exit-zero) zero=1 ;;
      --json) json=1 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) targets+=("$1") ;;
    esac
    shift
  done
  [ "${#targets[@]}" -gt 0 ] || [ "$group" != all ] || die_usage "$usage"
  if [ "${#targets[@]}" -gt 0 ]; then
    all="$(x_all_json)" || true
    jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
    for t in "${targets[@]}"; do
      one="$(check_target "$t" "$all")" || die "No project of yours is $t or serves it. The projects: deploys list"
      only="$(jq -c --argjson o "$one" '. + $o | unique' <<<"$only")"
    done
  fi
  local names=() n
  while IFS= read -r n; do [ -n "$n" ] && names+=("$n"); done < <(jq -r '.[]' <<<"$only")
  # site-check says itself on stderr which check gave no answer or which platform was not read.
  out="$("$SELF" site-check ${names[@]+"${names[@]}"} --json --exit-zero)" || rc=$?
  jq -e 'has("problems")' <<<"$out" >/dev/null 2>&1 || die "The site checks gave no answer (deploys site-check)"
  out="$(check_urgent "$out" "$group" "$only")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else check_urgent_print "$out"; fi
  [ "$zero" = 1 ] && return 0
  [ "$(jq '.findings | length' <<<"$out")" = 0 ] || return 1
  { [ "$(jq '.failed | length' <<<"$out")" = 0 ] && [ "$rc" = 0 ]; } || return 3
}
