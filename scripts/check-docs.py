#!/usr/bin/env python3
"""Checks that the docs agree with each other, without a network:
- every docs/*.md (not maintainer notes) is linked from docs/README.md, and linked once
- README.md and README.de.md have the same number of "##" sections and the same docs/ links
- man/deploys.1 is what scripts/build-man.py writes from the help and docs/CLI.md
- every providers/<x>.sh is named on the home page, in llms.txt, SECURITY.md, the plugin listing, the skills and (keychain item) UNINSTALL.md
- no markdown file has two top-level "# " headings (a docs page becomes one <h1>)
- warns (does not fail) about a line under "## Unreleased" in CHANGELOG.md longer than 500 characters
- warns about a German docs page (docs/X.de.md) under 60 per cent of the size of its English one
- every ```bash block in the docs parses; warns about a table row without a header
- every tool of the MCP server is in both MCP READMEs
    python3 -I scripts/check-docs.py [repo-dir]   exits 1 and lists the problems
"""
import glob
import os
import re
import shutil
import subprocess
import sys

root = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(__file__), ".."))
problems = []


def read(rel):
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        return f.read()


def strip_code(text):
    return re.sub(r"```.*?```", "", text, flags=re.S)


# 1. docs/README.md names every page once
index = read("docs/README.md")
linked = re.findall(r"\]\((?!https?:)(?:\./)?([A-Za-z0-9_.\-/]+\.md)[#)]", index)
# rows of the table: count each target once per table row
rows = [ln for ln in index.splitlines() if ln.startswith("| [")]
row_targets = {}
for ln in rows:
    first = re.search(r"\]\((?!https?:)(?:\./)?([A-Za-z0-9_.\-/]+\.md)", ln)
    if first:
        row_targets.setdefault(first.group(1), []).append(ln)
SKIP = {"README.md"}
for path in sorted(glob.glob(os.path.join(root, "docs", "*.md"))):
    name = os.path.basename(path)
    if name in SKIP or name in ("APP-STORE.md",):
        continue
    if name not in linked:
        problems.append(f"docs/README.md: does not link docs/{name}")
for target, lns in row_targets.items():
    if len(lns) > 1 and not target.startswith("../"):
        problems.append(f"docs/README.md: {target} is in {len(lns)} table rows")

# 2. README.md and README.de.md
def sections(text):
    return len(re.findall(r"^## ", strip_code(text), flags=re.M))


def doclinks(text):
    return sorted(set(re.findall(r"\]\((docs/[A-Za-z0-9_.\-/]+?\.md)", text)))


en, de = read("README.md"), read("README.de.md")
if sections(en) != sections(de):
    problems.append(f'README.de.md has {sections(de)} "##" sections, README.md {sections(en)}')
# the German pages that stand in for an English one
ALIAS = {"docs/NUMBERS.md": "docs/NUMBERS.de.md", "docs/SAVINGS.md": "docs/SAVINGS.de.md",
         "docs/FAQ.md": "docs/FAQ.de.md", "docs/SAFE-START.md": "docs/SAFE-START.de.md",
         "docs/TROUBLESHOOTING.md": "docs/TROUBLESHOOTING.de.md", "docs/CLI.md": "docs/CLI.de.md",
         "docs/FIRST-START.md": "docs/FIRST-START.de.md", "docs/SETTINGS.md": "docs/SETTINGS.de.md",
         "docs/SEARCH.md": "docs/SEARCH.de.md", "docs/AUTO-DEPLOY.md": "docs/AUTO-DEPLOY.de.md", "docs/GUARD.md": "docs/GUARD.de.md", "docs/TEST-LOGINS.md": "docs/TEST-LOGINS.de.md",
         "docs/JOURNAL.md": "docs/JOURNAL.de.md", "docs/DEPLOY-FROM-APP.md": "docs/DEPLOY-FROM-APP.de.md"}
# every other docs/X.md (also docs/providers/X.md) with a German twin next to it stands in for itself
for _p in glob.glob(os.path.join(root, "docs", "*.de.md")) + glob.glob(os.path.join(root, "docs", "providers", "*.de.md")):
    _n = os.path.relpath(_p, os.path.join(root, "docs"))[:-6]
    ALIAS.setdefault("docs/" + _n + ".md", "docs/" + _n + ".de.md")
