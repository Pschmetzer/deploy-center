#!/usr/bin/env python3
"""Static security and privacy rules of the iPhone app (ios/, widgets/, shared/). No Mac, no network.

A line-by-line reading, not a parser: full-line `//` comments are left out. Each rule names the place that breaks it.

 1 writes   A request that changes something (POST, PATCH, PUT, DELETE) is only made in the API clients
            (ios/App/Client*.swift).
 2 faceid   Every call of a client method that changes something (deploy, cancel, rollback, service actions,
            auto-deploy) sits in a function that asks for Face ID (`authenticate(`) before it. A call with
            `authenticated: true` sits in such a function too.
 3 links    The deep link handler (`.onOpenURL`) starts nothing: no deploy, rollback, cancel or service action.
            `deploycenter://deploy` may only open the question (`confirmDeployKey`).
 4 intents  An intent named for a deploy, a rollback or a cancel opens the app and needs the device unlocked.
 5 keychain Keys stay on the device: every `kSecAttrAccessible…` in the iPhone app is a `…ThisDeviceOnly` value
            (shared/PhoneLink.swift syncs on purpose and is the Mac's item).
 6 lock     Notifications hide project names with "Unlock on open", the MDM's requireAppLock or masked names; the morning and evening
            summaries carry numbers only.
 7 widgets  Widgets and Live Activities mark project names, titles and details as `.privacySensitive()`, so the
            locked screen can redact them.
 8 logs     No `print`, `NSLog` or `debugPrint`; a `Logger` line names no key, token or secret.
 9 share    The build log is shared and copied masked (LogMask) and the copy stays on this device and expires;
            the diagnostics text reads no key.
10 plist    No App Transport Security exceptions; the Face ID purpose text is set; the entitlements are the known ones.
11 keys     A key is never put into UserDefaults or @AppStorage; widgets read no key (no `Keychain.`, no `SecItem` in
            widgets/); the app declares no document or imported type, so no file can bring a key in (IDEEN-74 G 520,
            559, 561, 562: the App Group holds the snapshot only, see shared/DeploySnapshot.swift).
12 strict   With strict protection no key is read in the background: the background refresh, the "Check now" shortcut,
            KeepAlive and the deploy follow ask `Keychain.mayRead(` before they read a key or ask for background time.
13 mdm      A company's off switch is asked where the thing happens: screenshotProtection by the recording cover and
            its "show for this recording" button; allowMacLink, allowQRLink and allowLinkedKeys by the Mac's keys and the
            code; allowDemoMode by the demo switch itself.

    python3 -I ios/Tests/check-security.py [repo root]
"""
import pathlib
import json
import plistlib
import re
import sys

FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
MUTATING_CLIENT = ("deploy", "cancel", "rollback", "rollBack", "advanceRolling", "service", "setAutoDeploy", "promote", "redeploy", "restart", "suspend", "resume")
ENTITLEMENTS = {
    # time-sensitive: "I am on call" lets a production failure through a Focus (IDEEN-74 1053); it reads and sends nothing.
    "ios/Config/DeployCenter.entitlements": {"com.apple.security.application-groups", "keychain-access-groups",
                                             "com.apple.developer.usernotifications.time-sensitive"},
    "ios/Config/DeployCenterWidgets.entitlements": {"com.apple.security.application-groups"},
}
# Control Center labels cannot be redacted; the control shows a name the person picked themselves.
WIDGET_TEXT_OK = {"widgets/MoreControls.swift"}


# (file, function, what reads a key or keeps the app running there): `Keychain.mayRead(` comes before it.
BACKGROUND = [
    ("ios/App/DeployCenterApp.swift", "schedule", r"BGAppRefreshTaskRequest\("),
    ("ios/App/DeployCenterApp.swift", "run", r"forgetKeptTokens|refreshLink|hasAccount|\.reload\("),
    ("ios/App/SiriExtras.swift", "perform", r"forgetKeptTokens|refreshLink|hasAccount"),
    ("ios/App/KeepAlive.swift", "start", r"beginBackgroundTask|submitContinued"),
    ("ios/App/PhoneStoreHistory.swift", "follow", r"self\.status\("),
]


def code_lines(path):
    """(number, line) without full-line comments and without a trailing `// …` comment."""
    out = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        out.append((number, re.sub(r"\s//\s.*$", "", line)))
    return out


