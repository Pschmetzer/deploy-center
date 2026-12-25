# shellcheck shell=bash
# lib/selfupdate.sh - `deploys self-update --check`: asks the release feed which version is newest and says
# whether this one is behind. It only checks and prints: it downloads no tarball and changes no file; the update
# itself is one command it prints (install.sh, or brew, or docker pull, depending on where this copy came from).
# Sourced by deploys.
#
#   deploys self-update --check [--json]
#     exit 0 up to date (or newer than the release feed), 10 an update is available, 1 the feed could not be read
#   DEPLOYS_UPDATE_BASE  where releases are listed (default: the GitHub releases; file://... in tests). Like
#                        install.sh's DEPLOYS_INSTALL_BASE. The proxy variables of curl (HTTPS_PROXY ...) are honoured.

SELFUPDATE_DEFAULT_BASE="https://github.com/Pschmetzer/deploy-center/releases"

# selfupdate_newer <a> <b>: 0 when version a is higher than b (numbers x.y.z, compared one by one; no sort -V on macOS 12).
selfupdate_newer() {
  local a="$1" b="$2" i x y
  for i in 1 2 3; do
    x="$(printf '%s' "$a" | cut -d. -f"$i")"; y="$(printf '%s' "$b" | cut -d. -f"$i")"
    x="${x%%[!0-9]*}"; y="${y%%[!0-9]*}"   # "4-beta", "2rc1": the number in front of the first other character
    x="${x:-0}"; y="${y:-0}"
    [ "$x" -gt "$y" ] && return 0
    [ "$x" -lt "$y" ] && return 1
  done
  return 1
}

# In a container (Docker writes /.dockerenv, Podman /run/.containerenv).
selfupdate_in_container() { [ -f /.dockerenv ] || [ -f /run/.containerenv ]; }

# How this copy was installed, and the command that updates THIS copy (not a second one elsewhere on PATH).
# Only the printing depends on it. selfupdate_how [<folder of deploys>] (default: where this script lives).
selfupdate_how() {
  local d="${1:-}" inst="curl -fsSL https://deploycenter.app/install.sh | sh" p
  [ -n "$d" ] || d="$(script_dir "$SELF" 2>/dev/null)"
  case "$d" in
    */Cellar/*|*/homebrew/*|*/Homebrew/*|*/linuxbrew/*) echo "brew upgrade deploys" ;;
    # The copy inside the Mac app is replaced with the app (Sparkle); install.sh would add a second one.
    *.app/Contents/Resources|*.app/Contents/Resources/*) echo "update the Deploy Center app (Check for Updates … in its menu); it brings this copy along" ;;
    *)
      if [ "$d" = /usr/local/bin ] && selfupdate_in_container; then
        echo "docker pull (the image tag you run), then start a new container"; return
      fi
      # install.sh puts deploys in <prefix>/lib/deploys: the same prefix again, or the update lands in ~/.local
      # while this copy stays first on PATH.
      case "$d" in
        */lib/deploys)
          p="${d%/lib/deploys}"
          if [ "$p" = "${HOME:-}/.local" ]; then echo "$inst"
          else case "$p" in *[!A-Za-z0-9._/-]*) p="'${p//\'/\'\\\'\'}'" ;; esac; echo "$inst -s -- --prefix $p"; fi ;;
        *) echo "$inst" ;;
      esac ;;
  esac
}

# selfupdate_latest <seconds> <tries>: the newest CLI version of the release list, or nothing.
selfupdate_latest() {
  local base="${DEPLOYS_UPDATE_BASE:-$SELFUPDATE_DEFAULT_BASE}" sums latest ra=()
  # --retry-all-errors: without it curl tries again only after a time-out or a 5xx of a few kinds; with it also after
  # a refused connection or a reset (only where this curl knows the option: from 7.71).
  curl --help all 2>/dev/null | grep -q -- '--retry-all-errors' && ra=(--retry-all-errors)
  sums="$(curl -fsSL --proto '=https,file' --proto-redir '=https' --connect-timeout "$1" --max-time "$(($1 * 3))" --retry "$2" ${ra[@]+"${ra[@]}"} \
    "$base/latest/download/checksums.txt" 2>/dev/null)" || sums=""
  latest="$(printf '%s\n' "$sums" | sed -n 's/^[0-9a-f]\{64\}  deploys-cli-\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)\.tar\.gz$/\1/p')"
  # Exactly one CLI tarball, as install.sh requires: two lines (a release put together by hand) is no answer.
  [ "$(printf '%s\n' "$latest" | grep -c .)" -le 1 ] || latest=""
  printf '%s' "$latest"
}

