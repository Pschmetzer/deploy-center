# shellcheck shell=bash
# lib/x-shot-diff.sh — `deploys shot-diff`: a picture of the live page next to a preview or an earlier one, and how much differs.
#
#   deploys shot-diff <project|url> [<other url> | --preview] [--mobile] [--no-save] [--json]
#
# The picture is what a browser already on this Mac (Chrome, Chromium, Edge or Brave; CHROME_PATH names another) draws
# headless in a 1280x1600 window, with a throwaway profile: never yours, so nothing is signed in. It is the top of the
# page, not the whole of it. --mobile draws it 390 pixels wide as a phone (its user agent): Chrome makes no window
# narrower than 500, so a 500 wide window is zoomed to 390 points; these pictures are kept apart from the desktop ones.
# With a second address (or --preview: the newest ready preview) that one is compared with
# live. Without one, live is compared with the picture saved by the last such run, which this run then replaces
# (--no-save keeps it). The comparison counts differing pixels with sips and perl, both part of macOS. A page that did
# not load, asks for a sign-in, is blank or has another picture size is said to be so, never "no difference". The
# pictures stay on this Mac in shots/ of the config folder. It only informs.
# Sourced by deploys; uses probe_sites, x_all_json, with_timeout, trap_fn, CONFIG_DIR, SELF, die, die_usage, json.
# x-command: shot-diff | pictures of the live page and a preview (or the last picture), and how much differs | deploys shot-diff <project|url> [<other url>|--preview] [--mobile] [--no-save] [--json]

SHOT_PHONE_AGENT='Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1'

shot_browser() {
  local b
  if [ -n "${CHROME_PATH:-}" ]; then [ -x "$CHROME_PATH" ] && printf '%s' "$CHROME_PATH"; return; fi
  for b in "Google Chrome" "Chromium" "Microsoft Edge" "Brave Browser"; do
    local p; for p in "/Applications/$b.app/Contents/MacOS/$b" "$HOME/Applications/$b.app/Contents/MacOS/$b"; do
      [ -x "$p" ] && { printf '%s' "$p"; return 0; }
    done
  done
  return 1
}

# shot_host <url>: the host, lower case, without "www.".
shot_host() { printf '%s' "$1" | sed -E 's#^[A-Za-z]+://([^/?\#]*@)?([^/?\#]*).*#\2#' | tr '[:upper:]' '[:lower:]' | sed 's/^www\.//'; }
# shot_public <url>: the address without its query, which can hold a bypass or share token.
shot_public() { printf '%s' "${1%%\?*}"; }

# shot_take <browser> <url> <png> <work dir> [<mobile 0|1>]: the picture. 1 and the reason on stdout when the page is not there.
shot_take() {
  local b="$1" url="$2" png="$3" w="$4" meta code final type login='/(log-?in|sign-?in|sso|sso-api)([/?]|$)'
  local size=1280,1600 agent=()
  rm -rf "$w"; mkdir -p "$w/profile"
  if [ "${5:-0}" = 1 ]; then
    size=500,1082; agent=(-A "$SHOT_PHONE_AGENT")
    # 500 / 390 as Chrome's zoom level (1.2 to the power of it)
    mkdir -p "$w/profile/Default"; echo '{"partition":{"default_zoom_level":{"x":1.3626}}}' > "$w/profile/Default/Preferences"
  fi
  meta="$(curl -sS -L ${agent[@]+"${agent[@]}"} --max-time 30 -o "$w/body" -w '%{http_code}\n%{url_effective}\n%{content_type}' "$url" 2>/dev/null)" ||
    { echo "did not load (no answer, refused or timed out)"; return 1; }
  { IFS= read -r code; IFS= read -r final; IFS= read -r type || true; } <<<"$meta"
  case "$code" in 401|403) echo "asks for a sign-in (HTTP $code)"; return 1 ;; 2??) ;; *) echo "answered HTTP $code"; return 1 ;; esac
  [ "$(shot_host "$url")" = "$(shot_host "$final")" ] || { echo "leads to another site, $(shot_host "$final") (a sign-in page?)"; return 1; }
  if [[ "$(shot_public "$final")" =~ $login ]] && ! [[ "$(shot_public "$url")" =~ $login ]]; then echo "leads to a sign-in page"; return 1; fi
  case "$type" in ''|*html*) ;; *) echo "is not a web page (${type%%;*})"; return 1 ;; esac
  [ -s "$w/body" ] || { echo "sent an empty answer"; return 1; }
  with_timeout 60 "$b" --headless=new --user-data-dir="$w/profile" --no-first-run \
    --no-default-browser-check --use-mock-keychain --disable-extensions --disable-sync --disable-background-networking \
    --hide-scrollbars --force-device-scale-factor=1 --window-size="$size" --virtual-time-budget=8000 ${agent[@]+"--user-agent=$SHOT_PHONE_AGENT"} \
    --screenshot="$w/shot.png" --dump-dom "$url" >"$w/dom" 2>/dev/null </dev/null || { echo "could not be drawn (the browser failed or took too long)"; return 1; }
  [ -s "$w/shot.png" ] && [ -s "$w/dom" ] && ! grep -q 'class="neterror"\|chrome-error://' "$w/dom" || { echo "did not load in the browser"; return 1; }
  # Without the scripts: their text may name a password field that the page does not show.
  ! perl -0777 -pe 's/<script\b.*?<\/script>//gsi' "$w/dom" | grep -qiE '<input[^>]*type="?password' ||
    { echo "shows a sign-in form (it has a password field), not the site"; return 1; }
  mv "$w/shot.png" "$png"
}

