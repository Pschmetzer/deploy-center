# Project memory: deploys state

[Deutsch](STATE.de.md)

Every project can have a short memory on this Mac: what was decided, which errors came up and what fixed them, the rules
you want every session to know, and a log of the last deploys. It is one Markdown file per project, and it is never in
a repository.

```bash
deploys state                                    # the projects that have a memory
deploys state shop-web                           # the whole file
deploys state shop-web --compact                 # only sections with lines, the last 5 log lines
deploys state shop-web add decision "Use pnpm, not npm"
deploys state shop-web add error "error TS2322: Type 'string' is not assignable" --fix "typed the total" --pr 12 --commit abc1234
deploys state shop-web add rule "No deploys on Fridays"
deploys state shop-web add log "checked the cache by hand"
deploys state shop-web edit                      # open it in $VISUAL or $EDITOR
deploys state shop-web path                      # where the file is
deploys state --repo example/shop                # the memory of every project that deploys from this repository
deploys state shop-web --json                    # {project, path, exists, repo, decisions, errors, rules, log}
```

## Where it lives

`~/.config/deploys/state/<project>.md` (the config folder, `DEPLOYS_CONFIG`), readable by you only. If that folder is
inside a git work tree, nothing is written: the memory never ends up in a commit. Edit the file as you like; `add`
appends one line (`- YYYY-MM-DD text`) at the end of its section. German headings (Entscheidungen, Bekannte Fehler,
Regeln, Verlauf) count as the same sections. A text that looks like a key or token is refused, as with `deploys note`.

## What adds to it by itself

- **A deploy from the terminal** (`deploys deploy`, `deploy-changed`): one log line with the platform, the time and the
  commit.
- **A merged autofix PR** ([AUTOFIX.md](AUTOFIX.md)): the error line of the failed build under "Known errors and fixes",
  with the PR and the merge commit, once per PR, and a log line.

The log keeps its newest 20 lines. `DEPLOYS_STATE_AUTO=off` stops these automatic lines; what you add stays.

## Claude Code sessions

The Claude Code plugin ([CLAUDE-CODE.md](CLAUDE-CODE.md)) hands the memory of the session's repository to Claude when a
session starts: the compact form, at most about 40 lines (`DEPLOYS_STATE_LINES`). The repository is read from
`git remote get-url origin`; a project counts when its file has a `Repo: owner/name` line, when it deploys from that
repository (`vercel-repos.json`), or when the file is named like the repository. Nothing is asked online. Turn it off with
the plugin option `state_hint` or `DEPLOYS_STATE_HINT=off`.

The MCP server has `deploys_state` (read) and, with session control on, `deploys_state_add`: a session adds a decision or
a fixed error; its line starts with `session:` so you can tell it from your own.

## Has this error come before?

`deploys recurring <project>` compares the error line of the newest failure (or `--line "…"`) with the known errors of the
memory, the merged autofix PRs and the journal (a failure and the start that went live after it), and shows the earlier
fix with its PR and commit, the closest first:

```bash
deploys recurring shop-web                       # the newest failure's error line
deploys recurring shop-web --line "error TS2322: Type 'string' is not assignable to type 'number'"
deploys recurring shop-web --json                # {project, line, known: [{source, when, error, fix, pr, commit, score}]}
```

Two lines are the same error when they name the same code (`TS2322`, `P3009`, `ERR_…`) and share words, or share most of
their words; paths, line numbers and other numbers do not count, and a bare "Build failed: exit 1" matches nothing.
`deploys why` shows the earlier fix as one more row (a note, it holds nothing back), and autofix adds it to the hand-over,
above the build log, as data for the session ([AUTOFIX.md](AUTOFIX.md)). The MCP server has `deploys_recurring`.

## Information, not a gate

Nothing reads the memory to allow or refuse anything. A rule in it is a note for people and sessions; deploys, autofix
and the hooks work the same with or without it.
