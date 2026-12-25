#!/usr/bin/env python3
"""One text file in, a guide (or blog post or comparison) on the website out: the English page, its German twin, the card and the
ItemList entry on both index pages, both sitemap entries and the line in llms.txt. Standard library only, no network.

    python3 scripts/new-guide.py examples/guide-template.md          write the pages into site/
    python3 scripts/new-guide.py my-guide.md --check                 read the file and say what is missing, write nothing

The file (see examples/guide-template.md): a few "key: value" lines, then "=== en" and "=== de". Each language has its
own keys (title, h1, card, description, answer), an empty line and the text in Markdown: paragraphs, ## headings
("## Undo it {#undo}" names the anchor), lists, tables, ``` code, > notes. "## Questions {#faq}" with ### questions
becomes the FAQ, on the page and in the JSON-LD. The frame (head, menu, footer) comes from a page that is there already,
so a new guide looks like the others. Run it again after a change to the file: the pages are written anew, cards and
list entries are not doubled. Then: python3 scripts/build-docs.py && python3 -I scripts/check-site.py
"""
import datetime
import html
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SITE = os.path.join(ROOT, "site")
BASE = "https://deploycenter.app"
MONTHS = {"en": "January February March April May June July August September October November December".split(),
          "de": "Januar Februar März April Mai Juni Juli August September Oktober November Dezember".split()}
# section -> (folder, the page whose frame is copied, JSON-LD type), per language
SECTIONS = {
    "guides": {"en": ("guides", "render-auto-deploy-off", "Guides"),
               "de": ("de/anleitungen", "render-auto-deploy-abschalten", "Anleitungen")},
    "blog": {"en": ("blog", "agents-push-often-deploy-once", "Blog"),
             "de": ("de/blog", "agenten-pushen-oft-deploye-einmal", "Blog")},
    "compare": {"en": ("compare", "deploy-center-vs-ignored-build-step", "Compare"),
                "de": ("de/vergleich", "deploy-center-oder-ignored-build-step", "Vergleich")},
}
WORDS = {
    "en": {"home": ("Home", "/"), "updated": "Last updated", "by": "by", "me": "Patrick Schmetzer, author of Deploy Center",
           "twin": ("Deutsche Fassung", "de"), "code": "Code example", "ref": "Reference", "related": "Related", "table": "Table"},
    "de": {"home": ("Startseite", "/de/"), "updated": "Zuletzt aktualisiert am", "by": "von", "me": "Patrick Schmetzer, Autor von Deploy Center",
           "twin": ("English version", "en"), "code": "Codebeispiel", "ref": "Nachschlagen", "related": "Verwandt", "table": "Tabelle"},
}
KEYS = ("title", "h1", "card", "description", "answer")


def die(msg):
    sys.exit(f"new-guide: {msg}")


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def parse(text):
    """{"section": …, "en": {"title": …, "body": …}, "de": {…}}"""
    head, *halves = re.split(r"^=== (en|de)[ \t]*\n", text, flags=re.M)
    data = dict(re.findall(r"^([a-z-]+): *(.+)$", re.sub(r"<!--.*?-->", "", head, flags=re.S), re.M))
    for lang, part in zip(halves[::2], halves[1::2]):
        keys, _, body = part.lstrip("\n").partition("\n\n")
        data[lang] = {**dict(re.findall(r"^([a-z0-9-]+): *(.+)$", keys, re.M)), "body": body.strip() + "\n"}
    return data


def problems(data):
    out = [f"no line '{k}: …' at the top" for k in ("slug", "slug-de") if not re.fullmatch(r"[a-z0-9-]+", data.get(k, ""))]
    if data.get("section", "guides") not in SECTIONS:
        out.append("section: guides, blog or compare")
    if data.get("section", "guides") == "guides" and not data.get("topic"):
        out.append("no 'topic: …' (the id of a heading on /guides/, for example stop, cost or ship)")
    for lang in ("en", "de"):
        if lang not in data:
            out.append(f"no part '=== {lang}'")
            continue
        part = data[lang]
        out += [f"{lang}: no '{k}: …'" for k in KEYS if not part.get(k)]
        if len(part.get("description", "")) > 160:
            out.append(f"{lang}: the description has {len(part['description'])} characters, 160 at most")
        if part.get("title") and not 20 <= len(part["title"]) <= 65:
            out.append(f"{lang}: the title has {len(part['title'])} characters, 20 to 65 read well (a long title goes without '· Deploy Center')")
    if "en" in data and "de" in data:
        n = [len(re.findall(r"^### ", data[x]["body"], re.M)) for x in ("en", "de")]
        if n[0] != n[1]:
            out.append(f"the FAQ or its sections differ: {n[0]} ### headings in English, {n[1]} in German")
        n = [re.findall(r"^```.*?^```", data[x]["body"], re.M | re.S) for x in ("en", "de")]
        if len(n[0]) != len(n[1]):
            out.append(f"{len(n[0])} code blocks in English, {len(n[1])} in German")
    return out


