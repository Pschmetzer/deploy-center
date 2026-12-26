#!/bin/bash
# Debug symbols of the app, so a crash report can still be read after build/ is gone. Used by build.sh and release.sh.
#   scripts/dsym.sh merge <name> <out-dir> <slice binary>...   joins each <slice>.dSYM into <out-dir>/<name>.dSYM
#   scripts/dsym.sh zip <dir with .dSYM> <out.zip>             packs them (macOS: lipo, ditto)
set -euo pipefail
die() { echo "dsym.sh: $*" >&2; exit 1; }
case "${1:-}" in
  merge)
    [ $# -ge 4 ] || die "merge needs <name> <out-dir> <slice>..."
    name="$2" out="$3/$2.dSYM"; shift 3
    dwarfs=()
    for slice in "$@"; do
      f="$slice.dSYM/Contents/Resources/DWARF/$(basename "$slice")"
      [ -f "$f" ] || die "no debug symbols at $f"
      dwarfs+=("$f")
    done
    rm -rf "$out"; mkdir -p "$out/Contents/Resources/DWARF"
    cp "$1.dSYM/Contents/Info.plist" "$out/Contents/Info.plist"
    lipo -create "${dwarfs[@]}" -output "$out/Contents/Resources/DWARF/$name"
    ;;
  zip)
    [ $# -eq 3 ] || die "zip needs <dir> <out.zip>"
    ls -d "$2"/*.dSYM >/dev/null 2>&1 || die "no .dSYM in $2"
    mkdir -p "$(dirname "$3")"; rm -f "$3"
    ditto -c -k "$2" "$3"
    ;;
  *) die "usage: dsym.sh merge|zip ..." ;;
esac
