---
name: deploys-worklog
description: Note in Deploy Center's worklog what you checked on a pull request or branch (deploys worklog): rebased on origin/main, type check, tests, lint, with your model. Use after you rebase or merge origin/main, after a type check or a test run, and before you open or update a pull request.
when_to_use: "Triggers: rebased, merged origin/main, type check, typecheck, tests passed, tests failed, precheck, before opening a pull request, before pushing a fix."
---

# The worklog of a pull request

Deploy Center keeps a short log per pull request of what sessions checked (`deploys worklog`). The user sees it next to
the pull request. It is information only: no merge waits for it. Write down what you actually ran and saw, failures too.

Run the commands in the repository's checkout (the repository is read from `origin`; elsewhere add
`--repo owner/name`). Before the pull request exists, use the branch name; after, its number.

1. After you rebased on or merged the newest `origin/main` (fetch first):
   `deploys worklog <pr|branch> add rebased` (it measures whether HEAD holds origin/main; do not pass ok yourself).
2. After the type check: `deploys worklog <pr|branch> add typecheck ok "<the command>" --model <your model id>`,
   or `failed` instead of `ok` when it did not pass.
3. After tests: `deploys worklog <pr|branch> add tests ok "<the suites or the command>" --model <your model id>`
   (`failed` with what failed, when they did not pass).
4. Lint, a build or the repository's precheck: the checks `lint`, `build`, `precheck`, the same way.
5. Something the reviewer should know: `deploys worklog <pr|branch> add note "<one line>"`.

`deploys worklog <pr>` shows the log. Never write a check you did not run, never write `ok` for a run that failed, and
put no secrets in a text (one that looks like a key is refused). `deploys worklog <pr> post --yes` posts the log as a
comment on the pull request: only when the user asks for it.

If `deploys` is not installed, say so once and go on with the work.
