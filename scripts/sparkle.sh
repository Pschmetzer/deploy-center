#!/usr/bin/env bash
# Fetches Sparkle's prebuilt release into vendor/ (not tracked) and prints the folder.
# Pinned to one version and its SHA-256 (the digest GitHub lists for the release asset).
# The tarball is cached and checked again on every use; a mismatch is never used.
#   scripts/sparkle.sh            prints e.g. vendor/Sparkle-2.10.1 (has Sparkle.framework and bin/)
#   scripts/sparkle.sh --latest   is the pinned version still the newest release? Exit 1 when there is a newer one, 2 when it
#                                 could not be asked. Downloads and changes nothing.
set -euo pipefail
cd "$(dirname "$0")/.."

SPARKLE_VERSION=2.10.1
SPARKLE_SHA256=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
url="https://github.com/sparkle-project/Sparkle/releases/download/${SPARKLE_VERSION}/Sparkle-${SPARKLE_VERSION}.tar.xz"
# On a Mac one checked tarball serves every worktree (the SHA-256 is compared on every use).
tarball="vendor/Sparkle-${SPARKLE_VERSION}.tar.xz"
if [ "$(uname -s)" = Darwin ]; then
  cache="${SPARKLE_CACHE:-$HOME/Library/Caches/deploy-center-build}"
  ! mkdir -p "$cache" 2>/dev/null || tarball="$cache/Sparkle-${SPARKLE_VERSION}.tar.xz"
fi
dir="vendor/Sparkle-${SPARKLE_VERSION}"
die() { echo "sparkle.sh: $*" >&2; exit 1; }
sha_of() { shasum -a 256 "$1" | cut -d' ' -f1; }

if [ "${1:-}" = --latest ]; then
  # The release page's own redirect (…/releases/tag/2.10.1): no API, no login.
  tag="$(curl -sS --proto '=https' --max-time 20 -o /dev/null -w '%{redirect_url}' https://github.com/sparkle-project/Sparkle/releases/latest)" || tag=""
  tag="${tag##*/tag/}"; tag="${tag#v}"
  [[ "$tag" =~ ^[0-9]+(\.[0-9]+)+$ ]] || { echo "sparkle.sh: the newest Sparkle release could not be read" >&2; exit 2; }
  if [ "$tag" = "$SPARKLE_VERSION" ]; then echo "Sparkle $SPARKLE_VERSION is the newest release."; exit 0; fi
  if [ "$(printf '%s\n%s\n' "$tag" "$SPARKLE_VERSION" | sort -t. -k1,1n -k2,2n -k3,3n | tail -n 1)" = "$SPARKLE_VERSION" ]; then echo "Sparkle $SPARKLE_VERSION is newer than the release marked latest ($tag)."; exit 0; fi
  echo "Sparkle $tag is out, $SPARKLE_VERSION is pinned. Read what it fixes: https://github.com/sparkle-project/Sparkle/releases/tag/$tag and https://github.com/sparkle-project/Sparkle/security/advisories"
  exit 1
fi
[ "$#" = 0 ] || die "unknown option: $1"

mkdir -p vendor
if [ ! -f "$tarball" ] || [ "$(sha_of "$tarball")" != "$SPARKLE_SHA256" ]; then
  rm -rf "$tarball" "$dir"
  echo "Downloading Sparkle $SPARKLE_VERSION …" >&2
  curl -fsSL --proto '=https' --connect-timeout 15 --max-time 300 --retry 3 --retry-all-errors -o "$tarball.part.$$" "$url" || die "could not download $url"
  got="$(sha_of "$tarball.part.$$")"
  [ "$got" = "$SPARKLE_SHA256" ] || { rm -f "$tarball.part.$$"; die "Sparkle download has SHA-256 $got, expected $SPARKLE_SHA256"; }
  mv "$tarball.part.$$" "$tarball"
fi
# Unpacked once per verified tarball; the stamp names the tarball it came from.
if [ "$(cat "$dir/.sha256" 2>/dev/null)" != "$SPARKLE_SHA256" ]; then
  rm -rf "$dir"; mkdir -p "$dir"
  tar -xJf "$tarball" -C "$dir"
  [ -d "$dir/Sparkle.framework" ] && [ -x "$dir/bin/sign_update" ] || die "unexpected Sparkle archive"
  echo "$SPARKLE_SHA256" > "$dir/.sha256"
fi
echo "$dir"
