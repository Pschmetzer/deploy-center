# Changelog fragments

One file per pull request, so parallel pull requests do not collide in `CHANGELOG.md`.
Add `changes/<branch-or-topic>.md` with one or more `- ` lines (each under 500 characters).
`scripts/bump.sh` moves them under `## Unreleased` at release time (`scripts/changelog.py`) and removes the files.

A line about a security fix (a key that could leak, a check that could be bypassed, a host that was reached without
asking) starts with `Security:`, so auditors and purchasing teams can find them (`grep '^- Security:' CHANGELOG.md`).
