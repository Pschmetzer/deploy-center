#!/bin/bash
# The .dmg of a release: the app next to a link to Programme/Applications, so it is dragged there and not run from
# Downloads (where Sparkle cannot update it). Used by release.sh; needs macOS (hdiutil, ditto, codesign, xcrun).
#   scripts/make-dmg.sh <App.app> <out.dmg> [<signing identity> [<notarytool profile>]]
# With an identity the image is signed, with a profile also notarized and stapled. Any failure removes <out.dmg>.
set -euo pipefail
[ $# -ge 2 ] || { echo "usage: make-dmg.sh <App.app> <out.dmg> [identity [notary profile]]" >&2; exit 2; }
app="$1" out="$2" identity="${3:-}" profile="${4:-}"
[ -d "$app" ] || { echo "make-dmg.sh: no app at $app" >&2; exit 1; }

stage="$(mktemp -d)"; done_=""
cleanup() { rm -rf "$stage"; [ -n "$done_" ] || rm -f "$out"; }
trap cleanup EXIT

ditto "$app" "$stage/$(basename "$app")"
ln -s /Applications "$stage/Applications"
rm -f "$out"
hdiutil create -volname "Deploy Center" -srcfolder "$stage" -fs HFS+ -format UDZO -ov "$out" >/dev/null
if [ -n "$identity" ] && [ "$identity" != "-" ]; then
  codesign --force --timestamp --sign "$identity" "$out"
  if [ -n "$profile" ]; then
    answer="$(xcrun notarytool submit "$out" --keychain-profile "$profile" --wait --timeout "${DMG_NOTARY_TIMEOUT:-30m}" --output-format json)"
    case "$(printf '%s' "$answer" | jq -r .status)" in
      Accepted) ;;
      *) echo "make-dmg.sh: Apple did not accept $(basename "$out"): $answer" >&2; exit 1 ;;
    esac
    xcrun stapler staple "$out" >/dev/null
  fi
fi
done_=1
echo "$out"