# shot_compare <a.png> <b.png> <work dir>: "same-size <differing> <total> <w> <h>", "size <wxh> <wxh>" or "blank a|b".
shot_compare() {
  sips -s format bmp "$1" --out "$3/a.bmp" >/dev/null 2>&1 && sips -s format bmp "$2" --out "$3/b.bmp" >/dev/null 2>&1 || return 1
  perl -e '
    sub img { open my $f, "<:raw", shift or die; local $/; my $d = <$f>;
      my $off = unpack("V", substr($d, 10, 4)); my ($w, $h) = unpack("l<l<", substr($d, 18, 8)); my $n = unpack("v", substr($d, 28, 2)) / 8;
      die "format" unless $n == 3 || $n == 4;
      my @r = map { my $r = substr($d, $off + $_ * (int(($w * $n + 3) / 4) * 4), $w * $n); $n == 4 ? join("", unpack("(a3 x)*", $r)) : $r } 0 .. abs($h) - 1;
      @r = reverse @r if $h > 0;
      return ($w, abs($h), \@r) }
    sub blank { my $r = shift; my $line = substr($r->[0], 0, 3) x (length($r->[0]) / 3); !grep { $_ ne $line } @$r }
    my @a = img($ARGV[0]); my @b = img($ARGV[1]);
    if (blank($a[2])) { print "blank a\n"; exit } if (blank($b[2])) { print "blank b\n"; exit }
    if ($a[0] != $b[0] || $a[1] != $b[1]) { print "size $a[0]x$a[1] $b[0]x$b[1]\n"; exit }
    my $diff = 0;
    for my $i (0 .. $a[1] - 1) { next if $a[2][$i] eq $b[2][$i]; $diff += grep { $_ ne "\0\0\0" } unpack("(a3)*", $a[2][$i] ^ $b[2][$i]) }
    print "same-size $diff ", $a[0] * $a[1], " $a[0] $a[1]\n"' "$3/a.bmp" "$3/b.bmp" 2>/dev/null
}

