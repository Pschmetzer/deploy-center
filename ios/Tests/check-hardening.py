#!/usr/bin/env python3
"""Hardening rules of the iPhone app (ios/, widgets/, shared/), next to check-security.py and check-gates.py
(IDEEN-74-ios-enterprise F). No Mac, no network. A line reading, not a parser: full-line `//` comments are left out.

 1 pasteboard  Only ios/App/Clip.swift writes to UIPasteboard (local only, with an expiry); a `setItems(` elsewhere sets
               `.localOnly: true` and `.expirationDate`. Clearing (`items = []`) and reading are fine. F440–F442.
 2 logging     Every interpolation in a `Logger` line says its privacy (`privacy: .private`, `.public` or `.sensitive`);
               no `os_log(`. F468, F469.
 3 sync        `kSecAttrSynchronizable` only in shared/PhoneLink.swift (the Mac link syncs on purpose). F474.
 4 header      The clients send a key only in the Authorization header: no `token=`, `access_token=`, `api_key=` or `key=`
               in a URL of ios/App/Client*.swift. F472, F473.
 5 reasons     Every `authenticate(` call gives its reason as an `L("…", "…")` text (or a known one). F454, F455.
 6 fields      A key field is a `SecureField`; a `TextField` in the key settings turns autocorrection off. F444, F445.
 7 files       Every `.write(to:` names a file protection (`completeFileProtection…`, `FileProtect.option()`); the macOS
               branch of a test build (`#else`) is left out. F458, F459.
 8 links       SafeLink.hosts in ios/App/SafeLink.swift are check-hosts.py's PAGES. F494.
 9 retry       "Try again" of the alert "Could not save every key" repeats a failed rewriteKeys(): save() alone has
               nothing typed to write and only closes the page, with the keys under their old protection.

    python3 -I ios/Tests/check-hardening.py [repo root]
"""
import pathlib
import re
import sys

FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
# authenticate( calls whose reason is built elsewhere from L() texts: (file, text in the call).
KNOWN_REASONS = {("ios/App/PhoneStore.swift", "a.title"), ("ios/App/SettingsView.swift", "authenticate(reason)")}


def code_lines(path):
    out = []
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("//"):
            continue
        out.append((number, re.sub(r"\s//\s.*$", "", line)))
    return out


