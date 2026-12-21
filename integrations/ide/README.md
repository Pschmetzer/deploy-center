# Deploy Center in JetBrains IDEs and Zed

[Deutsch](README.de.md)

A walk-through with examples: [Deploy status in JetBrains IDEs and Zed](https://deploycenter.app/guides/deploy-status-in-jetbrains-ides-and-zed/).

What builds, failed and waits, why a project is not live, its build log and "is this commit live yet?", from the
editor's own menus: a tool set for the External Tools of JetBrains IDEs (IntelliJ IDEA, WebStorm, PyCharm, GoLand,
PhpStorm, RubyMine, Rider, CLion) and tasks for Zed. Both run `deploys-ide.sh`, a small wrapper around the `deploys` CLI
that finds the project of the folder you have open. Read-only: nothing here starts a build, a deploy or a rollback.
To deploy, use the CLI with `--yes`, the Mac app or the [VS Code extension](../vscode/) and its confirmation.

## The wrapper

```bash
mkdir -p ~/.local/bin
cp integrations/ide/deploys-ide.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-ide.sh
```

```text
deploys-ide.sh status                  what builds or failed, then what has commits that are not live
deploys-ide.sh why [<project>]         why a project is not live, with the command that clears each reason
deploys-ide.sh logs [<project>]        the end of the newest build log, keys masked
deploys-ide.sh is-live [<commit>|#42]  is it live yet, and where (default: HEAD of the folder's repo)
```

Without a project name, `why` and `logs` take the one project that deploys from the folder's git repo: its remotes
against the repos the CLI knows (GitHub's `owner/name` and hosts such as `gitlab.com/group/name`; a remote called
`upstream` does not count). When several projects deploy from it, it lists them and you name one. It finds the CLI
inside Deploy Center.app, then `deploys` on PATH; `DEPLOYS` points it at another one, and `DEPLOYS_LANG=de` gives
its messages in German.

## JetBrains IDEs

1. Quit the IDE.
2. Copy [jetbrains/deploy-center.xml](jetbrains/deploy-center.xml) into the `tools` folder of the IDE's settings
   (create it if it is missing). On macOS that is `~/Library/Application Support/JetBrains/<product><version>/tools/`,
   for example `IntelliJIdea2026.3`; on Linux `~/.config/JetBrains/<product><version>/tools/`.
3. Start the IDE. The four tools are under **Tools → External Tools → Deploy Center** and in **Find Action**
   (search "Deploy Center"): Status, Why not live, Build log and Is HEAD live. Each runs in the Run window, in the
   project's folder.

"Why not live" and "Build log" ask for a project name; leave it empty for the project of this repo. The tools call
`$UserHome$/.local/bin/deploys-ide.sh`; if you put the wrapper elsewhere, change **Program** in
**Settings → Tools → External Tools**. A shortcut for one of them: **Settings → Keymap → External Tools**.

## Zed

Merge [zed/tasks.json](zed/tasks.json) into `~/.config/zed/tasks.json` (all projects) or a project's
`.zed/tasks.json`. **task: spawn** then lists five tasks: status, why it is not live, the build log, is HEAD live, and
is the selected commit live (select a hash in the editor first). Zed runs them in its terminal, in the worktree's
folder. The tasks call `deploys-ide.sh` by name, so `~/.local/bin` has to be on the PATH of your shell.

## Sublime Text

Copy [sublime/deploy-center.sublime-build](sublime/deploy-center.sublime-build) into your `Packages/User` folder
(**Preferences → Browse Packages…**; `~/Library/Application Support/Sublime Text/Packages/User/` on a Mac,
`~/.config/sublime-text/Packages/User/` on Linux). Pick **Tools → Build System → deploy-center**; **Build** (⌘B or
Ctrl+B) shows the status, and **Build With…** (⇧⌘B or Ctrl+Shift+B) offers why it is not live, the build log and is
HEAD live. They run in the first folder of the window and call `deploys-ide.sh` by name (like the Zed tasks), so
`~/.local/bin` has to be on the PATH of your shell; if the wrapper is elsewhere, put its full path in the file.

## Helix

Helix has no plugins, but `:sh` runs a command and shows its output in a popup. Four keys behind `\` (backslash, free
in a default setup; pick another if you use it): `\ s` the status, `\ w` why it is not live, `\ l` the build log,
`\ h` is HEAD live. They run in the folder you started Helix in.

```toml
# ~/.config/helix/config.toml
[keys.normal."\\"]
s = ":sh ~/.local/bin/deploys-ide.sh status"
w = ":sh ~/.local/bin/deploys-ide.sh why"
l = ":sh ~/.local/bin/deploys-ide.sh logs"
h = ":sh ~/.local/bin/deploys-ide.sh is-live"
```

## Other editors

Anything that runs a command in the project folder can use the wrapper the same way, for example a key in your
terminal multiplexer.

## Safety

It only reads. The wrapper runs `deploys status`, `changed`, `why`, `logs` and `is-live`, takes a commit only as 7 to
40 hex characters or `#42`, and never starts a build, a deploy or a rollback. Tests: `integrations/tests/run.sh` (a
stand-in `deploys` and a throwaway git repo, no network).
