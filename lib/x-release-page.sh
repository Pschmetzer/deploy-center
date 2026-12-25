# shellcheck shell=bash
# lib/x-release-page.sh — `deploys release-page`: a "what's new" page for one project as a static HTML file.
#
#   deploys release-page <project> [--days 30] [--title "What is new"] [--shots] [--out <file>] [--json]
#
# --shots puts the last two pictures of `deploys shot-diff` for the project above the list, inside the file: live and the
# compared page (a preview, or a second address, which is taken as the newer one), else the saved picture and live now.
# Built from the pull requests the journal says each deploy took live (what `deploys shipped` lists): one block per deploy,
# newest first, titles only (no repository, branch or SHA), all text HTML-escaped. Without --out the page goes to the
# terminal; with --out it is written to that file on this Mac. Nothing is uploaded or published: you decide where the file goes.
# Sourced by deploys; uses shipped_from (lib/x-shipped.sh), release_name_of (lib/x-release-name.sh), journal_file, atomic_write, trap_fn, CONFIG_DIR, LIB_DIR, die, die_usage.
# x-command: release-page | a static "what's new" page for one project from the pull requests its deploys took live | deploys release-page <project> [--days 30] [--title "..."] [--shots] [--out <file>] [--json]

# release_shots_dir <project|platform:name>: the folder(s) shot-diff keeps this project's pictures in, one per line.
release_shots_dir() {
  local f pl nm want=""
  nm="$1"; case "$1" in *:*) want="${1%%:*}"; nm="${1#*:}" ;; esac
  for f in "$LIB_DIR"/../providers/*.sh; do
    pl="${f##*/}"; pl="${pl%.sh}"
    [ -z "$want" ] || [ "$pl" = "$want" ] || continue
    f="$CONFIG_DIR/shots/$(printf '%s' "$pl-$nm" | tr -c 'A-Za-z0-9._-' '-')"
    [ ! -d "$f" ] || printf '%s\n' "$f"
  done
}
# release_shots_pair <folder>: the older and the newer picture, one per line; nothing when there are no two that differ.
release_shots_pair() {
  local d="$1" a b
  [ -s "$d/live.png" ] || return 0
  if [ -s "$d/preview.png" ]; then a="$d/live.png"; b="$d/preview.png"
  elif [ -s "$d/saved.png" ] && ! cmp -s "$d/saved.png" "$d/live.png"; then a="$d/saved.png"; b="$d/live.png"
  elif [ -s "$d/previous.png" ]; then a="$d/previous.png"; b="$d/live.png"
  else return 0; fi
  cmp -s "$a" "$b" || printf '%s\n%s\n' "$a" "$b"
}
# release_shots_html <older> <newer>: the two pictures as data inside the page, each with the day it was taken.
release_shots_html() {
  local f name day
  printf '<section>\n<h2>Before and after</h2>\n'
  for f in "$1" "$2"; do
    if [ "$f" = "$1" ]; then name=Before; else name=After; fi
    day="$(date -r "$f" '+%Y-%m-%d' 2>/dev/null)" || day=""
    printf '<figure><img alt="%s" style="max-width:100%%;border:1px solid #ccc" src="data:image/png;base64,' "$name"
    base64 < "$f" | tr -d '\n'
    printf '"><figcaption>%s%s</figcaption></figure>\n' "$name" "${day:+, $day}"
  done
  printf '</section>\n'
}

x_release_page_main() {
  local usage='Usage: deploys release-page <project> [--days 30] [--title "What is new"] [--shots] [--out <file>] [--json]'
  local p="" days=30 title="What is new" out="" jf now data page shots=0 t dirs pair
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --json) json=1 ;;
      --shots) shots=1 ;;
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
  [ "$shots" = 0 ] || [ -n "$out" ] || die_usage "--shots needs --out: the pictures are inside the file"
  t="$(mktemp)" || die "Could not make a temporary file"
  trap_fn exit_rmrf "$t"
  if [ "$shots" = 1 ]; then
    dirs="$(release_shots_dir "$p")"
    case "$dirs" in *$'\n'*) die "Several platforms have pictures of $p; name it <platform>:$p" ;; esac
    pair="$([ -z "$dirs" ] || release_shots_pair "$dirs")"
    [ -n "$pair" ] || die "No two different pictures of $p yet: deploys shot-diff $p --preview (or run shot-diff again after a deploy)."
    release_shots_html "${pair%%$'\n'*}" "${pair#*$'\n'}" > "$t" || die "The pictures could not be read"
    case "$p" in *:*) p="${p#*:}" ;; esac
  fi
  jf="$(journal_all_file)"; [ -s "$jf" ] || jf=/dev/null
  now="$(if [ -n "${DEPLOYS_NOW:-}" ] && [ "${DEPLOYS_TESTING:-}" = 1 ]; then echo "$DEPLOYS_NOW"; else date +%s; fi)"
  data="$(shipped_from "$now" "$days" "$p" < "$jf")"
  # A name per deploy, made here so the page and `deploys release-name` agree.
  local names="{}" k
  while IFS= read -r k; do
    [ -n "$k" ] || continue
    names="$(jq -c --arg k "$k" --arg n "$(release_name_of "$k")" '. + {($k): $n}' <<<"$names")"
  done < <(jq -r '.deploys[] | (.sha // .deployId // .at)' <<<"$data")
  page="$(jq -r --arg title "$title" --argjson names "$names" --rawfile shots "$t" '
    def esc: tostring | gsub("[\\x00-\\x1f\\x7f]"; " ") | @html;
    "<!doctype html>\n<html lang=\"en\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n<title>\($title | esc)</title></head>\n<body>\n<h1>\($title | esc)</h1>",
    ($shots | rtrimstr("\n") | select(. != "")),
    (if (.deploys | length) == 0 then "<p>Nothing new in the last \(.days) days.</p>" else
      (.deploys[] | "<section>\n<h2>\($names[(.sha // .deployId // .at)] // "Release" | esc) <small>\(.at[0:10])</small></h2>\n<ul>",
        (.prs[] | "<li>\(.title | esc)</li>"), "</ul>\n</section>") end),
    "</body></html>"' <<<"$data")"
  if [ -n "$out" ]; then
    printf '%s\n' "$page" | atomic_write "$out" || die "$out could not be written"
  fi
  if [ "${json:-0}" = 1 ]; then jq -c --arg o "$out" --argjson s "$shots" '{project: $ARGS.positional[0], days, deploys: (.deploys | length), prs, pictures: ($s == 1), out: (if $o == "" then null else $o end)}' --args "$p" <<<"$data"
  elif [ -n "$out" ]; then echo "Wrote $out ($(jq -r '.prs' <<<"$data") pull requests in $(jq -r '.deploys | length' <<<"$data") deploys). Nothing was uploaded."
  else printf '%s\n' "$page"; fi
}