de_links = set(doclinks(de))
missing = [d for d in doclinks(en) if d not in de_links and ALIAS.get(d) not in de_links]
if missing:
    problems.append("README.de.md does not link: " + ", ".join(missing))

# 3. one H1 per markdown page
for path in sorted(glob.glob(os.path.join(root, "docs", "*.md")) + glob.glob(os.path.join(root, "docs", "providers", "*.md"))):
    name = os.path.relpath(path, root)
    h1 = re.findall(r"^# ", strip_code(open(path, encoding="utf-8").read()), flags=re.M)
    if len(h1) > 1:
        problems.append(f"{name}: {len(h1)} top-level headings (one expected)")

# 4. the Settings tabs named in docs/README.md are the tabs of the app
if os.path.exists(os.path.join(root, "app", "SettingsSupport.swift")):
    m = re.search(r"enum SettingsTab[^{]*\{((?:\s*(?:///[^\n]*|case [a-z, ]+))+)", read("app/SettingsSupport.swift"))
    if m:
        # Every `case` line at the top of the enum, not only the first.
        tabs = [t.strip() for c in re.findall(r"case ([a-z, ]+)", m.group(1)) for t in c.split(",") if t.strip()]
        words = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        said = re.search(r"Settings window has (\w+) tabs", index)
        if said and said.group(1) != (words[len(tabs)] if len(tabs) < len(words) else str(len(tabs))):
            problems.append(f'docs/README.md: says "{said.group(1)} tabs", the app has {len(tabs)} ({", ".join(tabs)})')
        first_cells = [ln.split("|")[1].strip().lower() for ln in index.splitlines() if ln.startswith("| ") and ln.count("|") >= 3]
        for t in tabs:
            if not any(c.startswith(t) for c in first_cells):
                problems.append(f"docs/README.md: the Settings table has no row for the tab '{t}'")

# 4c. totals written in prose (digits or words, English and German) against what the code has. A count that changed
# fails; a sentence that was reworded away only warns, so editing a text never breaks the check.
NUMBER_WORDS = {}
for _i, (_en, _de) in enumerate(zip(
        "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty".split(),
        "eins zwei drei vier fünf sechs sieben acht neun zehn elf zwölf dreizehn vierzehn fünfzehn sechzehn siebzehn achtzehn neunzehn zwanzig".split()), 1):
    NUMBER_WORDS[_en] = NUMBER_WORDS[_de] = _i


def number(word):
    return int(word) if word.isdigit() else NUMBER_WORDS.get(word.lower())


def count_claims():
    """(what, the real number, [(file glob, regex whose group is the number), ...]) for every total the code knows."""
    out = []
    providers = glob.glob(os.path.join(root, "providers", "*.sh"))
    if providers:
        on = sum(1 for p in providers if re.search(r'"defaultOn"\s*:\s*true', open(p, encoding="utf-8").read()))
        out.append(("hosts", len(providers), [("site/index.html", r"(\w+) hosts</span>"), ("site/de/index.html", r"(\w+) Hosts</span>")]))
        out.append(("opt-in hosts", len(providers) - on, [("site/index.html", r"(\w+) more (?:hosts|opt-in)"),
                                                          ("site/de/index.html", r"(\w+) weitere (?:Hosts|Anbieter|optional)")]))
    skills = glob.glob(os.path.join(root, "integrations", "claude-code", "skills", "*", "SKILL.md"))
    if skills:
        commands = sum(1 for p in skills if "disable-model-invocation: true" in open(p, encoding="utf-8").read())
        out.append(("Claude Code plugin commands", commands, [("site/index.html", r"skill and (\w+) commands"),
                                                              ("site/de/index.html", r"Skill und (\w+) Befehle")]))
        named = sum(1 for p in skills if os.path.basename(os.path.dirname(p)).startswith("deploys-"))
        out.append(("deploys-* skills", named, [("integrations/README.md", r"(\w+) skills \(`/deploy-center:deploys-\*`\)"),
                                                ("integrations/README.de.md", r"(\w+) Skills \(`/deploy-center:deploys-\*`\)")]))
    raycast = os.path.join(root, "integrations", "raycast", "package.json")
    if os.path.exists(raycast):
        import json
        out.append(("Raycast commands", len(json.loads(read("integrations/raycast/package.json"))["commands"]),
                    [("integrations/README.md", r"Raycast extension with (\w+) commands"),
                     ("integrations/README.de.md", r"Raycast-Erweiterung mit (\w+) Befehlen")]))
    site_check = os.path.join(root, "lib", "x-site-check.sh")
    if os.path.exists(site_check):
        m = re.search(r"failed: \[(.*?)\] \| \[range", read("lib/x-site-check.sh"))
        if m:
            en = r"(\w+) (?:site checks|checks of (?:the|each) production sites?)"
            de = r"(\w+) (?:Seiten-Checks|Checks (?:der|jeder) Produktions)"
            out.append(("site checks", len(re.findall(r'\("[a-z-]+", \$', m.group(1))), [
                (f, rx) for fs, rx in (
                    (("README-CLI.md", "docs/FAQ.md", "integrations/claude-code/README.md", "integrations/alfred/README.md",
                      "integrations/mcp/README.md", "site/blog/*/index.html"), en),
                    (("README-CLI.de.md", "docs/FAQ.de.md", "integrations/claude-code/README.de.md", "integrations/alfred/README.de.md",
                      "integrations/mcp/README.de.md", "site/de/blog/*/index.html"), de)) for f in fs]))
    return out


