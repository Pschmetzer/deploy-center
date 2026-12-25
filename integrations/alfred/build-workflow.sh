#!/bin/bash
# build-workflow.sh — packs the scripts of this folder into a ready DeployCenter.alfredworkflow: a double click
# imports it into Alfred (Powerpack) with every keyword and modifier of README.md set up. Writes that one file,
# installs and starts nothing.
#
#   integrations/alfred/build-workflow.sh [output file]     default: ./DeployCenter.alfredworkflow
#
# Needs python3 (on a Mac: xcode-select --install).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in -*) echo "Usage: build-workflow.sh [output file]" >&2; exit 2 ;; esac
command -v python3 >/dev/null 2>&1 || { echo "python3 is missing (on a Mac: xcode-select --install)" >&2; exit 1; }
exec python3 -I - "$here" "${1:-DeployCenter.alfredworkflow}" <<'PY'
import os, plistlib, sys, uuid, zipfile

here, out = sys.argv[1], sys.argv[2]
with open(os.path.join(here, "..", "..", "VERSION"), encoding="utf-8") as f:
    version = f.read().strip()

# keyword, script, title, what Alfred shows while it runs
FILTERS = [
    ("dc", "deploys-filter.sh", "Deploy Center", "What is building, failed or waiting"),
    ("dcp", "deploys-plan.sh", "Deploy plan", "What the next deploy costs (estimate)"),
    ("dcr", "deploys-rollback.sh", "Rollback preview", "What a rollback would do; it rolls nothing back"),
    ("dcc", "deploys-costs.sh", "Deploy costs", "This month's charges"),
    ("dct", "deploys-timeline.sh", "Deploy timeline", "The last 7 days"),
    ("dcj", "deploys-journal.sh", "Deploy journal", "Search the last 90 days"),
    ("dcg", "deploys-guard.sh", "Deploy guard", "Is it on, and what it did"),
    ("dcs", "deploys-sites.sh", "Site checks", "The checks of the production sites"),
]
CMD, ALT, CTRL = 1048576, 524288, 262144
objects, connections, uidata = [], {}, {}


def add(name, kind, config, x, y):
    uid = str(uuid.uuid5(uuid.NAMESPACE_URL, "app.deploycenter.alfred/" + name)).upper()
    objects.append({"uid": uid, "type": kind, "version": 1, "config": config})
    uidata[uid] = {"xpos": x, "ypos": y}
    return uid


def link(source, destination, modifiers=0):
    connections.setdefault(source, []).append(
        {"destinationuid": destination, "modifiers": modifiers, "modifiersubtext": "", "vitoclose": False})


def run(script):
    # Through bash, so a lost executable bit does not matter. Alfred runs it in the workflow's folder.
    return {"type": 0, "script": '/bin/bash ./%s "$1"' % script, "scriptargtype": 1, "scriptfile": "", "escaping": 102}


def script_action(name, script, y):
    return add(name, "alfred.workflow.action.script", dict(run(script), concurrently=False), 320, y)


show = add("show", "alfred.workflow.action.openurl", {"url": "{query}", "browser": "", "spaces": "", "utf8": True}, 320, 20)
opener = script_action("open", "deploys-open.sh", 160)
error = script_action("error", "deploys-error.sh", 300)
notes = script_action("notes", "deploys-notes.sh", 440)
clip = add("clip", "alfred.workflow.output.clipboard",
           {"clipboardtext": "{query}", "autopaste": False, "transient": False}, 560, 370)
link(error, clip)
link(notes, clip)

for i, (keyword, script, title, subtext) in enumerate(FILTERS):
    config = dict(run(script), keyword=keyword, title=title, subtext=subtext, runningsubtext="…",
                  argumenttype=1, withspace=True, alfredfiltersresults=False, queuemode=1,
                  queuedelaymode=0, queuedelayimmediatelyinitially=True)
    uid = add(keyword, "alfred.workflow.input.scriptfilter", config, 40, 20 + 140 * i)
    link(uid, show)
    if script == "deploys-filter.sh":
        link(uid, opener, CMD)
        link(uid, error, ALT)
        link(uid, notes, CTRL)

info = {
    "bundleid": "app.deploycenter.alfred", "name": "Deploy Center", "version": version,
    "createdby": "Deploy Center contributors", "description": "What is waiting, building or failed. Deploys nothing.",
    "category": "Tools", "webaddress": "https://deploycenter.app", "disabled": False,
    "readme": "Keywords: " + ", ".join(k for k, *_ in FILTERS) + ". Needs jq and the deploys CLI "
              "(Deploy Center app or PATH; or set DEPLOYS in the workflow's variables).",
    "objects": objects, "connections": connections, "uidata": uidata,
    "variables": {"DEPLOYS": ""}, "variablesdontexport": ["DEPLOYS"],
}
scripts = sorted(n for n in os.listdir(here)
                 if n == "find-cli.sh" or (n.startswith("deploys-") and n.endswith(".sh")))
tmp = out + ".tmp"
with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("info.plist", plistlib.dumps(info))
    for name in scripts:
        with open(os.path.join(here, name), "rb") as f:
            data = f.read()
        entry = zipfile.ZipInfo(name, (2020, 1, 1, 0, 0, 0))
        entry.external_attr = 0o100755 << 16
        entry.compress_type = zipfile.ZIP_DEFLATED
        z.writestr(entry, data)
os.replace(tmp, out)
print(out)
PY
