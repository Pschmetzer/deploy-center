# shellcheck shell=bash
# lib/x-release-page.sh — `deploys release-page`: a "what's new" page for one project as a static HTML file.
#
#   deploys release-page <project> [--days 30] [--title "What is new"] [--out <file>] [--json]
#
# Built from the pull requests the journal says each deploy took live (what `deploys shipped` lists): one block per deploy,
# newest first, titles only (no repository, branch or SHA), all text HTML-escaped. Without --out the page goes to the
# terminal; with --out it is written to that file on this Mac. Nothing is uploaded or published: you decide where the file goes.
# Sourced by deploys; uses shipped_from (lib/x-shipped.sh), release_name_of (lib/x-release-name.sh), journal_file, atomic_write, die, die_usage.
# x-command: release-page | a static "what's new" page for one project from the pull requests its deploys took live | deploys release-page <project> [--days 30] [--title "..."] [--out <file>] [--json]

x_release_page_main() {
  local usage='Usage: deploys release-page <project> [--days 30] [--title "What is new"] [--out <file>] [--json]'
  local p="" days=30 title="What is new" out="" jf now data page
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --days) case "${2:-}" in ''|*[!0-9]*|0) die_usage "--days takes a number of days, 1 or more" ;; esac; days="$2"; shift ;;
      --title) [ -n "${2:-}" ] || die_usage "$usage"; title="$2"; shift ;;
      --out) [ -n "${2:-}" ] || die_usage "$usage"; out="$2"; shift ;;
      -*) die_usage "$usage" ;;
      *) [ -z "$p" ] || die_usage "$usage"; p="$1" ;;
    esac
    shift
  done
  [ -n "$p" ] || die_usage "$usage"
  [ "$days" -le 366 ] || die_usage "--days: 366 at most"
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  data="$(shipped_from "$now" "$days" "$p" < "$jf")"
  # A name per deploy, made here so the page and `deploys release-name` agree.
  local names="{}" k
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    names="$(jq -c --arg k "$k" --arg n "$(release_name_of "$k")" '. + {($k): $n}' <<<"$names")"
  done < <(jq -r '.deploys[] | (.sha // .deployId // .at)' <<<"$data")
  page="$(jq -r --arg title "$title" --argjson names "$names" '
    def esc: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | @html;
    "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<title>\($title | esc)</title></head>\n<body>\n<h1>\($title | esc)</h1>",
    (if (.deploys | length) == 0 then "<p>Nothing new in the last \(.days) days.</p>" else
      (.deploys[] | "<section>\n<h2>\($names[(.sha // .deployId // .at)] // "Release" | esc) <small>\(.at[0:10])</small></h2>\n<ul>",
        (.prs[] | "<li>\(.title | esc)</li>"), "</ul>\n</section>") end),
    "</body></html>"' <<<"$data")"
  if [ -n "$out" ]; then
    printf '%s\n' "$page" | atomic_write "$out" || die "$out could not be written"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c --arg o "$out" '{project: $ARGS.positional[0], days, deploys: (.deploys | length), prs, out: (if $o == "" then null else $o end)}' --args "$p" <<<"$data"
  elif [ -n "$out" ]; then echo "Wrote $out ($(jq -r '.prs' <<<"$data") pull requests in $(jq -r '.deploys | length' <<<"$data") deploys). Nothing was uploaded."
  else printf '%s\n' "$page"; fi
}
