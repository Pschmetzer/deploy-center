# Changelog fragments

One file per pull request, so parallel pull requests do not collide in `CHANGELOG.md`.
Add `changes/<branch-or-topic>.md` with one or more `- ` lines (each under 500 characters).
`scripts/bump.sh` moves them under `## Unreleased` at release time (`scripts/changelog.py`) and removes the files.
