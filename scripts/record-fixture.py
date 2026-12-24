#!/usr/bin/env python3
"""Records one read-only answer of a host as a test fixture, with the names, ids and domains made up.

    HOSTTOKEN=… scripts/record-fixture.py --host api.example-host.com --path /v1/services?limit=20 \
        --token-env HOSTTOKEN --out tests/fixtures/<provider> [--auth-header "Authorization: Bearer"]

One GET, https only, no body. The token comes from the environment variable you name (never an argument, never
written down). The answer is saved as <out>/GET_<path>.json in the form tests/lib/fake-curl.sh reads (body, a
newline, the status), and <out>/HOST is written when it is missing; <out>/RECORDED holds the date. Before it is saved:
  - every string that looks like a name, slug, title, domain, e-mail, URL, id or sha is replaced by a stable made-up
    one (alpha, beta, gamma ... / host1.example.com / id-000001), the same value everywhere in the answer; a key
    that ends in name, org, repo, login, ref, branch, owner or slug counts as a name (githubCommitRef);
  - a message or description (commit texts) becomes "Example text.";
  - the file is refused when something that looks like a token or key is left in it.
Read the file before you commit it: this removes what it can recognise, not everything. Only the standard library: python3 -I.
"""
import argparse
import datetime
import json
import os
import re
import sys
import urllib.request

NAME_KEYS = {"name", "slug", "title", "label", "app", "project", "service", "repo", "repository", "owner", "login", "branch",
             "full_name", "display_name", "subdomain", "username", "team", "org", "organization"}
# Hosts prefix these (githubCommitAuthorName, githubCommitRef, githubOrg): a key that ends in one is a name too.
NAME_ENDS = ("name", "org", "repo", "login", "ref", "branch", "owner", "slug")
TEXT_ENDS = ("message", "description")   # free text (a commit message): may name anyone or anything
TEXT = "Example text."
GREEK = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa", "lambda", "mu"]
UUID = re.compile(r"^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
HEX = re.compile(r"^[0-9a-f]{12,64}$")
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")
URL = re.compile(r"https?://[^\s\"'<>]+")
HOSTISH = re.compile(r"^(?:[a-z0-9-]+\.)+[a-z]{2,}$", re.I)
SECRETISH = re.compile(r"(?:ghp_|gho_|github_pat_|sk-|xox[bp]-|dop_v1_|AKIA|eyJ[A-Za-z0-9_-]{10,}\.)[A-Za-z0-9_.-]{8,}")


class Sanitizer:
    def __init__(self, keep_hosts=()):
        self.names = {}
        self.ids = {}
        self.hosts = {}
        self.keep = set(keep_hosts)

    def name(self, v):
        if v not in self.names:
            n = len(self.names)
            self.names[v] = GREEK[n] if n < len(GREEK) else f"{GREEK[n % len(GREEK)]}{n // len(GREEK) + 1}"
        return self.names[v]

    def ident(self, v):
        if v not in self.ids:
            self.ids[v] = f"id-{len(self.ids) + 1:06d}"
        return self.ids[v]

    def host(self, h):
        if h in self.keep:
            return h
        if h not in self.hosts:
            self.hosts[h] = f"host{len(self.hosts) + 1}.example.com"
        return self.hosts[h]

    def url(self, u):
        m = re.match(r"(https?://)([^/:?#]+)(.*)", u)
        if not m:
            return u
        rest = re.sub(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", lambda x: self.ident(x.group(0)), m.group(3))
        return m.group(1) + self.host(m.group(2)) + rest

    def string(self, key, v):
        k = (key or "").lower()
        if k.endswith(TEXT_ENDS) and v:
            return TEXT
        if EMAIL.fullmatch(v):
            return "user@example.com"
        if URL.fullmatch(v):
            return self.url(v)
        if UUID.match(v) or HEX.match(v):
            return self.ident(v)
        if k in NAME_KEYS and v:
            return self.name(v)
        if HOSTISH.match(v) and "." in v:
            return self.host(v)
        if k.endswith(NAME_ENDS) and v:
            return self.name(v)
        v = EMAIL.sub("user@example.com", v)
        return URL.sub(lambda m: self.url(m.group(0)), v)

    def walk(self, x, key=None):
        if isinstance(x, dict):
            return {k: self.walk(v, k) for k, v in x.items()}
        if isinstance(x, list):
            return [self.walk(v, key) for v in x]
        if isinstance(x, str):
            return self.string(key, x)
        return x


def path_key(path):
    """The file name part fake-curl.sh looks for: the URL path and query, every other character as _."""
    p = path.lstrip("/")
    return re.sub(r"_*$", "", re.sub(r"[^A-Za-z0-9.-]", "_", p))


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--host", required=True)
    ap.add_argument("--path", required=True)
    ap.add_argument("--token-env", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--auth-header", default="Authorization: Bearer", help='"Name: prefix" the host reads the token from')
    ap.add_argument("--keep-host", action="append", default=[], help="a host name that stays as it is (public API hosts)")
    a = ap.parse_args(argv)
    if not re.fullmatch(r"[A-Za-z0-9.-]+", a.host) or not a.path.startswith("/"):
        sys.exit("record-fixture: --host is a host name, --path starts with /")
    token = os.environ.get(a.token_env, "")
    if not token:
        sys.exit(f"record-fixture: the environment variable {a.token_env} is empty")
    hname, _, prefix = a.auth_header.partition(": ")
    req = urllib.request.Request(f"https://{a.host}{a.path}", method="GET",
                                 headers={hname: (prefix + " " if prefix else "") + token, "Accept": "application/json", "User-Agent": "deploy-center-cli"})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            body, status = r.read().decode("utf-8", "replace"), r.status
    except urllib.error.HTTPError as e:
        body, status = e.read().decode("utf-8", "replace"), e.code
    except Exception as e:
        sys.exit(f"record-fixture: could not read {a.host}: {e}")
    return save(body, status, a)


def save(body, status, a):
    try:
        data = json.loads(body)
    except ValueError:
        sys.exit("record-fixture: the answer is not JSON; nothing saved")
    san = Sanitizer(keep_hosts=[a.host] + a.keep_host)
    clean = json.dumps(san.walk(data), indent=1, ensure_ascii=False)
    if SECRETISH.search(clean) or os.environ.get(a.token_env, "\0") in clean:
        sys.exit("record-fixture: something that looks like a key is left in the answer; nothing saved")
    os.makedirs(a.out, exist_ok=True)
    f = os.path.join(a.out, f"GET_{path_key(a.path)}.json")
    with open(f, "w", encoding="utf-8") as fh:
        fh.write(f"{clean}\n{status}")
    # When the answer was recorded: platform APIs change quietly, scripts/check-fixture-age.py names the old ones.
    with open(os.path.join(a.out, "RECORDED"), "w", encoding="utf-8") as fh:
        fh.write(datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d") + "\n")
    hf = os.path.join(a.out, "HOST")
    if not os.path.exists(hf):
        with open(hf, "w", encoding="utf-8") as fh:
            fh.write(a.host + "\n")
    print(f"record-fixture: {f} ({status}); read it before you commit it")


if __name__ == "__main__":
    main()
