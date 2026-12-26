#!/usr/bin/env python3
"""Checks the static website in site/ without a network:
- every internal link (href/src) resolves to a file, and #anchors exist on the target page
- every JSON-LD block is valid JSON with @context and @type
- every indexable page has a title, description, canonical, og:title/og:url/og:image
- every page in sitemap.xml exists, and every indexable page is in sitemap.xml
- every page has <html lang>, every <img> an alt (alt="" for decoration) and (a warning) a width and height,
  every indexable page one <h1>, every role="region" a name of its own, no <th> empty; no image in site/ is larger than MAX_IMAGE (webp: MAX_WEBP) bytes
- every element is closed in the order it was opened (a stray </div>, a <details> without its end, a <li> outside a
  list, a <div> or a list inside a <p>); an alt text over 160 characters is a warning (a caption is the place for more)
- how easily the guides read (Flesch, English and German), as a number only
- no id twice on a page; a page with its CSS and JS stays under 512 KB (warning over 200 KB); the calculator's
  "Last updated" is under 90 days old (warning)
- .well-known/security.txt, when there, has Contact and an Expires date still in the future
- no page claims a certification ("SOC 2 certified", "ISO 27001 zertifiziert") unless it says it is not one
- every indexable German page under de/ names its English version (hreflang), has as many FAQ questions and HowTo
  steps as it (JSON-LD), and (a warning) no paragraph that reads as English; llms.txt counts the providers right
  and lists every English docs page, guide, comparison and post
    scripts/check-site.py [site]   exits 1 and lists the problems (default: site/ of this repo)
"""
import base64, hashlib, html, importlib.util, json, os, re, sys
from html.parser import HTMLParser
from urllib.parse import urlsplit

ROOT = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else os.path.normpath(
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "site"))
SITE = "https://deploycenter.app"
# The largest today: img/og.png about 140 KB, img/app-dark-1800.webp about 100 KB.
MAX_IMAGE = 200 * 1024
MAX_WEBP = 150 * 1024
problems = []
warnings = []   # printed, not failing (yet): img width/height, until impressum and datenschutz have them


VOID = set("area base br col embed hr img input link meta source track wbr".split())
BLOCKS = set("address article aside blockquote details div dl fieldset figure footer form h1 h2 h3 h4 header main nav ol p pre section table ul".split())
PARENTS = {"li": ("ul", "ol", "menu"), "summary": ("details",), "tr": ("table", "thead", "tbody", "tfoot"),
           "td": ("tr",), "th": ("tr",), "dt": ("dl", "div"), "dd": ("dl", "div"), "figcaption": ("figure",)}


