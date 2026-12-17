# shellcheck shell=bash
# lib/ghcache.sh: GitHub reads that remember the ETag of the last answer, sourced by deploys.
# An answer that did not change comes back as "304 Not Modified", which GitHub does not count against the hourly
# budget: the branch heads, read for every repo at every refresh, then cost nothing while nobody pushes.
# The answers are kept in DEPLOYS_ETAG_DIR (with_heads makes it: $CONFIG_DIR/etag; one answer per path, untouched
# ones go after a week); without that folder, a plain gh api.

# gh_etag <path>: the body on stdout, as `gh api <path>` prints it; gh's error on stderr and exit 1 when it fails.
gh_etag() {
  local d="${DEPLOYS_ETAG_DIR:-}" f et="" out st code l tag="" body="" rc=0
  if [ -z "$d" ] || [ ! -d "$d" ]; then gh api "$1"; return; fi
  cache_name_v f "$1"; f="$d/$f"
  # One file per answer: the ETag on the first line, the body after it, written with one mv (two files could pair an old body
  # with a new ETag when two runs overtook each other, and every 304 then gave the old answer).
  if [ -s "$f.cache" ]; then IFS= read -r et < "$f.cache" || true; fi
  # The raw answer and gh's stderr in files of this process (the app and a command of yours can read one path at the same
  # moment: with one file, a half body and its ETag could land in .body); both are read into variables and removed below.
  out="$f.out.$$"
  # gh's stderr is kept apart: a 304 is no error for us ("gh: HTTP 304" would be), the rest is passed on.
  if [ -n "$et" ]; then gh api -i -H "If-None-Match: $et" "$1" > "$out" 2> "$out.e" || rc=$?
  else gh api -i "$1" > "$out" 2> "$out.e" || rc=$?; fi
  local err=""; IFS= read -r -d '' err < "$out.e" || true
  IFS= read -r st < "$out" || st=""
  case "$st" in
    HTTP/*)
      code="${st#* }"; code="${code%% *}"
      {
        IFS= read -r l || true
        while IFS= read -r l; do
          l="${l%$'\r'}"; [ -n "$l" ] || break
          case "$l" in [Ee][Tt][Aa][Gg]:*) tag="${l#*:}"; tag="${tag# }" ;; esac
        done
        IFS= read -r -d '' body || true
      } < "$out"
      ;;
    # A gh that leaves the headers out (an old one, a stand-in in the tests): the output is the body.
    *) IFS= read -r -d '' body < "$out" || true; rm -f "$out" "$out.e"; printf '%s' "$body"; printf '%s' "$err" >&2; return "$rc" ;;
  esac
  rm -f "$out" "$out.e"
  case "$code" in
    304)
      # Unchanged: the answer kept from last time. When the file went in between (the weekly clean-up), or holds no body,
      # nothing is known: ask again without the ETag instead of answering with an empty body.
      { IFS= read -r l || true; IFS= read -r -d '' body || true; } < "$f.cache" 2>/dev/null || body=""
      if [ -z "$body" ]; then rm -f "$f.cache"; gh api "$1"; return; fi
      printf '%s' "$body"; return 0 ;;
    2??)
      printf '%s' "$body"
      if [ -n "$tag" ]; then
        { printf '%s\n' "$tag"; printf '%s' "$body"; } > "$f.cache.$$" 2>/dev/null && mv -f "$f.cache.$$" "$f.cache" 2>/dev/null || rm -f "$f.cache.$$"
      fi
      return 0 ;;
  esac
  # An error: gh's message on stderr and GitHub's body on stdout, as gh api prints them.
  printf '%s' "$body"; printf '%s' "$err" >&2
  [ "$rc" != 0 ] || rc=1
  return "$rc"
}
par_fn gh_etag
