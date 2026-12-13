#!/usr/bin/env python3
"""Checks every L("English", "Deutsch") pair in the Swift sources:
- neither text is empty
- both interpolate the same values: \\(n) in one needs \\(n) in the other (string literals inside
  an interpolation, such as n == 1 ? "commit" : "commits", may differ: they are translated too; an interpolation
  that only picks a word, such as \\(n == 1 ? "ist" : "sind"), may stand in one language only)
- a text of more than three words is not the same in both languages (a German text left out)

    python3 -I scripts/check-strings.py [--skipped] [file.swift …]    default: app/ shared/ widgets/ ios/App/
An interpolation may nest parentheses and literals to any depth. A call whose text is computed (L(plural(…) + " …", …),
L(en, de)) cannot be compared: they are counted, and --skipped lists them.
Without file arguments it also checks the German docs pages: a docs/X.de.md under half the size of docs/X.md is a
short version and has to link X.md in its first ten lines, so a reader knows there is more.
Exits 1 and lists each problem. Standard library only.
"""
import glob
import os
import re
import sys

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
IDENT = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_")


class Unparsed(Exception):
    pass


def skip_string(src, i, calls=None):
    """src[i] starts a string literal ("…", \"\"\"…\"\"\" or #"…"#). Returns (the index after it, its raw text). An
    interpolation \\(…) is read as code, to any depth, so its parentheses and literals do not end the string."""
    n, hashes = len(src), 0
    while i < n and src[i] == "#":
        hashes, i = hashes + 1, i + 1
    if i >= n or src[i] != '"':
        raise Unparsed("no string")
    triple = src.startswith('"""', i)
    j = i + (3 if triple else 1)
    close = ('"""' if triple else '"') + "#" * hashes
    escape = "\\" + "#" * hashes
    begin = j
    while j < n:
        if src.startswith(escape, j):
            k = j + len(escape)
            if k < n and src[k] == "(":
                j = scan_code(src, k + 1, calls, inner=True)
            else:
                j = k + 1
            continue
        if src.startswith(close, j):
            return j + len(close), src[begin:j]
        if src[j] == "\n" and not triple:
            raise Unparsed("a string runs past its line")
        j += 1
    raise Unparsed("an open string")


def scan_code(src, i, calls=None, inner=False):
    """Reads Swift code from i: skips comments and string literals, notes where each L( call starts. With inner, it is
    the code of an interpolation and stops after its closing parenthesis (the returned index)."""
    n, depth = len(src), 0
    while i < n:
        c = src[i]
        if src.startswith("//", i):
            e = src.find("\n", i)
            i = n if e < 0 else e
            continue
        if src.startswith("/*", i):
            e = src.find("*/", i + 2)
            i = n if e < 0 else e + 2
            continue
        if c == '"' or (c == "#" and re.match(r'#+"', src[i:i + 8])):
            i, _ = skip_string(src, i, calls)
            continue
        if c == "(":
            depth += 1
        elif c == ")":
            if inner and depth == 0:
                return i + 1
            depth -= 1
        elif c == "L" and src.startswith("L(", i) and (i == 0 or (src[i - 1] not in IDENT and src[i - 1] != ".")) \
                and calls is not None and not src[max(0, i - 5):i] == "func ":
            calls.append(i)
        i += 1
    if inner:
        raise Unparsed("an open interpolation")
    return i


def skip_space(src, i):
    while i < len(src) and src[i] in " \t\r\n":
        i += 1
    return i


def find_pairs(src):
    """Every L( call of a Swift file: (pairs, skipped). A pair is (offset, end, English, German) when both arguments are
    string literals; a call with a computed text (L(plural(…) + "…", …), L(en, de)) is skipped: (offset, why)."""
    calls, pairs, skipped = [], [], []
    scan_code(src, 0, calls)   # Unparsed: the file could not be read to its end
    for at in calls:
        try:
            i = skip_space(src, at + 2)
            i, en = skip_string(src, i)
            i = skip_space(src, i)
            if src[i:i + 1] != ",":
                raise Unparsed("the English text is computed")
            i, de = skip_string(src, skip_space(src, i + 1))
            i = skip_space(src, i)
            if src[i:i + 1] != ")":
                raise Unparsed("the German text is computed")
            pairs.append((at, i + 1, en, de))
        except Unparsed as e:
            why = str(e) if "computed" in str(e) else "a text is computed"
            skipped.append((at, why))
    return pairs, skipped


def interpolations(text):
    """The expressions of the interpolations \\(…) of a literal's raw text, at any depth of parentheses."""
    out, i, n = [], 0, len(text)
    while i < n:
        if text.startswith("\\(", i):
            e = scan_code(text, i + 2, None, inner=True)
            out.append(text[i + 2:e - 1])
            i = e
        elif text[i] == "\\":
            i += 2
        else:
            i += 1
    return out


