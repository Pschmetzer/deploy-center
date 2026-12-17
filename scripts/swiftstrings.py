"""The L("English", "Deutsch") pairs of a Swift source, for scripts/check-strings.py and scripts/export-strings.py.
A small scanner, not a regular expression: interpolations may nest literals and parentheses to any depth.
Standard library only."""
import re

# A call of L( (the app) or w( (widgets) that is not a member (x.L) or part of a longer name (URL(, show().
CALL = re.compile(r"(?<![\w.])(?:L|w)\(")


def parse_lit(s, i):
    """A one-line Swift string literal at s[i] (a quote). Interpolations may nest literals and parentheses to any
    depth. Returns (text, index after the closing quote), or None for anything else (a multi-line literal)."""
    if s.startswith('"""', i):
        return None
    j, n = i + 1, len(s)
    while j < n:
        c = s[j]
        if c == "\n":
            return None
        if c == '"':
            return s[i + 1:j], j + 1
        if c == "\\":
            if s.startswith("(", j + 1):
                j = skip_expr(s, j + 2)
                if j is None:
                    return None
                continue
            j += 2
            continue
        j += 1
    return None


def skip_expr(s, i):
    """The end of an interpolation that starts at s[i] (just after its opening parenthesis): the index after the
    matching closing one, or None."""
    depth, n = 1, len(s)
    while i < n:
        c = s[i]
        if c == '"':
            r = parse_lit(s, i)
            if r is None:
                return None
            i = r[1]
            continue
        if c == "\n":
            return None
        if c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    return None


def skip_space(s, i):
    while i < len(s) and s[i] in " \t\n":
        i += 1
    return i


def pairs(src):
    """Each L( call: (start, end, (english, german)) when both arguments are string literals, else
    (start, end of "L(", None)."""
    for m in CALL.finditer(src):
        found, end = None, m.end()
        i = skip_space(src, m.end())
        a = parse_lit(src, i) if src.startswith('"', i) else None
        if a:
            k = skip_space(src, a[1])
            if src.startswith(",", k):
                k = skip_space(src, k + 1)
                b = parse_lit(src, k) if src.startswith('"', k) else None
                if b and src.startswith(")", skip_space(src, b[1])):
                    found, end = (a[0], b[0]), skip_space(src, b[1]) + 1
        yield m.start(), end, found


def without_interpolations(text):
    """A literal's text with every \\( … ) taken out, at any depth."""
    out, i = [], 0
    while True:
        j = text.find("\\(", i)
        e = skip_expr(text, j + 2) if j >= 0 else None
        if e is None:
            out.append(text[i:])
            return "".join(out)
        out.append(text[i:j])
        i = e
