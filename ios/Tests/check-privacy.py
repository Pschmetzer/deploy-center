#!/usr/bin/env python3
"""Apple's "required reason" APIs against ios/App/PrivacyInfo.xcprivacy.

A new use of one of them without its entry in the manifest gets the upload refused by App Store Connect.
This reads the Swift sources and fails when the app uses a category the manifest does not declare, or when
the widget extension (widgets/, shared/, ios/Common/), which has no manifest of its own, uses any of them.
A line-by-line search, not a parser: full-line and trailing `//` comments are left out.

    python3 -I ios/Tests/check-privacy.py [repo root]
"""
import pathlib
import plistlib
import re
import sys

PREFIX = "NSPrivacyAccessedAPICategory"
APIS = {
    "UserDefaults": r"\bUserDefaults\b|@AppStorage\b|@SceneStorage\b",
    "FileTimestamp": r"\b(?:modificationDate|creationDate|fileModificationDate|contentModificationDate(?:Key)?|"
                     r"creationDateKey|getattrlist\w*)\b|\b[fl]?stat(?:at)?\(",
    "SystemBootTime": r"\bsystemUptime\b|\bmach_absolute_time\b",
    "DiskSpace": r"\bvolume(?:Available|Total)Capacity\w*|\bsystemFreeSize\b|\bsystemSize\b|\bf?statv?fs\(",
    "ActiveKeyboards": r"\bactiveInputModes\b",
}


def uses(root, folders):
    """category -> "file:line" of its first use in these folders."""
    found = {}
    for folder in folders:
        for path in sorted((root / folder).rglob("*.swift")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if line.lstrip().startswith("//"):
                    continue
                code = line.split(" // ")[0]
                for category, pattern in APIS.items():
                    if category not in found and re.search(pattern, code):
                        found[category] = f"{path.relative_to(root)}:{number}"
    return found


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    with open(root / "ios/App/PrivacyInfo.xcprivacy", "rb") as handle:
        manifest = plistlib.load(handle)
    declared = {e["NSPrivacyAccessedAPIType"].replace(PREFIX, ""): e.get("NSPrivacyAccessedAPITypeReasons") or []
                for e in manifest.get("NSPrivacyAccessedAPITypes", [])}
    app = uses(root, ["ios/App"])
    extension = uses(root, ["widgets", "shared", "ios/Common"])
    problems = [f"{where}: {category} is not declared in ios/App/PrivacyInfo.xcprivacy"
                for category, where in {**extension, **app}.items() if category not in declared]
    problems += [f"{where}: {category} in code of the widget extension, which has no PrivacyInfo.xcprivacy"
                 for category, where in extension.items()]
    problems += [f"ios/App/PrivacyInfo.xcprivacy: {category} has no reason"
                 for category, reasons in declared.items() if not reasons]
    for category in sorted(set(declared) - set(app) - set(extension)):
        print(f"note {category} is declared but no use was found")
    for problem in problems:
        print(f"FAIL {problem}")
    if not problems:
        print(f"ok   required-reason APIs are declared ({', '.join(sorted(app)) or 'none used'})")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
