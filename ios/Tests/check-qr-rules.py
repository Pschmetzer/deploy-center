#!/usr/bin/env python3
"""The QR code that carries the keys from the Mac to the iPhone, checked without a Mac.

shared/PhoneLink.swift decides whether a scanned code is taken (`read(qr:now:)`): ours or not, a newer
format, too old (a photo of the screen) or from too far ahead (a wrong clock), empty. The Swift tests in
ios/Tests/main.swift need swiftc; this mirrors the same rule in Python, reads the limits from the Swift
source, runs the same cases plus the edges, and checks that the Mac shows a code for less time than the
iPhone accepts it (app/PhoneLinkMac.swift). A line search, not a parser: when the Swift changes shape,
this fails and says which line it no longer finds.

    python3 -I ios/Tests/check-qr-rules.py [repo root]
"""
import base64
import binascii
import json
import pathlib
import re
import sys

# Swift's JSONEncoder writes a Date as seconds since 2001-01-01 (its default strategy).
APPLE_EPOCH = 978307200
REQUIRED = ("vercel", "vercelTeam", "render", "github", "updated")  # synthesized Codable: no default when missing


def limits(src):
    def one(pattern, what):
        m = re.search(pattern, src)
        if not m:
            raise SystemExit(f"FAIL shared/PhoneLink.swift: {what} not found")
        return m.group(1)
    return {
        "prefix": one(r'static let qrPrefix = "([^"]+)"', "qrPrefix"),
        "locked": one(r'static let qrLockedPrefix = "([^"]+)"', "qrLockedPrefix"),
        "max_age": float(one(r"static let qrMaxAge: TimeInterval = (\d+(?:\.\d+)?)", "qrMaxAge")),
        "max_ahead": float(one(r"static let qrMaxAhead: TimeInterval = (\d+(?:\.\d+)?)", "qrMaxAhead")),
    }


def read(qr, now, lim):
    """PhoneLink.read(qr:now:) in Python; `now` in seconds since 1970."""
    if not qr.startswith("deploycenter-link:"):
        return "notOurs"
    if qr.startswith(lim["locked"]):
        return "locked"
    if not qr.startswith(lim["prefix"]):
        return "newerVersion"
    try:
        # Data(base64Encoded:) takes no whitespace and wants the padding.
        raw = base64.b64decode(qr[len(lim["prefix"]):], validate=True)
        k = json.loads(raw)
    except (binascii.Error, ValueError):
        return "notOurs"
    if not isinstance(k, dict) or any(f not in k for f in REQUIRED) \
            or not all(isinstance(k[f], str) for f in REQUIRED[:4]) \
            or isinstance(k["updated"], bool) or not isinstance(k["updated"], (int, float)):
        return "notOurs"
    age = now - (k["updated"] + APPLE_EPOCH)
    if not (-lim["max_ahead"] <= age <= lim["max_age"]):
        return "expired"
    return "empty" if k["vercel"] == "" and k["render"] == "" else "keys"


