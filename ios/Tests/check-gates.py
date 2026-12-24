#!/usr/bin/env python3
"""Network and data-flow rules of the iPhone app (ios/, widgets/, shared/), next to check-security.py. No Mac, no network.

A line-by-line reading, not a parser: full-line `//` comments are left out. Each rule names the place that breaks it.

 1 routes   Every API call in the code (`http.get("/…")`, `http.request("POST", "/…")`, `http.send(…)`) is a row of the
            table in docs/IPHONE-DATA.md, and every row there is still in the code. A write (POST, PATCH, PUT, DELETE)
            row names what asks first (Face ID). IDEEN-74-ios-enterprise I662, I663.
 2 agent    The User-Agent is "DeployCenter-iOS/<version>" and nothing else: no device model, no system version. I679, I680.
 3 session  Every URLSessionConfiguration is `.ephemeral` (no cookie store, no URL cache on disk), never `.default` or
            `.background(…)` (a background session hands the data to a system daemon); no `URLSession.shared`. I681–I684.
 4 push     No `registerForRemoteNotifications`; a Live Activity is requested with `pushType: nil`. I694–I696.
 5 ip       No IP literal in a URL (IPv6-only networks, App Review). I689.
 6 userinfo NSUserActivity, notification and quick-action `userInfo` carry the project key only. I716, I717.
 7 spotlight The Spotlight entry holds a name, the platform and the domain: title, contentDescription and keywords,
            nothing else (no commit text). J775, J776.
 8 backup   A file the app writes with `.write(to:` is left out of backups (`isExcludedFromBackup`) within a few lines,
            or is on the list of files that should be in a backup. I728, I729.
 9 status   The status pages of the hosts are opened, never fetched: no `URLSession` call in the files that name them. I699.
10 email    No e-mail address is read from a host's answer (`.str("….email")`, `["email"]`): logins and names are
            enough (IDEEN-74 1489–1493). Allowed only in EMAIL_OK.

    python3 -I ios/Tests/check-gates.py [repo root]
"""
import pathlib
import re
import sys

FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
WRITES = {"POST", "PATCH", "PUT", "DELETE"}
# Files the app writes that a backup may hold (none today: caches, logs and snapshots are all left out).
BACKUP_OK = set()
# Files that may read an "email" field of an answer (none today).
EMAIL_OK = set()
CALL = re.compile(r'\bhttp\.(get|request|send)\(\s*(?:"(GET|POST|PATCH|PUT|DELETE)",\s*)?(?:t\()?"(/)')


def code_lines(path):
    out = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        out.append((number, re.sub(r"\s//\s.*$", "", line)))
    return out


def literal_from(line, start):
    """The Swift string literal that starts at `start` (just after its opening quote), with every interpolation `\\(…)`
    turned into `{}` (balanced parentheses, so `\\(a.b(c))` is one piece)."""
    out, i = [], start
    while i < len(line):
        c = line[i]
        if c == '"':
            break
        if c == "\\" and i + 1 < len(line) and line[i + 1] == "(":
            depth, i = 1, i + 2
            while i < len(line) and depth:
                depth += {"(": 1, ")": -1}.get(line[i], 0)
                i += 1
            out.append("{}")
            continue
        out.append(c)
        i += 1
    return "".join(out)


def route(path):
    """A path without its query and with every placeholder written the same way: /v6/deployments, /services/{}/deploys."""
    path = path.split("?")[0]
    return re.sub(r"\{[^}]*\}", "{}", path)


def code_routes(root):
    found = {}
    for path in sorted((root / "ios/App").glob("*.swift")):
        for number, line in code_lines(path):
            for m in CALL.finditer(line):
                method = m.group(2) or "GET"
                found.setdefault((method, route(literal_from(line, m.start(3)))), f"{path.relative_to(root)}:{number}")
    return found