class Page(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links, self.ids, self.meta, self.ld = [], set(), {}, []
        self.regions = []   # aria-label of each role="region": a screen reader lists them, so each needs a name of its own
        self.title, self._in_title, self._in_ld, self._buf = "", False, False, ""
        self.lang, self.h1, self.imgs = None, 0, []
        self.csp, self.inline_scripts, self._in_inline, self.inline_style = None, [], False, 0
        self.alts = {}   # hreflang -> href of <link rel="alternate" hreflang=...>
        self.dup_ids = set()   # an id given twice: the second #anchor and every label for= go to the first
        self.paras, self._p, self._code = [], None, 0   # the text of each <p> and <li>, code left out
        self.open, self.nesting = [], []   # the elements open now, and what is wrong with their order

    def nest(self, tag):
        line = self.getpos()[0]
        if tag in BLOCKS and "p" in self.open:   # a browser ends the <p> here, and the rest of it loses its style
            self.nesting.append(f"line {line}: <{tag}> inside a <p>")
        parent = self.open[-1] if self.open else ""
        if tag in PARENTS and parent not in PARENTS[tag]:
            self.nesting.append(f"line {line}: <{tag}> inside <{parent}>, not {' or '.join('<' + x + '>' for x in PARENTS[tag])}")
        if tag not in VOID:
            self.open.append(tag)

    def handle_startendtag(self, tag, attrs):   # <path/> in an SVG, <br/>
        self.handle_starttag(tag, attrs)
        if tag not in VOID:
            self.handle_endtag(tag)

    def handle_starttag(self, tag, attrs):
        self.nest(tag)
        a = dict(attrs)
        rels = set((a.get("rel") or "").lower().split())  # rel="shortcut icon", "preload stylesheet"
        if "id" in a:
            if a["id"] in self.ids:
                self.dup_ids.add(a["id"])
            self.ids.add(a["id"])
        if a.get("role") == "region":
            self.regions.append(a.get("aria-label") or "")
        if tag == "html":
            self.lang = a.get("lang")
        if "style" in a or tag == "style" or any(k.startswith("on") for k in a):
            self.inline_style += 1   # a style="" attribute, a <style> block or an on...= handler
        if tag == "meta" and (a.get("http-equiv") or "").lower() == "content-security-policy":
            self.csp = a.get("content", "")
        if tag == "script" and not a.get("src") and a.get("type") != "application/ld+json":
            self._in_inline, self._ibuf = True, ""
        if tag == "h1":
            self.h1 += 1
        if tag == "img":
            self.imgs.append(a)
        if tag == "a" and a.get("href"):
            self.links.append(a["href"])
        if tag == "link" and a.get("href") and rels & {"stylesheet", "icon", "apple-touch-icon", "manifest", "preload", "modulepreload"}:
            self.links.append(a["href"])
        if tag in ("img", "script", "source") and a.get("src"):
            self.links.append(a["src"])
        if tag in ("img", "source") and a.get("srcset"):
            self.links += [c.split()[0] for c in a["srcset"].split(",") if c.strip()]
        if tag == "link" and "alternate" in rels and a.get("hreflang"):
            self.alts[a["hreflang"]] = a.get("href", "")
        if tag == "link" and "canonical" in rels:
            self.meta["canonical"] = a.get("href", "")
        if tag == "meta":
            key = a.get("name") or a.get("property")
            if key:
                self.meta[key] = a.get("content", "")
        if tag == "title":
            self._in_title = True
        if tag in ("p", "li"):
            self._p = ""
        if tag in ("code", "pre", "kbd", "samp"):
            self._code += 1
        if tag == "script" and a.get("type") == "application/ld+json":
            self._in_ld, self._buf = True, ""

    def handle_endtag(self, tag):
        if tag in VOID:
            pass
        elif self.open and self.open[-1] == tag:
            self.open.pop()
        elif tag in self.open:
            while self.open[-1] != tag:
                self.nesting.append(f"line {self.getpos()[0]}: <{self.open.pop()}> is still open at </{tag}>")
            self.open.pop()
        else:
            self.nesting.append(f"line {self.getpos()[0]}: </{tag}> without a start")
        if tag == "title":
            self._in_title = False
        if tag in ("p", "li") and self._p is not None:
            self.paras.append(self._p.strip())
            self._p = None
        if tag in ("code", "pre", "kbd", "samp") and self._code:
            self._code -= 1
        if tag == "script" and self._in_ld:
            self._in_ld = False
            self.ld.append(self._buf)
        if tag == "script" and self._in_inline:
            self._in_inline = False
            self.inline_scripts.append(self._ibuf)

    def handle_data(self, data):
        if self._in_title:
            self.title += data
        if self._p is not None and not self._code:
            self._p += data
        if self._in_ld:
            self._buf += data
        if self._in_inline:
            self._ibuf += data


# One way to map a link to a file, shared with check-links.py (its .html fallback included), so the
# two checks never disagree about what a link points to.
_spec = importlib.util.spec_from_file_location(
    "check_links", os.path.join(os.path.dirname(os.path.abspath(__file__)), "check-links.py"))
check_links = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(check_links)


def resolve(page_path, url):
    """Map a link to a file in site/, or None for external links."""
    parts = urlsplit(url)
    if parts.scheme in ("mailto", "tel", "javascript", "data"):
        return None, None
    if parts.scheme or parts.netloc:
        if parts.netloc != check_links.SITE_HOST:
            return None, None
        url = (parts.path or "/") + (f"#{parts.fragment}" if parts.fragment else "")
    return check_links.resolve(ROOT, page_path, url)


pages = {}
for d, _, files in os.walk(ROOT):
    for f in files:
        if f.endswith(".html"):
            p = os.path.normpath(os.path.join(d, f))
            parser = Page()
            parser.raw = open(p, encoding="utf-8").read()
            parser.feed(parser.raw)
            pages[p] = parser

def rel(p):
    return os.path.relpath(p, ROOT)

# A moved page is only a meta refresh to its successor (GitHub Pages has no server redirects): it is held to that
# and to nothing else.
redirects = {}
for p, pg in list(pages.items()):
    m = re.search(r'<meta http-equiv="refresh" content="0; url=(/[^"]*)">', pg.raw)
    if not m:
        continue
    redirects[p] = m.group(1)
    del pages[p]
    target, _ = resolve(p, m.group(1))
    if not target or os.path.normpath(target) not in pages:
        problems.append(f"{rel(p)}: moved to {m.group(1)}, which is no page")
    if f'<link rel="canonical" href="{SITE}{m.group(1)}">' not in pg.raw:
        problems.append(f"{rel(p)}: moved to {m.group(1)}, the canonical has to say so too")

# The Content-Security-Policy is checked in this repo's site/ (build-docs.py writes it), and in any
# other site once one of its pages has one. A bare folder of test pages is not held to it.
ENFORCE_CSP = os.path.exists(os.path.join(os.path.dirname(ROOT), "scripts", "build-docs.py")) or any(pg.csp for pg in pages.values())

for p, pg in pages.items():
    for url in pg.links:
        target, frag = resolve(p, url)
        if target is None:
            continue
        if not os.path.isfile(target):
            problems.append(f"{rel(p)}: broken link {url}")
        elif os.path.normpath(target) in redirects:
            problems.append(f"{rel(p)}: links {url}, which has moved: link {redirects[os.path.normpath(target)]}")
        elif frag and target.endswith(".html") and frag not in pages[os.path.normpath(target)].ids:
            problems.append(f"{rel(p)}: missing anchor {url}")
    for block in pg.ld:
        try:
            data = json.loads(block)
            for item in data if isinstance(data, list) else [data]:
                if "@context" not in item or "@type" not in item:
                    problems.append(f"{rel(p)}: JSON-LD item without @context/@type")
            # FAQPage: the question and the answer must be on the page in the same words (Google's rule for FAQ rich results)
            for item in data if isinstance(data, list) else [data]:
                if item.get("@type") != "FAQPage":
                    continue
                with open(p, encoding="utf-8") as fh:
                    shown = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"<script.*?</script>", "", fh.read(), flags=re.S))))
                for q in item.get("mainEntity", []):
                    for what, val in (("question", q.get("name", "")), ("answer", q.get("acceptedAnswer", {}).get("text", ""))):
                        if re.sub(r"\s+", " ", val).strip() not in shown:
                            problems.append(f"{rel(p)}: FAQPage JSON-LD {what} is not on the page in the same words: {val[:60]!r} (run scripts/build-docs.py)")
            # HowTo: the same rule for the steps
            for item in data if isinstance(data, list) else [data]:
                if item.get("@type") != "HowTo":
                    continue
                shown = re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", re.sub(r"<script.*?</script>", "", pg.raw, flags=re.S))))
                for step in item.get("step", []):
                    for val in (step.get("name", ""), step.get("text", "")):
                        if re.sub(r"\s+", " ", val).strip() not in shown:
                            problems.append(f"{rel(p)}: HowTo JSON-LD step is not on the page in the same words: {val[:60]!r}")
            # A section index (guides, comparisons, posts): every card of its own section is in its ItemList
            for item in data if isinstance(data, list) else [data]:
                lst = item.get("mainEntity") if item.get("@type") == "CollectionPage" else None
                if not isinstance(lst, dict) or lst.get("@type") != "ItemList":
                    continue
                own = re.sub(r"^" + re.escape(SITE), "", pg.meta.get("canonical") or "")
                listed = {re.sub(r"^" + re.escape(SITE), "", e.get("url", "")) for e in lst.get("itemListElement", [])}
                cards = [u for u in re.findall(r'^  <a href="(/[^"]+)"><b>', pg.raw, re.M) if own and u.startswith(own) and u != own]
                missing = [u for u in dict.fromkeys(cards) if u not in listed]
                if missing:
                    problems.append(f"{rel(p)}: {len(missing)} card(s) not in the ItemList JSON-LD, e.g. {missing[0]} (add a ListItem for each)")
        except ValueError as e:
            problems.append(f"{rel(p)}: invalid JSON-LD: {e}")
    for what in (pg.nesting + [f"<{t}> is never closed" for t in pg.open])[:3]:
        problems.append(f"{rel(p)}: {what}")
    if not pg.lang:
        problems.append(f"{rel(p)}: no <html lang>")
    elif pg.lang == "de" and '<footer class="site" lang="en">' in open(p, encoding="utf-8").read():
        problems.append(f"{rel(p)}: German page with the English footer (run scripts/build-docs.py)")
    if re.search(r"<th\b[^>]*>\s*</th>", pg.raw):
        problems.append(f"{rel(p)}: an empty <th> (a header cell must name its column or row; use <td></td>)")
    for name in sorted({r for r in pg.regions if pg.regions.count(r) > 1 or not r}):
        problems.append(f"{rel(p)}: role=\"region\" " + (f"aria-label {name!r} is used {pg.regions.count(name)} times" if name else "without an aria-label"))
    # Content-Security-Policy: present, allows exactly the inline scripts there are (by hash), and the
    # page has no inline style or handler that the policy would block (run scripts/build-docs.py to refresh)
    if not ENFORCE_CSP:
        pass
    elif not pg.csp:
        problems.append(f"{rel(p)}: no Content-Security-Policy <meta> (run scripts/build-docs.py)")
    else:
        want = {"'sha256-" + base64.b64encode(hashlib.sha256(b.encode("utf-8")).digest()).decode("ascii") + "'" for b in pg.inline_scripts}
        have = set(re.findall(r"'sha256-[^']+'", pg.csp))
        if want != have:
            problems.append(f"{rel(p)}: Content-Security-Policy hashes do not match the inline scripts (run scripts/build-docs.py)")
        if "'unsafe-inline'" in pg.csp or "'unsafe-eval'" in pg.csp:
            problems.append(f"{rel(p)}: Content-Security-Policy allows unsafe-inline or unsafe-eval")
    if ENFORCE_CSP and pg.inline_style:
        problems.append(f"{rel(p)}: {pg.inline_style} inline style attribute(s), <style> block(s) or on...= handler(s): the Content-Security-Policy blocks them")
    for img in pg.imgs:
        name = img.get("src", "?")
        if img.get("alt") is None:
            problems.append(f"{rel(p)}: <img {name}> has no alt")
        elif len(img["alt"]) > 160:
            warnings.append(f"{rel(p)}: <img {name}> has an alt of {len(img['alt'])} characters (160 at most; the rest belongs in the text)")
        if not (img.get("width") and img.get("height")):
            warnings.append(f"{rel(p)}: <img {name}> has no width and height")
    if pg.meta.get("robots", "").startswith("noindex"):
        continue
    if pg.h1 != 1:
        problems.append(f"{rel(p)}: {pg.h1} <h1> (one expected)")
    for key in ("description", "canonical", "og:title", "og:url", "og:image"):
        if not pg.meta.get(key):
            problems.append(f"{rel(p)}: no {key}")
    if not pg.title.strip():
        problems.append(f"{rel(p)}: no <title>")
    # search results cut a title at about 60 characters and a description at about 155 (a warning, not a failure)
    tl, dl = len(pg.title.strip()), len(pg.meta.get("description", ""))
    if tl and not 20 <= tl <= 70:
        warnings.append(f"{rel(p)}: <title> is {tl} characters (20 to 70 reads well in search results)")
    if dl > 160:
        problems.append(f"{rel(p)}: description is {dl} characters (160 at most: search results cut it)")
    elif dl and dl < 70:
        warnings.append(f"{rel(p)}: description is {dl} characters (70 to 160 reads well in search results)")
    if not pg.ld:
        problems.append(f"{rel(p)}: no JSON-LD")

