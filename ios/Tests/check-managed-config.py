#!/usr/bin/env python3
"""The managed app configuration: ios/Config/managed-app-config.xml (the form an MDM console shows) and
ios/App/ManagedConfig.swift (what the app reads) name the same keys with the same types, every key is read, every form
field has an English and a German label and description, and no key is meant for a secret (an MDM admin can read every
value, so API keys are never set this way).

    python3 -I ios/Tests/check-managed-config.py [repo root]
"""
import pathlib
import re
import sys
import xml.etree.ElementTree as ET

TYPES = {"string": "string", "boolean": "boolean", "integer": "integer", "stringArray": "string[]"}
SECRET = re.compile(r"token|secret|password|passwd|apikey|api_key|credential", re.I)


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
        if SECRET.search(k):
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
    if tree.findtext("bundleId") != "app.deploycenter.ios":
        problems.append("managed-app-config.xml: bundleId is not app.deploycenter.ios")
    for p in problems:
        print("FAIL", p)
    print(f"managed config: {len(swift_keys)} keys, {len(problems)} problems")
    return 1 if problems else 0


sys.exit(main())