count_warnings = []
for what, have, places in count_claims():
    for pattern, rx in places:
        files = sorted(glob.glob(os.path.join(root, pattern)))
        found = False
        for path in files:
            rel = os.path.relpath(path, root)
            for line_no, line in enumerate(read(rel).split("\n"), 1):
                for m in re.finditer(rx, line):
                    said = number(m.group(1))
                    if said is None:
                        continue
                    found = True
                    if said != have:
                        problems.append(f'{rel}:{line_no}: says "{m.group(0)}", the code has {have} ({what})')
        if files and not found and "*" not in pattern:
            count_warnings.append(f"warning: {pattern}: the sentence with the number of {what} was not found (scripts/check-docs.py, count_claims)")

# 4b. numbers in the iPhone docs come from the code: the QR code is refused after PhoneLink.qrMaxAge seconds
pl = os.path.join(root, "shared", "PhoneLink.swift")
if os.path.exists(pl):
    m = re.search(r"static let qrMaxAge: TimeInterval = (\d+)", read("shared/PhoneLink.swift"))
    if m:
        for doc, word in (("docs/IPHONE.md", "seconds"), ("docs/IPHONE.de.md", "Sekunden")):
            if os.path.exists(os.path.join(root, doc)) and f"{m.group(1)} {word}" not in read(doc):
                problems.append(f"{doc}: does not say {m.group(1)} {word}; shared/PhoneLink.swift refuses a QR code older than qrMaxAge = {m.group(1)}")

# 5. man/deploys.1 is what scripts/build-man.py writes from `deploys --help` and docs/CLI.md now
builder = os.path.join(root, "scripts", "build-man.py")
if os.path.exists(builder) and os.path.exists(os.path.join(root, "man", "deploys.1")):
    import subprocess
    r = subprocess.run([sys.executable, "-I", builder, "--check"], capture_output=True, text=True)
    if r.returncode != 0:
        problems.append("man/deploys.1 is out of date: run python3 scripts/build-man.py")

# 5b. scripts/README.md is what scripts/build-scripts-readme.py writes from the header comments
readme_builder = os.path.join(root, "scripts", "build-scripts-readme.py")
if os.path.exists(readme_builder):
    import subprocess
    r = subprocess.run([sys.executable, "-I", readme_builder, "--check"], capture_output=True, text=True)
    if r.returncode != 0:
        problems.append("scripts/README.md is out of date: run python3 scripts/build-scripts-readme.py")

# 5c. the facts to quote (site/facts.json, site/facts/, site/de/fakten/) come from the code
facts_builder = os.path.join(root, "scripts", "build-facts.py")
if os.path.exists(facts_builder) and os.path.exists(os.path.join(root, "site", "facts.json")):
    r = subprocess.run([sys.executable, "-I", facts_builder, "--check", root], capture_output=True, text=True)
    if r.returncode != 0:
        problems.append("site/facts.json or a facts page is out of date: run python3 scripts/build-facts.py")