STALE = " (site/docs/ may be stale: run python3 scripts/build-docs.py)"
sitemap = open(os.path.join(ROOT, "sitemap.xml"), encoding="utf-8").read()
locs = re.findall(r"<loc>([^<]+)</loc>", sitemap)
for loc in locs:
    target, _ = resolve(os.path.join(ROOT, "index.html"), loc)
    if not target or not os.path.isfile(target):
        problems.append(f"sitemap.xml: {loc} has no page{STALE if '/docs/' in loc else ''}")
for p, pg in pages.items():
    if not pg.meta.get("robots", "").startswith("noindex") and pg.meta.get("canonical") not in locs:
        problems.append(f"{rel(p)}: canonical {pg.meta.get('canonical')} is not in sitemap.xml{STALE if '/docs/' in str(pg.meta.get('canonical')) else ''}")

# hreflang pairs point at each other: every alternate exists, is indexable, and names this page back
by_canonical = {pg.meta.get("canonical"): (p, pg) for p, pg in pages.items() if pg.meta.get("canonical")}
for p, pg in pages.items():
    for lang, href in pg.alts.items():
        if href == pg.meta.get("canonical"):
            continue
        other = by_canonical.get(href)
        if not other:
            problems.append(f"{rel(p)}: hreflang {lang} {href} is not the canonical of a page")
        elif pg.meta.get("canonical") not in other[1].alts.values():
            problems.append(f"{rel(p)}: hreflang {lang} {href} does not name this page back")
    if pg.alts and pg.meta.get("canonical") not in pg.alts.values():
        problems.append(f"{rel(p)}: hreflang list does not include the page itself")

