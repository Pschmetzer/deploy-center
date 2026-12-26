#!/usr/bin/env python3
"""Writes the facts to quote: site/facts.json and the pages site/facts/ and site/de/fakten/.

Version, hosts and the oldest macOS come from the code (VERSION, providers/*.sh, build.sh), so they cannot
drift. Python 3.9+, standard library only.
    python3 scripts/build-facts.py          writes the three files
    python3 scripts/build-facts.py --check  exits 1 when one of them is out of date (scripts/check-docs.py)
An optional last argument is another repo folder (for the tests).
"""
import glob
import html
import json
import os
import re
import sys

args = [a for a in sys.argv[1:] if a != "--check"]
check = "--check" in sys.argv[1:]
root = os.path.abspath(args[0] if args else os.path.join(os.path.dirname(__file__), ".."))
SITE = "https://deploycenter.app"
REPO = "https://github.com/Pschmetzer/deploy-center"


def read(rel):
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        return f.read()


version = read("VERSION").strip()
min_macos = re.search(r'^MIN_OS="(\d+)', read("build.sh"), flags=re.M).group(1)

hosts = []
for path in sorted(glob.glob(os.path.join(root, "providers", "*.sh"))):
    text = read(os.path.relpath(path, root))
    label = re.search(r'"label"\s*:\s*"([^"]+)"', text)
    if not label:
        continue
    default = re.search(r'"defaultOn"\s*:\s*true', text) is not None
    hosts.append({"id": os.path.basename(path)[:-3], "name": label.group(1), "onByDefault": default})
# the defaults first, then by name; a deploy hook is the catch-all and comes last
hosts.sort(key=lambda h: (not h["onByDefault"], h["id"] == "hook", h["name"].lower()))

facts = {
    "name": "Deploy Center",
    "description": {
        "en": "Free, open-source Mac app and command-line tool that turns off Git auto-deploy and deploys what changed when you decide.",
        "de": "Kostenlose, quelloffene Mac-App und Kommandozeilen-Werkzeug, das Git-Auto-Deploy abschaltet und Geändertes dann deployt, wenn du es entscheidest.",
    },
    "version": version,
    "website": SITE + "/",
    "repository": REPO,
    "latestRelease": REPO + "/releases/latest",
    "license": "MIT",
    "price": "free",
    "author": "Patrick Schmetzer",
    "platforms": {
        "macApp": "macOS %s or later" % min_macos,
        "cli": "bash on macOS, Linux, WSL and in CI",
    },
    "hostCount": len(hosts),
    "hosts": hosts,
    "gitHosts": ["GitHub", "GitLab"],
    "languages": {"app": ["en", "de"], "cli": ["en"]},
    "account": False,
    "telemetry": False,
    "ownServer": False,
}

