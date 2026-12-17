#!/bin/bash
# Writes Metadata.appintents into a bundle's Resources. Xcode does this step itself; an app built with
# plain swiftc (build.sh) has none without it, and then Shortcuts, Spotlight and the widget settings do not
# see its App Intents. Needs the full Xcode (appintentsmetadataprocessor, not in the Command Line Tools).
# Without it the bundle is built without the metadata and a warning says so; DEPLOYS_REQUIRE_INTENTS=1
# (CI) makes that an error.
#
#   scripts/intents-metadata.sh <module> <Resources dir> <bundle id> <min macOS> <swiftc args and sources …>
#
# The swiftc args must name the same sources and frameworks as the real build: the const values that the
# processor reads come from a second, unoptimized compile of the whole module for this Mac's architecture.
set -euo pipefail
[ "$#" -ge 5 ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
module="$1" out="$2" bundle="$3" minos="$4"; shift 4

skip() {
  if [ "${DEPLOYS_REQUIRE_INTENTS:-}" = 1 ]; then echo "intents-metadata: $*" >&2; exit 1; fi
  echo "intents-metadata: $* – $module is built without Shortcuts actions." >&2; exit 0
}
command -v xcrun >/dev/null || skip "xcrun is missing"
proc="$(xcrun -f appintentsmetadataprocessor 2>/dev/null || true)"
[ -n "$proc" ] || skip "appintentsmetadataprocessor not found (it comes with Xcode, not the Command Line Tools)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
dev="${DEVELOPER_DIR:-$(xcode-select -p)}"
xcode="$(xcodebuild -version 2>/dev/null | sed -n 's/^Build version //p')"
arch="$(uname -m)"

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
# The protocols whose conformances the compiler writes out as const values (the list Xcode's build uses).
printf '%s\n' '["AppIntent","EntityQuery","AppEntity","TransientEntity","AppEnum","AppShortcutProviding",' \
  '"AppShortcutsProvider","AnyResolverProviding","AppIntentsPackage","DynamicOptionsProvider",' \
  '"_IntentValueRepresentable","_AssistantIntentsProvider","_GenerativeFunctionExtractable","IntentValueQuery",' \
  '"Resolver","AppExtension","ExtensionPointDefining"]' > "$work/protocols.json"
swiftc -wmo -Onone -c -parse-as-library -module-name "$module" -target "$arch-apple-macosx$minos" \
  -module-cache-path "build/ModuleCache-intents" \
  -emit-const-values-path "$work/$module.swiftconstvalues" \
  -Xfrontend -const-gather-protocols-file -Xfrontend "$work/protocols.json" \
  -o "$work/$module.o" "$@" > "$work/swiftc.log" 2>&1 || { cat "$work/swiftc.log" >&2; skip "the const-values compile failed"; }
[ -s "$work/$module.swiftconstvalues" ] || skip "swiftc wrote no const values"

for a in "$@"; do case "$a" in *.swift) echo "$a" ;; esac; done > "$work/sources.txt"
echo "$work/$module.swiftconstvalues" > "$work/constvals.txt"
mkdir -p "$out"; rm -rf "$out/Metadata.appintents"
"$proc" --output "$out" --toolchain-dir "$dev/Toolchains/XcodeDefault.xctoolchain" --module-name "$module" \
  --sdk-root "$sdk" --xcode-version "$xcode" --platform-family macOS --deployment-target "$minos" \
  --target-triple "$arch-apple-macos$minos" --bundle-identifier "$bundle" \
  --source-file-list "$work/sources.txt" --swift-const-vals-list "$work/constvals.txt" \
  --compile-time-extraction > "$work/proc.log" 2>&1 || { cat "$work/proc.log" >&2; skip "appintentsmetadataprocessor failed"; }
# The processor can succeed and write nothing (no const values it understood): checked, not trusted.
f="$out/Metadata.appintents/extract.actionsdata"
[ -s "$f" ] || { cat "$work/proc.log" >&2; skip "no $f was written"; }
n="$(grep -o '"identifier" *: *"[A-Za-z]*Intent"' "$f" | sort -u | wc -l | tr -d ' ')"
echo "intents-metadata: $module: $n intents in Metadata.appintents" >&2