# A German page under de/ has an English counterpart: without hreflang="en" the pair is not linked at all, and the
# check above (which only follows the alternates a page lists) cannot notice it.
for p, pg in pages.items():
    if rel(p).startswith("de" + os.sep) and not pg.meta.get("robots", "").startswith("noindex") and "en" not in pg.alts:
        problems.append(f"{rel(p)}: no hreflang=\"en\" link to the English page")

# A German page and its English twin hold the same FAQ questions and HowTo steps: a translation that drifts (a
# question added to one only) is otherwise not noticed. JSON-LD carries the count.
def ld_counts(pg):
    faq = steps = 0
    for block in pg.ld:
        try:
            data = json.loads(block)
        except ValueError:
            continue
        for item in data if isinstance(data, list) else [data]:
            if not isinstance(item, dict):
                continue
            if item.get("@type") == "FAQPage":
                faq += len(item.get("mainEntity") or [])
            if item.get("@type") == "HowTo":
                steps += len(item.get("step") or [])
    return faq, steps


EN_WORDS = set("the and of to is are with for you your this that it not be can when from what on or".split())
DE_WORDS = set("der die das und ist sind mit für du dein nicht ein eine zu den auf oder wenn was im vom".split())


def english_paragraphs(pg):
    """The paragraphs of a German page that read as English: at least 12 words, 4 of them common English ones and
    more than twice as many English as German ones. Code is left out; product and host names are neither."""
    out = []
    for text in pg.paras:
        words = re.findall(r"[a-zäöüß]+", text.lower())
        en = sum(w in EN_WORDS for w in words)
        de = sum(w in DE_WORDS for w in words)
        if len(words) >= 12 and en >= 4 and en > 2 * de:
            out.append(text)
    return out


