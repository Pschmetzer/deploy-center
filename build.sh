#!/bin/bash
# Builds "Deploy Center.app" and a zip for a release. Needs swiftc (Xcode or Command Line Tools).
#   ./build.sh            build into build/ (universal: Apple silicon and Intel)
#   ./build.sh --fast     only for this Mac's architecture (quicker; not for a release)
#   ./build.sh --install  also copy the app to ~/Applications (quits a running copy first); with a
#                         signing identity it always builds the widgets too. Builds only for this Mac's
#                         architecture (optimized) and packs no zip
#   ./build.sh --universal  with --install: Apple silicon and Intel, and the zip, as without --install
#   ./build.sh --widgets also build the widget extension (widgets/) into the app, see docs/WIDGETS-IOS.md
#   ./build.sh --strict   Swift warnings are errors (to see new warnings before they pile up; not on in a release)
#   ./build.sh --typecheck  only swiftc -typecheck over app/ and shared/, then widgets/ and shared/, for this Mac's
#                         architecture: seconds, no link, no intents, no signature, nothing written to build/
#                         (the first run fetches Sparkle into vendor/)
#   ./build.sh --prune    after the build, keep only the two newest zips in build/ (older DeployCenter-*-universal.zip go)
# Only the app and its zip in build/ are replaced; other files there stay (--prune thins out the old zips).
#
# Environment (all optional):
#   DEVELOPER_ID         signing identity "Developer ID Application: … (TEAMID)"; "-" forces ad hoc
#                        (default: ~/.config/deploys/signing-identity, else ad hoc)
#   NOTARY_PROFILE       a notarytool keychain profile: notarize and staple too (release.sh does it itself)
#   DC_MAC_PROFILE       the Developer ID provisioning profile for the iPhone link
#                        (default: ~/.config/deploys/mac-developer-id.provisionprofile)
#   SPARKLE_FEED_URL     update feed, and SPARKLE_PUBLIC_KEY its key: for local update tests only
#                        (release.sh ignores both)
#   DC_MODULE_CACHE      folder for the compiled Swift modules (default: ~/Library/Caches/deploy-center-build)
#   DEPLOYS_REQUIRE_MCP=1  a release build: refuses to build without the MCP server and stops when a Mach-O file in the app
#                        links a library of this Mac's tool chain or of Homebrew (it would not start on another Mac)
set -euo pipefail
cd "$(dirname "$0")"

usage() { sed -n '2,/^set -euo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
fast=0 install=0 universal=0 widgets=0 strict=0 typecheck=0 prune=0
for arg in "$@"; do
  case "$arg" in
    --fast) fast=1 ;;
    --install) install=1 ;;
    --universal) universal=1 ;;
    --widgets) widgets=1 ;;
    --strict) strict=1 ;;
    --typecheck) typecheck=1 ;;
    --prune) prune=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; echo "build.sh: unknown argument: $arg" >&2; exit 2 ;;
  esac
done

die() { echo "build.sh: $*" >&2; exit 1; }
# The version an installed copy names in its Info.plist ("?" when it cannot be read).
app_version() {
  local v
  v="$(sed -n 's/.*<key>CFBundleShortVersionString<\/key>[[:space:]]*<string>\([^<]*\)<\/string>.*/\1/p' "$1/Contents/Info.plist" 2>/dev/null | head -n 1)" || v=""
  [ -n "$v" ] || v="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$1/Contents/Info.plist" 2>/dev/null)" || v=""
  echo "${v:-?}"
}
# A second copy in /Applications (Homebrew, the download) has the same bundle id: which one a deploycenter:// link or the
# login item starts is then unclear. Both paths are named, and which one is old.
second_copy_note() {  # second_copy_note <the copy just installed> <the other copy>
  local mine theirs which
  [ -d "$2" ] || return 0
  [ "$1" != "$2" ] || return 0
  mine="$(app_version "$1")" theirs="$(app_version "$2")"
  if [ "$mine" = "?" ] || [ "$theirs" = "?" ]; then which="a version cannot be read, so which one is older is not known"
  elif [ "$mine" = "$theirs" ]; then which="both say $mine; the older one is $2 (it does not have this build)"
  elif [ "$(printf '%s\n%s\n' "$mine" "$theirs" | sort -t. -k1,1n -k2,2n -k3,3n | head -n 1)" = "$theirs" ]; then which="the older one is $2 ($theirs, this build is $mine)"
  else which="the older one is $1 (this build is $mine, the other copy $theirs)"
  fi
  echo "build.sh: WARNING: there are two copies of Deploy Center, with the same bundle id:" >&2
  echo "  just installed: $1 ($mine)" >&2
  echo "  also there:     $2 ($theirs)" >&2
  echo "  $which." >&2
  echo "  Which one a deploycenter:// link or the login item starts is unclear. Remove one (a Homebrew copy: brew uninstall --cask deploy-center)." >&2
}
# What the notarization leaves in build/ (the zip sent to Apple, Apple's answer) goes on every way out, a failed submission too.
trap 'rm -f build/notarize.zip build/notarize.log' EXIT
# --install replaces the copy in ~/Applications. Without the widgets that copy loses them, and any
# widget placed on the desktop goes blank, so an install with a signing identity always has them.
if [ "$install" = 1 ] && [ "$widgets" = 0 ] && { [ -n "${DEVELOPER_ID:-}" ] || [ -s "$HOME/.config/deploys/signing-identity" ]; } \
   && [ "${DEVELOPER_ID:-}" != "-" ]; then
  widgets=1
  echo "build.sh: --install builds the widgets too (the installed copy keeps them)." >&2
