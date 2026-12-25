# Rules for coding agents (AGENTS.md, Cursor, Copilot, Windsurf)

The [Claude Code page](CLAUDE-CODE.md) has a `CLAUDE.md` block. Other coding agents read their own rule file; this page has
the same rule for each of them. Copy the block into the file named above it. Every block says the same thing: a push does not
go live, and an agent never deploys without your explicit OK in that conversation.

These files are only a request to the agent; they do not stop a command. For a hard stop, use the deny rules on the
[Claude Code page](CLAUDE-CODE.md#the-safety-model) or your tool's own command allowlist.

## Codex and other `AGENTS.md` readers: `AGENTS.md`

```markdown
## Deploys (Deploy Center)

Git auto-deploy is off on this project's hosts. A push does not go live; a person deploys.

- Never run `vercel --prod`, `vercel deploy`, `netlify deploy`, `render deploy` or any other host command that deploys.
  Deploys go only through `deploys`, and only when the user says so for that project in this conversation.
  "Push", "commit" or "fix the build" is not that OK.
- Never turn auto-deploy back on and never change deploy settings.
- After a push run `deploys changed --json` and tell the user in one line what is waiting.
- A failed build: run `deploys status --json`, then `deploys logs <project>`, and find the first error. Fix it if the cause is in
  the code. A missing env var, secret, quota or outage: change nothing, say what to set. Never paste secrets.
- When the user says deploy: `deploys deploy <project> --wait --yes`, one project, then report.
```

## Cursor: `.cursor/rules/deploy-center.mdc`

```markdown
---
description: Deploys go only through Deploy Center, and only after an explicit OK
alwaysApply: true
---

Git auto-deploy is off on this project. A push does not go live; a person deploys.

- Never run `vercel --prod`, `vercel deploy` or any other command that deploys. Use `deploys` only, and only after the user
  said "deploy" for that project in this conversation. "Push" or "fix the build" is not an OK.
- Never turn auto-deploy back on and never change deploy settings.
- After a push run `deploys changed --json` and report in one line what is waiting.
- A failed build: `deploys status --json`, then `deploys logs <project>`. Fix code causes; for missing variables, secrets or
  outages change nothing and say what to set. Never paste secrets.
```

## GitHub Copilot: `.github/copilot-instructions.md`

```markdown
## Deploys (Deploy Center)

Git auto-deploy is off on this project. A push does not go live; a person deploys.

- Never run `vercel --prod`, `vercel deploy` or any other command that deploys. Deploys go only through `deploys`, and only
  when the user asks for it for that project in this conversation.
- Never turn auto-deploy back on and never change deploy settings.
- After a push run `deploys changed --json` and say in one line what is waiting.
- A failed build: `deploys status --json`, then `deploys logs <project>`; fix causes in the code, and for missing variables,
  secrets or outages change nothing and say what to set. Never paste secrets.
```

## Windsurf: `.windsurf/rules/deploy-center.md`

```markdown
---
trigger: always_on
---

Never run `vercel --prod`. Deploys go only through `deploys`, and only after the user says deploy for that project in this
conversation. A push does not go live: auto-deploy is off. Never turn it back on, never change deploy settings, never paste
secrets. After a push run `deploys changed --json` and report in one line what is waiting.
```

## What the blocks assume

- Auto-deploy is already off on your projects (`deploys doctor` checks it).
- The `deploys` command is installed ([CLI](CLI.md)).
- File names and front matter follow each tool's documentation when this was written; check the tool's current docs if it
  does not pick the file up.
