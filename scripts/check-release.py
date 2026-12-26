#!/usr/bin/env python3
"""Release gate: VERSION, the website and the Sparkle appcast name the same release.

    python3 -I scripts/check-release.py [repo-dir]

- site/index.html names VERSION twice ("Version X ·" under the download button and
  "softwareVersion" in the JSON-LD). scripts/bump.sh sets both together with VERSION.
- site/install/<x.y.z>.sh (built by build-docs.py) pins the release its name says (the script as of the tag, once tagged).
- man/deploys.1 names VERSION in its .TH line (scripts/build-man.py writes it).
- The newest item in site/appcast.xml is not newer than VERSION.
- Once the tag vVERSION exists (release.sh --publish made the release), the newest appcast
  item is VERSION: until the appcast PR is merged, installed copies are never offered it.
  Without the tag (between bump and publish) the appcast may still name the release before.
- Every appcast item can update someone: an enclosure with an https URL naming its own version's zip
  (.../vX.Y.Z/DeployCenter-X.Y.Z-universal.zip), a length above 0, an EdDSA signature (sparkle:edSignature,
  64 bytes in base64) and a minimumSystemVersion; sparkle:version and shortVersionString agree; no version twice.
- build.sh writes the Sparkle keys into Info.plist: SUPublicEDKey (32 bytes in base64), an https SUFeedURL
  and SUVerifyUpdateBeforeExtraction true (the signature is checked before the zip is unpacked).
- Package.swift names the macOS and Sparkle versions of build.sh and scripts/sparkle.sh; CITATION.cff names VERSION.
- Every release pin in examples/ and integrations/*/examples (the action tag, DEPLOYS_VERSION, deploys_version) is VERSION.
- The JSON-LD "downloadUrl" names a tagged release (VERSION's, once it is tagged).
Exits 1 and lists each mismatch. Standard library only, no network.
"""
import os
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), ".."))
problems = []


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def read(rel):
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        return f.read()


version = read("VERSION").strip()
if not re.fullmatch(r"\d+\.\d+\.\d+", version):
    sys.exit(f"check-release: VERSION is not x.y.z: {version!r}")

index = read("site/index.html")
shown = re.findall(r"Version (\d+\.\d+\.\d+) ·", index)
ld = re.findall(r'"softwareVersion":\s*"([^"]*)"', index)
if not shown:
    problems.append('site/index.html: no "Version x.y.z ·" line')
if not ld:
    problems.append('site/index.html: no "softwareVersion" in the JSON-LD')
for v in shown:
    if v != version:
        problems.append(f'site/index.html: says "Version {v}", VERSION is {version} (scripts/bump.sh sets both)')
for v in ld:
    if v != version:
        problems.append(f'site/index.html: "softwareVersion" is {v}, VERSION is {version}')