fi
for tool in swiftc lipo ditto codesign plutil strip; do
  command -v "$tool" >/dev/null || die "$tool is missing; install Xcode or run: xcode-select --install"
done
# Only for what was asked: notarizing needs xcrun, --install quits a running copy with pgrep and osascript.
[ -z "${NOTARY_PROFILE:-}" ] || command -v xcrun >/dev/null || die "xcrun is missing (needed to notarize); run: xcode-select --install"
if [ "$install" = 1 ]; then
  for tool in pgrep osascript; do command -v "$tool" >/dev/null || die "$tool is missing (needed by --install)"; done
fi
# A quote missing in a strings file is found in the running app otherwise, in the first window that shows the text.
for f in app/Localizable/de.lproj/Localizable.strings app/Localizable/de.lproj/AppShortcuts.strings app/Localizable/de.lproj/InfoPlist.strings; do
  plutil -lint -s "$f" >/dev/null 2>&1 || die "$f is not a valid strings file (plutil -lint $f shows where)"
done
# An Xcode whose license was never accepted makes swiftc fail with a confusing message.
if ! swiftc -version >/dev/null 2>&1; then
  die "swiftc does not run. If Xcode is new: sudo xcodebuild -license accept"
fi

VERSION="$(cat VERSION 2>/dev/null || true)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "VERSION must be x.y.z, not \"$VERSION\""
BUILD="build/Deploy Center.app"
ZIP="build/DeployCenter-${VERSION}-universal.zip"
YEAR="$(date +%Y)"
# The oldest macOS the app runs on: the swiftc target, both Info.plists, and (read back from the
# built app by release.sh) the appcast's minimumSystemVersion. Change it here only.
MIN_OS="15.0"

# The MCP server inside the app is one file (integrations/mcp/bundle.mjs, esbuild), no node_modules. Its packages
# are installed into a copy of its own (build/mcp): the working tree's node_modules is neither used nor cleared.
# The copy is made again when package.json or the lockfile changed; the bundle on every build. Fetched for
# --install, for a release (DEPLOYS_REQUIRE_MCP=1) and where the repo's packages are installed already.
MCP_STAGE="build/mcp"
if [ "$typecheck" = 0 ] && [ -f integrations/mcp/server.mjs ] && { [ "$install" = 1 ] || [ "${DEPLOYS_REQUIRE_MCP:-}" = 1 ] || [ -d integrations/mcp/node_modules/@modelcontextprotocol ]; }; then
  want_mcp="$(cat integrations/mcp/package.json integrations/mcp/package-lock.json 2>/dev/null | shasum -a 256 | cut -d' ' -f1)"
  if [ "$(cat "$MCP_STAGE/.hash" 2>/dev/null || true)" != "$want_mcp" ] || [ ! -d "$MCP_STAGE/node_modules/@modelcontextprotocol" ] || [ ! -d "$MCP_STAGE/node_modules/esbuild" ]; then
    echo "build.sh: installing the MCP server's packages ($MCP_STAGE) ..." >&2
    rm -rf "$MCP_STAGE"; mkdir -p "$MCP_STAGE"
    cp integrations/mcp/package.json integrations/mcp/package-lock.json "$MCP_STAGE/"
    if command -v npm >/dev/null && (cd "$MCP_STAGE" && npm ci --ignore-scripts --no-audit --no-fund >&2); then
      echo "$want_mcp" > "$MCP_STAGE/.hash"
    else
      rm -rf "$MCP_STAGE"
      [ "$install" != 1 ] || [ ! -d "$HOME/Applications/Deploy Center.app/Contents/Resources/mcp" ] \
        || die "the MCP packages could not be installed (npm); not replacing an app that has the MCP server"
      echo "build.sh: the MCP packages could not be installed (npm); building without the MCP server." >&2
    fi
  fi
fi

# Sparkle (in-app updates): the pinned, checksum-verified release from scripts/sparkle.sh.
# SPARKLE_FEED_URL and SPARKLE_PUBLIC_KEY override the feed and key only for local update tests.
SPARKLE="$(scripts/sparkle.sh)"
FEED_URL="${SPARKLE_FEED_URL:-https://deploycenter.app/appcast.xml}"
# The public half of the EdDSA key (the private half is in the release Mac's keychain, account "deploy-center").
PUBLIC_ED_KEY="${SPARKLE_PUBLIC_KEY:-E9FOsb2DUpGj2c6VBR+/8/v4/diczdqTaVJ6RvCkOXQ=}"