for p, pg in pages.items():
    if not rel(p).startswith("de" + os.sep) or pg.meta.get("robots", "").startswith("noindex"):
        continue
    en = by_canonical.get(pg.alts.get("en"))
    if en:
        (df, ds), (ef, es) = ld_counts(pg), ld_counts(en[1])
        # Both pages have the block and count differently: a drifted translation. Only one has it: a gap in the
        # structured data (a warning until the older German guides have theirs).
        for what, d, e in (("FAQ questions", df, ef), ("HowTo steps", ds, es)):
            if d != e:
                (problems if d and e else warnings).append(f"{rel(p)}: {d} {what}, the English page {rel(en[0])} has {e}")
    for text in english_paragraphs(pg)[:2]:
        warnings.append(f"{rel(p)}: reads as English, not translated? {text[:80]!r}")

# One id once per page, and a page weight budget: the HTML with its own stylesheets and scripts, before gzip. The
# changelog grows with every release and only warns.
PAGE_BUDGET, PAGE_WARN = 512 * 1024, 200 * 1024
for p, pg in pages.items():
    for i in sorted(pg.dup_ids):
        problems.append(f"{rel(p)}: id=\"{i}\" is used twice")
    weight = os.path.getsize(p)
    for url in set(pg.links):
        if url.endswith((".css", ".js")):
            target, _ = resolve(p, url)
            if target and os.path.isfile(target):
                weight += os.path.getsize(target)
    changelog = rel(p).replace(os.sep, "/").endswith("docs/changelog/index.html")
    if weight > PAGE_BUDGET and not changelog:
        problems.append(f"{rel(p)}: {weight // 1024} KB of HTML, CSS and JS, more than {PAGE_BUDGET // 1024} KB")
    elif weight > PAGE_WARN and not changelog:
        warnings.append(f"{rel(p)}: {weight // 1024} KB of HTML, CSS and JS (over {PAGE_WARN // 1024} KB reads slowly on a phone)")

# The calculator's "Last updated" date: its defaults and advice follow the hosts' pricing pages, which change. Older
# than 90 days is a reminder to look at them again.
import datetime
for page in ("vercel-build-cost-calculator/index.html", "de/vercel-build-kosten-rechner/index.html"):
    pg = pages.get(os.path.normpath(os.path.join(ROOT, page)))
    m = re.search(r'class="meta">[^<]*<time datetime="(\d{4}-\d{2}-\d{2})"', pg.raw) if pg else None
    if pg and not m:
        warnings.append(f"{page}: no \"Last updated\" date")
    elif m and (datetime.date.today() - datetime.date.fromisoformat(m.group(1))).days > 90:
        warnings.append(f"{page}: last updated {m.group(1)}, over 90 days ago: check the hosts' build prices and update the date")

