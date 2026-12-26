#!/usr/bin/env python3
"""Adds a release to Sparkle's appcast (site/appcast.xml), newest first.

    scripts/appcast.py --appcast site/appcast.xml --version 0.9.0 --url <zip url> \
        --length <bytes> --signature <EdDSA from sign_update> --notes <markdown file> \
        [--min-os 15.0] [--zip <the zip>] [--release-page <url>] [--keep 10] \
        [--phased-rollout-interval <seconds>] [--critical] [--channel beta] [--minimum-autoupdate-version 0.9.0]

    scripts/appcast.py --appcast site/appcast.xml --remove 0.9.0     take a bad release out of the feed again
    scripts/appcast.py --appcast site/appcast.xml --prune 5          keep only the five newest releases (the feed is read by every check)

--short-notes (with a release): the feed carries only the first block of bullets of the "### Highlights" section (up to a blank line), or without
that section the first ten bullets, and a link to the full notes (--release-page); one release with a long list of changes weighed 75 KB,
and every installation downloads the whole feed.

    scripts/appcast.py --appcast site/appcast.xml --short-notes     shorten the notes of the releases already in the feed

With --zip, the app's LSMinimumSystemVersion is read from the zip and must equal --min-os (without --min-os it is
taken from there): Sparkle must not offer an update to a Mac the app no longer starts on.

An item with the same version is replaced, so publishing again after a failed upload is fine.
Only the standard library: run it with python3 -I.
"""
import argparse
import email.utils
import os
import re
import sys
import xml.etree.ElementTree as ET

SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE)
S = "{%s}" % SPARKLE
SHORT_BULLETS = 10  # what --short-notes keeps of notes without a Highlights section

EMPTY = f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="{SPARKLE}">
  <channel>
    <title>Deploy Center</title>
    <link>https://deploycenter.app/</link>
    <description>Updates for Deploy Center</description>
    <language>en</language>
  </channel>
</rss>
"""


def zip_min_os(path):
    """LSMinimumSystemVersion of the app's own Info.plist in a release zip (not one of a framework inside), or ""."""
    import plistlib
    import zipfile
    with zipfile.ZipFile(path) as z:
        for name in sorted(z.namelist(), key=len):
            if re.fullmatch(r"(?:[^/]+/)?[^/]+\.app/Contents/Info\.plist", name):
                try:
                    return str(plistlib.loads(z.read(name)).get("LSMinimumSystemVersion", "")).strip()
                except Exception:
                    return ""
    return ""


def remove(a):
    """--remove: the item of one version leaves the feed; an unknown version is an error, not a silent no-op."""
    if not re.fullmatch(r"\d+\.\d+\.\d+", a.remove):
        sys.exit(f"appcast.py: not a version: {a.remove}")
    if not os.path.exists(a.appcast):
        sys.exit(f"appcast.py: no {a.appcast}")
    tree = ET.parse(a.appcast)
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"appcast.py: {a.appcast} has no <channel>")
    gone = [el for el in channel.findall("item") if item_version(el) == a.remove]
    if not gone:
        sys.exit(f"appcast.py: {a.remove} is not in {a.appcast}")
    for el in gone:
        channel.remove(el)
    write(tree, a.appcast)
    print(f"appcast: {a.remove} removed from {a.appcast}")


def item_version(item):
    """The version of an item: an element, or (feeds written by older Sparkle tools) an attribute of its enclosure."""
    enclosure = item.find("enclosure")
    return item.findtext(S + "version") or ("" if enclosure is None else enclosure.get(S + "version", ""))


def version_key(item):
    return [int(n) for n in re.findall(r"\d+", item_version(item))]


def prune(a):
    """--prune N: the N newest releases stay, the older items leave the feed."""
    if a.prune < 1:
        sys.exit("appcast.py: --prune keeps at least one release")
    if not os.path.exists(a.appcast):
        sys.exit(f"appcast.py: no {a.appcast}")
    tree = ET.parse(a.appcast)
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"appcast.py: {a.appcast} has no <channel>")
    items = channel.findall("item")
    ordered = sorted(items, key=version_key, reverse=True)
    gone = ordered[a.prune:]
    for el in gone:
        channel.remove(el)
    if gone:
        write(tree, a.appcast)
    print(f"appcast: {len(gone)} older release(s) removed, {len(items) - len(gone)} left in {a.appcast}")