STRICT_FLAGS_TC=(); [ "$strict" = 0 ] || STRICT_FLAGS_TC=(-warnings-as-errors)
# --typecheck: the quickest feedback, the same sources and flags as the app, this Mac's architecture, nothing written.
if [ "$typecheck" = 1 ]; then
  tc_modules="${DC_MODULE_CACHE:-$HOME/Library/Caches/deploy-center-build}"
  mkdir -p "$tc_modules" 2>/dev/null && [ -w "$tc_modules" ] || tc_modules="$(mktemp -d)"
  swiftc -typecheck -wmo -parse-as-library -swift-version 5 -module-name DeployCenter -F "$SPARKLE" \
    -target "$(uname -m)-apple-macosx$MIN_OS" -module-cache-path "$tc_modules/ModuleCache-$(uname -m)" \
    ${STRICT_FLAGS_TC[@]+"${STRICT_FLAGS_TC[@]}"} app/*.swift shared/*.swift || die "the type check failed (see above)"
  # The widgets are a module of their own: shared/ is checked again with them (an app extension may use less).
  swiftc -typecheck -wmo -parse-as-library -application-extension -swift-version 5 -module-name DeployCenterWidgets \
    -target "$(uname -m)-apple-macosx$MIN_OS" -module-cache-path "$tc_modules/ModuleCache-$(uname -m)" \
    ${STRICT_FLAGS_TC[@]+"${STRICT_FLAGS_TC[@]}"} widgets/*.swift shared/*.swift || die "the type check of the widgets failed (see above)"
  echo "build.sh: type check passed (app/, widgets/ and shared/, $(uname -m))"
  exit 0
fi

mkdir -p build
pack=1; [ "$install" = 0 ] || [ "$universal" = 1 ] || pack=0
[ "$pack" = 0 ] || rm -f "$ZIP"   # a zip of an earlier full build stays when this run packs none
rm -rf "$BUILD" build/notarize.zip build/DeployCenter-arm64 build/DeployCenter-x86_64 build/dSYM
mkdir -p "$BUILD/Contents/MacOS" "$BUILD/Contents/Resources"

# Universal binary: Apple silicon and Intel. macOS 15 is the floor; the app checks for jq itself.
# --install runs only on this Mac: one architecture, and no "universal" zip. --universal keeps both.
native="$fast"; [ "$install" = 0 ] || [ "$universal" = 1 ] || native=1
if [ "$native" = 1 ]; then archs="$(uname -m)"; else archs="arm64 x86_64"; fi
# A development build (--fast) is not optimized: much quicker to compile.
if [ "$fast" = 1 ]; then OPT=-Onone; else OPT=-O; fi
# A full build keeps debug symbols (build/dSYM, see scripts/dsym.sh); the binary itself is stripped of them again.
DEBUG=(); [ "$fast" = 1 ] || DEBUG=(-g)
# The compiled SDK modules are the same for every worktree of this Mac: one cache for all of them.
MODULES="${DC_MODULE_CACHE:-$HOME/Library/Caches/deploy-center-build}"
mkdir -p "$MODULES" 2>/dev/null && [ -w "$MODULES" ] || MODULES="build"
# The cache of one architecture is made by one compiler. After an Xcode update the old one is never read again, and nothing
# ever deleted it: it is cleared when the compiler changed.
swift_id="$(swiftc -version 2>&1 | head -n 1)"
if [ "$(cat "$MODULES/.swiftc-version" 2>/dev/null || true)" != "$swift_id" ]; then
  rm -rf "$MODULES"/ModuleCache-* 2>/dev/null || true
  printf '%s\n' "$swift_id" > "$MODULES/.swiftc-version" 2>/dev/null || true
fi

# One swiftc per architecture at the same time, each with its own module cache; each pid is
# waited for on its own (a bare `wait` returns 0 and would hide a failed slice). The output of
# each comes after, in order, so warnings do not interleave.
slices=()
STRICT_FLAGS=(); [ "$strict" = 0 ] || STRICT_FLAGS=(-warnings-as-errors)
build_slices() {  # build_slices <name> <swiftc args...>: build/<name>-<arch> for every arch, into slices
  local name="$1" arch pids=() i=0 bad=""; shift; slices=()
  for arch in $archs; do
    swiftc "$@" ${STRICT_FLAGS[@]+"${STRICT_FLAGS[@]}"} -target "$arch-apple-macosx$MIN_OS" -module-cache-path "$MODULES/ModuleCache-$arch" \
      -o "build/$name-$arch" > "build/$name-$arch.log" 2>&1 &
    pids+=("$!"); slices+=("build/$name-$arch")
  done
  for arch in $archs; do
    wait "${pids[$i]}" || bad="$bad $arch"; i=$((i + 1))
    cat "build/$name-$arch.log" >&2; rm -f "build/$name-$arch.log"
  done
  [ -z "$bad" ] || die "swiftc failed for $name:$bad (see above)"
}
# intents <module> <Resources dir> <bundle id> <swiftc args…>: scripts/intents-metadata.sh. With --fast
# the last result for the same sources and arguments is used again instead of compiling them once more.
intents() {
  local module="$1" out="$2" bundle="$3" a key cache req="${DEPLOYS_REQUIRE_INTENTS:-}"; shift 3
  # "app" (release.sh): only the app's actions are required; the widgets' settings stay a warning.
  if [ "$req" = app ]; then req=""; [ "$module" != DeployCenter ] || req=1; fi
  local DEPLOYS_REQUIRE_INTENTS="$req"; export DEPLOYS_REQUIRE_INTENTS
  if [ "$fast" != 1 ]; then scripts/intents-metadata.sh "$module" "$out" "$bundle" "$MIN_OS" "$@"; return; fi
  key="$( { echo "$module $bundle $MIN_OS $*"; swiftc -version 2>/dev/null; cat scripts/intents-metadata.sh
    for a in "$@"; do [ "${a%.swift}" = "$a" ] || cat "$a"; done; } | shasum -a 256 | cut -d' ' -f1)"
  cache="build/intents-cache/$module-$key"
  if [ -d "$cache/Metadata.appintents" ]; then mkdir -p "$out"; cp -R "$cache/Metadata.appintents" "$out/"; return 0; fi
  scripts/intents-metadata.sh "$module" "$out" "$bundle" "$MIN_OS" "$@"
  [ ! -d "$out/Metadata.appintents" ] || { rm -rf "build/intents-cache/$module-"*; mkdir -p "$cache"; cp -R "$out/Metadata.appintents" "$cache/"; }
}

# symbols <name>: after lipo, the slices' dSYMs become build/dSYM/<name>.dSYM and the binary loses its debug map (it
# names this Mac's folders). Missing symbols are said, never a reason to fail the build.
symbols() {  # symbols <name> <binary>
  [ "$fast" != 1 ] || return 0
  scripts/dsym.sh merge "$1" build/dSYM "${slices[@]}" || echo "build.sh: no debug symbols for $1; going on" >&2
  strip -S "$2"
  rm -rf "${slices[@]/%/.dSYM}"
}

# -module-name: the App Intents metadata (scripts/intents-metadata.sh) names the types by module.
build_app() {
  build_slices DeployCenter "$OPT" ${DEBUG[@]+"${DEBUG[@]}"} -parse-as-library -swift-version 5 -module-name DeployCenter \
    -F "$SPARKLE" -framework Sparkle -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    app/*.swift shared/*.swift
  lipo -create "${slices[@]}" -output "$BUILD/Contents/MacOS/DeployCenter"
  symbols DeployCenter "$BUILD/Contents/MacOS/DeployCenter"
  rm -f "${slices[@]}"
  # The binary must hold every architecture asked for (a slice that went missing would ship as a half universal app).
  local have_archs want_archs
  have_archs="$(lipo -archs "$BUILD/Contents/MacOS/DeployCenter" | tr ' ' '\n' | sort | tr '\n' ' ')"
  want_archs="$(printf '%s\n' $archs | sort | tr '\n' ' ')"
  [ "$have_archs" = "$want_archs" ] || die "the binary has the architectures \"${have_archs% }\", expected \"${want_archs% }\""
  # Shortcuts, Spotlight and Siri see the app's App Intents (app/AppIntents.swift) only with this metadata.
  intents DeployCenter "$BUILD/Contents/Resources" app.deploycenter.mac \
    -swift-version 5 -F "$SPARKLE" app/*.swift shared/*.swift
}

# Widgets (opt-in): a WidgetKit extension in Contents/PlugIns, built with swiftc like the app.
build_widgets() {
  mkdir -p "$APPEX/Contents/MacOS"
  build_slices DeployCenterWidgets "$OPT" ${DEBUG[@]+"${DEBUG[@]}"} -parse-as-library -application-extension -swift-version 5 -module-name DeployCenterWidgets \
    widgets/*.swift shared/*.swift
  lipo -create "${slices[@]}" -output "$APPEX/Contents/MacOS/DeployCenterWidgets"
  symbols DeployCenterWidgets "$APPEX/Contents/MacOS/DeployCenterWidgets"
  rm -f "${slices[@]}"
  # The widget settings (FilterIntent) need the App Intents metadata too.
  mkdir -p "$APPEX/Contents/Resources"
  intents DeployCenterWidgets "$APPEX/Contents/Resources" app.deploycenter.mac.widgets \
    -application-extension -swift-version 5 widgets/*.swift shared/*.swift
}

# App and widgets at the same time; the widgets' output follows the app's, so warnings do not interleave.
wpid=""
if [ "$widgets" = 1 ]; then
  APPEX="$BUILD/Contents/PlugIns/DeployCenterWidgets.appex"
  build_widgets > build/widgets.log 2>&1 &
  wpid=$!
fi
build_app
if [ -n "$wpid" ]; then
  wrc=0; wait "$wpid" || wrc=$?
  cat build/widgets.log >&2; rm -f build/widgets.log
  [ "$wrc" = 0 ] || die "building the widgets failed (see above)"
fi

# Sparkle.framework without what a non-sandboxed app does not need: the XPC services (only for
# sandboxed apps) and the headers.
FW="$BUILD/Contents/Frameworks/Sparkle.framework"
mkdir -p "$BUILD/Contents/Frameworks"
ditto "$SPARKLE/Sparkle.framework" "$FW"
# The licenses of the software inside (the packages of the MCP server bring their own files along).
mkdir -p "$BUILD/Contents/Resources/licenses"
cp "$SPARKLE/LICENSE" "$BUILD/Contents/Resources/licenses/Sparkle.txt"
cp LICENSE "$BUILD/Contents/Resources/licenses/Deploy-Center.txt"
python3 -I scripts/third-party-notices.py > "$BUILD/Contents/Resources/licenses/THIRD-PARTY-NOTICES.md"
rm -rf "$FW/XPCServices" "$FW/Versions/B/XPCServices" "$FW/Headers" "$FW/Versions/B/Headers" \
       "$FW/PrivateHeaders" "$FW/Versions/B/PrivateHeaders" "$FW/Modules" "$FW/Versions/B/Modules"

# The German titles of the Shortcuts actions (LocalizedStringResource reads Localizable.strings).
mkdir -p "$BUILD/Contents/Resources/de.lproj"
cp app/Localizable/de.lproj/Localizable.strings "$BUILD/Contents/Resources/de.lproj/Localizable.strings"
# The German text of the speech recognition question.
cp app/Localizable/de.lproj/InfoPlist.strings "$BUILD/Contents/Resources/de.lproj/InfoPlist.strings"
# The German Siri and Shortcuts phrases.
cp app/Localizable/de.lproj/AppShortcuts.strings "$BUILD/Contents/Resources/de.lproj/AppShortcuts.strings"
# The German microphone question (the English one is in Info.plist).
cp app/Localizable/de.lproj/InfoPlist.strings "$BUILD/Contents/Resources/de.lproj/InfoPlist.strings"

cp deploys "$BUILD/Contents/Resources/deploys"
chmod +x "$BUILD/Contents/Resources/deploys"
# The platforms, one file each, next to the script: it finds them as providers/*.sh.
# From git, as scripts/package-cli.sh does: a stray *.bak with a token in it must not end up in the app.
copy_tracked() {  # copy_tracked <dir>
  local f
  if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    while IFS= read -r f; do
      [ -f "$f" ] || continue
      mkdir -p "$BUILD/Contents/Resources/$(dirname "$f")"; cp "$f" "$BUILD/Contents/Resources/$f"
    done < <(git ls-files -- "$1")
  else cp -R "$1" "$BUILD/Contents/Resources/"; fi
}
copy_tracked providers
# `deploys shortcuts` reads the list of ⌘/ from here.
mkdir -p "$BUILD/Contents/Resources/app" && cp app/ShortcutSheet.swift "$BUILD/Contents/Resources/app/"
# Team mode (lib/team.sh) and GitLab support (lib/githost.sh) are sourced by the script from next to it.
copy_tracked lib
# The role table `deploys identity` reads, and the key descriptions of `deploys team explain`.
mkdir -p "$BUILD/Contents/Resources/docs" && cp docs/roles.json docs/deploy-center.schema.json "$BUILD/Contents/Resources/docs/"
# `deploys hooks install` copies this hook from next to the script, as in the CLI tarball.
mkdir -p "$BUILD/Contents/Resources/integrations/hooks" && cp integrations/hooks/pre-push "$BUILD/Contents/Resources/integrations/hooks/"
# `deploys notify` posts through the shared webhook code (format by host, cut and escaped text), found next to the script.
mkdir -p "$BUILD/Contents/Resources/integrations/lib" && cp integrations/lib/post.sh "$BUILD/Contents/Resources/integrations/lib/"
# The changelog: the app's "What's new" sheet after an update, and `deploys whatsnew` from the app's copy.
cp CHANGELOG.md "$BUILD/Contents/Resources/CHANGELOG.md"
[ -f app/AppIcon.icns ] && cp app/AppIcon.icns "$BUILD/Contents/Resources/AppIcon.icns"
# The MCP server for Settings > Claude, only when its packages are installed (cd integrations/mcp && npm ci).
# Without them the app points to the repo's copy, or says what is missing. A release
# (DEPLOYS_REQUIRE_MCP=1, set by release.sh after its own npm ci) refuses to build without them,
# so two builds of one commit do not ship different apps.
if [ -f integrations/mcp/server.mjs ] && [ -d "$MCP_STAGE/node_modules/esbuild" ]; then
  # Bundled inside the stage, where the packages are.
  cp integrations/mcp/server.mjs integrations/mcp/http.mjs integrations/mcp/bundle.mjs integrations/mcp/package.json "$MCP_STAGE/"
  rm -rf "$MCP_STAGE/dist"
  (cd "$MCP_STAGE" && node bundle.mjs dist) >&2 || die "the MCP server could not be bundled (integrations/mcp/bundle.mjs)"
  ditto "$MCP_STAGE/dist" "$BUILD/Contents/Resources/mcp"
elif [ "${DEPLOYS_REQUIRE_MCP:-}" = 1 ]; then
  die "the MCP server's packages could not be installed into $MCP_STAGE (npm)"
fi
# A Claude Desktop extension (.mcpb) only when it is in git: no build script makes one, and a file
# lying around locally must not end up in some builds and not in others.
for f in integrations/mcp/deploy-center.mcpb integrations/claude-desktop/deploy-center.mcpb; do
  if [ -f "$f" ] && git ls-files --error-unmatch "$f" >/dev/null 2>&1; then
    cp "$f" "$BUILD/Contents/Resources/deploy-center.mcpb"; break
  fi
done

# The identity is needed before signing: the App Group is "<TEAMID>.app.deploycenter", the team id
# taken from the identity, so it never lives in the repo. Without an identity there is no group.
if [ -z "${DEVELOPER_ID:-}" ] && [ -s "$HOME/.config/deploys/signing-identity" ]; then
  DEVELOPER_ID="$(head -n1 "$HOME/.config/deploys/signing-identity")"
fi
[ "${DEVELOPER_ID:-}" = "-" ] && DEVELOPER_ID=""   # DEVELOPER_ID=- forces an ad hoc build
APP_GROUP=""
if [ "$widgets" = 1 ] && [ -n "${DEVELOPER_ID:-}" ]; then
  team="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$DEVELOPER_ID")"
  [ -n "$team" ] || die "no team id in the signing identity \"$DEVELOPER_ID\""
  APP_GROUP="$team.app.deploycenter"
fi
GROUP_KEY=""
[ "$widgets" = 1 ] && GROUP_KEY="<key>DCAppGroup</key><string>${APP_GROUP}</string>"
# The iPhone link (Settings → iPhone) shares one iCloud Keychain item with the iOS app, in the team's
# keychain group "<TEAMID>.app.deploycenter.shared". macOS allows that group only with the Developer
# ID provisioning profile of app.deploycenter.mac, kept outside the repo: DC_MAC_PROFILE, or
# ~/.config/deploys/mac-developer-id.provisionprofile. Without it the app is built without the link
# (the QR code still works).
LINK_GROUP=""; LINK_ENT=""
# The video editor records narration; the hardened runtime keeps the microphone shut without this.
MIC_ENT="<key>com.apple.security.device.audio-input</key><true/>"
PROFILE="${DC_MAC_PROFILE:-$HOME/.config/deploys/mac-developer-id.provisionprofile}"
if [ -n "${DEVELOPER_ID:-}" ] && [ -s "$PROFILE" ]; then
  lteam="$(sed -n 's/.*(\([A-Z0-9]\{10\}\))$/\1/p' <<<"$DEVELOPER_ID")"
  [ -n "$lteam" ] || die "no team id in the signing identity \"$DEVELOPER_ID\""
  # Read into a variable first: grep -q stops early, and under pipefail the SIGPIPE of security
  # would read as "not the profile".
  prof="$(security cms -D -i "$PROFILE" 2>/dev/null || true)"
  grep -qF "<string>$lteam.app.deploycenter.mac</string>" <<<"$prof" \
    || die "$PROFILE is not the Developer ID profile of app.deploycenter.mac for this team"
  LINK_GROUP="$lteam.app.deploycenter.shared"
  LINK_ENT="<key>com.apple.application-identifier</key><string>$lteam.app.deploycenter.mac</string><key>com.apple.developer.team-identifier</key><string>$lteam</string><key>keychain-access-groups</key><array><string>$LINK_GROUP</string></array>"
  GROUP_KEY="$GROUP_KEY<key>DCKeychainGroup</key><string>${LINK_GROUP}</string>"
fi

# Which commit and compiler built this app ("Copy diagnostics" shows both). Empty outside a checkout.
DC_COMMIT="$(git rev-parse --short HEAD 2>/dev/null || true)"
DC_COMPILER="$(swiftc -version 2>/dev/null | sed -n '1s/[<>&]//g;1p' || true)"
cat > "$BUILD/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Deploy Center</string>
  <key>CFBundleDisplayName</key><string>Deploy Center</string>
  <key>CFBundleIdentifier</key><string>app.deploycenter.mac</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>CFBundleExecutable</key><string>DeployCenter</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>DCCommit</key><string>${DC_COMMIT}</string>
  <key>DCCompiler</key><string>${DC_COMPILER}</string>
  <key>LSMinimumSystemVersion</key><string>${MIN_OS}</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHumanReadableCopyright</key><string>© ${YEAR} Deploy Center contributors. MIT License.</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Used when you click the microphone: narration in the video editor, dictation in a session.</string>
  <key>SUFeedURL</key><string>${FEED_URL}</string>
  <key>SUPublicEDKey</key><string>${PUBLIC_ED_KEY}</string>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUAllowsAutomaticUpdates</key><true/>
  <key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>app.deploycenter.mac</string><key>CFBundleURLSchemes</key><array><string>deploycenter</string></array></dict></array>
  <key>NSSpeechRecognitionUsageDescription</key><string>Turns speech into text: subtitles in the video editor, dictation in a session.</string>
  <key>NSUserActivityTypes</key><array><string>app.deploycenter.project</string></array>
  ${GROUP_KEY}
</dict></plist>
PLIST
plutil -lint -s "$BUILD/Contents/Info.plist"

if [ "$widgets" = 1 ]; then
  cat > "$APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Deploy Center Widgets</string>
  <key>CFBundleDisplayName</key><string>Deploy Center</string>
  <key>CFBundleIdentifier</key><string>app.deploycenter.mac.widgets</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key><array><string>en</string><string>de</string></array>
  <key>CFBundleExecutable</key><string>DeployCenterWidgets</string>
  <key>CFBundlePackageType</key><string>XPC!</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key><string>${MIN_OS}</string>
  <key>NSExtension</key><dict><key>NSExtensionPointIdentifier</key><string>com.apple.widgetkit-extension</string></dict>
  ${GROUP_KEY}
</dict></plist>
PLIST
  plutil -lint -s "$APPEX/Contents/Info.plist"
  # Widgets must be sandboxed; both sides get the App Group when there is one.
  groups=""
  [ -n "$APP_GROUP" ] && groups="<key>com.apple.security.application-groups</key><array><string>${APP_GROUP}</string></array>"
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    "<plist version=\"1.0\"><dict><key>com.apple.security.app-sandbox</key><true/>${groups}</dict></plist>" > build/widgets.entitlements
  printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    "<plist version=\"1.0\"><dict>${groups}${LINK_ENT}${MIC_ENT}</dict></plist>" > build/app.entitlements
fi
if [ -n "$LINK_ENT" ]; then
  cp "$PROFILE" "$BUILD/Contents/embedded.provisionprofile"
  if [ "$widgets" != 1 ]; then
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
      "<plist version=\"1.0\"><dict>${LINK_ENT}${MIC_ENT}</dict></plist>" > build/app.entitlements
  fi
fi

# Signing. With a "Developer ID Application" certificate in the keychain and a notarytool
# profile, the app is signed for distribution and notarized, so it opens without a warning:
#   DEVELOPER_ID="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=deploy-center ./build.sh
# The identity can also live in ~/.config/deploys/signing-identity (one line, never in the repo).
# Without one it is signed ad hoc: the app runs, but macOS refuses it as a login item.
# (The identity was read above, before the Info.plist.)
# With widgets the extension is signed first, with its entitlements, and the app without --deep,
# which would sign the extension again and drop them.
# Sparkle's helpers and its framework are signed first (inside out) with the app's identity.
# In both branches only deploys is signed on its own; providers/*.sh and lib/*.sh are resources,
# covered by the bundle's seal (codesign --verify --strict fails when one of them changes).
# notarize: the app is zipped, sent to Apple and waited for (the same in every branch below); a refusal prints Apple's log, as
# release.sh does, and stops. Accepted: the ticket is stapled to the app.
notarize() {
  local nlog="build/notarize.log" nid nstatus
  (cd build && ditto -c -k --keepParent "Deploy Center.app" notarize.zip)
  xcrun notarytool submit build/notarize.zip --keychain-profile "$NOTARY_PROFILE" --wait 2>&1 | tee "$nlog" || true
  nid="$(sed -n 's/^ *id: *\([0-9A-Fa-f-]\{36\}\).*/\1/p' "$nlog" | head -n 1)"
  nstatus="$(sed -n 's/^ *status: *//p' "$nlog" | tail -n 1)"
  if [ "$nstatus" != Accepted ]; then
    [ -z "$nid" ] || xcrun notarytool log "$nid" --keychain-profile "$NOTARY_PROFILE" >&2 || true
    die "Apple did not accept the app (status: ${nstatus:-unknown}); Apple's log is above"
  fi
  xcrun stapler staple "$BUILD"
  rm -f build/notarize.zip "$nlog"
}
sign_sparkle() {
  local id="$1"; shift
  for p in "$FW/Versions/B/Autoupdate" "$FW/Versions/B/Updater.app" "$FW"; do codesign --force "$@" -s "$id" "$p"; done
}
# The script and every file it sources, the same way in both branches (the widgets branch, which
# release.sh takes, once signed only deploys; the other one left lib/ out).
sign_resources() {  # sign_resources <identity> [codesign options...]
  local id="$1" f; shift
  for f in "$BUILD/Contents/Resources/deploys" "$BUILD/Contents/Resources/providers/"*.sh "$BUILD/Contents/Resources/lib/"*.sh; do
    [ -f "$f" ] || continue
    codesign --force "$@" -s "$id" "$f"
  done
}
if [ "$widgets" = 1 ]; then
  sid="${DEVELOPER_ID:--}"
  rt=(); [ -n "${DEVELOPER_ID:-}" ] && rt=(--options runtime --timestamp)
  sign_sparkle "$sid" ${rt[@]+"${rt[@]}"}
  sign_resources "$sid" ${rt[@]+"${rt[@]}"}
  codesign --force ${rt[@]+"${rt[@]}"} -s "$sid" --entitlements build/widgets.entitlements "$APPEX"
  codesign --force ${rt[@]+"${rt[@]}"} -s "$sid" --entitlements build/app.entitlements "$BUILD"
  codesign --verify --strict --deep "$BUILD"
  if [ -n "${DEVELOPER_ID:-}" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
    notarize
  fi
elif [ -n "${DEVELOPER_ID:-}" ]; then
  sign_sparkle "$DEVELOPER_ID" --options runtime --timestamp
  sign_resources "$DEVELOPER_ID" --options runtime --timestamp
  [ -n "$LINK_ENT" ] || printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' \
    "<plist version=\"1.0\"><dict>${MIC_ENT}</dict></plist>" > build/app.entitlements
  codesign --force --options runtime --timestamp --entitlements build/app.entitlements -s "$DEVELOPER_ID" "$BUILD"
  codesign --verify --deep --strict "$BUILD"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    notarize
  fi
else
  # Ad hoc, inside out as above: --deep would sign everything nested with the same flags (Apple advises against it).
  sign_sparkle -
  sign_resources -
  codesign --force -s - "$BUILD"
  codesign --verify --deep --strict "$BUILD"
fi
# A Developer ID build must carry the Hardened Runtime flag, or Apple refuses it after the long wait.
if [ -n "${DEVELOPER_ID:-}" ] && [ "${DEVELOPER_ID:-}" != "-" ]; then
  # Read whole first: with pipefail, grep -q closing the pipe early fails codesign (SIGPIPE).
  sig="$(codesign -dvv "$BUILD" 2>&1 || true)"
  [[ "$sig" == *flags=*runtime* ]] || die "the app is signed without the Hardened Runtime flag (codesign -dvv shows it); not packing"
fi
# No library of this Mac's tool chain or of Homebrew may be linked: on another Mac the app would not start. Said, not stopped
# (an unusual path can be on purpose). Every Mach-O in the app is read, the nested ones too.
foreign=0
if command -v otool >/dev/null; then
  while IFS= read -r -d '' f; do
    case "$(file -b "$f" 2>/dev/null)" in *Mach-O*) ;; *) continue ;; esac
    bad_ref="$(otool -L "$f" 2>/dev/null | sed 1d | awk '{print $1}' | grep -E '^(/usr/local/|/opt/homebrew/|/Applications/Xcode|/Library/Developer/)' || true)"
    if [ -n "$bad_ref" ]; then
      echo "build.sh: ${f#"$BUILD"/} links $(printf '%s' "$bad_ref" | tr '\n' ' ')(not on every Mac)" >&2
      foreign=1
    fi
  done < <(find "$BUILD" -type f -print0)
  # A release (release.sh sets DEPLOYS_REQUIRE_MCP=1) stops here: such a link breaks the start on every Mac without that path.
  [ "$foreign" = 0 ] || [ "${DEPLOYS_REQUIRE_MCP:-}" != 1 ] || die "a file of the app links a library that is not on every Mac (above); not packing a release"
