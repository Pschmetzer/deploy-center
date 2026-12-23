#!/usr/bin/env python3
"""Bash 3.2 compatibility: the CLI runs on the bash macOS ships (3.2), so deploys, lib/, providers/ and the
integration scripts must not use bash 4+ features. A static scan, no bash needed.

    python3 -I scripts/check-bash32.py [file ...]      # default: the scripts users run

A line can opt out with `# bash32-ok` (for code behind a version check). Comment lines are skipped."""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# (pattern, what it is). Patterns run on the code part of a line.
RULES = [
    (r"\b(declare|typeset|local|export|readonly)\s+-[a-zA-Z]*[AnN]\b", "associative array or nameref (declare -A / -n)"),
    (r"(^|[;&|(\s])(mapfile|readarray)\b", "mapfile / readarray"),
    (r"\$\{[A-Za-z_][A-Za-z0-9_]*(,,?|\^\^?)[^}]*\}", "case conversion ${x,,} / ${x^^}"),
    (r"\$\{[A-Za-z_][A-Za-z0-9_]*@[QEPAaUuLK]\}", "parameter transformation ${x@Q}"),
    (r"(;;&|;&)\s*$", "case fall-through ;& / ;;&"),
    (r"&>>", "&>> redirect"),
    (r"\|&", "|& pipe"),
    (r"(^|[;&|(\s])coproc\b", "coproc"),
    (r"\[\[\s+-v\s", "[[ -v var ]]"),
    (r"\btest\s+-v\s|\[\s+-v\s", "test -v var"),
    (r"\bwait\s+-n\b", "wait -n"),
    (r"\bread\b[^|;&]*\s-[a-zA-Z]*[iN]\s", "read -i / -N"),
    (r"\bread\b[^|;&]*\s-t\s*[0-9]*\.[0-9]", "read -t with a fraction"),
    (r"\bprintf\s+(-v\s+\S+\s+)?['\"][^'\"]*%\(", "printf %(...)T is bash 4.2"),
    (r"\$(EPOCHSECONDS|EPOCHREALTIME|SRANDOM|BASHPID)\b|\$\{(EPOCHSECONDS|EPOCHREALTIME|SRANDOM|BASHPID)\}", "bash 4/5 variable"),
    (r"\$\{[A-Za-z_][A-Za-z0-9_]*\[-[0-9]+\]\}", "negative array index"),
    (r"\bshopt\s+-s\s+(globstar|lastpipe|autocd|dirspell|checkjobs|assoc_expand_once|compat\d+)", "shopt option newer than 3.2"),
    (r"\blocal\s+-\s", "local -"),
    (r"(^|\s)\{[A-Za-z_][A-Za-z0-9_]*\}[<>]", "named file descriptor {var}>"),
    (r"\b(declare|typeset)\s+-[a-zA-Z]*g", "declare -g is bash 4.2"),
    (r"\$\{[A-Za-z_][A-Za-z0-9_]*:([^-}:][^}:]*)?:-[0-9]", "negative substring length ${x:0:-1} is bash 4.2"),
    (r"\bcompgen\s+-V\b", "compgen -V"),
    (r":[-=]\{\\\}", "bash 3.2 keeps the backslash of \"${x:-{\\}}\": set the default on a line of its own"),
]
COMPILED = [(re.compile(p), why) for p, why in RULES]


def default_files():
    pats = ["deploys", "build.sh", "release.sh", "lib/*.sh", "providers/*.sh", "scripts/*.sh",
            "integrations/*/*.sh", "integrations/lib/*.sh", "integrations/claude-code/scripts/*.sh",
            "integrations/hooks/pre-push", "badge/*.sh"]
    out = []
    for p in pats:
        out += sorted(glob.glob(os.path.join(ROOT, p)))
    return out


def code_of(line):
    """The line without a trailing comment (a # that starts a word, outside quotes). A backslash escapes the next
    character outside single quotes, so "a \"b\" c" is one string."""
    q = None
    i = 0
    while i < len(line):
        ch = line[i]
        if ch == "\\" and q != "'":
            i += 2
            continue
        if q:
            if ch == q:
                q = None
        elif ch in "'\"":
            q = ch
        elif ch == "#" and (i == 0 or line[i - 1] in " \t;"):
            return line[:i]
        i += 1
    return line

WORD = re.compile(r"[A-Za-z_][A-Za-z0-9_]*")