def tag_exists(v):
    return subprocess.run(["git", "-C", root, "rev-parse", "-q", "--verify", f"refs/tags/v{v}"],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0


tagged = tag_exists(version)
# Between the bump and the release the download link keeps naming the release before: it must exist.
for u in re.findall(r'"downloadUrl":\s*"([^"]*)"', index):
    m = re.search(r"/v(\d+\.\d+\.\d+)/DeployCenter-(\d+\.\d+\.\d+)-universal\.zip", u)
    if not m or m.group(1) != m.group(2) or vkey(m.group(1)) > vkey(version):
        problems.append(f'site/index.html: JSON-LD "downloadUrl" names no release up to {version}: {u}')
    elif not tag_exists(m.group(1)):
        problems.append(f'site/index.html: JSON-LD "downloadUrl" names v{m.group(1)}, but there is no such tag (git fetch --tags?): {u}')
    elif tagged and m.group(1) != version:
        problems.append(f'site/index.html: tag v{version} exists, but "downloadUrl" still names v{m.group(1)}')
llms = read("site/llms.txt") if os.path.exists(os.path.join(root, "site/llms.txt")) else ""
lv = re.findall(r"^- Version: (\d+\.\d+\.\d+)", llms, re.M)
for v in lv:
    if v != version:
        problems.append(f'site/llms.txt: says "Version: {v}", VERSION is {version} (scripts/build-docs.py sets it)')

man = os.path.join(root, "man", "deploys.1")
if os.path.exists(man):
    m = re.search(r'^\.TH DEPLOYS 1 "[^"]*" "deploys (\d+\.\d+\.\d+)"', read("man/deploys.1"), re.M)
    if not m:
        problems.append("man/deploys.1: no .TH line with a version (run python3 scripts/build-man.py)")
    elif m.group(1) != version:
        problems.append(f"man/deploys.1: says deploys {m.group(1)}, VERSION is {version} (run python3 scripts/build-man.py)")

# site/install/<x.y.z>.sh is built by scripts/build-docs.py (not committed). When it was built, the copy for
# VERSION is install.sh with its PINNED_VERSION line set to VERSION, and no copy pins another release's number.
inst_dir = os.path.join(root, "site", "install")
if os.path.isdir(inst_dir) and os.path.exists(os.path.join(root, "site", "install.sh")):
    base = read("site/install.sh")
    # A tagged release keeps its copy as of the tag (build-docs.py), so install.sh may move on after the release.
    t_inst = subprocess.run(["git", "-C", root, "show", f"v{version}:site/install.sh"], capture_output=True, text=True)
    if t_inst.returncode == 0 and 'PINNED_VERSION=""' in t_inst.stdout:
        base = t_inst.stdout
    mine = os.path.join(inst_dir, f"{version}.sh")
    if not os.path.exists(mine):
        problems.append(f"site/install/{version}.sh is missing (run scripts/build-docs.py)")
    elif read(f"site/install/{version}.sh") != base.replace('PINNED_VERSION=""', f'PINNED_VERSION="{version}"', 1):
        problems.append(f"site/install/{version}.sh differs from site/install.sh pinned to {version} (run scripts/build-docs.py)")
    for name in sorted(os.listdir(inst_dir)):
        m = re.fullmatch(r"(\d+\.\d+\.\d+)\.sh", name)
        if not m:
            problems.append(f"site/install/{name}: not a <x.y.z>.sh copy")
        elif f'PINNED_VERSION="{m.group(1)}"' not in read(f"site/install/{name}"):
            problems.append(f"site/install/{name} does not pin {m.group(1)}")

# The Homebrew cask's oldest macOS is derived from MIN_OS in build.sh: it must have a Homebrew name there.
if os.path.exists(os.path.join(root, "build.sh")) and os.path.exists(os.path.join(root, "scripts", "homebrew-cask.sh")):
    made = subprocess.run(["bash", os.path.join(root, "scripts", "homebrew-cask.sh"), version, "0" * 64],
                          capture_output=True, text=True, cwd=root)
    min_os = re.search(r'^MIN_OS="(\d+)', read("build.sh"), re.M)
    if made.returncode != 0:
        problems.append(f"scripts/homebrew-cask.sh fails: {made.stderr.strip()}")
    elif min_os and not re.search(r"depends_on macos: :\w+", made.stdout):
        problems.append(f"the Homebrew cask names no oldest macOS for MIN_OS {min_os.group(1)}")

# The Sparkle keys build.sh writes into Info.plist: without them (or with an http feed) updates are unchecked or refused.
if os.path.exists(os.path.join(root, "build.sh")):
    bsh = read("build.sh")
    key = re.search(r'^PUBLIC_ED_KEY="\$\{SPARKLE_PUBLIC_KEY:-([^}]*)\}"', bsh, re.M)
    if not key or not re.fullmatch(r"[A-Za-z0-9+/]{43}=", key.group(1)):
        problems.append("build.sh: PUBLIC_ED_KEY is not a 32-byte EdDSA public key in base64")
    feed = re.search(r'^FEED_URL="\$\{SPARKLE_FEED_URL:-([^}]*)\}"', bsh, re.M)
    if not feed or not feed.group(1).startswith("https://"):
        problems.append("build.sh: FEED_URL is not an https URL")
    for k, want in (("SUPublicEDKey", "${PUBLIC_ED_KEY}"), ("SUFeedURL", "${FEED_URL}")):
        if f"<key>{k}</key><string>{want}</string>" not in bsh:
            problems.append(f"build.sh: Info.plist does not set {k} to {want}")
    if "<key>SUVerifyUpdateBeforeExtraction</key><true/>" not in bsh:
        problems.append("build.sh: Info.plist does not set SUVerifyUpdateBeforeExtraction to true")

# Package.swift (for Xcode) repeats two pins of the real build: the oldest macOS and the Sparkle version.
if os.path.exists(os.path.join(root, "Package.swift")):
    pkg = read("Package.swift")
    for src, pat, pkg_pat, what in (
            ("build.sh", r'^MIN_OS="(\d+)', r"\.macOS\(\.v(\d+)\)", "the oldest macOS"),
            ("scripts/sparkle.sh", r"^SPARKLE_VERSION=([0-9.]+)", r'Sparkle",\s*exact:\s*"([0-9.]+)"', "the Sparkle version")):
        if not os.path.exists(os.path.join(root, src)):
            continue
        a, b = re.search(pat, read(src), re.M), re.search(pkg_pat, pkg)
        if not a or not b or a.group(1) != b.group(1):
            problems.append(f"Package.swift: {what} is {b.group(1) if b else 'missing'}, {src} says {a.group(1) if a else 'nothing'}")

if os.path.exists(os.path.join(root, "CITATION.cff")):
    cited = re.search(r'^version:\s*"?([0-9.]+)"?\s*$', read("CITATION.cff"), re.M)
    if not cited or cited.group(1) != version:
        problems.append(f"CITATION.cff: says version {cited.group(1) if cited else 'nothing'}, VERSION is {version} (scripts/bump.sh sets it)")

# Every place in the examples that pins a release names VERSION: a copied example must not install an old one.
PINS = (r"deploy-center/integrations/action@v(\d+\.\d+\.\d+)", r"""DEPLOYS_VERSION(?::| =) *["'](\d+\.\d+\.\d+)["']""",
        r"""(?m)^deploys_version: *["']?(\d+\.\d+\.\d+)""")
example_dirs = [os.path.join(root, "examples")]
integ = os.path.join(root, "integrations")
if os.path.isdir(integ):
    example_dirs += [os.path.join(integ, n, "examples") for n in sorted(os.listdir(integ))]
for top in example_dirs:
    for folder, _, names in os.walk(top):
        for name in sorted(names):
            path = os.path.join(folder, name)
            with open(path, encoding="utf-8", errors="replace") as f:
                text = f.read()
            for v in sorted({v for pin in PINS for v in re.findall(pin, text)}):
                if v != version:
                    problems.append(f"{os.path.relpath(path, root)}: pins {v}, VERSION is {version} (scripts/bump.sh sets it)")

items = []
sizes = {}
try:
    channel = ET.fromstring(read("site/appcast.xml")).find("channel")
    for item in channel.findall("item") if channel is not None else []:
        v = (item.findtext(SPARKLE + "shortVersionString") or item.findtext(SPARKLE + "version") or "").strip()
        if re.fullmatch(r"\d+\.\d+\.\d+", v):
            if v in items:
                problems.append(f"site/appcast.xml: {v} is listed twice")
            items.append(v)
            build = (item.findtext(SPARKLE + "version") or "").strip()
            short = (item.findtext(SPARKLE + "shortVersionString") or "").strip()
            if build and short and build != short:
                problems.append(f"site/appcast.xml: {v}: sparkle:version {build} and shortVersionString {short} differ")
            if not (item.findtext(SPARKLE + "minimumSystemVersion") or "").strip():
                problems.append(f"site/appcast.xml: {v}: no sparkle:minimumSystemVersion")
            enc = item.find("enclosure")
            if enc is None:
                problems.append(f"site/appcast.xml: {v}: no enclosure (nothing to download)")
                continue
            if enc.get("length", "").isdigit() and int(enc.get("length")) > 0:
                sizes[v] = int(enc.get("length"))
            else:
                problems.append(f"site/appcast.xml: {v}: enclosure length is not a number above 0 ({enc.get('length')!r})")
            url = enc.get("url", "")
            if not url.startswith("https://"):
                problems.append(f"site/appcast.xml: {v}: enclosure URL is not https: {url!r}")
            elif not url.endswith(f"/v{v}/DeployCenter-{v}-universal.zip"):
                problems.append(f"site/appcast.xml: {v}: enclosure URL names another release: {url}")
            if not re.fullmatch(r"[A-Za-z0-9+/]{86}==", enc.get(SPARKLE + "edSignature", "")):
                problems.append(f"site/appcast.xml: {v}: no valid sparkle:edSignature (Sparkle refuses the update)")
        else:
            problems.append(f"site/appcast.xml: an item without an x.y.z version ({v!r})")
    # An appcast with no channel or no release in it updates nobody: that is a problem too, tagged or not.
    if channel is None:
        problems.append("site/appcast.xml: no <channel>")
    elif not items:
        problems.append("site/appcast.xml: no release with an x.y.z version")
except (ET.ParseError, OSError) as e:
    problems.append(f"site/appcast.xml: {e}")

fs = re.findall(r'"fileSize":\s*"([\d.]+) MB"', index)
if fs and version in sizes and abs(float(fs[0]) - sizes[version] / 1e6) > 0.3:
    problems.append(f'site/index.html: JSON-LD "fileSize" {fs[0]} MB, the appcast says {sizes[version] / 1e6:.1f} MB')

newest = max(items, key=vkey) if items else None
if newest and vkey(newest) > vkey(version):
    problems.append(f"site/appcast.xml: newest item is {newest}, newer than VERSION {version}")
if tagged and newest != version:
    problems.append(f"site/appcast.xml: tag v{version} exists, but the newest item is {newest or 'none'}"
                    f" (merge the appcast-{version} PR from release.sh --publish)")

for line in problems:
    print(line)
state = "tagged" if tagged else "not tagged yet"
print(f"VERSION {version} ({state}), site {'/'.join(sorted(set(shown + ld))) or '-'}, appcast {newest or '-'}: "
      f"{len(problems)} problems")
sys.exit(1 if problems else 0)
