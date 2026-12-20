#!/usr/bin/env python3
"""Every curl a provider starts has a time limit, so a host that stops answering cannot hang `deploys` for good.

A curl line counts when it carries --max-time (or -m, or `max-time = ` in the config a `-K` curl reads), or when it is `curl "${args[@]}"` and
the file builds that array with --max-time. Reads only.

    python3 -I scripts/check-provider-curl.py [file ...]      (default: providers/*.sh)

A line can opt out with `# curl-timeout-ok` and a reason in the same comment. Exit 1 on a problem."""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CURL = re.compile(r"(?:^|[|;&(`\s])curl\s")
LIMIT = re.compile(r"--max-time|\s-m\s|max-time\s*=")
ARGS = re.compile(r"""curl\s+"\$\{(\w+)\[@\]\}\"""")


def problems(path):
    text = open(path, encoding="utf-8", errors="replace").read()
    lines = text.splitlines()
    out = []
    for n, raw in enumerate(lines, 1):
        line = raw
        k = n
        while line.rstrip().endswith("\\") and k < len(lines):  # a continued command is one command
            line = line.rstrip()[:-1] + " " + lines[k]
            k += 1
        s = raw.lstrip()
        if s.startswith("#") or "curl-timeout-ok" in line or not CURL.search(line):
            continue
        if re.search(r"command -v curl|declare -F|curl_\w+\(", line) or LIMIT.search(line):
            continue
        m = ARGS.search(line)
        if m and re.search(r"\b%s=\([^)]*--max-time" % re.escape(m.group(1)), text):
            continue
        if re.search(r"\s-K\s", line) and re.search(r"max-time\s*=", text):  # the limit is in the config it reads
            continue
        out.append("%s:%d: curl without --max-time" % (os.path.relpath(path, ROOT), n))
    return out


def main(argv):
    files = argv or sorted(glob.glob(os.path.join(ROOT, "providers", "*.sh")))
    bad = [p for f in files for p in problems(f)]
    for p in bad:
        print(p)
    print("check-provider-curl: %d problems" % len(bad))
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
