#!/usr/bin/env python3
"""Line and function coverage of the bash code (deploys, lib/, providers/) from xtrace files.

scripts/coverage.sh runs the test suites with a trace and calls this; it can also be run on a folder of traces:
    python3 -I scripts/coverage.py <trace-dir> [--functions] [--markdown] [--min PERCENT]

Each trace line starts with `+<file>:<line> ` (PS4 in scripts/coverage.sh). A line counts as code when it is not
blank, not a comment and not only a keyword such as `fi`, `done`, `;;` or `}`; the share is an estimate (a command
that spans lines is traced on one of them), good for "which parts are never run", not for a badge.
--functions lists, per file, the functions no test ran: the place to start a new test.
Code that turns the trace off on purpose shows as not run: http_call (lib/http.sh) and the token calls in deploys and
lib/x-tasks.sh switch `set -x` off so a key never ends up in a trace.
--min fails (exit 1) when the total is below PERCENT, for a floor in CI.
"""
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TRACE = re.compile(r"^\++(\S*):(\d+) ")
NOT_CODE = re.compile(r"^(\}|\{|fi|done|esac|;;|then|else|do|in|\)|\(|\};?|\);?)\s*(#.*)?$")
FUNC = re.compile(r"^([A-Za-z_][A-Za-z0-9_]*)\s*\(\)\s*\{?")
CASE_PATTERN = re.compile(r"^[^\s(][^()]*\)\s*$|^\(?[\w.*|\-\"' ]+\)\s*$")


def tracked_files():
    files = ["deploys"]
    for d in ("lib", "providers"):
        files += sorted(f"{d}/{n}" for n in os.listdir(os.path.join(ROOT, d)) if n.endswith(".sh"))
    return files


def key_for(path, names):
    """Map a traced path (relative, absolute or a copy in a temp folder) to a file in the repo."""
    if not path:
        return None
    p = path.replace("\\", "/")
    for n in names:
        if p == n or p.endswith("/" + n) or p == "./" + n:
            return n
    if os.path.basename(p) == "deploys":
        return "deploys"
    return None


def open_quote(raw, state):
    """The contexts still open at the end of a line, given those open at its start (a tuple: ' " $' for quotes,
    $( and ( for code). A jq program or a message over several lines is one command, traced once, so its inner lines
    are not code of their own; the lines of a $( ... ) over several lines are."""
    st, i, n = list(state), 0, len(raw)
    while i < n:
        c, top = raw[i], (st[-1] if st else "")
        if top == "'":
            if c == "'":
                st.pop()
        elif top == "$'":
            if c == "\\":
                i += 1
            elif c == "'":
                st.pop()
        elif top == '"':
            if c == "\\":
                i += 1
            elif c == '"':
                st.pop()
            elif raw.startswith("$(", i):
                st.append("$(")
                i += 1
        else:
            if c == "\\":
                i += 1
            elif raw.startswith("$'", i):
                st.append("$'")
                i += 1
            elif c == "'":
                st.append("'")
            elif c == '"':
                st.append('"')
            elif raw.startswith("$(", i):
                st.append("$(")
                i += 1
            elif c == "(":
                st.append("(")
            elif c == ")" and top in ("$(", "("):
                st.pop()
            elif c == "#" and (i == 0 or raw[i - 1] in " \t;"):
                break
        i += 1
    return tuple(st)


def in_quote(state):
    return bool(state) and state[-1] in ("'", '"', "$'")


def code_lines(text):
    """The lines that hold a command, and the function each line belongs to."""
    code, owner, funcs, alias = set(), {}, {}, {}
    current, heredoc, quote, start = None, None, (), 0
    for i, raw in enumerate(text.split("\n"), 1):
        line = raw.strip()
        if heredoc:
            if line == heredoc:
                heredoc = None
            continue
        inside, quote = quote, open_quote(raw, quote)
        if in_quote(inside):
            # a quote over several lines (a jq program, a message): one command, which bash traces at its first or at
            # its last line; every line of it stands for the first
            alias[i] = start
            continue
        if in_quote(quote):
            start = i
        m = re.search(r"<<-?\s*['\"]?([A-Za-z_][A-Za-z0-9_]*)['\"]?", raw)
        if m and "<<<" not in raw:
            heredoc = m.group(1)
        f = FUNC.match(raw)
        if f:
            current = f.group(1)
            funcs.setdefault(current, i)
            # a one-line function `f() { ...; }` is code on its own line
            if raw.rstrip().endswith("}") and raw.count("{") >= 1 and raw.strip() != f"{current}() {{":
                code.add(i)
                owner[i] = current
                current = None
            continue
        if raw.startswith("}"):
            current = None
            continue
        if not line or line.startswith("#") or NOT_CODE.match(line) or CASE_PATTERN.match(line):
            continue
        code.add(i)
        if current:
            owner[i] = current
    return code, owner, funcs, alias


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0 if argv else 2
    tdir, show_funcs, markdown, floor = argv[0], "--functions" in argv, "--markdown" in argv, None
    if "--min" in argv:
        floor = float(argv[argv.index("--min") + 1])
    if not os.path.isdir(tdir):
        print(f"coverage: no trace folder {tdir}", file=sys.stderr)
        return 2
    traces = os.listdir(tdir)
    if not traces:
        # No trace at all: the suites did not run with the trace on (BASH_ENV, bash 4.1); 0 % would be a false number.
        print(f"coverage: {tdir} holds no trace (did the suites run with scripts/coverage.sh?)", file=sys.stderr)
        return 2
    names = tracked_files()
    hit = {n: set() for n in names}
    for name in traces:
        with open(os.path.join(tdir, name), errors="replace") as fh:
            for line in fh:
                m = TRACE.match(line)
                if not m:
                    continue
                k = key_for(m.group(1), names)
                if k:
                    hit[k].add(int(m.group(2)))
    rows, total_code, total_hit = [], 0, 0
    for n in names:
        with open(os.path.join(ROOT, n), errors="replace") as fh:
            code, owner, funcs, alias = code_lines(fh.read())
        run = code & {alias.get(i, i) for i in hit[n]}
        entered = {owner[i] for i in run if i in owner}
        missed = sorted((ln, f) for f, ln in funcs.items() if f not in entered)
        total_code += len(code)
        total_hit += len(run)
        pct = 100.0 * len(run) / len(code) if code else 100.0
        rows.append((n, len(run), len(code), pct, len(funcs) - len(missed), len(funcs), missed))
    total = 100.0 * total_hit / total_code if total_code else 100.0
    if markdown:
        print("### Bash coverage (estimate)\n")
        print("| File | Lines run | Functions run |\n| --- | ---: | ---: |")
        for n, r, c, p, fr, ft, _ in sorted(rows, key=lambda x: x[3]):
            print(f"| `{n}` | {p:.0f}% ({r}/{c}) | {fr}/{ft} |")
        print(f"| **all** | **{total:.0f}%** ({total_hit}/{total_code}) | |")
    else:
        for n, r, c, p, fr, ft, _ in sorted(rows, key=lambda x: x[3]):
            print(f"{p:5.1f}%  {r:5d}/{c:<5d}  functions {fr:3d}/{ft:<3d}  {n}")
        print(f"{total:5.1f}%  {total_hit:5d}/{total_code:<5d}  all")
    if show_funcs:
        for n, *_, missed in rows:
            if missed:
                print(f"\n{n}: never run")
                for ln, f in missed:
                    print(f"  {n}:{ln}  {f}")
    if floor is not None and total < floor:
        print(f"coverage: {total:.1f}% is below the floor of {floor}%", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