fi
if [ "$pack" = 1 ]; then
  (cd build && ditto -c -k --keepParent "Deploy Center.app" "$(basename "$ZIP")")
  echo "Built: $BUILD and $ZIP"
  [ "$fast" = 0 ] || echo "Note: --fast built only $archs; the zip is not universal."
else
  echo "Built: $BUILD ($archs only, no zip; --universal builds both and packs it)"
fi
# --prune: build/ keeps every zip of every version otherwise (hundreds of MB after a few releases). The two newest stay.
if [ "$prune" = 1 ]; then
  keep=0
  while IFS= read -r z; do
    [ -f "$z" ] || continue
    keep=$((keep + 1))
    if [ "$keep" -gt 2 ]; then rm -f "$z"; echo "build.sh: pruned $(basename "$z")"; fi
  done < <(ls -1 build/DeployCenter-*-universal.zip 2>/dev/null | sed -E 's/^(.*DeployCenter-)([0-9.]+)(-universal\.zip)$/\2 \1\2\3/' | sort -t. -k1,1nr -k2,2nr -k3,3nr | sed 's/^[^ ]* //')
fi

if [ "$install" = 1 ]; then
  dest="$HOME/Applications/Deploy Center.app"
  was_running=0
  # The installed app only: a shell whose command line mentions the path is not it, nor the iPhone app in the Simulator.
  running() { pgrep -fq "^$dest/Contents/MacOS/DeployCenter"; }
  if running; then
    was_running=1
    osascript -e 'tell application id "app.deploycenter.mac" to quit' >/dev/null 2>&1 || true
    for _ in $(seq 1 20); do running || break; sleep 0.5; done
    running && die "Deploy Center is still running; quit it and run again"
  fi
  mkdir -p "$HOME/Applications"
  # Copied next to it first, then swapped: a copy that fails (disk full, rights) leaves the old app.
  new="$HOME/Applications/.Deploy Center.app.new.$$" old="$HOME/Applications/.Deploy Center.app.old.$$"
  rm -rf "$new" "$old"
  cp -R "$BUILD" "$new" || { rm -rf "$new"; die "copying to $dest failed; the installed app was not touched"; }
  if [ -e "$dest" ]; then mv "$dest" "$old"; fi
  if ! mv "$new" "$dest"; then
    [ -e "$old" ] && mv "$old" "$dest"
    rm -rf "$new"; die "installing $dest failed; the old app is back"
  fi
  rm -rf "$old"
  echo "Installed: $dest"
  # A local build is not a release: say which one this is (a quarantine flag, a stapled ticket) and not just "installed".
  if command -v xattr >/dev/null && xattr -l "$dest" 2>/dev/null | grep -q 'com.apple.quarantine'; then
    echo "build.sh: the installed app carries the quarantine flag"
  else
    echo "build.sh: the installed app has no quarantine flag (built here, not downloaded)"
  fi
  if command -v xcrun >/dev/null && xcrun stapler validate "$dest" >/dev/null 2>&1; then
    echo "build.sh: the installed app has a notarization ticket"
  else
    echo "build.sh: the installed app is not notarized (a local build: Gatekeeper would not accept it from the internet)"
  fi
  second_copy_note "$dest" "/Applications/Deploy Center.app"
  [ "$was_running" = 0 ] || open "$dest"
fi
