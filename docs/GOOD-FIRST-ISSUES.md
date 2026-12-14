# Good first issues

Small, self-contained tasks for a first pull request. The owner can turn each one into an issue
with the label `good first issue`. Please read [CONTRIBUTING.md](../CONTRIBUTING.md) first:
no real project names in examples, texts in English and German, nothing builds without `--yes`.
Each task says what to do, where, and when it is done. Add one line under `## Unreleased` in
`CHANGELOG.md` for anything a user would notice. German version: [GOOD-FIRST-ISSUES.de.md](GOOD-FIRST-ISSUES.de.md).

| # | About | Files | Check |
|---|---|---|---|
| 1 | 1 h | `docs/images/`, `docs/SAFE-START.md` | `python3 -I scripts/check-links.py` |
| 2 | 1 h | `integrations/raycast/metadata/`, `integrations/vscode/media/` | look at the pictures: no real name |
| 3 | 30 min | `docs/TROUBLESHOOTING.md` (and `.de.md`) | `python3 -I scripts/check-docs.py` |
| 4 | 1 h | `docs/FAQ.de.md`, `docs/FIRST-START.de.md` | `python3 -I scripts/check-strings.py` |
| 5 | 1 h | `README-CLI.md` | `bash tests/all.sh --only install` |
| 6 | 30 min | `examples/config/` | `sh examples/config/validate.sh` |
| 7 | 1 h | `examples/config/hooks.d/` | `sh examples/config/validate.sh` |
| 8 | 1 h | `tests/providers/`, `tests/fixtures/<host>/` | `bash tests/all.sh --only script` |
| 9 | a day | `lib/githost.sh`, `tests/providers/`, `docs/` | `bash tests/all.sh` |
| 10 | half a day | `site/guides/<slug>/` | `python3 -I scripts/check-site.py` |

Before the pull request, for any of them: `scripts/precheck.sh`.

## Screenshots

1. **More screenshots.** Take a screenshot of the menu bar and of Settings in **demo mode**
   (Settings → General), add them to `docs/images/`, and use them with a one-line caption in
   [SAFE-START.md](SAFE-START.md). *Done when:* the page shows both pictures and none contains a real name.

2. **Screenshots for the Raycast and VS Code listings.** Both store listings have none yet; take them
   in demo mode. Raycast: 2000×1250 PNGs in `integrations/raycast/metadata/` as `deploy-center-1.png`, … (see its `PUBLISHING.md`).
   VS Code: PNGs in `integrations/vscode/media/`, shown from that README with a relative image link (the Marketplace page is the README).
   *Done when:* the files are in those places and no real name is on them.

## Docs

3. **A troubleshooting entry from a real error.** Pick an error message in [`deploys`](../deploys) that is not
   in [TROUBLESHOOTING.md](TROUBLESHOOTING.md) yet and add what it means and what to do. Search the exact
   text with `grep`. *Done when:* the message is quoted word for word and the cause and next step are one short paragraph.

4. **A read-through by a native German speaker.** Read [FAQ.de.md](FAQ.de.md) and [FIRST-START.de.md](FIRST-START.de.md) aloud and fix
   stiff or machine-sounding sentences. Do not change commands, file names or numbers. *Done when:* the diff only touches prose.

5. **Try the CLI install from scratch.** In a fresh Ubuntu container (or WSL) follow [README-CLI.md](../README-CLI.md) word
   for word. Where a step is missing or wrong, fix the page; report anything that is a bug in the script instead of working around it.

## Examples and tests

6. **An example of a shared config with a window.** Add `examples/config/deploy-center-window.json`: a
    [deploy-center.json](TEAM.md#1-shared-config-deploy-centerjson) with a shared `window` (a list: any open one is enough)
    and `approvals` for one project, using made-up names. Add it to the schema check in `validate.sh`.

7. **A hook that writes a local log.** Add `examples/config/hooks.d/post-deploy-log`: one line per start
    (UTC time, platform, project, sha, state) appended to a file whose path comes from a variable, with
    no network. Add a check to `validate.sh` that runs it with the variables `deploys` sets and reads the line back.

8. **A provider test for a failed login.** Pick one host in `tests/providers/` and add a fixture under
    `tests/fixtures/<host>/` for a 401 answer, and a test that the provider says so instead of printing an empty list.
    The contract is in [PROVIDERS.md](PROVIDERS.md).

## Bigger, still self-contained

9. **A git host.** [GITHOSTS.md](GITHOSTS.md) says what a new host provides. Take Bitbucket or Gitea: the
    three `*_head_of`, `*_pending_of` and `*_open_prs_of` functions, a test in the style of
    `tests/providers/gitlab.sh`, and a docs page like [GITLAB.md](GITLAB.md).

10. **A guide for the website.** Write `site/guides/<slug>/index.html` about running your own script before and after
    a deploy with `hooks.d` (sources: [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd), [examples/config/hooks.d/](../examples/config/hooks.d/); not the `deploy-hooks` guide, which is about build-trigger URLs). The list of places a new guide
    goes (sitemap, `llms.txt`, footers, related links) is in [CONTRIBUTING.md](../CONTRIBUTING.md#website).
    *Done when:* `python3 -I scripts/check-site.py` and `scripts/check-links.py site` pass.