def functions(lines):
    """[(start number, name, [(number, line), …])]: each `func` with the lines up to the next `func` at its depth or less."""
    found = []
    for i, (number, line) in enumerate(lines):
        m = re.match(r"^(\s*)(?:@\w+\s+)*(?:(?:private|fileprivate|public|internal|static|nonisolated|override|final|mutating)\s+)*func\s+(\w+)", line)
        if not m:
            continue
        indent = len(m.group(1))
        body = [(number, line)]
        for number2, line2 in lines[i + 1:]:
            lead = len(line2) - len(line2.lstrip())
            if line2.strip() and lead <= indent:   # the closing brace or the next member at the same depth
                break
            body.append((number2, line2))
        found.append((number, m.group(2), body))
    return found


def check(root):
    root = pathlib.Path(root)
    bad = []
    files = [p for folder in FOLDERS for p in sorted((root / folder).rglob("*.swift"))]
    rel = lambda p: str(p.relative_to(root))  # noqa: E731

    for path in files:
        lines = code_lines(path)
        name = rel(path)
        is_client = name.startswith("ios/App/Client")

        # 1 writes
        for number, line in lines:
            if re.search(r'"(POST|PATCH|PUT|DELETE)"', line) and not is_client:
                bad.append(f"writes: {name}:{number}: a request that changes something outside the API clients")

        # 2 faceid
        if not is_client and name.startswith("ios/"):
            calls = re.compile(r"try await [^;]*?\.(" + "|".join(MUTATING_CLIENT) + r")\(")
            for start, fname, body in functions(lines):
                asked = False
                for number, line in body:
                    if "authenticate(" in line:
                        asked = True
                    if calls.search(line) and not asked:
                        bad.append(f"faceid: {name}:{number}: {fname}() changes something without asking for Face ID first")
                    if re.search(r"authenticated:\s*true", line) and not asked:
                        bad.append(f"faceid: {name}:{number}: {fname}() passes authenticated: true without asking for Face ID")

        # 3 links
        text = "\n".join(line for _, line in lines)
        for m in re.finditer(r"\.onOpenURL\s*\{", text):
            depth, i = 0, m.end() - 1
            while i < len(text):
                depth += {"{": 1, "}": -1}.get(text[i], 0)
                if depth == 0:
                    break
                i += 1
            handler = text[m.end():i]
            for verb in ("deploy", "deployMany", "rollback", "cancelBuild", "serviceAction", "setAutoDeploy"):
                if re.search(r"\bstore\." + verb + r"\(", handler):
                    bad.append(f"links: {name}: the deep link handler calls store.{verb}(): a link may only open a question")

        # 4 intents
        for m in re.finditer(r"struct (\w*(?:Deploy|Rollback|Cancel|StopAll|LockMac)\w*Intent)\s*:\s*(\w+)", text):
            end = text.find("\nstruct ", m.end())
            block = text[m.end(): end if end > 0 else len(text)]
            if m.group(2) in ("WidgetConfigurationIntent", "ControlConfigurationIntent"):
                continue
            if "openAppWhenRun = true" not in block:
                bad.append(f"intents: {name}: {m.group(1)} must open the app (openAppWhenRun = true)")
            if not re.search(r"authenticationPolicy[^=]*=\s*\.requires(?:Local Device)?\w*Authentication", block.replace("LocalDevice", "Local Device")):
                bad.append(f"intents: {name}: {m.group(1)} must need the device unlocked (authenticationPolicy)")

        # 5 keychain
        if name.startswith("ios/"):
            for number, line in lines:
                for value in re.findall(r"kSecAttrAccessible(\w+)", line):
                    if not value.endswith("ThisDeviceOnly"):
                        bad.append(f"keychain: {name}:{number}: kSecAttrAccessible{value} lets a key leave this device")

        # 8 logs
        for number, line in lines:
            if re.search(r"(?<![\w.])(print|debugPrint|NSLog)\(", line):
                bad.append(f"logs: {name}:{number}: print/NSLog writes to the device log; use nothing or a Logger without data")
            if "Logger(" in line and re.search(r"(?i)\\\((?:[^)]*\b(?:token|key|secret|password)\b)", line):
                bad.append(f"logs: {name}:{number}: a Logger line names a key or token")

        # 7 widgets
        if name.startswith("widgets/") and name not in WIDGET_TEXT_OK:
            for i, (number, line) in enumerate(lines):
                if re.search(r"Text\(\(?[\w.]*\.(?:name|title|message|project|detail)\b", line):
                    near = " ".join(l for _, l in lines[i:i + 3])
                    if ".privacySensitive()" not in near:
                        bad.append(f"widgets: {name}:{number}: a name or title without .privacySensitive()")

    # 11 keys
    for path in files:
        name = rel(path)
        for number, line in code_lines(path):
            if re.search(r"(UserDefaults|defaults)\b[^\n]*\.set\(", line) and re.search(r"Keychain\.(get|lookup)\(|\btoken\b|\bapiKey\b|\bsecret\b", line):
                bad.append(f"keys: {name}:{number}: a key goes into UserDefaults")
            if re.search(r"@AppStorage\(\"[^\"]*(?i:token|apikey|secret)", line):
                bad.append(f"keys: {name}:{number}: a key in @AppStorage")
            if name.startswith("widgets/") and re.search(r"\bKeychain\.|\bSecItem", line):
                bad.append(f"keys: {name}:{number}: a widget reads the keychain")

    # 12 strict
    for name, fname, reads in BACKGROUND:
        path = root / name
        if not path.exists():
            continue
        hits = [body for _, f, body in functions(code_lines(path)) if f == fname and any(re.search(reads, l) for _, l in body)]
        if not hits:
            bad.append(f"strict: {name}: {fname}() not found; update BACKGROUND in check-security.py")
        for body in hits:
            asked = False
            for number, line in body:
                asked = asked or "Keychain.mayRead(" in line
                if re.search(reads, line) and not asked:
                    bad.append(f"strict: {name}:{number}: {fname}() reads a key or stays running without asking Keychain.mayRead( first")
                    break

    # 6 lock
    notes = root / "ios/App/Notes.swift"
    if notes.exists():
        t = notes.read_text(encoding="utf-8")
        # Every place that shows or keeps a text: the notification and the history of one that was not shown.
        hides = re.findall(r"let hide = (.+)", t)
        if not hides or any(h.strip() != "await PhoneStore.hideNames" for h in hides) or not re.search(r"\(hide \?", t) \
                or re.search(r"box\.keep\([^\n]*text: (?!hide \?)", t):
            bad.append("lock: ios/App/Notes.swift: notifications must hide names by PhoneStore.hideNames (app lock of the person or the MDM, masked names)")
        if "NoteEnterprise.masked(" not in t:
            bad.append("lock: ios/App/Notes.swift: notifications must follow the MDM's notificationPreview (NoteEnterprise.masked)")
    rule = root / "ios/App/PhoneStore.swift"
    if rule.exists():
        t = rule.read_text(encoding="utf-8")
        if not ('managedFlag("requireAppLock")' in t and "var hideNames: Bool { lockOnOpen || NameMask.on }" in t):
            bad.append("lock: ios/App/PhoneStore.swift: hideNames must hold with the lock, also the MDM's requireAppLock, and masked names")
    summary = root / "ios/App/MorningSummaryNote.swift"
    if summary.exists():
        for number, line in code_lines(summary):
            if re.search(r"\.(name|shownName|message|domain)\b", line) and "text" in line:
                bad.append(f"lock: ios/App/MorningSummaryNote.swift:{number}: a summary on the lock screen names a project")

    # 13 mdm
    for name, needle in (("RootParts.swift", "captureShown"), ("Overlays.swift", "showWhileCaptured = true")):
        p = root / "ios/App" / name
        if p.exists():
            t = p.read_text(encoding="utf-8")
            if needle in t and "screenshotGuard(user: false)" not in t:
                bad.append(f"mdm: ios/App/{name}: names during a recording must ask screenshotGuard (MDM screenshotProtection)")
    store = root / "ios/App/PhoneStore.swift"
    if store.exists():
        t = store.read_text(encoding="utf-8")
        for needle, what in (("!ignoreLink, Self.linkRefusal == nil", "the Mac's iCloud keys (allowMacLink, allowLinkedKeys)"),
                             ("if let why = Self.codeRefusal {", "keys from a code (allowQRLink, allowLinkedKeys)"),
                             ("if demo, let why = ManagedConfig.current.refusal(.demoMode)", "the demo (allowDemoMode)"),
                             ('if demoRefused { d.set(false, forKey: "demo") }', "a demo left on at launch (allowDemoMode)")):
            if needle not in t:
                bad.append(f"mdm: ios/App/PhoneStore.swift: the MDM's switch for {what} is not asked")

    # 9 share
    history = root / "ios/App/PhoneStoreHistory.swift"
    if history.exists() and "LogMask.mask(" not in history.read_text(encoding="utf-8"):
        bad.append("share: ios/App/PhoneStoreHistory.swift: the build log is no longer masked with LogMask")
    log_view = root / "ios/App/BuildLogView.swift"
    if log_view.exists():
        t = log_view.read_text(encoding="utf-8")
        for m in re.finditer(r"UIPasteboard\.general\.(?:setItems|string\s*=)[^\n]*\n?[^\n]*", t):
            seg = m.group(0)
            if "setItems" in seg and not (".localOnly" in seg and ".expirationDate" in seg):
                bad.append("share: ios/App/BuildLogView.swift: a copied log must stay on this device and expire")
    diag = root / "ios/App/Diagnostics.swift"
    if diag.exists():
        for number, line in code_lines(diag):
            if re.search(r"Keychain\.(get|lookup)\(|\btoken\(", line):
                bad.append(f"share: ios/App/Diagnostics.swift:{number}: the diagnostics text reads a key")
    # A copy stays on this device and expires: only Clip.swift and the log view (checked above) write. Clearing is fine.
    for path in files:
        if rel(path) in ("ios/App/Clip.swift", "ios/App/BuildLogView.swift"):
            continue
        for number, line in code_lines(path):
            if re.search(r"UIPasteboard\.general\.(?:set\w*\(|(?:string|strings|url|urls|image)\s*=[^=])", line):
                bad.append(f"share: {rel(path)}:{number}: copy through Clip.copy (local to the device, expires)")
    for path in files:
        for number, line in code_lines(path):
            if "UIPasteboard" in line and "=" in line and re.search(r"Keychain\.get\(|\btoken\(", line):
                bad.append(f"share: {rel(path)}:{number}: a key goes to the pasteboard")

    # 10 plist
    info = root / "ios/Config/Info.plist"
    if info.exists():
        with open(info, "rb") as handle:
            plist = plistlib.load(handle)
        ats = plist.get("NSAppTransportSecurity") or {}
        for k in ("CFBundleDocumentTypes", "UTImportedTypeDeclarations", "UTExportedTypeDeclarations", "LSSupportsOpeningDocumentsInPlace"):
            if plist.get(k):
                bad.append(f"keys: ios/Config/Info.plist: {k} lets a file come in; keys are typed, linked or signed in, never imported")
        if ats.get("NSAllowsArbitraryLoads") or ats.get("NSExceptionDomains") or ats.get("NSAllowsArbitraryLoadsInWebContent"):
            bad.append("plist: ios/Config/Info.plist: App Transport Security exceptions")
    # IDEEN-74 247: a notification action that deploys, rolls back or approves opens the app and needs the device unlocked
    # (.foreground and .authenticationRequired), so Face ID is asked in the app; never an action that acts from the note.
    for path in files:
        text = path.read_text(encoding="utf-8")
        # Each call whole (to its closing parenthesis), whatever its line breaks, its identifier a name or a string;
        # options left out are [] (no unlock asked).
        for m in re.finditer(r"UNNotificationAction\s*\(", text):
            depth, i = 1, m.end()
            while i < len(text) and depth:
                depth += {"(": 1, ")": -1}.get(text[i], 0)
                i += 1
            call = text[m.end():i - 1]
            ident = re.search(r"identifier:\s*([^,]+)", call)
            title = re.search(r"title:\s*(.+?)(?:,\s*options:|$)", call, re.S)
            opts = re.search(r"options:\s*\[([^\]]*)\]", call)
            ident, title, opts = (ident.group(1).strip() if ident else ""), (title.group(1).strip() if title else ""), (opts.group(1) if opts else "")
            if re.search(r"deploy|rollback|roll back|approv", ident + " " + title, re.I) and not (".foreground" in opts and ".authenticationRequired" in opts):
                bad.append(f"notes: {rel(path)}: the action {ident} ({title[:40]}) acts without opening the app and unlocking the device")
    project = root / "ios/DeployCenter.xcodeproj/project.pbxproj"
    if project.exists() and "INFOPLIST_KEY_NSFaceIDUsageDescription" not in project.read_text(encoding="utf-8"):
        bad.append("plist: the Face ID purpose text (NSFaceIDUsageDescription) is missing")
    # Every permission question of the system is asked in German too, with the same English text as the project's.
    catalog = root / "ios/App/InfoPlist.xcstrings"
    if project.exists() and catalog.exists():
        strings = json.loads(catalog.read_text(encoding="utf-8"))["strings"]
        for key, text in sorted(set(re.findall(r'INFOPLIST_KEY_(NS\w+UsageDescription) = "((?:[^"\\]|\\.)*)";', project.read_text(encoding="utf-8")))):
            words = {lang: v["stringUnit"]["value"] for lang, v in strings.get(key, {}).get("localizations", {}).items()}
            if words.get("en") != text or not words.get("de"):
                bad.append(f"plist: {key} needs an entry in InfoPlist.xcstrings with a German text and the project's English one")
    for path, allowed in ENTITLEMENTS.items():
        p = root / path
        if p.exists():
            with open(p, "rb") as handle:
                keys = set(plistlib.load(handle))
            for extra in sorted(keys - allowed):
                bad.append(f"plist: {path}: unexpected entitlement {extra}")
    return bad


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2]
    bad = check(root)
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        print("ok   security rules: writes, Face ID, links, intents, keychain, lock screen, widgets, logs, sharing, plist, keys, strict protection, MDM switches")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