def short_notes(notes, release_page):
    """The first block of bullets under "### Highlights", or without one the first ten bullets, and a link to the rest.
    Notes with no Highlights and at most ten bullets stay as they are. Shortening short notes again changes nothing."""
    m = re.search(r"^###\s+Highlights\s*$(.*?)(?=^#{1,3}\s|\Z)", notes, re.M | re.S)
    if m and m.group(1).strip():
        # Up to the first blank line: a long section may go on with more bullets and no heading of their own.
        out = "### Highlights\n\n" + re.split(r"\n[ \t]*\n", m.group(1).strip())[0]
    else:
        # A bullet is its "- " line and the indented lines that go on with it.
        bullets = re.findall(r"^[-*] .*(?:\n[ \t]+\S.*)*", notes, re.M)
        if len(bullets) <= SHORT_BULLETS:
            return notes
        out = "\n".join(bullets[:SHORT_BULLETS])
    if release_page:
        out += f"\n\n[All changes]({release_page})"
    return out


def shorten_feed(a):
    """--short-notes alone: the notes of every release already in the feed are shortened the same way. An item without a
    fullReleaseNotesLink keeps its notes: there would be nowhere to read the rest."""
    if not os.path.exists(a.appcast):
        sys.exit(f"appcast.py: no {a.appcast}")
    tree = ET.parse(a.appcast)
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"appcast.py: {a.appcast} has no <channel>")
    changed = 0
    for item in channel.findall("item"):
        desc, page = item.find("description"), item.findtext(S + "fullReleaseNotesLink")
        if desc is None or not desc.text or not page or desc.get(S + "format") != "markdown":
            continue
        short = short_notes(desc.text.strip(), page)
        if short != desc.text.strip():
            desc.text = short
            changed += 1
    if changed:
        write(tree, a.appcast)
    print(f"appcast: {changed} release(s) with shorter notes in {a.appcast}")


