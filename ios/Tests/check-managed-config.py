#!/usr/bin/env python3
"""The managed app configuration: ios/Config/managed-app-config.xml (the form an MDM console shows) and
ios/App/ManagedConfig.swift (what the app reads) name the same keys with the same types, every key is read, every form
field has an English and a German label and description, and no key is meant for a secret (an MDM admin can read every
value, so API keys are never set this way). Also: docs/MDM.md and MDM.de.md list every key and every policy code of
ios/App/PolicyCheck.swift, the hosts for the firewall are the API hosts of ios/Tests/check-hosts.py, and the example plist
(docs/examples/managed-app-config.plist) and the test profiles (ios/Tests/fixtures/managed) use only known keys.

    python3 -I ios/Tests/check-managed-config.py [repo root]
"""
import pathlib
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

TYPES = {"string": "string", "boolean": "boolean", "integer": "integer", "stringArray": "string[]"}
SECRET = re.compile(r"token|secret|password|passwd|apikey|api_key|credential", re.I)
# Values that look like a real key: GitHub, Vercel, Render and AWS prefixes, a private key block, or a long random run.
VALUE_SECRET = re.compile(r"\b(gh[pousr]_[A-Za-z0-9]{20,}|github_pat_\w{20,}|vcp_\w{16,}|rnd_\w{16,}|AKIA[0-9A-Z]{16})|-----BEGIN [A-Z ]*PRIVATE KEY|[A-Za-z0-9+/_-]{40,}")
# Rules about keys, not keys: their value is true or false.
NOT_SECRET = {"githubFineGrainedOnly"}


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    swift = (root / "ios/App/ManagedConfig.swift").read_text(encoding="utf-8")
    tree = ET.parse(root / "ios/Config/managed-app-config.xml").getroot()
    problems = []
    block = re.search(r"static let keys: \[\(name: String, type: String\)\] = \[(.*?)\n    \]", swift, re.S)
    if not block:
        print("FAIL ManagedConfig.keys not found"); return 1
    swift_keys = dict(re.findall(r'\("(\w+)", "([\w\[\]]+)"\)', block.group(1)))
    xml_keys = {}
    for el in tree.find("dict"):
        if el.tag not in TYPES:
            problems.append(f"managed-app-config.xml: <{el.tag}> is not a type the app reads")
            continue
        xml_keys[el.get("keyName")] = TYPES[el.tag]
    for k in sorted(set(swift_keys) | set(xml_keys)):
        if k not in xml_keys:
            problems.append(f"{k}: read by the app, missing in managed-app-config.xml")
        elif k not in swift_keys:
            problems.append(f"{k}: in managed-app-config.xml, not read by the app")
        elif xml_keys[k] != swift_keys[k]:
            problems.append(f"{k}: {xml_keys[k]} in the XML, {swift_keys[k]} in the app")
        if SECRET.search(k) and k not in NOT_SECRET:
            problems.append(f"{k}: looks meant for a secret; keys are typed on the device, never set by MDM")
    body = swift.split("static func read(", 1)[-1]
    for k in swift_keys:
        if f'"{k}"' not in body:
            problems.append(f"{k}: listed in ManagedConfig.keys but never read")
    fields = {f.get("keyName"): f for f in tree.iter("field")}
    for k in xml_keys:
        f = fields.get(k)
        if f is None:
            problems.append(f"{k}: no <field> in the presentation")
            continue
        for part in ("label", "description"):
            node = f.find(part)
            langs = {l.get("value"): (l.text or "").strip() for l in (node.findall("language") if node is not None else [])}
            for lang in ("en-US", "de-DE"):
                if not langs.get(lang):
                    problems.append(f"{k}: no {lang} {part}")
            if langs.get("en-US") and langs.get("en-US") == langs.get("de-DE"):
                problems.append(f"{k}: the German {part} is the English one")
    # The example plist and the test profiles: known keys with the right types ("broken" is broken on purpose).
    def kind(v):
        if isinstance(v, bool): return "boolean"
        if isinstance(v, int): return "integer"
        if isinstance(v, str): return "string"
        if isinstance(v, list) and all(isinstance(x, str) for x in v): return "string[]"
        return type(v).__name__
    samples = [root / "docs/examples/managed-app-config.plist"] + sorted((root / "ios/Tests/fixtures/managed").glob("*.plist"))
    for path in samples:
        rel = path.relative_to(root)
        try:
            data = plistlib.loads(path.read_bytes())
        except Exception as e:  # noqa: BLE001 - any parse error is the finding
            problems.append(f"{rel}: does not parse ({e})"); continue
        if path.name == "broken.plist":
            continue
        for k, v in data.items():
            # A sample is copied into real MDM consoles: no value that looks like a key or a password (IDEEN-74 1120).
            for x in (v if isinstance(v, list) else [v]):
                if isinstance(x, str) and (VALUE_SECRET.search(x) or SECRET.search(x)):
                    problems.append(f"{rel}: {k} holds what looks like a secret; samples carry no keys")
            if k not in swift_keys:
                problems.append(f"{rel}: {k} is not a key the app reads")
            elif kind(v) != swift_keys[k] and not (swift_keys[k] == "string[]" and isinstance(v, str)):
                problems.append(f"{rel}: {k} is {kind(v)}, the app reads {swift_keys[k]}")
    # The docs: every key and every policy code, the same hosts as check-hosts.py.
    policy = (root / "ios/App/PolicyCheck.swift").read_text(encoding="utf-8")
    codes = re.findall(r'\("(DC-P\d{3})", "', policy)
    for c in set(re.findall(r'add\("(DC-P\d{3})"', policy)) - set(codes):
        problems.append(f"PolicyCheck.swift: {c} is used but not in PolicyCheck.codes")
    hosts_py = (root / "ios/Tests/check-hosts.py").read_text(encoding="utf-8")
    api = set(re.findall(r'"(api\.[a-z]+\.com)"', re.search(r"^API = \{(.*)\}", hosts_py, re.M).group(1)))
    for doc in ("docs/MDM.md", "docs/MDM.de.md"):
        text = (root / doc).read_text(encoding="utf-8")
        for k in swift_keys:
            if f"| `{k}` |" not in text:
                problems.append(f"{doc}: no row for the key {k}")
        listed = set(re.findall(r"`(DC-P\d{3})`", text))
        for c in sorted(set(codes) ^ listed):
            problems.append(f"{doc}: policy code {c} " + ("missing" if c in codes else "is not in PolicyCheck.swift"))
        named = set(re.findall(r"^- `(api\.[a-z.]+)`$", text, re.M))
        if named != api:
            problems.append(f"{doc}: the hosts {sorted(named)} are not check-hosts.py's {sorted(api)}")
    if tree.findtext("bundleId") != "app.deploycenter.ios":
        problems.append("managed-app-config.xml: bundleId is not app.deploycenter.ios")
    # What leaves the app is gated: every ShareLink carries .managedShare (ios/App/ManagedShare.swift).
    for f in sorted((root / "ios/App").glob("*.swift")):
        code = re.sub(r"^\s*//.*$", "", f.read_text(encoding="utf-8"), flags=re.M)
        links, gated = len(re.findall(r"\bShareLink\b", code)), code.count(".managedShare(")
        if f.name != "ManagedShare.swift" and links != gated:
            problems.append(f"{f.name}: {links} ShareLink, {gated} .managedShare( (every ShareLink carries one)")
    # Every Action of ManagedConfig has a caller in the app: a rule nobody asks does nothing. Deleting a key is never refused.
    app = "".join(f.read_text(encoding="utf-8") for f in (root / "ios/App").glob("*.swift") if f.name != "ManagedConfig.swift")
    cases = re.search(r"enum Action: Equatable \{(.*?)var changesAHost", swift, re.S).group(1)
    actions = [n.split("(")[0].strip() for line in re.findall(r"^\s*case (.+)$", cases, re.M) for n in line.split(",")]
    for a in actions:
        # saveKey is asked through keyEditRefusal, which first looks whether a key would be replaced at all.
        asked = r"\.keyEditRefusal\(" if a == "saveKey" else r"(?:refusal|refusedByRole|managedShare)\(\.%s\b" % a
        if a != "deleteKey" and not re.search(asked, app):
            problems.append(f"ManagedConfig.Action.{a}: nobody in ios/App asks for it")
    for helper in ("spotlight", "undoSeconds", "screenshotGuard", "widgetDetails", "liveActivities", "costs"):
        if f".{helper}(user:" not in app:
            problems.append(f"ManagedConfig.{helper}(user:): nobody in ios/App asks for it")
    for p in problems:
        print("FAIL", p)
    print(f"managed config: {len(swift_keys)} keys, {len(codes)} policy codes, {len(samples)} sample profiles, {len(problems)} problems")
    return 1 if problems else 0


sys.exit(main())