TEXT = {
    "en": {
        "path": "/facts/", "other": "/de/fakten/", "file": "site/facts/index.html", "locale": "en_US",
        "title": "Facts to quote · Deploy Center", "h1": "Facts to quote", "home": "Home", "skip": "Skip to content",
        "desc": "Version, license, price, platforms and hosts of Deploy Center, taken from the code. Also as facts.json for scripts and AI tools.",
        "answer": "Short facts about Deploy Center that you may quote. Version, hosts and the oldest macOS are read from the code. The same data is in <a href=\"/facts.json\">facts.json</a>.",
        "switch": "Deutsche Fassung", "caption": "Facts",
        "cite": "To cite Deploy Center, name this page or take <a href=\"%s/blob/main/CITATION.cff\">CITATION.cff</a>. Logos and screenshots are in the <a href=\"/press/\">press kit</a>." % REPO,
        "rows": ["What it is", "Version", "Price and license", "Platforms", "Hosts", "Git hosts", "Languages", "Privacy", "Author", "Source"],
        "free": "Free, MIT license", "platforms": "Mac app: macOS %s or later. <code>deploys</code> CLI: bash on macOS, Linux, WSL and in CI",
        "hosts": "%d: %s on by default; %s opt-in", "and": " and ",
        "languages": "App: English and German. CLI: English", "privacy": "No account, no telemetry, no server of its own",
    },
    "de": {
        "path": "/de/fakten/", "other": "/facts/", "file": "site/de/fakten/index.html", "locale": "de_DE",
        "title": "Fakten zum Zitieren · Deploy Center", "h1": "Fakten zum Zitieren", "home": "Start", "skip": "Zum Inhalt springen",
        "desc": "Version, Lizenz, Preis, Plattformen und Anbieter von Deploy Center, aus dem Code gelesen. Auch als facts.json für Skripte und KI-Werkzeuge.",
        "answer": "Kurze Fakten über Deploy Center, die du zitieren darfst. Version, Anbieter und das älteste macOS werden aus dem Code gelesen. Dieselben Daten stehen in <a href=\"/facts.json\">facts.json</a>.",
        "switch": "English version", "caption": "Fakten",
        "cite": "Zum Zitieren nenne diese Seite oder nimm <a href=\"%s/blob/main/CITATION.cff\">CITATION.cff</a>. Logo und Screenshots liegen im <a href=\"/de/presse/\">Pressekit</a>." % REPO,
        "rows": ["Was es ist", "Version", "Preis und Lizenz", "Plattformen", "Anbieter", "Git-Hoster", "Sprachen", "Datenschutz", "Autor", "Quelltext"],
        "free": "Kostenlos, MIT-Lizenz", "platforms": "Mac-App: macOS %s oder neuer. <code>deploys</code>-CLI: bash unter macOS, Linux, WSL und in CI",
        "hosts": "%d: %s sind von Haus aus an; %s zuschaltbar", "and": " und ",
        "languages": "App: Englisch und Deutsch. CLI: Englisch", "privacy": "Kein Konto, keine Telemetrie, kein eigener Server",
    },
}

THEME = "<script>try{var t=localStorage.getItem('theme');if(t==='light'||t==='dark')document.documentElement.setAttribute('data-theme',t)}catch(e){}</script>"
CSP = ("default-src 'self'; script-src 'self' 'sha256-wBdtWdXsHnAU2DdByySW4LlXFAScrBvmBgkXtydwJdg='; style-src 'self'; "
       "img-src 'self' data:; connect-src 'self'; base-uri 'self'; form-action 'self'; object-src 'none'")