# 6. a provider in providers/ must not be missing from the places that list hosts by hand
PROVIDER_NAMES = {  # id -> the name the text must contain; a new provider has to be added here
    "vercel": "Vercel", "render": "Render", "netlify": "Netlify", "cloudflare": "Cloudflare",
    "amplify": "Amplify", "digitalocean": "DigitalOcean", "coolify": "Coolify", "fly": "Fly.io",
    "railway": "Railway", "heroku": "Heroku", "firebase": "Firebase", "ghpages": "GitHub Pages",
    "koyeb": "Koyeb", "northflank": "Northflank", "scalingo": "Scalingo", "clevercloud": "Clever Cloud",
    "platformsh": "Platform.sh", "azureswa": "Azure Static Web Apps", "cloudrun": "Cloud Run", "deno": "Deno", "hook": "deploy hook",
    "argocd": "Argo CD",
    "workers": "Cloudflare Workers",
}
HOST_LISTS = ["site/index.html", "site/llms.txt", "SECURITY.md", "README.md", "README-CLI.md",
              ".claude-plugin/marketplace.json", "integrations/claude-code/skills/deploys-status/SKILL.md",
              "integrations/claude-code/skills/deploys-waiting/SKILL.md"]
KEYCHAIN_OF = {"workers": "cloudflare"}  # a provider that shares another one's key
KEYCHAIN_LISTS = ["docs/UNINSTALL.md", "docs/UNINSTALL.de.md"]
for path in sorted(glob.glob(os.path.join(root, "providers", "*.sh"))):
    pid = os.path.basename(path)[:-3]
    name = PROVIDER_NAMES.get(pid)
    if name is None:
        problems.append(f"scripts/check-docs.py: providers/{pid}.sh is new; add it to PROVIDER_NAMES and name it in the host lists")
        continue
    for rel in HOST_LISTS:
        if os.path.exists(os.path.join(root, rel)) and name.lower() not in read(rel).lower():
            problems.append(f"{rel}: does not name {name} (providers/{pid}.sh)")
    if pid in ("vercel", "hook"):
        continue
    for rel in KEYCHAIN_LISTS:
        if os.path.exists(os.path.join(root, rel)) and "deploy-center-" + KEYCHAIN_OF.get(pid, pid) not in read(rel) and pid not in ("render",):
            problems.append(f"{rel}: no keychain item deploy-center-{pid}")

# 7. every setting an integration reads is named in its README (or a docs page): DEPLOYS_*, STATUSPAGE_*, ...
INTEGRATION_INTERNAL = {  # set by the integration itself, or only for its tests
    "BADGE_NOW", "DEPLOYS_ASK_SHA", "DEPLOYS_REPORT_NOW", "DEPLOYS_DIGEST_MAX_BODY", "DEPLOYS_MCP_TEST", "DEPLOYS_MCP_SUBSCRIBE_MS", "DEPLOYS_WAIT_S", "DIGEST_BOT", "DIGEST_TZ", "DEPLOYS_FZF_TTY", "DEPLOYS_ROFI_QUIET", "DEPLOYS_FEATURE_PREFIX",
    "DEPLOYS_INSTALL_SH",
}
SKIP_DIRS = {"node_modules", "out", ".test-out", "test", "tests", "dist"}
docs_text = "\n".join(read(os.path.relpath(f, root)) for f in glob.glob(os.path.join(root, "docs", "*.md")))
for readme in sorted(glob.glob(os.path.join(root, "integrations", "*", "README.md"))):
    d = os.path.dirname(readme)
    own = read(os.path.relpath(readme, root))
    names = {}
    for dirpath, dirnames, files in os.walk(d):
        dirnames[:] = [x for x in dirnames if x not in SKIP_DIRS]
        for f in files:
            if not (f.endswith((".sh", ".mjs", ".ts", ".js", ".yml", ".yaml")) or f.startswith("Dockerfile")):
                continue
            rel = os.path.relpath(os.path.join(dirpath, f), root)
            for n in re.findall(r"\b((?:DEPLOYS|STATUSPAGE|BADGE|DIGEST)_[A-Z0-9_]*[A-Z0-9])\b", read(rel)):
                names.setdefault(n, rel)
    for n, rel in sorted(names.items()):
        if n not in INTEGRATION_INTERNAL and n not in own and n not in docs_text:
            problems.append(f"{os.path.relpath(readme, root)}: does not name {n} (read in {rel}); document it, or add it to INTEGRATION_INTERNAL")

