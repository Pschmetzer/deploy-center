#!/usr/bin/env python3
"""Secrets stay off command lines and out of traces. A static scan of the shell code users run:

  * curl with a secret header (-H "Authorization: ...", X-Api-Key ...), -u/--user, --oauth2-bearer or a
    token in the URL: the process list shows all of those. The secret goes to curl on stdin (`-K -`).
  * `security add-generic-password ... -w <value>` on the command line (use `security -i` and stdin).
  * `set -x`, `bash -x` or `xtrace` outside tests: a trace prints every expanded secret.

    python3 -I scripts/check-secrets.py [file ...]

A line can opt out with `# secrets-ok` (and a reason in the same comment). Comment lines are skipped."""
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SECRET_HDR = r"(authorization|bearer|token|api[-_]?key|x-api|cookie|secret|private-token|x-auth)"

RULES = [
    (re.compile(r"\bcurl\b[^|]*?(-H|--header(=|\s))\s*[\"']?[^\"'\s]*" + SECRET_HDR, re.I), "curl with a secret header on the command line (use -K - and stdin)"),
    (re.compile(r"\bwget\b[^|]*?--header[=\s]\s*[\"']?[^\"'\s]*" + SECRET_HDR, re.I), "wget with a secret header on the command line"),
    (re.compile(r"\bcurl\b[^|]*?\s(-u(?=[\s\"'$]|[\w.@%+-]*:)|(--user|--oauth2-bearer|--proxy-user)(?=[\s=]))"), "curl with credentials on the command line"),
    (re.compile(r"\bcurl\b[^|]*?[?&](access_token|token|api_?key|key|secret)=", re.I), "curl with a secret in the URL"),
    (re.compile(r"\bsecurity\b[^|]*add-generic-password\b[^|]*\s-w\s+\S"), "security add-generic-password -w <value> (the keychain item goes through `security -i`)"),
    (re.compile(r"(^|[;&|(\s])set\s+-[a-zA-Z]*x|set\s+-o\s+xtrace|\bbash\s+-[a-zA-Z]*x\b|\bsh\s+-[a-zA-Z]*x\b"), "shell tracing (set -x) prints expanded secrets"),
]


def default_files():
    pats = ["deploys", "lib/*.sh", "providers/*.sh", "build.sh", "release.sh", "scripts/*.sh",
            "integrations/*/*.sh", "integrations/lib/*.sh", "integrations/claude-code/scripts/*.sh",
            "integrations/hooks/pre-push", "site/install.sh"]
    out = []
    for p in pats:
        out += sorted(glob.glob(os.path.join(ROOT, p)))
    return out


# A variable that holds a secret header: h="Authorization: Bearer $t", or an array with -H and one.
HDR_VAR = re.compile(r"(?:^|[\s;(])(?:local\s+|export\s+)?([A-Za-z_][A-Za-z0-9_]*)\+?=\(?\s*(?:[\"']?-H[\"']?\s+)?[\"']" + SECRET_HDR + r"[^\"'=]*:", re.I)


def logical_lines(path):
    """(first line number, text) per command: lines ending in a backslash are joined, so a header on a continuation
    line is seen with its curl. Heredoc bodies and comment lines are left out."""
    out, heredoc, buf, start = [], None, "", 0
    with open(path, encoding="utf-8", errors="replace") as f:
        for n, raw in enumerate(f, 1):
            line = raw.rstrip("\n")
            if heredoc:
                if line.strip() == heredoc:
                    heredoc = None
                continue
            if not buf and line.lstrip().startswith("#"):
                continue  # a comment that shows `cat <<END` starts no heredoc
            if not buf:
                start = n
            if line.endswith("\\") and not line.endswith("\\\\"):
                buf += line[:-1] + " "
                continue
            text, buf = buf + line, ""
            # A shift in $(( 1 << n )) or (( … )) is no heredoc: taken as one, it hid the rest of the file.
            m = re.search(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1", re.sub(r"\$?\(\([^()]*\)\)", "", text))
            if m and "<<<" not in text:
                heredoc = m.group(2)
            out.append((start, text))
    if buf:
        out.append((start, buf))
    return out


def scan(path):
    bad = []
    lines = logical_lines(path)
    hvars = {m.group(1) for _, t in lines if "secrets-ok" not in t for m in HDR_VAR.finditer(t)}
    var_rx = re.compile(r"\b(curl|wget)\b[^|]*?(?:-H|--header=?)\s*[\"']?\$\{?(" + "|".join(map(re.escape, sorted(hvars))) + r")\b") if hvars else None
    arr_rx = re.compile(r"\b(curl|wget)\b[^|]*?\$\{(" + "|".join(map(re.escape, sorted(hvars))) + r")\[@\]\}") if hvars else None
    for n, line in lines:
        if "secrets-ok" in line:
            continue
        for rx, why in RULES:
            if rx.search(line):
                bad.append((n, why, line.strip()))
                break
        else:
            if var_rx and (var_rx.search(line) or arr_rx.search(line)):
                bad.append((n, "curl with a secret header from a variable on the command line (use -K - and stdin)", line.strip()))
    return bad


def main(argv):
    files = argv or default_files()
    bad = 0
    for p in files:
        for n, why, text in scan(p):
            print("check-secrets: %s:%d: %s: %s" % (os.path.relpath(p, ROOT), n, why, text[:100]), file=sys.stderr)
            bad += 1
    if bad:
        return 1
    print("check-secrets: ok (%d files)" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
