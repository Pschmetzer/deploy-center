#!/usr/bin/env python3
"""Check every link in site/: pages, files and #anchors. Standard library only, no network.

    python3 scripts/check-links.py [site]
    python3 scripts/check-links.py --external [site]   also ask every other https address once (HEAD, then GET); the
                                                      weekly CI job runs this, a normal run never touches the network

- href/src that point into the site (relative or starting with /) must exist, and a #fragment
  must be an id on the target page.
- Links to this repo on GitHub (blob/tree/edit on main) must name a file that exists in the checkout.
- Other external links are not fetched (unless --external). With --external, an address that fails is asked once more,
  and scripts/external-links-allow.txt lists known false alarms (a host that blocks bots), each with a date after
  which it counts again; an expired line is reported.
- docs/ENTERPRISE.md and its German twin link every page for teams and companies (ENTERPRISE_PAGES), so the hub stays
  complete when a page is added there.
Exits 1 and lists each broken link.
"""
import html.parser
import os
import re
import sys
from urllib.parse import urlsplit, unquote

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = re.compile(r"^https://github\.com/Pschmetzer/deploy-center/(?:blob|tree|edit)/main/([^#?]+)")
SITE_HOST = "deploycenter.app"


class Parser(html.parser.HTMLParser):
    def __init__(self):
        super().__init__()
        self.links, self.ids = [], set()

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if a.get("id"):
            self.ids.add(a["id"])
        if tag == "a" and a.get("name"):
            self.ids.add(a["name"])
        for key in ("href", "src"):
            if a.get(key) and not (tag == "link" and a.get("rel") in ("canonical", "preconnect", "dns-prefetch")):
                self.links.append((key, a[key], self.getpos()[0]))
        # srcset="a.png 1x, b.png 2x": each candidate is a link too.
        if a.get("srcset"):
            for cand in a["srcset"].split(","):
                if cand.strip():
                    self.links.append(("srcset", cand.split()[0], self.getpos()[0]))


def parse(path, cache={}):  # noqa: B006 (the default dict is the cache on purpose)
    if path not in cache:
        p = Parser()
        with open(path, encoding="utf-8") as f:
            p.feed(f.read())
        cache[path] = p
    return cache[path]


def resolve(site, page, url):
    """URL in `page` -> (file in site or None, fragment)."""
    parts = urlsplit(url)
    path = unquote(parts.path)
    if path.startswith("/"):
        target = os.path.join(site, path.lstrip("/"))
    elif path:
        target = os.path.join(os.path.dirname(page), path)
    else:
        target = page
    target = os.path.normpath(target)
    if os.path.isdir(target):
        target = os.path.join(target, "index.html")
    elif not os.path.exists(target) and os.path.exists(target + ".html"):
        target += ".html"
    return target, parts.fragment


# Example addresses in the docs (a made-up host, a placeholder, a local address) are never asked.
SKIP_HOSTS = re.compile(r"(^|\.)(example\.(com|org|net)|localhost|127\.0\.0\.1|deploycenter\.app)$|^\[|<|\{|\$")


def ask(url):
    """The HTTP status of an address, or an error text. HEAD first; some servers refuse it, so a failure is asked again with GET."""
    import urllib.error
    import urllib.request
    last = ""
    for method in ("HEAD", "GET"):
        req = urllib.request.Request(url, method=method, headers={"User-Agent": "deploy-center-link-check"})
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                return r.status
        except urllib.error.HTTPError as e:
            last = e.code
            if e.code in (401, 403, 429):   # the host answers, it only does not like a bot: not a dead link
                return e.code
        except (urllib.error.URLError, OSError, ValueError) as e:
            last = str(getattr(e, "reason", e))
    return last


ALLOW_FILE = os.path.join(ROOT, "scripts", "external-links-allow.txt")


def load_allow(path=ALLOW_FILE, today=None):
    """The known false alarms: [(url prefix, until, reason)], and the lines that are expired or malformed.
    A line is "<url prefix> <YYYY-MM-DD> <reason>"; past its date the entry stops counting, so it is looked at again."""
    import datetime
    today = today or datetime.date.today().isoformat()
    allow, stale = [], []
    if not os.path.exists(path):
        return allow, stale
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f, 1):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            parts = line.split(None, 2)
            if len(parts) < 3 or not parts[0].startswith("https://") or not re.fullmatch(r"\d{4}-\d{2}-\d{2}", parts[1]):
                stale.append(f"{os.path.relpath(path, ROOT)}:{n}: not \"<https prefix> <YYYY-MM-DD> <reason>\"")
            elif parts[1] < today:
                stale.append(f"{os.path.relpath(path, ROOT)}:{n}: expired on {parts[1]}, check {parts[0]} again and renew or remove the line")
            else:
                allow.append((parts[0], parts[1], parts[2]))
    return allow, stale


