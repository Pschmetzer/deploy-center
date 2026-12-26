#!/usr/bin/env python3
"""The iPhone app has no third-party code: no Swift package, no CocoaPods or Carthage file, and every `import` is one
of Apple's frameworks listed below. The list is also the app's software bill of materials in
docs/SECURITY-QUESTIONNAIRE.md, so a new framework fails here until it is added to both. IDEEN-74-ios-enterprise K876, K877.

    python3 -I ios/Tests/check-deps.py [repo root]
"""
import pathlib
import re
import sys

FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
APPLE = {
    "ActivityKit", "AppIntents", "AVFoundation", "BackgroundTasks", "CFNetwork", "Charts", "CoreImage", "CoreSpotlight", "CryptoKit", "CommonCrypto", "Foundation", "MediaPlayer", "NaturalLanguage", "Speech",
    "CoreTransferable", "Combine", "GameController", "LocalAuthentication", "MetricKit", "Network", "os", "SafariServices", "Security", "SwiftUI", "TipKit", "UIKit",
    "UniformTypeIdentifiers", "UserNotifications", "WidgetKit",
}


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    bad, used = [], set()
    project = root / "ios/DeployCenter.xcodeproj/project.pbxproj"
    text = project.read_text(encoding="utf-8")
    for marker in ("XCRemoteSwiftPackageReference", "XCLocalSwiftPackageReference", "XCSwiftPackageProductDependency"):
        if marker in text:
            bad.append(f"{project.relative_to(root)}: a Swift package ({marker}); the app has no third-party code")
    for name in ("Podfile", "Cartfile", "Package.resolved", "ios/Package.swift"):
        if list(root.joinpath("ios").rglob(pathlib.Path(name).name)):
            bad.append(f"ios/: {name} found; the app has no third-party code")
    for folder in FOLDERS:
        for path in sorted((root / folder).rglob("*.swift")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                m = re.match(r"\s*(?:@\w+\s+)*import\s+(?:(?:struct|class|enum|func|var|let|protocol|typealias)\s+)?([A-Za-z_]\w*)", line)
                if not m:
                    continue
                used.add(m.group(1))
                if m.group(1) not in APPLE:
                    bad.append(f"{path.relative_to(root)}:{number}: import {m.group(1)} is not on the list of Apple frameworks")
    doc = root / "docs/SECURITY-QUESTIONNAIRE.md"
    listed = set(re.findall(r"`([A-Za-z]+)`", doc.read_text(encoding="utf-8"))) if doc.exists() else set()
    for name in sorted(used - listed):
        bad.append(f"docs/SECURITY-QUESTIONNAIRE.md: the framework {name} is not in the bill of materials")
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        print(f"ok   no third-party code in the iPhone app; {len(used)} Apple frameworks, all in the bill of materials")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