def page(lang):
    t = TEXT[lang]
    e = html.escape
    default = t["and"].join(h["name"] for h in hosts if h["onByDefault"])
    optin = ", ".join(h["name"] for h in hosts if not h["onByDefault"])
    cells = [
        e(facts["description"][lang]),
        e(version),
        t["free"],
        t["platforms"] % min_macos,
        e(t["hosts"] % (len(hosts), default, optin)),
        t["and"].join(facts["gitHosts"]),
        t["languages"],
        t["privacy"],
        e(facts["author"]),
        '<a href="%s">%s</a>' % (REPO, REPO.replace("https://", "")),
    ]
    rows = "\n".join('    <tr><th scope="row">%s</th><td>%s</td></tr>' % (k, v) for k, v in zip(t["rows"], cells))
    url = SITE + t["path"]
    ld = [
        {"@context": "https://schema.org", "@type": "WebPage", "name": t["h1"], "description": t["desc"],
         "url": url, "inLanguage": lang,
         "publisher": {"@type": "Organization", "name": "Deploy Center", "url": SITE + "/"}},
        {"@context": "https://schema.org", "@type": "BreadcrumbList", "itemListElement": [
            {"@type": "ListItem", "position": 1, "name": t["home"], "item": SITE + ("/de/" if lang == "de" else "/")},
            {"@type": "ListItem", "position": 2, "name": t["h1"], "item": url}]},
    ]
    other_lang = "de" if lang == "en" else "en"
    home = "/de/" if lang == "de" else "/"
    values = {
        "lang": lang, "csp": CSP, "title": t["title"], "desc": e(t["desc"]), "url": url,
        "en": SITE + "/facts/", "de": SITE + "/de/fakten/", "locale": t["locale"], "theme": THEME,
        "ld": json.dumps(ld, ensure_ascii=False, indent=1), "skip": t["skip"], "docs": ("/de" if lang == "de" else "") + "/docs/getting-started/", "home": home, "homename": t["home"],
        "h1": t["h1"], "answer": t["answer"], "other": t["other"], "otherlang": other_lang, "switch": t["switch"],
        "caption": t["caption"], "rows": rows, "cite": t["cite"],
        "imprint": "Impressum", "privacy": "/datenschutz.html" if lang == "de" else "/privacy.html",
        "privacyname": "Datenschutz" if lang == "de" else "Privacy",
    }
    return """<!doctype html>
<!-- Written by scripts/build-facts.py: change that, then run it. -->
<html lang="%(lang)s">
<head>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="%(csp)s">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>%(title)s</title>
<meta name="description" content="%(desc)s">
<meta name="author" content="Deploy Center">
<meta name="robots" content="index, follow">
<meta name="color-scheme" content="dark light">
<link rel="canonical" href="%(url)s">
<link rel="alternate" hreflang="en" href="%(en)s">
<link rel="alternate" hreflang="de" href="%(de)s">
<link rel="alternate" hreflang="x-default" href="%(en)s">
<link rel="alternate" type="application/json" href="/facts.json">
<meta property="og:type" content="website">
<meta property="og:site_name" content="Deploy Center">
<meta property="og:locale" content="%(locale)s">
<meta property="og:title" content="%(title)s">
<meta property="og:description" content="%(desc)s">
<meta property="og:url" content="%(url)s">
<meta property="og:image" content="https://deploycenter.app/img/og.png">
<meta name="twitter:card" content="summary_large_image">
<link rel="icon" href="/img/icon-32.png" sizes="32x32" type="image/png">
<link rel="icon" href="/img/icon.svg" type="image/svg+xml">
%(theme)s
<link rel="stylesheet" href="/css/tokens.css">
<link rel="stylesheet" href="/css/site.css">
<script type="application/ld+json">
%(ld)s
</script>
</head>
<body>
<a class="skip" href="#main">%(skip)s</a>
<nav class="top" aria-label="Main"><div class="wrap">
  <a class="brand" href="%(home)s"><img src="/img/icon-64.png" width="24" height="24" alt=""><span>Deploy Center</span></a>
  <div class="links"><a href="%(docs)s">Docs</a><a class="opt" href="https://github.com/Pschmetzer/deploy-center">GitHub</a><a class="dl" href="https://github.com/Pschmetzer/deploy-center/releases/latest">Download</a></div>
</div></nav>

<main id="main" class="wrap narrow"><article>
<p class="crumbs"><a href="%(home)s">%(homename)s</a></p>
<h1>%(h1)s</h1>
<p class="answer">%(answer)s</p>
<p class="langnote"><a href="%(other)s" hreflang="%(otherlang)s" lang="%(otherlang)s">%(switch)s</a></p>
<div class="tablewrap" role="region" aria-label="%(caption)s" tabindex="0"><table>
  <tbody>
%(rows)s
  </tbody>
</table></div>
<p>%(cite)s</p>
</article></main>

<footer class="site"><div class="wrap">
  <p><a href="%(home)s">Deploy Center</a> · <a href="/impressum.html">%(imprint)s</a> · <a href="%(privacy)s">%(privacyname)s</a></p>
</div></footer>
</body>
</html>
""" % values


outputs = {"site/facts.json": json.dumps(facts, ensure_ascii=False, indent=2) + "\n"}
for language in ("en", "de"):
    outputs[TEXT[language]["file"]] = page(language)

stale = []
for rel, text in outputs.items():
    path = os.path.join(root, rel)
    if check:
        if not os.path.isfile(path) or read(rel) != text:
            stale.append(rel)
    else:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
if stale:
    print("out of date: %s (run python3 scripts/build-facts.py)" % ", ".join(stale))
    sys.exit(1)
if not check:
    print("wrote " + ", ".join(outputs))