# Every English guide, comparison and post has a German twin (all have one today): a new page without one is noticed
# here, not by a German reader. EN_ONLY lists the pages that stay English on purpose (none yet).
EN_ONLY = set()
for p, pg in pages.items():
    r = rel(p).replace(os.sep, "/")
    if re.match(r"(guides|compare|blog)/[^/]+/index\.html$", r) and r not in EN_ONLY \
            and not pg.meta.get("robots", "").startswith("noindex") and "de" not in pg.alts:
        problems.append(f"{r}: no German version (hreflang=\"de\"); write it under de/ or add the page to EN_ONLY")

# llms.txt says how many providers there are; the number comes from providers/*.sh, not from memory
PROVIDERS = os.path.join(os.path.dirname(ROOT), "providers")
llms = os.path.join(ROOT, "llms.txt")
if os.path.isdir(PROVIDERS) and os.path.isfile(llms):
    have = len([f for f in os.listdir(PROVIDERS) if f.endswith(".sh")])
    said = re.search(r"\((\d+) providers in all\)", open(llms, encoding="utf-8").read())
    if said and int(said.group(1)) != have:
        problems.append(f"llms.txt: says {said.group(1)} providers, providers/ has {have}")

# every blog page names its feed, in its own language (build-docs adds it to new English posts; German ones are by hand)
for p, pg in pages.items():
    r = rel(p).replace(os.sep, "/")
    for prefix, feed in (("blog/", "/blog/feed.xml"), ("de/blog/", "/de/blog/feed.xml")):
        if r.startswith(prefix) and r.endswith("index.html") and 'type="application/atom+xml"' not in pg.raw:
            problems.append(f"{r}: no <link rel=\"alternate\" type=\"application/atom+xml\" href=\"{feed}\">")
        elif r.startswith(prefix) and r.endswith("index.html") and f'href="{feed}"' not in pg.raw:
            problems.append(f"{r}: the feed link does not point to {feed}")

# the security feed (built by build-docs, linked from docs/MDM.md): valid Atom, every entry a release with a version and a date
sec = os.path.join(ROOT, "security.xml")
if os.path.isfile(sec):
    import xml.etree.ElementTree as _ET
    try:
        _feed = _ET.parse(sec).getroot()
        _ns = "{http://www.w3.org/2005/Atom}"
        if _feed.tag != _ns + "feed":
            problems.append("security.xml: not an Atom feed")
        for _e in _feed.findall(_ns + "entry"):
            if not re.match(r"Deploy Center \d+\.\d+\.\d+$", (_e.findtext(_ns + "title") or "")) or not _e.findtext(_ns + "updated"):
                problems.append("security.xml: an entry without a version or a date")
    except _ET.ParseError as e:
        problems.append(f"security.xml: {e}")

# the iPhone app links sections of the troubleshooting page by anchor (ios/App/FailureHint.swift): each one is on both pages
hints = os.path.join(os.path.dirname(ROOT), "ios", "App", "FailureHint.swift")
if os.path.isfile(hints):
    topics = open(hints, encoding="utf-8").read().split("static let topics", 1)[-1].split("static let causes", 1)[0]
    for page in ("docs/troubleshooting/index.html", "de/docs/troubleshooting/index.html"):
        pg = pages.get(os.path.normpath(os.path.join(ROOT, page)))
        for anchor in re.findall(r'\("[^"]*",\s*"([^"]+)"\)', topics) if pg else []:
            if anchor not in pg.ids:
                problems.append(f"ios/App/FailureHint.swift: #{anchor} is not a section of /{page[:-10]}")

# llms.txt is written by hand: every English docs page, guide, comparison and post is in it (section indexes excepted)
if os.path.isfile(llms):
    listed = set(re.findall(r"\]\((https://deploycenter\.app/[^)\s]*)\)", open(llms, encoding="utf-8").read()))
    for pg in pages.values():
        url = pg.meta.get("canonical") or ""
        m = re.match(re.escape(SITE) + r"/(docs|guides|compare|blog)/(.+)$", url)
        if m and not pg.meta.get("robots", "").startswith("noindex") and url not in listed:
            problems.append(f"llms.txt: {url} is not listed (add a line with its title and description)")

for d, _, files in os.walk(ROOT):
    for f in files:
        if f.lower().endswith((".png", ".jpg", ".jpeg", ".gif", ".webp")):
            p = os.path.join(d, f)
            limit = MAX_WEBP if f.lower().endswith(".webp") else MAX_IMAGE
            if os.path.getsize(p) > limit:
                problems.append(f"{rel(p)}: {os.path.getsize(p) // 1024} KB, more than {limit // 1024} KB")

