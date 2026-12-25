#!/usr/bin/env python3
"""Prints the SBOM (SPDX 2.3, JSON) of the unpacked CLI tarball: every file with its SHA-256 (scripts/package-cli.sh calls it).

    python3 -I scripts/sbom.py <folder> <version> <sha256 of the tarball>

The same folder gives the same bytes: the time is the newest file's own time, no random ids. The CLI ships no library of
others; what it calls on your machine (bash, jq, curl, git, gh) is named as a dependency that is not part of the file.
Standard library only, no network.
"""
import datetime
import hashlib
import json
import os
import sys

CALLS = ["bash", "jq", "curl", "git", "gh"]
REPO = "https://github.com/Pschmetzer/deploy-center"


def digest(path, algorithm):
    h = hashlib.new(algorithm)
    with open(path, "rb") as f:
        h.update(f.read())
    return h.hexdigest()


def main():
    if len(sys.argv) != 4 or not os.path.isdir(sys.argv[1]):
        sys.exit("usage: sbom.py <folder> <version> <sha256 of the tarball>")
    root, version, tar_sha = sys.argv[1:]
    paths = sorted(os.path.relpath(os.path.join(d, n), root) for d, _, names in os.walk(root) for n in names)
    if not paths:
        sys.exit(f"sbom.py: {root} is empty")
    newest = max(int(os.lstat(os.path.join(root, p)).st_mtime) for p in paths)
    files = []
    for i, p in enumerate(paths, 1):
        full = os.path.join(root, p)
        files.append({
            "SPDXID": f"SPDXRef-File-{i}", "fileName": "./" + p, "licenseConcluded": "MIT", "copyrightText": "NOASSERTION",
            "checksums": [{"algorithm": "SHA1", "checksumValue": digest(full, "sha1")},
                          {"algorithm": "SHA256", "checksumValue": digest(full, "sha256")}]})
    code = hashlib.sha1("".join(sorted(f["checksums"][0]["checksumValue"] for f in files)).encode()).hexdigest()
    package = {
        "SPDXID": "SPDXRef-Package", "name": "deploys-cli", "versionInfo": version, "downloadLocation": f"{REPO}/releases/download/v{version}/deploys-cli-{version}.tar.gz",
        "filesAnalyzed": True, "packageVerificationCode": {"packageVerificationCodeValue": code}, "checksums": [{"algorithm": "SHA256", "checksumValue": tar_sha}],
        "licenseConcluded": "MIT", "licenseDeclared": "MIT", "licenseInfoFromFiles": ["NOASSERTION"], "copyrightText": "NOASSERTION"}
    calls = [{"SPDXID": f"SPDXRef-Calls-{c}", "name": c, "downloadLocation": "NOASSERTION", "filesAnalyzed": False,
              "licenseConcluded": "NOASSERTION", "licenseDeclared": "NOASSERTION", "copyrightText": "NOASSERTION"} for c in CALLS]
    rel = [{"spdxElementId": "SPDXRef-DOCUMENT", "relationshipType": "DESCRIBES", "relatedSpdxElement": "SPDXRef-Package"}]
    rel += [{"spdxElementId": "SPDXRef-Package", "relationshipType": "CONTAINS", "relatedSpdxElement": f["SPDXID"]} for f in files]
    rel += [{"spdxElementId": "SPDXRef-Package", "relationshipType": "DEPENDS_ON", "relatedSpdxElement": c["SPDXID"],
             "comment": "called on the user's machine, not part of the tarball"} for c in calls]
    json.dump({
        "spdxVersion": "SPDX-2.3", "dataLicense": "CC0-1.0", "SPDXID": "SPDXRef-DOCUMENT", "name": f"deploys-cli-{version}",
        "documentNamespace": f"{REPO}/sbom/{version}/{tar_sha}",
        "creationInfo": {"created": datetime.datetime.fromtimestamp(newest, datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"), "creators": ["Tool: scripts/sbom.py"]},
        "packages": [package] + calls, "files": files, "relationships": rel}, sys.stdout, indent=1)
    print()


if __name__ == "__main__":
    main()