def blank_strings(expr):
    """expr with each string literal in it (an interpolation's "commit" : "commits") as \"\"."""
    out, i, n = [], 0, len(expr)
    while i < n:
        if expr[i] == '"' or (expr[i] == "#" and re.match(r'#+"', expr[i:i + 8])):
            i, _ = skip_string(expr, i)
            out.append('""')
        else:
            out.append(expr[i])
            i += 1
    return "".join(out)


def values(text):
    """The interpolated expressions, with the string literals inside them blanked out. One that only picks a word
    (\\(n == 1 ? "ist" : "sind"), German verb agreement) shows no value: it may stand in one language only."""
    found = (blank_strings(e).replace(" ", "") for e in interpolations(text))
    return sorted(e for e in found if not re.fullmatch(r'[^"?:]+\?"":""', e))


def check(path, problems, skips):
    src = open(path, encoding="utf-8").read()
    rel = os.path.relpath(path, ROOT)
    try:
        pairs, skipped = find_pairs(src)
    except Unparsed as e:
        problems.append(f"{rel}: could not be read to its end ({e}), so its L(…) pairs are not checked")
        return 0
    for at, why in skipped:
        skips.append(f"{rel}:{src.count(chr(10), 0, at) + 1}: not compared, {why}")
    for at, _, en, de in pairs:
        line = src.count("\n", 0, at) + 1
        if not en.strip() or not de.strip():
            problems.append(f"{rel}:{line}: an empty text in L(…)")
        elif values(en) != values(de):
            problems.append(f"{rel}:{line}: English and German interpolate different values: {values(en)} vs {values(de)}")
        elif en == de and len(en.split()) > 3:
            problems.append(f"{rel}:{line}: the German text is the English one: {en[:60]}")
    return len(pairs)


def check_intents(problems):
    """Every title of a Shortcuts action (app/AppIntents.swift, app/MacIntents.swift, app/FocusFilter.swift) has a German line in the app's
    Localizable.strings."""
    paths = [os.path.join(ROOT, "app", f) for f in ("AppIntents.swift", "MacIntents.swift", "FocusFilter.swift", "LogIntent.swift")]
    table = os.path.join(ROOT, "app", "Localizable", "de.lproj", "Localizable.strings")
    src = "".join(open(p, encoding="utf-8").read() for p in paths if os.path.exists(p))
    if not src:
        return
    keys = set(re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"(?:[^"\\]|\\.)+"\s*;', open(table, encoding="utf-8").read(), re.M)) if os.path.exists(table) else set()
    wanted = re.findall(r'(?:LocalizedStringResource = |IntentDescription\(|@Parameter\(title: |shortTitle: |TypeDisplayRepresentation = )"([^"\\]+)"', src)
    wanted += [re.sub(r'\\\(\\\.\$(\w+)\)', r'${\1}', m) for m in re.findall(r'Summary\("((?:[^"\\]|\\.)*)"\)', src)]
    # The cases of an AppEnum: .name: "Title" inside caseDisplayRepresentations.
    for block in re.findall(r'caseDisplayRepresentations[^=]*= \[(.*?)\]', src, re.S):
        wanted += re.findall(r'\.\w+: "([^"\\]+)"', block)
    for w in dict.fromkeys(wanted):
        if w not in keys:
            problems.append(f"app/Localizable/de.lproj/Localizable.strings: no German line for the Shortcuts text \"{w}\"")


def check_short_docs(problems):
    """A German page much shorter than its English one says so: it links the English page near the top."""
    for path in sorted(glob.glob(os.path.join(ROOT, "docs", "*.de.md"))):
        english = path[:-len(".de.md")] + ".md"
        if not os.path.exists(english) or os.path.getsize(path) * 2 >= os.path.getsize(english):
            continue
        with open(path, encoding="utf-8") as f:
            head = "".join(f.readlines()[:10])
        name = os.path.basename(english)
        if f"]({name})" not in head and f"](./{name})" not in head:
            problems.append(f"{os.path.relpath(path, ROOT)}: under half the size of {name}: link {name} in the first 10 lines")


def main(argv):
    show = "--skipped" in argv
    args = [a for a in argv if a != "--skipped"]
    files = args or sorted(sum((glob.glob(os.path.join(ROOT, d, "*.swift")) for d in ("app", "shared", "widgets", "ios/App")), []))
    problems, skips = [], []
    pairs = sum(check(f, problems, skips) for f in files)
    if not args:
        check_intents(problems)
        check_short_docs(problems)
    for p in problems:
        print(p)
    for s in skips if show else []:
        print(s)
    if skips:
        print(f"{len(skips)} L(…) calls with a computed text are not compared" + ("" if show else " (--skipped lists them)"))
    print(f"{pairs} L(en, de) pairs in {len(files)} files, {len(problems)} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