def case_in_subst(src):
    """Offsets of a `case` inside $( ). bash -n does not see them: 3.2 parses a command substitution only when it runs, and
    there the `)` of the first pattern ends it ("syntax error near unexpected token newline"). A small lexer: quotes, comments,
    heredocs, $(( )) and nested $( ) are followed; `)` after a pattern of a case does not close the substitution."""
    n = len(src)
    hits = []

    def skip_sq(i):
        j = src.find("'", i + 1)
        return n if j < 0 else j + 1

    def skip_dq(i):
        i += 1
        while i < n:
            c = src[i]
            if c == "\\":
                i += 2
            elif c == '"':
                return i + 1
            elif src.startswith("$(", i) and not src.startswith("$((", i):
                i = subst(i + 2)
            elif c == "`":
                j = src.find("`", i + 1)
                i = n if j < 0 else j + 1
            else:
                i += 1
        return n

    def arith(i):
        d, j = 0, i + 1
        while j < n:
            d += (src[j] == "(") - (src[j] == ")")
            if d == 0:
                break
            j += 1
        return j + 1

    def subst(i):
        cases = paren = 0
        while i < n:
            c = src[i]
            if c == "\\":
                i += 2
            elif c == "'":
                i = skip_sq(i)
            elif c == '"':
                i = skip_dq(i)
            elif c == "`":
                j = src.find("`", i + 1)
                i = n if j < 0 else j + 1
            elif c == "#" and src[i - 1] in " \t\n;":
                j = src.find("\n", i)
                i = n if j < 0 else j
            elif src.startswith("$((", i):
                i = arith(i + 1)
            elif src.startswith("$(", i):
                i = subst(i + 2)
            elif WORD.match(src, i):
                m = WORD.match(src, i)
                if m.group(0) == "case" and src[m.end():m.end() + 1].isspace():
                    hits.append(i)
                    cases += 1
                elif m.group(0) == "esac" and cases:
                    cases -= 1
                i = m.end()
            else:
                if c == "(":
                    paren += 1
                elif c == ")":
                    if paren:
                        paren -= 1
                    elif not cases:
                        return i + 1
                i += 1
        return n

    i = 0
    while i < n:
        c = src[i]
        if c == "\\":
            i += 2
        elif c == "'":
            i = skip_sq(i)
        elif c == '"':
            i = skip_dq(i)
        elif c == "#" and (i == 0 or src[i - 1] in " \t\n;|&("):
            j = src.find("\n", i)
            i = n if j < 0 else j
        elif src.startswith("<<", i) and not src.startswith(("<<<", "<<(", "<<=")) and not src.startswith("<<", i + 1):
            m = re.compile(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1").match(src, i)
            if not m:
                i += 2
                continue
            e = src.find("\n", m.end())
            end = re.compile(r"^\s*" + re.escape(m.group(2)) + r"$", re.M).search(src, e + 1) if e >= 0 else None
            i = end.end() if end else n
        elif src.startswith("$((", i):
            i = arith(i + 1)
        elif src.startswith("$(", i):
            i = subst(i + 2)
        else:
            i += 1
    return sorted(set(hits))


def scan(path):
    bad = []
    heredoc = None
    with open(path, encoding="utf-8", errors="replace") as f:
        for n, raw in enumerate(f, 1):
            line = raw.rstrip("\n")
            if heredoc:
                if line.strip() == heredoc:
                    heredoc = None
                continue  # text, not code
            if line.lstrip().startswith("#"):
                continue  # a comment that shows `cat <<END` starts no heredoc
            code = code_of(line)
            # A shift in $(( 1 << n )) or (( … )) is no heredoc: taken as one, it hid the rest of the file.
            m = re.search(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1", re.sub(r"\$?\(\([^()]*\)\)", "", code))
            if m and "<<<" not in code:
                heredoc = m.group(2)
            if "bash32-ok" in line:
                continue
            for rx, why in COMPILED:
                if rx.search(code):
                    bad.append((n, why, line.strip()))
    with open(path, encoding="utf-8", errors="replace") as f:
        src = f.read()
    lines = src.split("\n")
    for off in case_in_subst(src):
        n = src.count("\n", 0, off) + 1
        if "bash32-ok" not in lines[n - 1]:
            bad.append((n, "case inside $( ): bash 3.2 cannot parse it (set a variable before, or use if)", lines[n - 1].strip()))
    return sorted(bad)


def main(argv):
    if argv == ["--list"]:  # for check-bash32.sh, which parses the same files with /bin/bash
        print("\n".join(os.path.relpath(p, ROOT) for p in default_files()))
        return 0
    files = argv or default_files()
    bad = 0
    for p in files:
        for n, why, text in scan(p):
            rel = os.path.relpath(p, ROOT)
            print("check-bash32: %s:%d: %s: %s" % (rel, n, why, text[:100]), file=sys.stderr)
            bad += 1
    if bad:
        return 1
    print("check-bash32: ok (%d files)" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