def check_external(external, asker=None, allow=None, wait=2.0):
    """external: {url: [pages]}. Returns the lines for the dead ones. A dead answer is asked once more after a pause
    (a timeout or a 5xx is often passing); an address on the allow list (scripts/external-links-allow.txt) is skipped."""
    import time
    asker = asker or ask
    allow = load_allow()[0] if allow is None else allow
    dead = []
    for url in sorted(external):
        if any(url.startswith(prefix) for prefix, _, _ in allow):
            continue
        code = asker(url)
        if not (isinstance(code, int) and code < 400) and code not in (401, 403, 429):
            time.sleep(wait)
            code = asker(url)
        if not (isinstance(code, int) and code < 400) and code not in (401, 403, 429):
            dead.append(f"{', '.join(sorted(external[url])[:3])}: {url} ({code})")
    return dead


# The pages for teams and companies that docs/ENTERPRISE.md (and .de.md, with the .de.md twins) must link.
ENTERPRISE_PAGES = ["TEAM", "POLICY", "CHANGE-MANAGEMENT", "MDM", "KEYS", "COMPLIANCE", "PRIVACY-ENTERPRISE", "IPHONE-DATA",
                    "SECURITY-MODEL", "SECURITY-QUESTIONNAIRE", "ARCHITECTURE"]


def enterprise_hub(docs=os.path.join(ROOT, "docs")):
    errors = []
    for hub, suffix in (("ENTERPRISE.md", ".md"), ("ENTERPRISE.de.md", ".de.md")):
        path = os.path.join(docs, hub)
        if not os.path.isfile(path):
            errors.append(f"docs/{hub}: missing")
            continue
        with open(path, encoding="utf-8") as f:
            links = set(re.findall(r"\]\(([^)#]+)", f.read()))
        for name in ENTERPRISE_PAGES:
            if name + suffix not in links:
                errors.append(f"docs/{hub}: no link to {name}{suffix}")
            elif not os.path.isfile(os.path.join(docs, name + suffix)):
                errors.append(f"docs/{hub}: {name}{suffix} does not exist")
        if "../SECURITY.md" not in links:
            errors.append(f"docs/{hub}: no link to the threat model (../SECURITY.md)")
    return errors


def main():
    args = [a for a in sys.argv[1:] if a != "--external"]
    want_external = "--external" in sys.argv[1:]
    external = {}
    site = os.path.abspath(args[0] if args else os.path.join(ROOT, "site"))
    pages = [os.path.join(d, f) for d, _, fs in os.walk(site) for f in fs if f.endswith(".html")]
    errors, checked = [], 0
    for page in sorted(pages):
        rel = os.path.relpath(page, site)
        for _key, url, line in parse(page).links:
            checked += 1
            if re.match(r"^(mailto|tel|javascript|data):", url):
                continue
            m = REPO.match(url)
            if m:
                if not os.path.exists(os.path.join(ROOT, unquote(m.group(1)))):
                    errors.append(f"{rel}:{line}: {url} (no such file in the repo)")
                continue
            parts = urlsplit(url)
            if parts.scheme or parts.netloc:
                if parts.netloc != SITE_HOST:
                    if want_external and parts.scheme == "https" and not SKIP_HOSTS.search(parts.netloc):
                        external.setdefault(url.split("#")[0], set()).add(rel)
                    continue  # external, not fetched without --external
                url = parts.path + (f"#{parts.fragment}" if parts.fragment else "")
            target, frag = resolve(site, page, url)
            if os.path.commonpath([target, site]) != site:  # site-old/ is outside too
                errors.append(f"{rel}:{line}: {url} (outside the site)")
            elif not os.path.isfile(target):
                errors.append(f"{rel}:{line}: {url} (not found)")
            elif frag and target.endswith(".html") and unquote(frag) not in parse(target).ids:
                errors.append(f"{rel}:{line}: {url} (no id \"{frag}\" on {os.path.relpath(target, site)})")
    errors += enterprise_hub()
    if want_external:
        print(f"check-links: asking {len(external)} external addresses ...", file=sys.stderr)
        errors += check_external(external)
        errors += load_allow()[1]
    for e in errors:
        print(e)
    print(f"check-links: {len(pages)} pages, {checked} links, {len(errors)} broken", file=sys.stderr)
    sys.exit(1 if errors else 0)


if __name__ == "__main__":
    main()
