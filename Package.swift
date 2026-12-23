// swift-tools-version:6.0
// For Xcode and SourceKit only: `open Package.swift` gives the app's sources code completion, jump to
// definition and live errors, and runs the app tests (scheme AppTests, or `swift run AppTests`). The release build
// stays ./build.sh (universal binary, Sparkle framework, signing, widgets), and tests/app-tests.sh stays the gate.
// Nothing here is built by CI or shipped. Pin Sparkle like scripts/sparkle.sh (scripts/check-release.py compares
// the two; the checksum is pinned there). No widget target: it needs shared/ too, and SwiftPM does not let two
// targets have the same sources.
//
// DeployCenterCore is the app without @main: the app's sources, shared/ and the tests of tests/app (one module, so
// no test needs an import). The app and the test runner are thin targets on top of it; they see its internal names
// through `@testable import`, inside `#if SWIFT_PACKAGE` (build.sh and tests/app-tests.sh compile without it), so
// only debug builds work here. TestIsolation keeps a test run away from this account, as tests/isolate.sh does.
import PackageDescription

let package = Package(
    name: "DeployCenter",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "DeployCenter", targets: ["DeployCenter"])],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(
            name: "DeployCenterCore",
            path: ".",
            // ios and widgets hold catalogs SwiftPM would take for this target's resources.
            exclude: ["app/App.swift", "app/SoftwareUpdate.swift", "app/AppIcon.icns", "app/Localizable", "ios", "widgets",
                      "tests/app/main.swift"],
            sources: ["app", "shared", "tests/app"]
        ),
        .executableTarget(
            name: "DeployCenter",
            dependencies: ["DeployCenterCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "app",
            exclude: ["AppIcon.icns", "Localizable"],
            sources: ["App.swift", "SoftwareUpdate.swift"]
        ),
        .executableTarget(
            name: "AppTests",
            dependencies: ["DeployCenterCore", "TestIsolation"],
            path: "tests/app",
            sources: ["main.swift"]
        ),
        .target(name: "TestIsolation", path: "tests/xcode/isolation"),
    ],
    swiftLanguageModes: [.v5]
)
