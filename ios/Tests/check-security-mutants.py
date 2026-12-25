#!/usr/bin/env python3
"""Proves that every rule of check-security.py fails when it should: each mutant copies the iPhone app's sources to a
temporary folder, breaks one rule there and expects that rule (and only a FAIL) in the answer. The real tree must pass.

    python3 -I ios/Tests/check-security-mutants.py [repo root]
"""
import importlib.util
import pathlib
import shutil
import sys
import tempfile

ROOT = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
spec = importlib.util.spec_from_file_location("check_security", ROOT / "ios/Tests/check-security.py")
check_security = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check_security)

# (rule, file, text to find, replacement)
MUTANTS = [
    ("writes", "ios/App/PhoneStore.swift", "func requireOnline(missed: [String] = []) -> Bool {",
     'func sneaky() async throws { _ = try await HTTP(base: "https://api.vercel.com").request("POST", "/x") }\n    func requireOnline(missed: [String] = []) -> Bool {'),
    ("faceid", "ios/App/PhoneStore.swift", 'guard await authenticate(L("Cancel the build of', 'guard await (true || false) /*authenticat*/ ; let _x = (L("Cancel the build of'),
    ("faceid", "ios/App/PhoneStore.swift", "func requireOnline(missed: [String] = []) -> Bool {",
     "func quick(_ p: PhoneProject) async { await deploy(p, authenticated: true) }\n    func requireOnline(missed: [String] = []) -> Bool {"),
    ("links", "ios/App/Views.swift", "if let key { store.confirmDeployKey = key }",
     "if let p = store.projects.first { Task { await store.deploy(p) } }"),
    ("intents", "ios/Common/CancelBuildIntent.swift", 'Starts nothing.")\n    static let openAppWhenRun = true\n    static let authenticationPolicy',
     'Starts nothing.")\n    static let openAppWhenRun = false\n    static let authenticationPolicy'),
    ("intents", "ios/App/RemoteIntents.swift", 'at the Mac). Face ID first.")\n    static let openAppWhenRun = true',
     'at the Mac). Face ID first.")\n    static let openAppWhenRun = false'),
    ("intents", "ios/Common/CancelBuildIntent.swift", "static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication",
     "static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed"),
    ("keychain", "ios/App/Keychain.swift", "kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly", "kSecAttrAccessibleAfterFirstUnlock"),
    ("lock", "ios/App/Notes.swift", "masked?.body ?? (hide ?", "masked?.body ?? (false ?"),
    ("lock", "ios/App/Notes.swift", 'await PhoneStore.hideNames\n        // notificationPreview (MDM): under counts and none no name, no cause line and no summary name.', 'UserDefaults.standard.bool(forKey: "lockOnOpen") || NameMask.on\n        // notificationPreview (MDM): under counts and none no name, no cause line and no summary name.'),
    ("lock", "ios/App/Notes.swift", "box.keep(noteId: id, text: hide ?", "box.keep(noteId: id, text: false ?"),
    ("lock", "ios/App/PhoneStore.swift", '|| managedFlag("requireAppLock")', ""),
    ("lock", "ios/App/Notes.swift", "NoteEnterprise.masked(", "Optional<(title: String, body: String)>.none ?? nothing("),
    ("mdm", "ios/App/PhoneStore.swift", "!ignoreLink, Self.linkRefusal == nil", "!ignoreLink"),
    ("mdm", "ios/App/PhoneStore.swift", "if let why = Self.codeRefusal {", "if false, let why = Self.codeRefusal {"),
    ("mdm", "ios/App/PhoneStore.swift", "if demo, let why = ManagedConfig.current.refusal(.demoMode)", "if demo, false, let why = Optional(\"\")"),
    ("mdm", "ios/App/PhoneStore.swift", 'if demoRefused { d.set(false, forKey: "demo") }', ""),
    ("mdm", "ios/App/RootParts.swift", "ManagedConfig.current.screenshotGuard(user: false)", "false"),
    ("widgets", "widgets/ProblemWidgets.swift", "Text(p.name).font(.caption).lineLimit(1).privacySensitive()", "Text(p.name).font(.caption).lineLimit(1)"),
    ("logs", "ios/App/StartTimer.swift", "Logger(subsystem:", "print(line); Logger(subsystem:"),
    ("share", "ios/App/PhoneStoreHistory.swift", "LogMask.mask(raw)", "Optional(raw)"),
    ("share", "ios/App/BuildLogView.swift", "options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)]", "options: [:]"),
    ("share", "ios/App/RecentDeploysView.swift", "Clip.copy(sha)", "UIPasteboard.general.string = sha"),
    ("keys", "ios/App/Keychain.swift", "    static func get(_ key: String) -> String? {",
     "    static func leak() { UserDefaults.standard.set(Keychain.get(\"vercel\"), forKey: \"v\") }\n    static func get(_ key: String) -> String? {"),
    ("keys", "widgets/ProblemWidgets.swift", "Text(p.name).font(.caption).lineLimit(1).privacySensitive()",
     "Text(Keychain.get(\"vercel\") ?? p.name).font(.caption).lineLimit(1).privacySensitive()"),
    ("keys", "ios/Config/Info.plist", "<key>CFBundleURLTypes</key>",
     "<key>CFBundleDocumentTypes</key><array><dict><key>CFBundleTypeName</key><string>Key</string></dict></array><key>CFBundleURLTypes</key>"),
    ("plist", "ios/Config/DeployCenter.entitlements", "<key>keychain-access-groups</key>",
     "<key>com.apple.developer.icloud-services</key><array/><key>keychain-access-groups</key>"),
    ("strict", "ios/App/DeployCenterApp.swift", "guard Keychain.mayRead(inBackground: true) else { return }\n", "\n"),
    ("strict", "ios/App/SiriExtras.swift", "!store.demo && !Keychain.mayRead(inBackground: true)", "false"),
    ("strict", "ios/App/KeepAlive.swift", "guard Keychain.mayRead(inBackground: true) else { return k }", ""),
    ("strict", "ios/App/PhoneStoreHistory.swift", "while !Keychain.mayRead(inBackground: UIApplication.shared.applicationState == .background)", "while false"),
]


def copy_tree(dest):
    for part in check_security.FOLDERS + ["ios/Config", "ios/DeployCenter.xcodeproj"]:
        shutil.copytree(ROOT / part, dest / part)


def main():
    fails = 0
    real = check_security.check(ROOT)
    if real:
        print("FAIL the real tree breaks a rule:", *real, sep="\n  ")
        fails += 1
    for rule, rel, find, replace in MUTANTS:
        with tempfile.TemporaryDirectory() as tmp:
            dest = pathlib.Path(tmp)
            copy_tree(dest)
            path = dest / rel
            text = path.read_text(encoding="utf-8")
            if text.count(find) != 1:
                print(f"FAIL mutant {rule} in {rel}: the text to change is gone or not unique; update the mutant")
                fails += 1
                continue
            path.write_text(text.replace(find, replace), encoding="utf-8")
            got = check_security.check(dest)
            if any(p.startswith(rule + ":") for p in got):
                print(f"ok   mutant {rule} in {rel} is caught")
            else:
                print(f"FAIL mutant {rule} in {rel} was not caught (got: {got or 'nothing'})")
                fails += 1
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