# A picture goes to the site once: a PNG next to its WebP twin (docs/images keeps both for GitHub) only adds bytes.
for d, _, files in os.walk(ROOT):
    for f in files:
        if f.lower().endswith(".png") and f[:-4] + ".webp" in files:
            problems.append(f"{rel(os.path.join(d, f))}: the WebP twin is there; leave the PNG out of site/")

# Breadcrumbs: a guide, comparison or post says where it sits (BreadcrumbList JSON-LD), in English and German alike
for p, pg in pages.items():
    r = rel(p).replace(os.sep, "/")
    if pg.meta.get("robots", "").startswith("noindex"):
        continue
    if re.match(r"(de/)?(guides|anleitungen|compare|vergleich|blog)/[^/]+/index\.html$", r) and not re.match(r"(de/)?blog/(index|feed)", r):
        if not any('"BreadcrumbList"' in b for b in pg.ld):
            problems.append(f"{r}: no BreadcrumbList JSON-LD")

# A blog post names its author as a Person (E-E-A-T), and the web manifest keeps what the installed site needs
for p, pg in pages.items():
    r = rel(p).replace(os.sep, "/")
    if re.match(r"(de/)?blog/[^/]+/index\.html$", r) and not r.endswith(("blog/index.html",)) and not pg.meta.get("robots", "").startswith("noindex"):
        posts = [b for b in pg.ld if '"BlogPosting"' in b]
        if posts and not re.search(r'"author"\s*:\s*\{[^}]*"@type"\s*:\s*"Person"', posts[0]):
            problems.append(f"{r}: BlogPosting without an author of type Person")
manifest = os.path.join(ROOT, "site.webmanifest")
if os.path.isfile(manifest):
    try:
        mf = json.load(open(manifest, encoding="utf-8"))
        if mf.get("display") not in ("standalone", "minimal-ui", "fullscreen"):
            warnings.append("site.webmanifest: display is " + repr(mf.get("display")) + "; standalone lets the installed site open without browser bars")
        for sc in mf.get("shortcuts", []):
            target, _ = resolve(os.path.join(ROOT, "index.html"), sc.get("url", ""))
            if not target or not os.path.exists(target):
                problems.append(f"site.webmanifest: shortcut {sc.get('url')} has no page")
    except ValueError as e:
        problems.append(f"site.webmanifest: not valid JSON ({e})")

# Hosts in the pages (links and examples): made-up ones end in example/.test/.invalid, real ones are well-known
# services this site names on purpose. Anything else is a warning, not a failure: a customer's domain or a
# private host may have slipped into an example. Add a service here when a page really names it.
KNOWN_HOSTS = {
    "deploycenter.app", "github.com", "githubusercontent.com", "github.io", "schema.org", "w3.org", "shields.io",
    "anthropic.com", "claude.com", "netlify.com", "render.com", "digitalocean.com", "cloudflare.com", "pages.dev",
    "pagerduty.com", "slack.com", "webexapis.com", "pushover.net", "day.app", "gotify.net", "instatus.com",
    "jsonfeed.org", "modelcontextprotocol.io", "opensource.org", "securitytxt.org", "swiftbar.app", "xbarapp.com",
    "alfredapp.com", "atlassian.com", "hammerspoon.org", "home-assistant.io", "tracesof.net", "apple.com",
    "vercel.com", "fly.io", "heroku.com", "railway.app", "koyeb.com", "northflank.com", "deno.com", "firebase.google.com",
    "google.com", "amazon.com", "aws.amazon.com", "coolify.io", "ntfy.sh", "discord.com", "microsoft.com", "evil.com",
}
HOST_RE = re.compile(r"https?://([A-Za-z0-9][A-Za-z0-9.-]*[A-Za-z0-9])")
for p, pg in pages.items():
    unknown = set()
    for h in HOST_RE.findall(pg.raw):
        h = h.lower()
        if re.search(r"(^|\.)example(\.[a-z]+)?$|\.test$|\.invalid$|^localhost$", h) or "." not in h or re.fullmatch(r"[0-9.]+", h):
            continue
        if not any(h == k or h.endswith("." + k) for k in KNOWN_HOSTS):
            unknown.add(h)
    for h in sorted(unknown):
        warnings.append(f"{rel(p)}: host {h} is neither an example.* / .test / .invalid name nor a known service (KNOWN_HOSTS in check-site.py)")

