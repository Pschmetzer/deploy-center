#!/bin/bash
# The hand checks of integrations/VERIFY.md in one command, on a release zip or an app: checksum, signature and seal, Hardened Runtime,
# no debugging entitlement, architectures, notarization ticket and Gatekeeper. release.sh uses the same checks before the upload.
#   scripts/verify-app.sh "Deploy Center.app"
#   scripts/verify-app.sh DeployCenter-0.17.1-universal.zip --sha256 <hex>        (or --sha256-file <file with the hex first>)
# Options:
#   --archs "arm64 x86_64"   the architectures the binary must hold (default: arm64 x86_64; "any" skips the check)
#   --skip-gatekeeper        no spctl assessment (an app that is not notarized yet)
#   --skip-ticket            no stapler validate (before the ticket is stapled)
# One line per check ("ok" or "FAIL"), exit 1 when one failed, 2 on a wrong call or when the tools are not there (macOS only).
set -uo pipefail
usage() { sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
target="" want_sha="" archs="arm64 x86_64" gk=1 ticket=1
while [ $# -gt 0 ]; do
  case "$1" in
    --sha256) [ $# -ge 2 ] || { usage >&2; exit 2; }; want_sha="$2"; shift ;;
    --sha256-file) [ $# -ge 2 ] && [ -f "$2" ] || { echo "verify-app: --sha256-file needs a file" >&2; exit 2; }; want_sha="$(awk '{print $1; exit}' "$2")"; shift ;;
    --archs) [ $# -ge 2 ] || { usage >&2; exit 2; }; archs="$2"; shift ;;
    --skip-gatekeeper) gk=0 ;;
    --skip-ticket) ticket=0 ;;
    -h|--help) usage; exit 0 ;;
    -*) usage >&2; echo "verify-app: unknown option $1" >&2; exit 2 ;;
    *) [ -z "$target" ] || { echo "verify-app: one app or zip at a time" >&2; exit 2; }; target="$1" ;;
  esac
  shift
done
[ -n "$target" ] || { usage >&2; exit 2; }
[ -e "$target" ] || { echo "verify-app: no such file: $target" >&2; exit 2; }
[ -z "$want_sha" ] || [[ "$want_sha" =~ ^[0-9a-fA-F]{64}$ ]] || { echo "verify-app: --sha256 is 64 hex digits" >&2; exit 2; }
[ "$(uname -s)" = Darwin ] || { echo "verify-app: needs macOS (codesign, spctl, stapler)" >&2; exit 2; }
for t in codesign lipo ditto shasum; do command -v "$t" >/dev/null || { echo "verify-app: $t is missing" >&2; exit 2; }; done
bad=0
ok()   { echo "ok    $1"; }
fail() { echo "FAIL  $1"; bad=1; }

app="$target"
if [ -f "$target" ]; then
  case "$target" in
    *.zip) ;;
    *) echo "verify-app: $target is neither an app nor a zip" >&2; exit 2 ;;
  esac
  if [ -n "$want_sha" ]; then
    got="$(shasum -a 256 "$target" | cut -d' ' -f1)"
    [ "$got" = "$(printf '%s' "$want_sha" | tr 'A-F' 'a-f')" ] && ok "SHA-256 of the zip matches" || fail "SHA-256 of the zip is $got, not $want_sha"
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/verify-app.XXXXXX")"; trap 'rm -rf "$tmp"' EXIT
  ditto -x -k "$target" "$tmp" 2>/dev/null || { fail "the zip cannot be unpacked"; exit 1; }
  app="$(find "$tmp" -maxdepth 1 -name '*.app' -type d | head -n 1)"
  [ -n "$app" ] || { fail "the zip holds no .app"; exit 1; }
elif [ -n "$want_sha" ]; then
  echo "verify-app: --sha256 is for a zip (an app folder has no checksum)" >&2; exit 2
fi

if out="$(codesign --verify --strict --deep "$app" 2>&1)"; then ok "codesign --verify --strict --deep"; else fail "codesign --verify --strict --deep: $out"; fi
sig="$(codesign -dvv "$app" 2>&1 || true)"
case "$sig" in *Signature=adhoc*) fail "signed ad hoc (a local build, not a release)" ;; *) ok "signed with a certificate" ;; esac
[[ "$sig" == *flags=*runtime* ]] && ok "Hardened Runtime flag" || fail "no Hardened Runtime flag"
team="$(printf '%s\n' "$sig" | sed -n 's/^TeamIdentifier=//p' | head -n 1)"
[ -n "$team" ] && [ "$team" != "not set" ] && ok "team $team" || fail "no TeamIdentifier"
ent_bad=0
for code in "$app" "$app"/Contents/PlugIns/*.appex; do
  [ -e "$code" ] || continue
  ents="$(codesign -d --entitlements - --xml "$code" 2>/dev/null || true)"
  for entitlement in com.apple.security.get-task-allow com.apple.security.cs.disable-library-validation \
      com.apple.security.cs.allow-unsigned-executable-memory com.apple.security.cs.allow-dyld-environment-variables; do
    [[ "$ents" != *"$entitlement"* ]] || { fail "$(basename "$code") carries $entitlement"; ent_bad=1; }
  done
done
[ "$ent_bad" = 1 ] || ok "no debugging entitlement"
exe="$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist" 2>/dev/null || echo DeployCenter)"
if [ "$archs" != any ]; then
  have="$(lipo -archs "$exe" 2>/dev/null | tr ' ' '\n' | sort | tr '\n' ' ')"
  want="$(printf '%s\n' $archs | sort | tr '\n' ' ')"
  [ "$have" = "$want" ] && ok "architectures ${have% }" || fail "architectures \"${have% }\", expected \"${want% }\""
fi
if [ "$ticket" = 1 ]; then
  if command -v xcrun >/dev/null && xcrun stapler validate "$app" >/dev/null 2>&1; then ok "notarization ticket (stapler validate)"; else fail "no valid notarization ticket (stapler validate)"; fi
fi
if [ "$gk" = 1 ]; then
  if command -v spctl >/dev/null && spctl -a -t exec -vv "$app" >/dev/null 2>&1; then ok "Gatekeeper accepts it (spctl -a -t exec)"; else fail "Gatekeeper refuses it (spctl -a -t exec -vv shows why)"; fi
fi
[ "$bad" = 0 ] && echo "verify-app: all checks passed" || echo "verify-app: a check failed" >&2
exit "$bad"
