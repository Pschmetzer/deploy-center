---
description: Roll one project's production back to the deploy before, after asking the user to confirm.
argument-hint: <project>
disable-model-invocation: true
allowed-tools: Bash(deploys history *) Bash(deploys status *)
---

Roll **$ARGUMENTS** back to the deploy that was live before the current one, but only after the user
confirms. A rollback changes a live site at once.

If a project was given, check it first: it must be one project name, a single word of letters, digits and
`. _ : -` only (no spaces, no `;`, `&`, `|`, `$`, quotes or slashes). If it is anything else, say
"That is not one project name." and stop. Never put it into a command otherwise. If no project was
given, ask which one and stop.

1. Run `deploys history $ARGUMENTS 5` and show the last deploys, and which one is live now.
   Then find out which deploy production would go back to. Run `deploys help` first: only if it lists
   `deploys rollback <p>` with `--dry-run` (an older CLI would really roll back), run
   `deploys rollback $ARGUMENTS --dry-run --json`, which starts nothing, and name its `target` when
   `known` is true. If it fails, say what it said. In every other case name your reading of the history
   and call it "an estimate from the history". Claude Code asks for permission for the dry run too.
2. Ask: "Roll back $ARGUMENTS to the deploy before? Production changes now. (yes/no)".
   **Stop and wait for the answer.** Running this command is not the confirmation. Only a clear yes
   in the user's next message is.
3. On yes, roll back exactly this one project:
   `deploys <platform> rollback $ARGUMENTS --yes`, with the platform from the history (vercel, render,
   netlify, cloudflare, amplify, digitalocean, coolify, fly, railway, heroku, firebase, ghpages,
   koyeb, northflank, scalingo, azureswa, cloudrun, clevercloud, platformsh, workers, deno). A platform that cannot roll back says so:
   then change nothing and tell the user.
   Claude Code asks for permission for this command; that is on purpose.
4. Report the result in one line, then `deploys status --json` for its state.

On anything but a clear yes, change nothing. Never roll back other projects, never deploy, and never
turn auto-deploy back on.