def esc(s):
    return html.escape(s, quote=False)


def inline(s):
    """`code`, **bold**, [text](address)."""
    out = []
    for i, part in enumerate(re.split(r"`([^`]+)`", s)):
        if i % 2:
            out.append(f"<code>{esc(part)}</code>")
        else:
            out.append(re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", esc(part)))
    # links last: their text may hold code
    return re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{m.group(2)}">{m.group(1)}</a>', "".join(out))


def plain(s):
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", "", inline(s)))).strip()


def slugify(s, seen):
    s = s.lower()
    for a, b in (("ä", "ae"), ("ö", "oe"), ("ü", "ue"), ("ß", "ss")):
        s = s.replace(a, b)
    s = re.sub(r"[^a-z0-9]+", "-", s).strip("-")[:48].strip("-") or "section"
    n, base = 2, s
    while s in seen:
        s, n = f"{base}-{n}", n + 1
    seen.add(s)
    return s


def to_html(md, lang, faq):
    """The page body. Fills faq with (question, answer) from the section whose anchor is #faq."""
    words, out, lines = WORDS[lang], [], md.split("\n")
    i, seen, labels, section, in_faq = 0, {"main", "site-q", "site-results"}, {}, "", False

    def label(kind):
        name = f"{kind}: {section}" if section else kind
        labels[name] = labels.get(name, 0) + 1
        return html.escape(name + (f" ({labels[name]})" if labels[name] > 1 else ""))

    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("```"):
            code = []
            i += 1
            while i < len(lines) and not lines[i].startswith("```"):
                code.append(lines[i])
                i += 1
            i += 1
            kind = line[3:].strip() or "text"
            text = esc("\n".join(code))
            out.append(f'<pre tabindex="0" role="region" aria-label="{label(words["code"])}"><code class="language-{kind}">{text}</code></pre>')
        elif re.match(r"##+ ", line):
            level, text = len(line.split(" ")[0]), line.split(" ", 1)[1].strip()
            i += 1
            if level == 3 and in_faq:
                answer = []
                while i < len(lines) and not re.match(r"##+ ", lines[i]):
                    answer.append(lines[i])
                    i += 1
                answer = " ".join(x.strip() for x in answer if x.strip())
                faq.append((plain(text), plain(answer)))
                out.append(f"  <details><summary>{inline(text)}</summary><p>{inline(answer)}</p></details>")
                continue
            m = re.search(r"\s*\{#([a-z0-9-]+)\}$", text)
            anchor = m.group(1) if m else None
            text = text[:m.start()] if m else text
            if anchor:
                seen.add(anchor)
            anchor = anchor or slugify(plain(text), seen)
            in_faq = anchor == "faq"
            section = re.sub(r"^\d+\. ", "", plain(text))
            out.append(("\n" if level == 2 else "") + f'<h{level} id="{anchor}">{inline(text)}</h{level}>')
        elif re.match(r"\s*([-*]|\d+\.) ", line):
            tag = "ol" if re.match(r"\s*\d+\.", line) else "ul"
            items = []
            while i < len(lines) and lines[i].strip():
                m = re.match(r"\s*(?:[-*]|\d+\.) (.*)", lines[i])
                if m:
                    items.append(m.group(1))
                else:
                    items[-1] += " " + lines[i].strip()
                i += 1
            out.append(f"<{tag}>\n" + "\n".join(f"  <li>{inline(x)}</li>" for x in items) + f"\n</{tag}>")
        elif line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip().replace("\\|", "|") for c in re.split(r"(?<!\\)\|", lines[i].strip())[1:-1]])
                i += 1
            top = "".join(f'<th scope="col">{inline(c)}</th>' if c else "<td></td>" for c in rows[0])
            rest = "\n".join("<tr>" + "".join(f"<td>{inline(c)}</td>" for c in r) + "</tr>" for r in rows[2:])
            out.append(f'<div class="tablewrap" tabindex="0" role="region" aria-label="{label(words["table"])}"><table>\n<tr>{top}</tr>\n{rest}\n</table></div>')
        elif line.startswith("> "):
            note = []
            while i < len(lines) and lines[i].startswith(">"):
                note.append(lines[i][1:].strip())
                i += 1
            out.append(f'<div class="note"><p>{inline(" ".join(note))}</p></div>')
        else:
            para = []
            while i < len(lines) and lines[i].strip() and not re.match(r"```|##+ |\||> |\s*([-*]|\d+\.) ", lines[i]):
                para.append(lines[i].strip())
                i += 1
            out.append(f"<p>{inline(' '.join(para))}</p>")
    return "\n".join(out)