# 7b. every tool of the MCP server has a row in its README, in English and German (`deploys_x(...)` or `deploys_x`)
mcp = os.path.join(root, "integrations", "mcp", "server.mjs")
if os.path.exists(mcp):
    tools = sorted(set(re.findall(r'^\s+name: "(deploys_[a-z_]+)",', read(os.path.relpath(mcp, root)), flags=re.M)))
    for readme in ("integrations/mcp/README.md", "integrations/mcp/README.de.md"):
        if os.path.exists(os.path.join(root, readme)):
            text = read(readme)
            for t in tools:
                if not re.search(r"`" + t + r"[(`]", text):
                    problems.append(f"{readme}: the MCP tool {t} (server.mjs) has no row")

# 8. release notes stay readable: they go into the update dialog and the GitHub release as they are
LONG_ENTRY = 500
warnings = count_warnings
# One head for every add-on README: a "# " title, and where a German twin exists, each one links the
# other within its first lines, so a reader finds the other language without scrolling.
for readme in sorted(glob.glob(os.path.join(root, "integrations", "*", "README.md"))):
    twin = readme[:-len("README.md")] + "README.de.md"
    rel = os.path.relpath(readme, root)
    head = read(rel).split("\n")
    if not head or not head[0].startswith("# "):
        problems.append(f"{rel}: the first line is not a '# ' title")
    if os.path.exists(twin):
        if not any("README.de.md" in ln for ln in head[:8]):
            problems.append(f"{rel}: link the German twin in the first lines: [Deutsch](README.de.md)")
        if not any("(README.md)" in ln for ln in read(os.path.relpath(twin, root)).split("\n")[:8]):
            problems.append(f"{os.path.relpath(twin, root)}: link the English page in the first lines: [English](README.md)")
for name in sorted(os.listdir(os.path.join(root, "changes")) if os.path.isdir(os.path.join(root, "changes")) else []):
    if name.endswith(".md") and name != "README.md":
        for n, line in enumerate(read("changes/" + name).splitlines(), 1):
            if len(line) > 500:
                warnings.append(f"warning: changes/{name}:{n}: {len(line)} characters (keep an entry under 500)")

if os.path.exists(os.path.join(root, "CHANGELOG.md")):
    unreleased = False
    for n, line in enumerate(read("CHANGELOG.md").splitlines(), 1):
        if line.startswith("## "):
            unreleased = line.strip() == "## Unreleased"
        elif unreleased and len(line) > LONG_ENTRY:
            warnings.append(f"warning: CHANGELOG.md:{n}: {len(line)} characters under ## Unreleased "
                            f"(keep an entry under {LONG_ENTRY}; details belong in the docs)")

# 8b. a German docs page that is much shorter than its English one has fallen behind (warning only; German runs
# about 10 per cent longer than English, so under 60 per cent of the English size means whole sections are missing)
SHORT_GERMAN = 0.6
for path in sorted(glob.glob(os.path.join(root, "docs", "*.de.md"))):
    en = path[:-len(".de.md")] + ".md"
    if os.path.exists(en) and os.path.getsize(en) > 2000 and os.path.getsize(path) < SHORT_GERMAN * os.path.getsize(en):
        warnings.append(f"warning: {os.path.relpath(path, root)} is {os.path.getsize(path) * 100 // os.path.getsize(en)} per cent "
                        f"of {os.path.relpath(en, root)}: sections are probably missing in German")

# 8c. a language pair with a different number of headings has a section on one side only (warning only)
for path in sorted(glob.glob(os.path.join(root, "**", "*.de.md"), recursive=True)):
    en = path[:-len(".de.md")] + ".md"
    if os.path.exists(en):
        n_de, n_en = (len(re.findall(r"^#{1,6} ", re.sub(r"(?ms)^ *(`{3,}|~{3,}).*?^ *\1", "", read(p)), re.M))
                      for p in (path, en))
        if n_de != n_en:
            warnings.append(f"warning: {os.path.relpath(path, root)} has {n_de} headings, "
                            f"{os.path.relpath(en, root)} has {n_en}")

