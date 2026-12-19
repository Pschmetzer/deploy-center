#!/usr/bin/env python3
"""The hosts the iPhone app may talk to, and the privacy declarations that go with them.

Keys go only to the three API hosts: every `HTTP(base: ...)` must name one of them. Every other "https://host"
in the app's sources is a page that opens in the browser and must be on the list below. A new host fails here
until it is added on purpose (and the privacy policy says so). The GitHub sign-in with a code (device flow) is the one
exception that talks to github.com: only ios/App/ClientDeviceFlow.swift, and only /login/device/code and
/login/oauth/access_token. Ticket and change hosts (Jira, ServiceNow, Linear) come from the MDM only. The privacy manifest must still declare no
tracking and no collected data.

    python3 -I ios/Tests/check-hosts.py [repo root]
"""
import pathlib
import plistlib
import re
import sys

API = {"api.vercel.com", "api.render.com", "api.github.com"}
PAGES = {"deploycenter.app", "vercel.com", "dashboard.render.com", "github.com", "status.render.com", "www.vercel-status.com"}
FOLDERS = ["ios/App", "ios/Common", "shared", "widgets"]
DEVICE_FLOW = ("ios/App/ClientDeviceFlow.swift", {"/login/device/code", "/login/oauth/access_token"})


def main():
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
    bad, seen = [], set()
    for folder in FOLDERS:
        for path in sorted((root / folder).rglob("*.swift")):
            for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
                if line.lstrip().startswith("//"):
                    continue
                where = f"{path.relative_to(root)}:{number}"
                # A host that does not come with the app (GitHub Enterprise Server) is read from the MDM only, never
                # typed in: HostRule.validate is called from ManagedConfig.swift alone (ideas 74 A66).
                if "HostRule.validate(" in line and path.name not in ("HostRule.swift", "ManagedConfig.swift"):
                    bad.append(f"{where}: HostRule.validate outside ManagedConfig.swift: an API host must come from the MDM")
                # Ticket and change links (IDEEN-74 P 1088): their base address comes from the MDM, never from the code.
                if "TicketLinks.base(" in line and path.name not in ("TicketLinks.swift", "ManagedConfig.swift"):
                    bad.append(f"{where}: TicketLinks.base outside ManagedConfig.swift: a ticket host must come from the MDM")
                if re.search(r'atlassian\.net|service-now\.com|servicenowservices\.com|linear\.app', line) and ".example.com" not in line:
                    bad.append(f"{where}: a ticket host written into the app: it comes from the MDM (ticketBaseUrl, changeBaseUrl)")
                for base in re.findall(r'\bHTTP\(base:\s*"([^"]*)"', line):
                    if not any(base == f"https://{host}" or base.startswith(f"https://{host}/") for host in API):
                        bad.append(f"{where}: keys would go to {base}")
                for path_ in re.findall(r'"https://github\.com(/login/[^"]*)"', line):
                    if str(path.relative_to(root)) != DEVICE_FLOW[0] or path_ not in DEVICE_FLOW[1]:
                        bad.append(f"{where}: github.com{path_} is not one of the device flow's two requests")
                # Only a host written out: "https://" + domain opens a project's own page.
                for scheme, host in re.findall(r'"(https?)://([A-Za-z0-9.-]+\.[A-Za-z]{2,})', line):
                    seen.add(host)
                    # example.com is reserved for made-up demo projects.
                    if scheme != "https" or (host not in API | PAGES and not host.endswith(".example.com")):
                        bad.append(f"{where}: {scheme}://{host} is not on the host list")
    for host in sorted(API - seen):
        bad.append(f"{host} is on the API list but nowhere in the sources")
    with open(root / "ios/App/PrivacyInfo.xcprivacy", "rb") as handle:
        manifest = plistlib.load(handle)
    if manifest.get("NSPrivacyTracking") or manifest.get("NSPrivacyTrackingDomains") or manifest.get("NSPrivacyCollectedDataTypes"):
        bad.append("PrivacyInfo.xcprivacy declares tracking or collected data: the App Store answers say neither")
    for problem in bad:
        print("FAIL", problem)
    if not bad:
        print(f"ok   the app's hosts are the listed ones ({len(seen)}), keys go to the API hosts only")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
