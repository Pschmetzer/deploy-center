#!/usr/bin/env python3
"""Reads the live update feed the way Sparkle does: the newest item, its download, the size it promises.

    scripts/verify-feed.py [--feed https://deploycenter.app/appcast.xml] [--expect 0.9.1] [--out <dir>]

Prints one line `version=… url=… length=… signature=… file=…` on success, so release.sh --verify-feed can check the
signature and the notarization ticket of that file. Exits 1 with the reason when the newest version is not the expected one,
the download fails or its size differs. --feed also takes a local file or a file:// URL (for tests).
Only the standard library: run it with python3 -I.
"""
import argparse
import os
import re
import sys
import tempfile
import urllib.request
import xml.etree.ElementTree as ET

S = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def fetch(src, dest=None, limit=None):
    """The bytes of an https:// or file:// URL or a local path (to dest when given, else returned)."""
    if re.match(r"https?://", src) and not src.startswith("https://"):
        sys.exit(f"verify-feed.py: {src} is not https")
    if "://" not in src:
        src = "file://" + os.path.abspath(src)
    req = urllib.request.Request(src, headers={"User-Agent": "deploy-center-release"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            if dest is None:
                return r.read()
            with open(dest, "wb") as f:
                n = 0
                while True:
                    chunk = r.read(1 << 20)
                    if not chunk:
                        return n
                    f.write(chunk)
                    n += len(chunk)
    except Exception as e:
        sys.exit(f"verify-feed.py: could not read {src}: {e}")


def version_key(v):
    return [int(n) for n in re.findall(r"\d+", v or "")]


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--feed", default="https://deploycenter.app/appcast.xml")
    p.add_argument("--expect", default="", help="the version the feed must offer first")
    p.add_argument("--out", default="", help="folder for the download (default: a new temporary one, kept)")
    a = p.parse_args(argv)

    try:
        root = ET.fromstring(fetch(a.feed))
    except ET.ParseError as e:
        sys.exit(f"verify-feed.py: the feed is not XML: {e}")
    items = root.findall("./channel/item")
    if not items:
        sys.exit("verify-feed.py: the feed has no item")
    newest = max(items, key=lambda el: version_key(el.findtext(S + "version")))
    version = newest.findtext(S + "version") or ""
    if a.expect and version != a.expect:
        sys.exit(f"verify-feed.py: the feed offers {version} first, expected {a.expect} (is the appcast PR merged and the site published?)")
    enc = newest.find("enclosure")
    if enc is None:
        sys.exit(f"verify-feed.py: {version} has no enclosure")
    url, length, sig = enc.get("url", ""), enc.get("length", ""), enc.get(S + "edSignature", "")
    if not url.startswith("https://") or not length.isdigit() or not sig:
        sys.exit(f"verify-feed.py: the enclosure of {version} lacks an https url, a length or an EdDSA signature")
    out = a.out or tempfile.mkdtemp(prefix="verify-feed.")
    os.makedirs(out, exist_ok=True)
    dest = os.path.join(out, os.path.basename(url.split("?")[0]))
    got = fetch(url, dest)
    if got != int(length):
        sys.exit(f"verify-feed.py: {url} is {got} bytes, the feed says {length}")
    print(f"version={version} url={url} length={length} signature={sig} file={dest}")


if __name__ == "__main__":
    main()
