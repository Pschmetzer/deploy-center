# shellcheck shell=bash
# lib/x-page-weight.sh — `deploys page-weight`: how many bytes each production home page ships, and how that changed.
#
#   deploys page-weight [<project>...] [--no-save] [--json]
#
# For every project's production address (its custom domain, else its URL; or the named projects), the home page is
# fetched with curl, and the scripts and style sheets it names on the same site (<script src>, <link rel=stylesheet>,
# at most 40) are fetched too. Counted: the bytes as sent (compressed when the server compresses), per kind. Each run
# is kept in page-weight.json (the last 60 per project, with the live deploy's commit when the journal knows it), so the
# next run says how much it grew since the one before and since the first: a growing bundle shows up after the deploy
# that grew it. --no-save leaves the history alone. Biggest first. Reads only.
# An error page or a file that does not load is named, not compared and not kept.
# Sourced by deploys; uses probe_abs, all_json, journal_file, CONFIG_DIR, atomic_write, die, die_usage, json, DEPLOYS_NOW (tests).
# x-command: page-weight | how many bytes each production home page ships (HTML, JS, CSS) and how much it grew | deploys page-weight [<project>...] [--no-save] [--json]

# pw_assets <html> <page address>: the same-site script and style sheet URLs the page names, one per line, "js|css<TAB>url".
pw_assets() {
  local base="$2" origin
  origin="$(printf '%s' "$base" | sed -E 's#^(https?://[^/]+).*#\1#')"
  printf '%s' "$1" | tr '\n' ' ' | grep -oiE '<(script|link)[^>]*>' | while IFS= read -r tag; do
    local kind="" src
    case "$(printf '%s' "$tag" | tr '[:upper:]' '[:lower:]')" in
      \<script*src=*) kind=js; src="$(printf '%s' "$tag" | sed -nE 's/.*[[:space:]][Ss][Rr][Cc]=["'"'"']?([^"'"'"' >]+).*/\1/p')" ;;
      \<link*stylesheet*href=*|\<link*href=*stylesheet*) kind=css; src="$(printf '%s' "$tag" | sed -nE 's/.*[[:space:]][Hh][Rr][Ee][Ff]=["'"'"']?([^"'"'"' >]+).*/\1/p')" ;;
    esac
    [ -n "$kind" ] && [ -n "$src" ] || continue
    case "$src" in
      data:*|javascript:*) continue ;;
      *) src="$(probe_abs "$base" "$src")" ;;
    esac
    case "$src" in "$origin"/*) printf '%s\t%s\n' "$kind" "$src" ;; esac
  done | awk '!seen[$2]++' | head -40
}

# pw_size <url> [file]: "<bytes as sent> <status> <address after redirects>"; with a file, the body is kept there.
# "0 000" when it does not answer.
pw_size() {
  local out="${2:-/dev/null}" r n code eff
  r="$(curl -sSL --compressed --max-time 20 -A 'deploys-page-weight' -o "$out" -w '%{size_download} %{http_code} %{url_effective}' "$1" 2>/dev/null)" || r="0 000"
  read -r n code eff <<<"$r"
  case "$n" in ''|*[!0-9.]*) n=0 ;; esac
  echo "${n%.*} ${code:-000} ${eff:-$1}"
}

# pw_from <rows: [{platform, name, url, html, js, css, files, commit, problem}]> <history JSON> <now>: report + new history. Pure.
pw_from() {
  jq -c --argjson hist "$2" --argjson now "$3" '
    [ .[] | . as $r | ("\(.platform):\(.name)") as $k | ($hist[$k] // []) as $h
      | (.html + .js + .css) as $total | (if .problem then [] else $h end) as $h
      | {project: $k, url, html, js, css, total: $total, files, commit, problem,
         previous: ($h | last // null | if . then {total, at, commit} else null end),
         first: ($h | first // null | if . then {total, at} else null end)}
      | . + {sincePrevious: (if .previous then .total - .previous.total else null end),
             sinceFirst: (if .first then .total - .first.total else null end)} ] as $sites
    | {sites: ($sites | sort_by(-.total)),
       history: (reduce ($sites[] | select(.total > 0 and (.problem | not))) as $s ($hist; .[$s.project] = ((.[$s.project] // []) + [{at: $now, total: $s.total, html: $s.html, js: $s.js, css: $s.css, commit: $s.commit}])[-60:]))}' <<<"$1"
}

pw_print() {
  jq -r 'def kb: if . == null then "–" elif (. | fabs) >= 1048576 then "\(. / 1048576 * 10 | round / 10) MB" else "\(. / 1024 * 10 | round / 10) KB" end;
    def delta: if . == null then "" elif . == 0 then "unchanged" elif . > 0 then "+\(kb)" else "−\(-. | kb)" end;
    if (.sites | length) == 0 then "No production address to check." else
    "What the home pages ship, biggest first:",
    (.sites[] | if .total == 0 then "  \(.project)  \(.problem // "no answer")" else
      "  \(.project)  \(.total | kb)  (HTML \(.html | kb), JS \(.js | kb) in \(.files.js) file\(if .files.js == 1 then "" else "s" end), CSS \(.css | kb) in \(.files.css) file\(if .files.css == 1 then "" else "s" end))"
      + (if .problem then "  incomplete: \(.problem), not compared" else "" end)
      + (if .sincePrevious != null then "  \(.sincePrevious | delta) since the last run" else "" end)
      + (if .sinceFirst != null and .sinceFirst != .sincePrevious then ", \(.sinceFirst | delta) since the first" else "" end) end) end' <<<"$1"
}

# pw_site <platform\x1fname\x1furl>: one row for pw_from; run by probe_par, so up to six sites at a time, each with a
# folder of its own for the page (a shared file would be written by all of them).
pw_site() {
  local pl nm u t code eff html js css nj nc kind a n lost problem commit
  IFS=$'\x1f' read -r pl nm u <<<"$1"
  [ -n "$u" ] || return 0
  t="$(mktemp -d 2>/dev/null)" || { x_partial; jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" '{platform: $p, name: $n, url: $u, html: 0, js: 0, css: 0, files: {js: 0, css: 0}, commit: null, problem: "no temporary file"}'; return 0; }
  read -r html code eff <<<"$(pw_size "$u/" "$t/page")"; js=0; css=0; nj=0; nc=0; lost=0; problem=""
  # An error page is not the home page: its bytes are not counted.
  case "$code" in 2*) ;; 000) html=0; problem="no answer" ;; *) html=0; problem="answers $code" ;; esac
  if [ -z "$problem" ]; then
    while IFS=$'\t' read -r kind a; do
      [ -n "$a" ] || continue
      read -r n code _ <<<"$(pw_size "$a")"
      case "$code" in 2*) ;; *) lost=$((lost + 1)); continue ;; esac
      if [ "$kind" = js ]; then js=$((js + n)); nj=$((nj + 1)); else css=$((css + n)); nc=$((nc + 1)); fi
    done < <(pw_assets "$(head -c 500000 "$t/page")" "$eff")
    [ "$lost" = 0 ] || problem="$lost file$([ "$lost" = 1 ] || echo s) did not load"
  fi
  # The live commit from the journal, so a jump can be tied to a deploy.
  # The journal names the platform by its label ("Vercel", "Cloudflare Pages"), older lines by its id.
  commit="$(jq -rRs --arg p "$pl" --arg l "$(meta_str "$pl" label 2>/dev/null || true)" --arg n "$nm" '[split("\n")[] | fromjson? | select(type == "object" and .name == $n
      and (((.platform // $p) | ascii_downcase) as $x | $x == ($p | ascii_downcase) or $x == ($l | ascii_downcase))
      and (.result == "live" or .result == "forced")) | (.commit // .sha // empty)] | last // ""' "$(journal_all_file)" 2>/dev/null)" || commit=""
  jq -nc --arg p "$pl" --arg n "$nm" --arg u "$u" --argjson h "$html" --argjson j "$js" --argjson c "$css" --argjson nj "$nj" --argjson nc "$nc" --arg cm "$commit" --arg pr "$problem" \
    '{platform: $p, name: $n, url: $u, html: $h, js: $j, css: $c, files: {js: $nj, css: $nc}, commit: (if $cm == "" then null else $cm[0:12] end), problem: (if $pr == "" then null else $pr end)}'
  rm -rf "$t"
}

x_page_weight_main() {
  local save=1 names=() all list rows hf hist now out usage="Usage: deploys page-weight [<project>...] [--no-save] [--json]"
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --no-save) save=0 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) names+=("$1") ;;
    esac
    shift
  done
  command -v curl >/dev/null 2>&1 || die "deploys page-weight needs curl"
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  all="$(x_all_json)" || true
  jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
  list="$(jq -r --argjson n "$(printf '%s\n' "${names[@]+"${names[@]}"}" | jq -Rnc '[inputs | select(length > 0)]')" '
      .[] | select(($n | length) == 0 or (.name as $x | .platform as $p | $n | index($x) or index("\($p):\($x)")))
      | ((.domain // "") | if . != "" then (if test("^https?://") then . else "https://" + . end) else null end) as $d
      | ($d // .url // "") as $u | select($u != "" and ($u | test("^https?://[A-Za-z0-9.-]+")))
      | [.platform, .name, ($u | sub("/+$"; ""))] | join("\u001f")' <<<"$all")"
  if [ "${#names[@]}" -gt 0 ] && [ -z "$list" ]; then die "No production address for ${names[*]}. The projects: deploys list"; fi
  rows="$(probe_par 6 pw_site <<<"$list" | jq -sc .)"
  hf="$CONFIG_DIR/page-weight.json"
  hist="$(jq -c 'if type == "object" then . else {} end' "$hf" 2>/dev/null)" || hist=""
  [ -n "$hist" ] || hist="{}"
  out="$(pw_from "$rows" "$hist" "$now")"
  if [ "$save" = 1 ]; then mkdir -p "$CONFIG_DIR" 2>/dev/null && jq -c .history <<<"$out" | atomic_write "$hf" 2>/dev/null || true; fi
  out="$(jq -c '{sites}' <<<"$out")"
  if [ "${json:-0}" = 1 ]; then echo "$out"; else pw_print "$out"; fi
}