def day(iso, lang):
    d = datetime.date.fromisoformat(iso)
    return f"{d.day}{'.' if lang == 'de' else ''} {MONTHS[lang][d.month - 1]} {d.year}"


def related(slugs, lang):
    """The related pages as <li>: the English address, or its German twin from that page's own hreflang link."""
    out = []
    for path in slugs:
        path = path.strip().strip("/")
        path = path if "/" in path else f"guides/{path}"
        src = os.path.join(SITE, path, "index.html")
        if not os.path.isfile(src):
            die(f"related: site/{path}/ does not exist")
        text = read(src)
        if lang == "de":
            m = re.search(r'hreflang="de" href="' + re.escape(BASE) + r'/([^"]+)"', text)
            if not m:
                continue
            path = m.group(1).strip("/")
            text = read(os.path.join(SITE, path, "index.html"))
        out.append(f'  <li><a href="/{path}/">{re.search(r"<h1[^>]*>(.*?)</h1>", text, re.S).group(1)}</a></li>')
    return "\n".join(out)


def page(data, lang, today):
    section = data.get("section", "guides")
    folder, model, crumb = SECTIONS[section][lang]
    other = "de" if lang == "en" else "en"
    slug = {"en": data["slug"], "de": data["slug-de"]}
    url = {x: f"{BASE}/{SECTIONS[section][x][0]}/{slug[x]}/" for x in ("en", "de")}
    part, words = data[lang], WORDS[lang]
    path = os.path.join(SITE, folder, slug[lang], "index.html")
    published = today
    if os.path.isfile(path):   # written before: the first day stays
        m = re.search(r'"datePublished": "([^"]+)"', read(path))
        published = m.group(1) if m else today
    text = read(os.path.join(SITE, folder, model, "index.html"))
    faq = []
    body = to_html(part["body"], lang, faq)
    title, desc = html.escape(part["title"]), html.escape(part["description"])
    for pat, new in (
        (r"<title>.*?</title>", f"<title>{title}</title>"),
        (r'(<meta (?:property|name)="(?:og|twitter):title" content=")[^"]*', title),
        (r'(<meta (?:property|name)="(?:og:|twitter:)?description" content=")[^"]*', desc),
        (r'(<link rel="canonical" href=")[^"]*', url[lang]),
        (r'(<meta property="og:url" content=")[^"]*', url[lang]),
        (r'(<link rel="alternate" hreflang="(?:en|x-default)" href=")[^"]*', url["en"]),
        (r'(<link rel="alternate" hreflang="de" href=")[^"]*', url["de"]),
        (r'(<meta property="article:published_time" content=")[^"]*', published),
        (r'(<meta property="article:modified_time" content=")[^"]*', today),
    ):
        text, n = re.subn(pat, lambda m, new=new: (m.group(1) if m.re.groups else "") + new, text)
        if not n:
            die(f"the model page {folder}/{model} has nothing for {pat}")
    m = re.search(r'<script type="application/ld\+json">\n(.*?)\n</script>', text, re.S)
    ld = json.loads(m.group(1))
    art = ld[0]
    art.update({"headline": part["h1"], "description": part["description"], "url": url[lang], "mainEntityOfPage": url[lang],
                "datePublished": published, "dateModified": today})
    if data.get("author"):
        art["author"] = {"@type": "Person", "name": data["author"]}
    blocks = [art]
    if faq:
        blocks.append({"@context": "https://schema.org", "@type": "FAQPage", "mainEntity": [
            {"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": a}} for q, a in faq]})
    home, home_url = words["home"]
    blocks.append({"@context": "https://schema.org", "@type": "BreadcrumbList", "itemListElement": [
        {"@type": "ListItem", "position": k + 1, "name": n, "item": u} for k, (n, u) in enumerate(
            ((home, BASE + home_url), (crumb, f"{BASE}/{folder}/"), (part["card"].split(" | ")[0], url[lang])))]})
    ld_text = json.dumps(blocks, indent=1, ensure_ascii=False).replace("</", "<\\/")
    text = text[:m.start(1)] + ld_text + text[m.end(1):]
    cta = re.search(r'<div class="ctabox">.*?\n</div>\n', text, re.S).group(0)
    twin, twin_lang = words["twin"]
    article = [f'<p class="crumbs"><a href="{home_url}">{home}</a> › <a href="/{folder}/">{crumb}</a></p>',
               f"<h1>{inline(part['h1'])}</h1>",
               f'<p class="answer">{inline(part["answer"])}</p>',
               f'<p class="meta">{words["updated"]} <time datetime="{today}">{day(today, lang)}</time> · {words["by"]} {esc(data.get("author") or words["me"])}</p>',
               f'<p class="langnote"><a href="{url[other][len(BASE):]}" hreflang="{twin_lang}" lang="{twin_lang}">{twin}</a></p>',
               "", body, "", cta]
    if part.get("reference"):
        article.append(f'<p class="reference"><b>{words["ref"]}:</b> {inline(part["reference"])}</p>\n')
    links = related([x for x in data.get("related", "").split(",") if x.strip()], lang)
    if links:
        article.append(f'<div class="related"><h2>{words["related"]}</h2><ul>\n{links}\n</ul></div>')
    start, end = text.index("<article>") + len("<article>"), text.index("</article>")
    text = text[:start] + "\n" + "\n".join(article) + "\n" + text[end:]
    write(path, text)
    return url[lang]


