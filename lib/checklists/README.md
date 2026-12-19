# Checklists by kind of task

`deploys checklist kind` reads these files: the kind of a task (from its text and the files it changes) picks one, and
its points go at the end of the briefs Deploy Center writes (`deploys dispatch plan`, the autofix prompt for a build fix).
They are help, never a gate: nothing waits for a tick.

One file per kind: `migration.md`, `auth.md`, `ui.md`, `build-fix.md`, `api.md`, `docs.md`. Small tasks get no list.
The first `# ` line is the title, every `- ` line a point (5 to 8 are enough).

Your own version of a list goes into `~/.config/deploys/checklists/<kind>.md` and replaces the one here completely;
an empty file there switches that list off.
