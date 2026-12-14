## Deploys (Deploy Center)

Auto-deploy on push is off here; `deploys` starts builds by hand.

- Start nothing (deploy, rollback, `--yes`) unless the person asked in this conversation.
- Waiting to go live: `deploys changed --json`; why: `deploys explain <project>`; live yet: `deploys is-live <sha> --project <project>`.
- A failed build: `deploys logs <project> 200`, then fix the code and push. No redeploy to "try again".
- After a start that was asked for: `deploys watch <project> --timeout 15m`.