def doc_routes(text):
    """Rows of the API table: | `METHOD` | host | `/path` | … | what asks first |."""
    rows = {}
    for line in text.splitlines():
        m = re.match(r"^\|\s*`(GET|POST|PATCH|PUT|DELETE)`\s*\|[^|]*\|\s*`(/[^`]*)`\s*\|(.*)\|\s*$", line)
        if m:
            rows[(m.group(1), route(m.group(2)))] = m.group(3)
    return rows


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    bad = []
    doc = root / "docs/IPHONE-DATA.md"
    have, listed = code_routes(root), doc_routes(doc.read_text(encoding="utf-8")) if doc.exists() else {}
    if not doc.exists():
        bad.append("docs/IPHONE-DATA.md is missing (the table of the app's API calls)")
    for key, where in sorted(have.items()):
        if key not in listed:
            bad.append(f"{where}: {key[0]} {key[1]} is not in the table of docs/IPHONE-DATA.md")
    for key, rest in sorted(listed.items()):
        if key not in have:
            bad.append(f"docs/IPHONE-DATA.md: {key[0]} {key[1]} is in the table but no longer in the code")
        elif key[0] in WRITES and "Face ID" not in rest:
            bad.append(f"docs/IPHONE-DATA.md: the write {key[0]} {key[1]} does not say what asks first (Face ID)")

    for folder in FOLDERS:
        for path in sorted((root / folder).rglob("*.swift")):
            rel = str(path.relative_to(root))
            lines = code_lines(path)
            text = "\n".join(line for _, line in lines)
            for i, (number, line) in enumerate(lines):
                where = f"{rel}:{number}"
                for agent in re.findall(r'"User-Agent":\s*"([^"]*)"', line):
                    if agent != r"DeployCenter-iOS/\(v)":
                        bad.append(f"{where}: User-Agent {agent!r} is not DeployCenter-iOS/<version>")
                if re.search(r"URLSessionConfiguration\.(default|background)\b", line):
                    bad.append(f"{where}: a URLSessionConfiguration that is not .ephemeral")
                if "URLSession.shared" in line:
                    bad.append(f"{where}: URLSession.shared keeps cookies and a disk cache; use HTTP's ephemeral session")
                if "registerForRemoteNotifications" in line:
                    bad.append(f"{where}: remote notifications need a server of ours; the app only schedules local ones")
                if "Activity.request(" in line and "pushType: nil" not in line:
                    bad.append(f"{where}: a Live Activity with a push token")
                if re.search(r'"https?://(\d{1,3}\.){3}\d{1,3}|"https?://\[[0-9A-Fa-f:]+\]', line):
                    bad.append(f"{where}: an IP literal in a URL")
                for keys in re.findall(r"userInfo\s*[:=]\s*\[([^\]]*)\]", line):
                    names = set(re.findall(r'"([^"]+)"\s*:', keys))
                    if names - {"project"}:
                        bad.append(f"{where}: userInfo carries {sorted(names - {'project'})}, only the project key may go")
                m = re.match(r"\s*a\.(\w+)\s*=", line)
                if m and "CSSearchableItemAttributeSet" in text and m.group(1) not in {"title", "contentDescription", "keywords", "userInfo", "isEligibleForHandoff", "isEligibleForSearch"}:
                    bad.append(f"{where}: Spotlight or activity attribute {m.group(1)} is not on the short list")
                if ".write(to:" in line and rel.startswith("ios/App/"):
                    near = " ".join(l for _, l in lines[i:i + 6])
                    if "isExcludedFromBackup" not in near and rel not in BACKUP_OK:
                        bad.append(f"{where}: a file written without isExcludedFromBackup")
            if ("vercel-status.com" in text or "status.render.com" in text) and re.search(r"URLSession|\.data\(from:|HTTP\(base:", text):
                bad.append(f"{rel}: names a status page and makes a request; status pages are only opened")
    # A text a person sees names a project by shownName, so "Hide names" holds there too (IDEEN-74 J).
    for f in sorted((root / "ios/App").glob("*.swift")):
        for i, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r"\bL\(\".*\\\(p\.name\)", line) or re.match(r"\s*\"[^\"]*\\\(p\.name\)[^\"]*\"\)", line):
                bad.append(f"ios/App/{f.name}:{i}: a text shows p.name; use p.shownName")
    # The widgets read only the snapshot, and never one over its size limit (IDEEN-74 I713); the API answers have theirs (I704).
    snap = (root / "shared/DeploySnapshot.swift").read_text(encoding="utf-8")
    if not re.search(r"static let maxBytes\s*=", snap) or "size > maxBytes" not in snap:
        bad.append("shared/DeploySnapshot.swift: the widget's read has no size limit (maxBytes)")
    clients = (root / "ios/App/Clients.swift").read_text(encoding="utf-8")
    for need, why in (("NetGuard.tooLarge(", "no size limit on an answer"), ("RedirectGuard", "redirects are not checked"),
                      ("NetGuard.mayRetry(method:", "retries are not limited to reads")):
        if need not in clients:
            bad.append(f"ios/App/Clients.swift: {why} ({need})")
    link = (root / "shared/PhoneLink.swift").read_text(encoding="utf-8")
    if "static let maxItemBytes" not in link or link.count("d.count <= maxItemBytes") < 3:
        bad.append("shared/PhoneLink.swift: a link item is decoded without the size limit (maxItemBytes, I719)")
    # No call before a key (I697, I698): each provider's load starts by giving up without its key.
    store = (root / "ios/App/PhoneStore.swift").read_text(encoding="utf-8")
    for fn, var in (("loadVercel", "v"), ("loadRender", "r")):
        if not re.search(r"func %s\(_ %s: String\?\) async -> ProviderLoad\? \{\s*guard let %s else \{ return nil \}" % (fn, var, var), store):
            bad.append(f"ios/App/PhoneStore.swift: {fn} does not start with guard let {var} else {{ return nil }} (no call without a key)")
    # A key never goes into a URL (I710): no query parameter built from a token.
    for f in sorted((root / "ios/App").glob("*.swift")):
        for i, line in enumerate(f.read_text(encoding="utf-8").splitlines(), 1):
            if re.search(r'[?&](?:token|access_token|api_key|apikey|key)=\\\(', line):
                bad.append(f"ios/App/{f.name}:{i}: a key in a URL query")
    for folder in FOLDERS:
        for f in sorted((root / folder).glob("*.swift")):
            rel = f"{folder}/{f.name}"
            if rel in EMAIL_OK:
                continue
            for i, line in code_lines(f):
                if re.search(r'\.str\("[^"]*\bemail"\)|\["email"\]|"email"\s*:', line, re.I):
                    bad.append(f"{rel}:{i}: reads an e-mail address from an answer (only logins and names, 1493)")
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        writes = sum(1 for k in have if k[0] in WRITES)
        print(f"ok   data flow: {len(have)} API calls documented ({writes} writes behind Face ID), ephemeral sessions, no push, no IP literals")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