# The language switch keeps the page: a link with hreflang goes to the counterpart named by <link rel="alternate">,
# not to the other language's home page
for p, pg in pages.items():
    # the header switch (<a class="opt ...">) and the note under the title (<p class="langnote">)
    for href, lang in re.findall(r'<(?:a class="opt[^"]*"|p class="langnote"><a)\s[^>]*?href="([^"#]+)"[^>]*?\bhreflang="([\w-]+)"', pg.raw):
        want = pg.alts.get(lang)
        if want and urlsplit(want).path != urlsplit(href).path and not href.startswith("http"):
            problems.append(f"{rel(p)}: the {lang} link goes to {href}, the hreflang alternate is {urlsplit(want).path}")

# No page claims a certification Deploy Center does not have: "SOC 2 certified",
# "ISO 27001 compliant", "nach ISO 27001 zertifiziert" … A phrase in quotes (a page telling readers not to write it) or
# after a "not" / "nicht" / "kein" is fine.
CLAIM_RE = re.compile(r"(?:SOC\s?2|ISO(?:/IEC)?\s?27001|BSI\s?C5|HIPAA|PCI[\s-]DSS)(?:\s|-|&nbsp;)+(?:Type\s(?:I|II)\s)?"
                      r"(?:certified|compliant|zertifiziert|konform)|(?:zertifiziert|certified)\s+(?:nach|by|to|under)\s+(?:SOC\s?2|ISO)", re.I)
for p, pg in pages.items():
    text = re.sub(r"<[^>]+>", " ", pg.raw)
    for m in CLAIM_RE.finditer(text):
        before = text[max(0, m.start() - 40):m.start()]
        if re.search(r"[\"“„']$|&quot;$|&#34;$", before.rstrip(" ")) or re.search(r"\b(not|never|nicht|kein\w*|nie)\b", before, re.I):
            continue
        problems.append(f"{rel(p)}: claims a certification ({m.group(0)!r}); Deploy Center has none (docs/COMPLIANCE.md)")

security = os.path.join(ROOT, ".well-known", "security.txt")
if os.path.isfile(security):
    import datetime
    text = open(security, encoding="utf-8").read()
    if not re.search(r"^Contact:\s*\S", text, re.M):
        problems.append(".well-known/security.txt: no Contact")
    m = re.search(r"^Expires:\s*(\S+)", text, re.M)
    try:
        expires = datetime.datetime.fromisoformat(m.group(1).replace("Z", "+00:00")) if m else None
    except ValueError:
        expires = None
    if not expires or expires.tzinfo is None:
        problems.append(".well-known/security.txt: no Expires date (RFC 9116, e.g. 2027-06-30T00:00:00Z)")
    elif expires <= datetime.datetime.now(datetime.timezone.utc):
        problems.append(f".well-known/security.txt: expired on {m.group(1)}")

for line in problems:
    print(line)
# site/docs/ is built, not in git: without it every link to /docs/ is reported as broken
if problems and ENFORCE_CSP and not os.path.isdir(os.path.join(ROOT, "docs")):
    print("note: site/docs/ is not built; run python3 scripts/build-docs.py first")
for line in warnings:
    print("warning: " + line)


def reading_ease(pg):
    """Flesch's score of the running text (higher is easier): English 206.8 - 1.015 w/s - 84.6 syl/w, German after Amstad
    180 - w/s - 58.5 syl/w. Syllables are counted as groups of vowels, so it is good for comparing pages, not as a grade."""
    paras = [t for t in pg.paras if len(t.split()) >= 8]
    text = " ".join(t if t[-1:] in ".!?:" else t + "." for t in paras)
    words = re.findall(r"[A-Za-zÄÖÜäöüß]+", text)
    if len(words) < 150:
        return None
    long = len(words) / max(1, len(re.findall(r"[.!?:](?:\s|$)", text)))
    syl = sum(max(1, len(re.findall(r"[aeiouyäöü]+", w.lower()))) for w in words) / len(words)
    return 180 - long - 58.5 * syl if pg.lang == "de" else 206.835 - 1.015 * long - 84.6 * syl


for lang, folder in (("English", "guides/"), ("German", "de/anleitungen/")):
    scores = sorted((x, r) for x, r in ((reading_ease(pg), rel(p).replace(os.sep, "/")) for p, pg in pages.items())
                    if x is not None and re.match(re.escape(folder) + r"[^/]+/index\.html$", r))
    if scores:
        hardest = ", ".join(f"{r.split('/')[-2]} {x:.0f}" for x, r in scores[:3])
        print(f"reading ease (Flesch, higher is easier), {len(scores)} {lang} guides: median {scores[len(scores) // 2][0]:.0f}, hardest {hardest}")
print(f"{len(pages)} pages, {sum(len(p.links) for p in pages.values())} links, {len(problems)} problems")
sys.exit(1 if problems else 0)
