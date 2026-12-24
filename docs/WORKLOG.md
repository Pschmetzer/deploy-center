# Worklog of a pull request: deploys worklog

[Deutsch](WORKLOG.de.md)

Sessions note what they checked on a pull request: that the branch is set up on the newest `origin/main`, that the type
check is green, which tests ran, with which model and when. The log is kept on this Mac, the app shows it next to the
pull request, and on request it goes onto the pull request as one comment. It is information: **nothing waits for it,
and no merge is held up.**

```bash
deploys worklog 12 add rebased                                    # in the checkout: measures origin/main and HEAD
deploys worklog 12 add typecheck ok "./build.sh --typecheck" --model <model id>
deploys worklog 12 add tests ok "tests/state-tests.sh, integrations/tests/run.sh"
deploys worklog 12 add tests failed "tests/state-tests.sh: 2 failed"
deploys worklog 12 add note "the cache key changed on purpose"
deploys worklog claude/cart add typecheck ok                     # before the pull request exists: the branch
deploys worklog 12                                               # the log of #12
deploys worklog 12 --json                                        # {repo, pr, branch, entries, checks, models, typecheckOk, hint, log}
deploys worklog                                                  # every pull request with entries, newest first
deploys worklog 12 post                                          # the comment it would post; --yes posts it (gh)
```

## Checks

`rebased`, `typecheck`, `tests`, `lint`, `build`, `precheck` and `note`. `typecheck`, `tests`, `lint`, `build` and
`precheck` need `ok` or `failed`; a note has no result. `rebased` is measured when it runs in a checkout of the repository: the commit of `origin/main` (or
`--base <ref>`) and whether `HEAD` holds it; outside one it is written without a result. Each entry has the time, the
branch (in a checkout), the model (`--model`, else `ANTHROPIC_MODEL`) and the session (`--session`) when given.

Entries written on the branch before the pull request had a number count for the pull request too, once an entry names
both (an entry written in the checkout with the number does).

## Where it lives

`~/.config/deploys/worklog/<owner>__<name>.jsonl`, one JSON line an entry, readable by you only. The repository is
`--repo owner/name`, else the `origin` of the folder the command runs in. A text that looks like a key or token is
refused.

## In the app and for sessions

The cloud sessions list shows the newest rebased, type check and tests entries under each pull request
(`✓ rebased · ✓ type check · ✓ tests`). When there is no "type check green" entry, one quiet line says so; nothing turns
red and nothing is blocked. The tooltip names each check's text and model.

The Claude Code plugin has the skill `deploys-worklog`, which tells a session when and how to write its entries, and the
MCP server has `deploys_worklog` (read) and, with session control on, `deploys_worklog_add`.

## The comment on the pull request

`deploys worklog 12 post` prints the Markdown table it would post and posts nothing. `--yes` posts it as one comment on
the pull request with the GitHub CLI (`gh api`), with your login. Each `post --yes` is a new comment.