def check(root):
    problems = []
    files = [p for f in FOLDERS for p in sorted((root / f).glob("*.swift"))]
    for p in files:
        rel = str(p.relative_to(root))
        lines = code_lines(p)
        for i, (n, line) in enumerate(lines):
            nxt = " ".join(l for _, l in lines[i:i + 4])
            # 1 pasteboard
            if rel != "ios/App/Clip.swift" and "UIPasteboard" in line:
                if re.search(r"UIPasteboard\.general\.(string|url|image|strings|urls|images|items|itemProviders)\s*=(?!=)", line) \
                        and not re.search(r"\.items\s*=\s*\[\]", line):
                    problems.append(f"{rel}:{n}: pasteboard: write through Clip.copy (local only, expires)")
                if re.search(r"UIPasteboard\.general\.(setValue|setData|addItems|setObjects)\(", line):
                    problems.append(f"{rel}:{n}: pasteboard: write through Clip.copy (local only, expires)")
                if "UIPasteboard.general.setItems(" in line and not (".localOnly: true" in nxt and ".expirationDate" in nxt):
                    problems.append(f"{rel}:{n}: pasteboard: setItems without .localOnly: true and .expirationDate")
            # 9 retry
            if "isPresented: $saveFailed" in line and "rewriteKeys()" not in nxt:
                problems.append(f"{rel}:{n}: retry: \"Try again\" does not repeat rewriteKeys()")
            # 2 logging
            if "os_log(" in line:
                problems.append(f"{rel}:{n}: logging: use Logger with privacy, not os_log")
            if re.search(r"\bLogger\(", line) or re.search(r"\blog(ger)?\.(notice|info|debug|error|fault|warning|trace|critical)\(\"", line):
                for m in re.finditer(r"\\\((.*?)\)(?=[^)]*\")", line):
                    if "privacy:" not in m.group(1):
                        problems.append(f"{rel}:{n}: logging: \\({m.group(1)}) says no privacy (privacy: .private)")
            # 3 sync
            if "kSecAttrSynchronizable" in line and rel != "shared/PhoneLink.swift":
                problems.append(f"{rel}:{n}: sync: kSecAttrSynchronizable only in shared/PhoneLink.swift; keys stay on this device")
            # 4 header
            if re.match(r"ios/App/Client.*\.swift$", rel) and re.search(r"[?&](token|access_token|api_key|apikey|key)=", line, re.I) \
                    and "login/oauth/access_token" not in line:
                problems.append(f"{rel}:{n}: header: a key in a URL; send it in the Authorization header")
            # 5 reasons
            m = re.search(r"\bauthenticate\((.*)", line)
            if m and not re.search(r"func authenticate\(", line):
                arg = m.group(1)
                known = any(rel == f and t in line for f, t in KNOWN_REASONS)
                if not arg.startswith("L(") and "? L(" not in arg and not known:
                    problems.append(f"{rel}:{n}: reasons: authenticate( without an L(\"…\", \"…\") reason")
            # 6 fields
            if rel.startswith("ios/App/SettingsKeys") and "TextField(" in line and "autocorrectionDisabled" not in nxt:
                problems.append(f"{rel}:{n}: fields: a TextField in the key settings without autocorrectionDisabled()")
            # 7 files
            if ".write(to:" in line:
                prev = next((l.strip() for _, l in reversed(lines[:i]) if l.strip()), "")
                if prev != "#else" and not re.search(r"completeFileProtection|FileProtect\.option|noFileProtection", nxt):
                    problems.append(f"{rel}:{n}: files: write(to:) without a file protection option")
    # 8 links
    hosts_py = (root / "ios/Tests/check-hosts.py").read_text(encoding="utf-8")
    pages = set(re.findall(r'"([a-z0-9.-]+)"', re.search(r"^PAGES = \{(.*)\}", hosts_py, re.M).group(1)))
    safe = (root / "ios/App/SafeLink.swift").read_text(encoding="utf-8")
    hosts = set(re.findall(r'"([a-z0-9.-]+)"', re.search(r"static let hosts: Set<String> = \[(.*?)\]", safe, re.S).group(1)))
    if hosts != pages:
        problems.append(f"ios/App/SafeLink.swift: hosts {sorted(hosts)} are not check-hosts.py PAGES {sorted(pages)}")
    return problems


def selftest():
    """Each rule catches a broken line (a rule that never fires is no rule)."""
    import tempfile
    bad = {
        "ios/App/A.swift": 'UIPasteboard.general.string = x\nUIPasteboard.general.setItems([[a: b]], options: [:])\n'
                           'Logger(subsystem: "a", category: "b").notice("x \\(name)")\nos_log("x")\n'
                           'q[kSecAttrSynchronizable] = true\nawait authenticate("Deploy")\n'
                           'try? d.write(to: u, options: [.atomic])\n',
        "ios/App/ClientX.swift": 'let u = "https://api.vercel.com/v6?token=\\(t)"\n',
        "ios/App/SettingsKeysX.swift": 'TextField(p, text: f)\n',
        "ios/App/SettingsViewX.swift": '.alert(t, isPresented: $saveFailed) {\nButton(r) { if save() { dismiss() } }\n}\n',
    }
    with tempfile.TemporaryDirectory() as d:
        r = pathlib.Path(d)
        for f in FOLDERS:
            (r / f).mkdir(parents=True)
        (r / "ios/Tests").mkdir(parents=True)
        (r / "ios/Tests/check-hosts.py").write_text('PAGES = {"a.example"}\n')
        (r / "ios/App/SafeLink.swift").write_text('static let hosts: Set<String> = ["b.example"]\n')
        for f, t in bad.items():
            (r / f).write_text(t)
        found = check(r)
    want = ["pasteboard: write", "pasteboard: setItems", "logging: \\(name)", "logging: use Logger", "sync:", "reasons:", "files:", "header:", "fields:", "hosts", "retry:"]
    missing = [w for w in want if not any(w in p for p in found)]
    return missing


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    missing = selftest()
    for w in missing:
        print(f"FAIL check-hardening: the rule '{w}' does not catch a broken line")
    problems = check(root)
    for p in problems:
        print("FAIL", p)
    print(f"hardening: 9 rules, {len(problems)} problems")
    return 1 if problems or missing else 0


sys.exit(main())