def write(tree, path):
    ET.indent(tree, space="  ")
    tmp = path + ".tmp"
    tree.write(tmp, encoding="utf-8", xml_declaration=True)
    with open(tmp, "a", encoding="utf-8") as f:
        f.write("\n")
    os.replace(tmp, path)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    p.add_argument("--appcast", required=True)
    p.add_argument("--remove", default="", metavar="VERSION", help="take this version out of the feed (nothing else is changed)")
    p.add_argument("--prune", type=int, default=None, metavar="N", help="keep only the N newest releases in the feed (nothing else is changed)")
    p.add_argument("--short-notes", action="store_true", help="only the Highlights (or the first ten bullets) of the notes, with a link; without --version: of every release in the feed")
    p.add_argument("--version")
    p.add_argument("--url")
    p.add_argument("--length", type=int)
    p.add_argument("--signature")
    p.add_argument("--notes", help="markdown file with the release notes")
    p.add_argument("--min-os", default="")
    p.add_argument("--zip", default="", help="the release zip: its app's LSMinimumSystemVersion must match --min-os")
    p.add_argument("--release-page", default="")
    p.add_argument("--keep", default=10, type=int, help="how many releases stay in the feed")
    p.add_argument("--phased-rollout-interval", type=int, default=0, metavar="SECONDS",
                   help="Sparkle offers the update to more users over 7 days, one step per this many seconds (86400 = a day)")
    p.add_argument("--critical", action="store_true", help="mark the update as critical (Sparkle asks again and does not offer 'later')")
    p.add_argument("--channel", default="", help="a channel name such as beta: only users who opted into it are offered the update")
    p.add_argument("--minimum-autoupdate-version", default="", help="older installs must update by hand to this version first")
    a = p.parse_args(argv)

    if a.remove:
        return remove(a)
    if a.prune is not None:
        return prune(a)
    if a.short_notes and a.version is None:
        return shorten_feed(a)
    for need in ("version", "url", "length", "signature", "notes"):
        if getattr(a, need) is None:
            p.error(f"--{need} is required (or --remove <version>)")
    if not re.fullmatch(r"\d+\.\d+\.\d+", a.version):
        sys.exit(f"appcast.py: not a version: {a.version}")
    if not a.url.startswith("https://"):
        sys.exit("appcast.py: the download must be https")
    if not re.fullmatch(r"[A-Za-z0-9+/]{86}==", a.signature):
        sys.exit("appcast.py: that is not an EdDSA signature from sign_update")
    if a.length <= 0:
        sys.exit("appcast.py: length must be positive")
    if a.phased_rollout_interval < 0:
        sys.exit("appcast.py: --phased-rollout-interval must be positive")
    if a.channel and not re.fullmatch(r"[A-Za-z0-9._-]+", a.channel):
        sys.exit("appcast.py: a channel name is letters, digits, . _ -")
    if a.minimum_autoupdate_version and not re.fullmatch(r"\d+\.\d+\.\d+", a.minimum_autoupdate_version):
        sys.exit(f"appcast.py: not a version: {a.minimum_autoupdate_version}")
    if a.zip:
        # What the feed promises must be the file that was signed: its size and its name.
        size = os.path.getsize(a.zip)
        if a.length != size:
            sys.exit(f"appcast.py: --length {a.length}, but {a.zip} is {size} bytes")
        if os.path.basename(a.url.split("?")[0]) != os.path.basename(a.zip):
            sys.exit(f"appcast.py: --url ends in {os.path.basename(a.url.split('?')[0])}, but the file is {os.path.basename(a.zip)}")
        found = zip_min_os(a.zip)
        if not found:
            sys.exit(f"appcast.py: {a.zip} holds no app with an LSMinimumSystemVersion")
        if a.min_os and a.min_os != found:
            sys.exit(f"appcast.py: --min-os {a.min_os}, but the app in {a.zip} asks for macOS {found}")
        a.min_os = found
    a.min_os = a.min_os or "15.0"
    if not re.fullmatch(r"\d+(\.\d+)*", a.min_os):
        sys.exit(f"appcast.py: not a macOS version: {a.min_os}")
    with open(a.notes, encoding="utf-8") as f:
        notes = f.read().strip()
    if a.short_notes:
        notes = short_notes(notes, a.release_page)

    if os.path.exists(a.appcast):
        tree = ET.parse(a.appcast)
    else:
        tree = ET.ElementTree(ET.fromstring(EMPTY))
    channel = tree.getroot().find("channel")
    if channel is None:
        sys.exit(f"appcast.py: {a.appcast} has no <channel>")

    # A re-publish of the same version keeps its first date: the feed says when it came out.
    pub_date = email.utils.formatdate(usegmt=True)
    for old in channel.findall("item"):
        if item_version(old) == a.version:
            pub_date = old.findtext("pubDate") or pub_date
            channel.remove(old)

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {a.version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, S + "version").text = a.version
    ET.SubElement(item, S + "shortVersionString").text = a.version
    ET.SubElement(item, S + "minimumSystemVersion").text = a.min_os
    if a.release_page:
        ET.SubElement(item, S + "fullReleaseNotesLink").text = a.release_page
    if a.channel:
        ET.SubElement(item, S + "channel").text = a.channel
    if a.minimum_autoupdate_version:
        ET.SubElement(item, S + "minimumAutoupdateVersion").text = a.minimum_autoupdate_version
    if a.critical:
        ET.SubElement(item, S + "criticalUpdate")
    if a.phased_rollout_interval:
        ET.SubElement(item, S + "phasedRolloutInterval").text = str(a.phased_rollout_interval)
    desc = ET.SubElement(item, "description", {S + "format": "markdown"})
    desc.text = notes
    ET.SubElement(item, "enclosure", {
        "url": a.url,
        "length": str(a.length),
        "type": "application/octet-stream",
        S + "edSignature": a.signature,
    })

    # Highest version first (a hotfix of an older line goes below the newer ones), so --keep drops the oldest.
    first = next((i for i, el in enumerate(channel) if el.tag == "item"), len(channel))
    items = channel.findall("item")
    for old in items:
        channel.remove(old)
    for offset, el in enumerate(sorted([item] + items, key=version_key, reverse=True)[:a.keep]):
        channel.insert(first + offset, el)

    write(tree, a.appcast)
    print(f"appcast: {a.version} in {a.appcast}")


if __name__ == "__main__":
    main()