# selfupdate_hint: one line on stderr when a newer release is out, for `--version` and `doctor`. Only for a person at
# a terminal; the release list is asked at most once a day. DEPLOYS_UPDATE_HINT=off: never (always: also without a
# terminal, for tests). Never fails and never writes to stdout.
selfupdate_hint() {
  case "${DEPLOYS_UPDATE_HINT:-}" in
    off) return 0 ;;
    always) ;;
    *) [ -t 2 ] && [ -z "${DEPLOYS_TESTING:-}" ] || return 0 ;;
  esac
  command -v curl >/dev/null 2>&1 || return 0
  local lf="$CONFIG_DIR/latest.json" tried="$CONFIG_DIR/latest.tried" cur latest="" n re='"latest":"([0-9]+\.[0-9]+\.[0-9]+)"'
  cur="$(deploys_version)"
  [[ "$cur" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || return 0
  # No jq here: doctor runs without it.
  [ -s "$lf" ] && [[ "$(cat "$lf" 2>/dev/null)" =~ $re ]] && latest="${BASH_REMATCH[1]}"
  # The attempt has its own file: a failed one must not make the last answer look fresh.
  if [ ! -e "$tried" ] || [ "$(( $(date +%s) - $(mtime "$tried" 2>/dev/null || echo 0) ))" -ge 86400 ]; then
    mkdir -p "$CONFIG_DIR" 2>/dev/null && : > "$tried" 2>/dev/null || return 0
    n="$(selfupdate_latest 1 0)"
    if [ -n "$n" ]; then
      latest="$n"; printf '{"latest":"%s","at":%s}\n' "$n" "$(date +%s)" | atomic_write "$lf" 2>/dev/null || true
    fi
  fi
  [ -n "$latest" ] && selfupdate_newer "$latest" "$cur" || return 0
  echo "A newer deploys is out: $latest (this is $cur). To update: $(selfupdate_how)" >&2
  return 0
}

selfupdate_main() {
  # --json is a global option of deploys (it is removed from the arguments and sets $json before this runs).
  local check=0 a
  json="${json:-0}"
  shift   # "self-update"
  for a in "$@"; do
    case "$a" in
      --check) check=1 ;;
      --json) json=1 ;;
      -h|--help) echo "Usage: deploys self-update --check [--json]   (only checks and prints; it installs nothing)"; return 0 ;;
      *) echo "Usage: deploys self-update --check [--json]" >&2; return 2 ;;
    esac
  done
  [ "$check" = 1 ] || { echo "Usage: deploys self-update --check [--json]   (this command only checks; it never installs)" >&2; return 2; }
  local base="${DEPLOYS_UPDATE_BASE:-$SELFUPDATE_DEFAULT_BASE}" cur latest err
  cur="$(deploys_version)"
  latest="$(selfupdate_latest 10 2)"
  local lf="$CONFIG_DIR/latest.json" known=""
  if [ -z "$latest" ]; then
    err="could not read the latest release from $base (offline, behind a proxy that blocks it, or no CLI release yet)"
    # The last answer that was read, so offline there is still "last checked 3 days ago: 0.17.1".
    if [ -s "$lf" ]; then
      known="$(jq -r 'select(.latest and .at) | "\(.latest) \(((now - .at) / 86400) | floor)"' "$lf" 2>/dev/null)" || known=""
    fi
    if [ "$json" = 1 ]; then
      jq -nc --arg c "$cur" --arg e "$err" --arg k "$known" '{current:$c, latest:null, update:null, error:$e}
        + (if $k == "" then {} else {lastKnown:{latest:($k | split(" ")[0]), daysAgo:($k | split(" ")[1] | tonumber)}} end)'
    else echo "Error: $err. Running: deploys $cur" >&2
      [ -z "$known" ] || echo "Last checked ${known#* } day(s) ago: the latest release was ${known%% *}." >&2; fi
    return 1
  fi
  # Remembered for the next offline check (only the version and the time).
  printf '{"latest":"%s","at":%s}\n' "$latest" "$(date +%s)" | atomic_write "$lf" 2>/dev/null || true
  if ! printf '%s' "$cur" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    # unknown or a development version: nothing to compare, so no claim either way
    if [ "$json" = 1 ]; then jq -nc --arg c "$cur" --arg l "$latest" '{current:$c, latest:$l, update:null, error:null}'
    else echo "This copy says its version is '$cur', so it cannot be compared. The latest release is $latest."; fi
    return 0
  fi
  local how news; how="$(selfupdate_how)"
  if selfupdate_newer "$latest" "$cur"; then
    # what the update brings (IDEEN-21-cli-b #10): after updating, `whatsnew --since` shows every section since this one
    news="deploys whatsnew --since $cur"
    if [ "$json" = 1 ]; then jq -nc --arg c "$cur" --arg l "$latest" --arg h "$how" --arg w "$news" '{current:$c, latest:$l, update:true, command:$h, whatsnew:$w, error:null}'
    else echo "Update available: $cur -> $latest"; echo "To update: $how"; echo "Then what changed: $news"; fi
    return 10
  fi
  if [ "$json" = 1 ]; then jq -nc --arg c "$cur" --arg l "$latest" '{current:$c, latest:$l, update:false, error:null}'
  else echo "deploys $cur is up to date (latest release: $latest)."; fi
  return 0
}
