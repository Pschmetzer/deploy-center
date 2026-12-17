[English](SUPPORT.md) · [Deutsch](SUPPORT.de.md)

# Getting help

Deploy Center is a free project maintained in spare time. These are the fastest ways to an answer:

1. **The docs.** [FAQ](docs/FAQ.md), [Troubleshooting](docs/TROUBLESHOOTING.md) and the [CLI reference](docs/CLI.md). On the website: [deploycenter.app/docs](https://deploycenter.app/docs/).
2. **Ask the tool.** `deploys doctor --text` names what is missing and how to fix it; `deploys explain <project>` says why a project counts as changed or not.
3. **An issue.** Pick the form that fits on [New issue](https://github.com/Pschmetzer/deploy-center/issues/new/choose). `deploys where --support` prints a block with versions and which logins work, without project names or keys: paste it into the issue.
4. **A security problem** goes privately to [Security advisories](https://github.com/Pschmetzer/deploy-center/security/advisories/new), never into a public issue ([SECURITY.md](SECURITY.md)).

Please replace your own project names, domains and team IDs with stand-ins before you post anything.

## Which macOS versions

The app supports the current macOS and the one before it. The minimum is `MIN_OS` in `build.sh` (today macOS 15); it is raised only when a new macOS has been out for about a year and the oldest version no longer gets security updates from Apple, and the release notes say so one release ahead. `scripts/check-build.py` fails when the README, FAQ, website or `Package.swift` name a different minimum. The `deploys` CLI is bash and has no macOS minimum beyond bash 3.2.