x_shot_diff_main() {
  local usage="Usage: deploys shot-diff <project|url> [<other url>|--preview] [--mobile] [--no-save] [--json]"
  local what="" other="" preview=0 save=1 mobile=0
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --preview) preview=1 ;;
      --mobile) mobile=1 ;;
      --no-save) save=0 ;;
      -h|--help) echo "$usage"; return 0 ;;
      -*) die_usage "Unknown option $1. $usage" ;;
      *) if [ -z "$what" ]; then what="$1"; elif [ -z "$other" ]; then other="$1"; else die_usage "$usage"; fi ;;
    esac
    shift
  done
  [ -n "$what" ] || die_usage "$usage"
  [ -z "$other" ] || [ "$preview" = 0 ] || die_usage "Either a second address or --preview. $usage"
  case "$other" in ''|http://*|https://*) ;; *) die_usage "The second argument is an address (https://...). $usage" ;; esac

  local all rows pl="" nm="" url="" key b t dir label
  case "$what" in
    http://*|https://*) url="$what"; label="$(shot_public "$what")"; key="$(shot_public "${what#*://}")"; key="${key%/}" ;;
    *) all="$(x_all_json)" || true
       jq -e 'type == "array"' <<<"$all" >/dev/null 2>&1 || die "Could not read the projects (deploys list)"
       rows="$(probe_sites "$all" 0 "$what")"
       [ -n "$rows" ] || die "No production address for $what. The projects: deploys list"
       [ "$(wc -l <<<"$rows")" -eq 1 ] || die "Several projects are called $what; name it <platform>:$what"
       IFS=$'\x1f' read -r pl nm url <<<"$rows"; label="$pl:$nm"; key="$pl-$nm" ;;
  esac
  if [ "$preview" = 1 ]; then
    [ -n "$pl" ] || die_usage "--preview needs a project name. $usage"
    other="$("$SELF" "$pl" previews "$nm" 2>/dev/null | jq -r '[.[] | select(.phase == "ready" and ((.url // "") != ""))] | sort_by(-(.at // 0)) | .[0].url // ""' 2>/dev/null)" || other=""
    [ -n "$other" ] || die "No ready preview for $label (or $pl has none). Give its address instead."
    case "$other" in http://*|https://*) ;; *) other="https://$other" ;; esac
  fi
  b="$(shot_browser)" || { shot_fail "$label" "${json:-0}" "no browser found (Chrome, Chromium, Edge or Brave; or set CHROME_PATH)"; return 1; }
  dir="$CONFIG_DIR/shots/$(printf '%s' "$key" | tr -c 'A-Za-z0-9._-' '-')"
  [ "$mobile" = 0 ] || { dir="$dir/mobile"; label="$label (phone)"; }
  (umask 077; mkdir -p "$dir") || die "Could not make $dir"
  t="$(mktemp -d)" || die "Could not make a temporary folder"
  trap_fn exit_rmrf "$t"

  local why state="" px=null total=null size=null a_png="$dir/live.png" b_png="" b_url="" against="" when=""
  rm -f "$dir/live.png" "$dir/preview.png"
  why="$(umask 077; shot_take "$b" "$url" "$a_png" "$t/w" "$mobile")" || { shot_fail "$label" "${json:-0}" "live $why"; return 1; }
  if [ -n "$other" ]; then
    against=preview; b_url="$other"; b_png="$dir/preview.png"
    why="$(umask 077; shot_take "$b" "$other" "$b_png" "$t/w" "$mobile")" || { shot_fail "$label" "${json:-0}" "the other page $why"; return 1; }
  elif [ -f "$dir/saved.png" ]; then
    against=saved; b_png="$dir/saved.png"; when="$(date -r "$b_png" '+%Y-%m-%d %H:%M' 2>/dev/null)" || when=""
  fi

  if [ -z "$b_png" ]; then
    state=first
    # A blank page is not worth keeping: the next run would call another blank one "no difference".
    why="$(shot_compare "$a_png" "$a_png" "$t")" || why=""
    case "$why" in same-size*) ;; *) shot_fail "$label" "${json:-0}" "the live picture is blank (one colour): the page did not render"; return 1 ;; esac
  else
    why="$(shot_compare "$a_png" "$b_png" "$t")" || why=""
    local k x y w h; read -r k x y w h <<<"$why" || true
    case "$k" in
      same-size) px="$x"; total="$y"; size="{\"width\":$w,\"height\":$h}"
        if [ "$x" = 0 ]; then state=same; else state=different; fi ;;
      size) shot_fail "$label" "${json:-0}" "the pictures have different sizes ($x and $y), so they are not compared"
        [ "$against" != saved ] || [ "$save" = 0 ] || mv "$a_png" "$dir/saved.png"; return 1 ;;
      blank) shot_fail "$label" "${json:-0}" "the $(if [ "$x" = a ]; then echo live; else echo other; fi) picture is blank (one colour): the page did not render"; return 1 ;;
      *) shot_fail "$label" "${json:-0}" "the pictures could not be read (sips)"; return 1 ;;
    esac
  fi
  # The saved picture moves to previous.png, so that both paths in the report stay what was compared.
  if [ -z "$other" ] && [ "$save" = 1 ]; then
    [ "$against" != saved ] || { mv "$dir/saved.png" "$dir/previous.png"; b_png="$dir/previous.png"; }
    cp "$a_png" "$dir/saved.png"
  fi

  if [ "${json:-0}" = 1 ]; then
    jq -nc --arg p "$label" --arg s "$state" --arg ag "$against" --arg u "$(shot_public "$url")" --arg a "$a_png" --arg ou "$(shot_public "$b_url")" --arg bp "$b_png" --arg wh "$when" \
      --argjson px "$px" --argjson total "$total" --argjson size "$size" --argjson saved "$save" '
      def n: if . == "" then null else . end;
      {project: $p, state: $s, comparedWith: ($ag | n), live: {url: $u, picture: $a},
       other: (if $bp == "" then null else {url: ($ou | n), picture: $bp, takenAt: ($wh | n)} end),
       size: $size, differentPixels: $px, pixels: $total, percent: (if $px == null then null else ($px * 1000000 / $total | round) / 10000 end), saved: ($ag != "preview" and $saved == 1)}'
    return 0
  fi
  case "$state" in
    first) if [ "$save" = 1 ]; then echo "$label: first picture saved, nothing to compare with yet. Run it again after the next deploy."
           else echo "$label: no saved picture to compare with."; fi ;;
    same) echo "$label: no difference in the top $(if [ "$mobile" = 1 ]; then echo "390 pixel wide part"; else echo "1280x1600 pixels"; fi) ($(if [ "$against" = preview ]; then echo "live and preview"; else echo "against the picture of $when"; fi))." ;;
    different) echo "$label: $(awk -v d="$px" -v n="$total" 'BEGIN { p = d * 100 / n; if (p < 0.01) print "less than 0.01"; else printf "%.2f", p }')% of the pixels differ ($px of $total, $(if [ "$against" = preview ]; then echo "live and preview"; else echo "against the picture of $when"; fi))." ;;
  esac
  echo "  live:  $a_png"
  [ -z "$b_png" ] || echo "  other: $b_png"
}

# shot_fail <label> <json 0|1> <reason>
shot_fail() {
  if [ "$2" = 1 ]; then jq -nc --arg p "$1" --arg r "$3" '{project: $p, state: "not-compared", reason: $r}'
  else echo "$1: not compared, $3." >&2; fi
}
