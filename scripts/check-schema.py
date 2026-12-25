#!/usr/bin/env python3
"""Checks JSON files against docs/deploy-center.schema.json with the standard library only (no jsonschema needed).

    python3 -I scripts/check-schema.py [--schema docs/deploy-center.schema.json] file.json [file.json ...]
    python3 -I scripts/check-schema.py --examples        every examples/**/deploy-center*.json
    python3 -I scripts/check-schema.py --named --schema docs/schema/status.schema.json out.json   also: every field is in the schema
    python3 -I scripts/check-schema.py --named --partial --schema … out.json   a stand-in: fields may be missing, none may be made up

Understands the keywords the schema uses: type, enum, const, properties, additionalProperties, required, items, minItems,
uniqueItems, minLength, maxLength, minimum, maximum, pattern, propertyNames, oneOf and $ref to #/$defs/<name>. A keyword it does not
know is an error, so the schema cannot grow past what this checks without anyone noticing. Exit 0 when every file fits, 1 when not, 2 on a wrong call.
"""
import argparse
import json
import re
import sys
from pathlib import Path

KNOWN = {"$schema", "$id", "$defs", "$ref", "title", "description", "type", "enum", "const", "properties", "additionalProperties", "required",
         "items", "minItems", "uniqueItems", "minLength", "maxLength", "minimum", "maximum", "pattern", "propertyNames", "oneOf", "default",
         "examples", "format"}
PARTIAL = False  # --partial: a missing field is fine (a stand-in answers with the fields its test needs)
NAMED = False  # --named: a field the schema does not name is an error (the answers of the CLI, where a reader ignores new ones)
TYPES = {"object": dict, "array": list, "string": str, "boolean": bool, "null": type(None)}


def is_type(value, name):
    if name == "integer":
        return isinstance(value, int) and not isinstance(value, bool)
    if name == "number":
        return isinstance(value, (int, float)) and not isinstance(value, bool)
    return isinstance(value, TYPES[name]) and not (name != "boolean" and isinstance(value, bool))


def check(value, schema, root, path, errors):
    if schema is True:
        return
    if schema is False:
        errors.append(f"{path}: nothing is allowed here")
        return
    for key in schema:
        if key not in KNOWN and not key.startswith("x-"):
            errors.append(f"{path}: the schema uses the keyword \"{key}\", which scripts/check-schema.py does not know")
    if "$ref" in schema:
        ref = schema["$ref"]
        if not ref.startswith("#/$defs/") or ref[8:] not in root.get("$defs", {}):
            errors.append(f"{path}: cannot follow {ref}")
            return
        check(value, root["$defs"][ref[8:]], root, path, errors)
    t = schema.get("type")
    if t is not None:
        names = t if isinstance(t, list) else [t]
        if not any(is_type(value, n) for n in names):
            errors.append(f"{path}: expected {'/'.join(names)}, got {type(value).__name__}")
            return
    if "enum" in schema and value not in schema["enum"]:
        errors.append(f"{path}: {value!r} is not one of {schema['enum']}")
    if "const" in schema and value != schema["const"]:
        errors.append(f"{path}: must be {schema['const']!r}")
    if isinstance(value, str):
        if "minLength" in schema and len(value) < schema["minLength"]:
            errors.append(f"{path}: shorter than {schema['minLength']}")
        if "maxLength" in schema and len(value) > schema["maxLength"]:
            errors.append(f"{path}: longer than {schema['maxLength']}")
        if "pattern" in schema and not re.search(schema["pattern"], value):
            errors.append(f"{path}: {value!r} does not match {schema['pattern']}")
    if isinstance(value, (int, float)) and not isinstance(value, bool):
        if "minimum" in schema and value < schema["minimum"]:
            errors.append(f"{path}: below {schema['minimum']}")
        if "maximum" in schema and value > schema["maximum"]:
            errors.append(f"{path}: above {schema['maximum']}")
    if isinstance(value, list):
        if "minItems" in schema and len(value) < schema["minItems"]:
            errors.append(f"{path}: fewer than {schema['minItems']} items")
        if schema.get("uniqueItems") and len({json.dumps(v, sort_keys=True) for v in value}) != len(value):
            errors.append(f"{path}: items repeat")
        if "items" in schema:
            for i, v in enumerate(value):
                check(v, schema["items"], root, f"{path}[{i}]", errors)
    if isinstance(value, dict):
        props = schema.get("properties", {})
        for name in [] if PARTIAL else schema.get("required", []):
            if name not in value:
                errors.append(f"{path}: \"{name}\" is missing")
        if "propertyNames" in schema:
            for name in value:
                check(name, schema["propertyNames"], root, f"{path}.{name} (the name)", errors)
        for name, v in value.items():
            if name in props:
                check(v, props[name], root, f"{path}.{name}", errors)
            elif "additionalProperties" in schema:
                check(v, schema["additionalProperties"], root, f"{path}.{name}", errors)
            elif NAMED and props:
                errors.append(f"{path}: \"{name}\" is not in the schema")
    if "oneOf" in schema:
        fits = 0
        for sub in schema["oneOf"]:
            sub_errors = []
            check(value, sub, root, path, sub_errors)
            fits += not sub_errors
        if fits != 1:
            errors.append(f"{path}: fits {fits} of the alternatives, exactly one is needed")


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--schema", default="docs/deploy-center.schema.json")
    ap.add_argument("--examples", action="store_true", help="every examples/**/deploy-center*.json")
    ap.add_argument("--named", action="store_true", help="a field the schema does not name is an error")
    ap.add_argument("--partial", action="store_true", help="a missing required field is no error (the stand-ins of the tests)")
    ap.add_argument("files", nargs="*")
    a = ap.parse_args(argv)
    global NAMED, PARTIAL
    NAMED, PARTIAL = a.named, a.partial
    files = list(a.files)
    if a.examples:
        files += sorted(str(p) for p in Path("examples").rglob("deploy-center*.json"))
    if not files:
        ap.error("no files")
    try:
        schema = json.loads(Path(a.schema).read_text(encoding="utf-8"))
    except (OSError, ValueError) as e:
        print(f"check-schema: cannot read {a.schema}: {e}", file=sys.stderr)
        return 2
    bad = 0
    for f in files:
        try:
            data = json.loads(Path(f).read_text(encoding="utf-8"))
        except (OSError, ValueError) as e:
            print(f"FAIL {f}: {e}")
            bad += 1
            continue
        errors = []
        check(data, schema, schema, "$", errors)
        if errors:
            bad += 1
            print(f"FAIL {f}")
            for e in errors[:10]:
                print(f"     {e}")
        else:
            print(f"ok   {f}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