# 9. every ```bash block parses, and no table row stands without a header (a blank line splits a table in two)
for path in sorted(p for pat in ("*.md", "docs/**/*.md", "integrations/*/README*.md", "examples/*.md")
                   for p in glob.glob(os.path.join(root, pat), recursive=True)):
    rel = os.path.relpath(path, root)
    if rel == "CHANGELOG.md":
        continue
    lines = read(rel).splitlines()
    fence, block, start, table = None, [], 0, False
    for n, line in enumerate(lines, 1):
        m = re.match(r"^\s*(```+|~~~+)\s*([\w+-]*)", line)
        if fence:
            if m and m.group(1).startswith(fence[0]) and not m.group(2):
                if fence[1] in ("bash", "sh") and shutil.which("bash"):
                    code = re.sub(r"<[^<>\n|]+>", "X", "\n".join(block))  # <project> is a placeholder, not a redirect
                    run = subprocess.run(["bash", "-n"], input=code, text=True, capture_output=True)
                    if run.returncode:
                        problems.append(f"{rel}:{start}: the shell example does not parse: {run.stderr.strip().splitlines()[0]}")
                fence = None
            else:
                block.append(line)
            continue
        if m:
            fence, block, start, table = (m.group(1)[:3], m.group(2)), [], n, False
        elif line.lstrip().startswith("|"):
            if not table and not (n < len(lines) and re.match(r"^\s*\|?\s*:?-+", lines[n])):
                warnings.append(f"warning: {rel}:{n}: table row without a header (a blank line above splits the table)")
            table = True
        else:
            table = False
    if fence:
        problems.append(f"{rel}:{start}: a code block that is never closed (the rest of the file is hidden from these checks)")

# The QR code's age limit (shared/PhoneLink.swift qrMaxAge): a hint only, not a gate.
_m = re.search(r"qrMaxAge:\s*TimeInterval\s*=\s*(\d+)", read("shared/PhoneLink.swift")) if os.path.isfile(os.path.join(root, "shared/PhoneLink.swift")) else None
if _m:
    _n = _m.group(1)
    for _rel, _pat in (("docs/IPHONE.md", r"(\d+|\w+) (?:seconds|minutes)"), ("docs/IPHONE.de.md", r"(\d+|\w+) (?:Sekunden|Minuten)"),
                       ("docs/WIDGETS-IOS.md", r"(\d+|\w+) (?:seconds|minutes)"), ("docs/WIDGETS-IOS.de.md", r"(\d+|\w+) (?:Sekunden|Minuten)"),
                       ("SECURITY.md", r"(\d+|\w+) (?:seconds|minutes)")):
        if not os.path.isfile(os.path.join(root, _rel)):
            continue
        if not re.search(r"(?:refus|abgelehnt|lehnt)[^\n]*?\b" + _n + r"\b|\b" + _n + r"\b[^\n]*?(?:refus|abgelehnt)", read(_rel)) and f"{_n} seconds" not in read(_rel) and f"{_n} Sekunden" not in read(_rel):
            warnings.append(f"warning: {_rel}: does not say the QR code is refused after {_n} seconds (shared/PhoneLink.swift qrMaxAge)")

# "Does my data go anywhere?" is answered in six places: each names the update feed, the status pages and every way Claude gets code.
for _rel, _start in (("README.md", "send data anywhere?"), ("README.de.md", "Daten irgendwohin?"), ("docs/FAQ.md", "## Does the app send data"),
                     ("docs/FAQ.de.md", "## Sendet die App Daten"), ("site/index.html", 'id="faq-data"'), ("site/de/index.html", 'id="faq-data"')):
    if not os.path.isfile(os.path.join(root, _rel)):
        continue
    _text = read(_rel)
    _at = _text.find(_start)
    if _at < 0:  # a test fixture's README has no such question
        continue
    _part = " ".join(_text[_at:_at + 1400].split())
    for _words in (("appcast.xml",), ("status pages", "Statusseiten"), ("Autofix",), ("bug scan", "Bug-Scan"), ("pull request upkeep", "PR-Pflege"), ("api.osv.dev",)):
        if not any(w in _part for w in _words):
            problems.append(f"{_rel}: the answer to where data goes does not name {_words[0]}")

for line in warnings:
    print(line)
for line in problems:
    print(line)
print(f"check-docs: {len(problems)} problems")
sys.exit(1 if problems else 0)