def add_card(data, lang, url):
    section = data.get("section", "guides")
    path = os.path.join(SITE, SECTIONS[section][lang][0], "index.html")
    text, href = read(path), url[len(BASE):]
    name, _, short = data[lang]["card"].partition(" | ")
    card = f'  <a href="{href}"><b>{esc(name)}</b><span>{esc(short or data[lang]["description"])}</span></a>\n'
    old = re.compile(r'^  <a href="' + re.escape(href) + r'"><b>.*</a>\n', re.M)
    if old.search(text):
        text = old.sub(lambda m: card, text, count=1)
    else:
        at = 0
        if section == "guides":
            m = re.search(rf'<h2 id="{re.escape(data["topic"])}">', text)
            if not m:
                die(f"topic: {path[len(ROOT) + 1:]} has no heading with the id {data['topic']}")
            at = m.end()
        end = text.index("</div>", text.index('<div class="cards">', at))
        text = text[:end] + card + text[end:]
    if '"ItemList"' in text and f'"url": "{url}"' not in text:
        n = max(int(x) for x in re.findall(r'"position": (\d+)', text.split('"ItemList"', 1)[1].split("\n   ]", 1)[0])) + 1
        entry = (",\n    {\n     \"@type\": \"ListItem\",\n" f'     "position": {n},\n     "url": "{url}",\n     "name": {json.dumps(name, ensure_ascii=False)}\n    }}')
        head, tail = text.split('"ItemList"', 1)
        cut = tail.index("\n   ]")
        text = head + '"ItemList"' + tail[:cut] + entry + tail[cut:]
    write(path, text)


def add_lists(data, urls, today):
    path = os.path.join(SITE, "sitemap.xml")
    text = read(path)
    for url in urls.values():
        if f"<loc>{url}</loc>" not in text:
            # before the docs block, which build-docs.py writes anew each time
            mark = "  <!-- docs" if "  <!-- docs" in text else "</urlset>"
            text = text.replace(mark, f"  <url><loc>{url}</loc><lastmod>{today}</lastmod></url>\n{mark}", 1)
    write(path, text)
    path = os.path.join(SITE, "llms.txt")
    text = read(path)
    if f"({urls['en']})" not in text:
        name, _, short = data["en"]["card"].partition(" | ")
        line = f"- [{name}]({urls['en']}): {short or data['en']['description']}\n"
        heading = {"guides": "## Guides\n", "blog": "## Tools and reading\n", "compare": "## Comparisons\n"}[data.get("section", "guides")]
        at = text.index(heading) + len(heading)
        end = re.compile(r"\n+(?=## |\Z)").search(text, at).start() + 1
        write(path, text[:end] + line + text[end:])


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 1 or "--help" in sys.argv:
        print(__doc__.strip())
        sys.exit(0 if "--help" in sys.argv else 2)
    data = parse(read(args[0]))
    bad = problems(data)
    if bad:
        die("not yet complete:\n  " + "\n  ".join(bad))
    if "--check" in sys.argv:
        print("new-guide: the file is complete")
        return
    today = datetime.date.today().isoformat()
    urls = {lang: page(data, lang, today) for lang in ("en", "de")}
    for lang, url in urls.items():
        add_card(data, lang, url)
    add_lists(data, urls, today)
    print("new-guide: " + " and ".join(u[len(BASE):] for u in urls.values()))


if __name__ == "__main__":
    main()