def code(lim, updated, **over):
    """What qrText(_:) makes, `updated` in seconds since 1970."""
    k = {"vercel": "tok", "vercelTeam": "", "render": "", "github": "", "updated": updated - APPLE_EPOCH, "once": "x1"}
    k.update(over)
    k = {f: v for f, v in k.items() if v is not None}
    return lim["prefix"] + base64.b64encode(json.dumps(k).encode()).decode()


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    src = (root / "shared/PhoneLink.swift").read_text(encoding="utf-8")
    mac = (root / "app/PhoneLinkMac.swift").read_text(encoding="utf-8")
    lim = limits(src)
    now = 1_800_000_000.0
    fails = 0

    def check(ok, name):
        nonlocal fails
        print(("ok   " if ok else "FAIL ") + name)
        fails += not ok

    def case(name, qr, want):
        got = read(qr, now, lim)
        check(got == want, f"{name}: {got}" + ("" if got == want else f", expected {want}"))

    # The cases of ios/Tests/main.swift, then the edges.
    case("30 s old is taken", code(lim, now - 30), "keys")
    case("200 s old is too old", code(lim, now - 200), "expired")
    case("10 s ahead (clock) is taken", code(lim, now + 10), "keys")
    case("two minutes ahead is refused", code(lim, now + 120), "expired")
    case("exactly qrMaxAge old is taken", code(lim, now - lim["max_age"]), "keys")
    case("a second past qrMaxAge is refused", code(lim, now - lim["max_age"] - 1), "expired")
    case("exactly qrMaxAhead ahead is taken", code(lim, now + lim["max_ahead"]), "keys")
    case("a second past qrMaxAhead is refused", code(lim, now + lim["max_ahead"] + 1), "expired")
    case("a web address", "https://example.com/deploycenter-link:1:", "notOurs")
    case("a newer format", code(lim, now).replace(lim["prefix"], "deploycenter-link:3:", 1), "newerVersion")
    case("a code locked with a password", code(lim, now).replace(lim["prefix"], lim["locked"], 1), "locked")
    case("not base64", lim["prefix"] + "%%%", "notOurs")
    padded = next(c for c in (code(lim, now, once="x" * n) for n in range(1, 4)) if c.endswith("="))
    case("base64 without its padding", padded.rstrip("="), "notOurs")
    case("base64 of something else", lim["prefix"] + base64.b64encode(b"hello").decode(), "notOurs")
    case("a key missing", code(lim, now, github=None), "notOurs")
    case("no Vercel or Render key", code(lim, now, vercel=""), "empty")
    case("only a GitHub key", code(lim, now, vercel="", github="gh"), "empty")
    case("a Render key alone", code(lim, now, vercel="", render="rnd"), "keys")
    case("an older code without an id", code(lim, now, once=None), "keys")

    # The Swift still decides in this order, so the mirror above is the rule the phone runs.
    body = src[src.find("static func read(qr: String"):]
    order = ['guard qr.hasPrefix(ours) else { return .notOurs }',
             'if qr.hasPrefix(qrLockedPrefix) { return .locked }',
             'guard qr.hasPrefix(qrPrefix) else { return .newerVersion }',
             'try? JSONDecoder().decode(LinkedKeys.self', 'else { return .notOurs }',
             'let age = now.timeIntervalSince(k.updated)',
             'guard age <= qrMaxAge, age >= -qrMaxAhead else { return .expired }',
             'return k.isEmpty ? .empty : .keys(k)']
    at, pos = [], 0
    for s in order:
        pos = body.find(s, pos)
        at.append(pos)
        if pos < 0:
            break
    check(min(at) >= 0, "PhoneLink.read decides in the order mirrored here"
          + ("" if min(at) >= 0 else f" (not found after the line before: {order[len(at) - 1]})"))
    check('let ours = "deploycenter-link:"' in body and lim["prefix"].startswith("deploycenter-link:"),
          "qrPrefix starts with the part every version shares")
    check(re.search(r"var isEmpty: Bool \{ vercel\.isEmpty && render\.isEmpty \}", src) is not None,
          "empty means no Vercel and no Render key")
    check(re.search(r"var updated = Date\(\)", src) is not None and "dateEncodingStrategy" not in src,
          "updated is a Date in the default encoding (seconds since 2001)")

    # The Mac: the code is up for less time than the phone accepts it, and a new code starts the count again.
    shown = [int(x) for x in re.findall(r"\bleft = (\d+)\b", mac)]
    check(len(shown) >= 2 and len(set(shown)) == 1, f"the Mac counts down from one figure ({shown})")
    check(bool(shown) and max(shown) < lim["max_age"],
          f"the Mac shows a code {max(shown) if shown else '?'} s, less than qrMaxAge {lim['max_age']:g} s")
    check("Task.sleep(for: .seconds(PhoneLink.qrMaxAge))" in mac, "the copied code leaves the clipboard after qrMaxAge")
    check(re.search(r"func renew\(\)[\s\S]{0,600}?once = ", mac) is not None, "a new code gets a new id")

    print(f"{fails} failure(s)" if fails else "all QR rules hold")
    return 1 if fails else 0


if __name__ == "__main__":
    sys.exit(main())
