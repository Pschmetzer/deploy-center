#!/usr/bin/env python3
"""The slowest steps of a GitHub Actions run, as a Markdown table for the job summary.
Usage: ci-step-times.py <jobs.json> [--top N]
<jobs.json> is the answer of `gh api repos/<owner>/<repo>/actions/runs/<run_id>/jobs` (one page, up to 100 jobs).
Steps that did not finish (skipped, still running) are left out. Stdlib only; reads a file, never the network."""
import json
import sys
from datetime import datetime


def parse(ts):
    if not ts:
        return None
    try:
        return datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except ValueError:
        return None


def main(argv):
    top = 5
    args = list(argv)
    if "--top" in args:
        i = args.index("--top")
        try:
            top = int(args[i + 1])
        except (IndexError, ValueError):
            print("ci-step-times: --top needs a number", file=sys.stderr)
            return 2
        del args[i:i + 2]
    if len(args) != 1:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    try:
        with open(args[0], encoding="utf-8") as f:
            data = json.load(f)
    except (OSError, ValueError) as e:
        print(f"ci-step-times: cannot read {args[0]}: {e}", file=sys.stderr)
        return 2
    rows = []
    for job in data.get("jobs", []):
        for step in job.get("steps") or []:
            a, b = parse(step.get("started_at")), parse(step.get("completed_at"))
            if a is None or b is None or step.get("conclusion") in (None, "skipped"):
                continue
            rows.append((int((b - a).total_seconds()), job.get("name", "?"), step.get("name", "?"), step.get("conclusion")))
    rows.sort(key=lambda r: (-r[0], r[1], r[2]))
    print(f"### The {top} slowest steps")
    print()
    if not rows:
        print("No finished steps.")
        return 0
    print("| Job | Step | Time | Result |")
    print("| --- | --- | ---: | --- |")
    for secs, job, step, concl in rows[:top]:
        print(f"| {job} | {step.replace('|', '/')} | {secs // 60}m {secs % 60:02d}s | {concl} |")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
