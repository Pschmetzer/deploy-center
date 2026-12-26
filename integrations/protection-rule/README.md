# Deployment protection rule

[Deutsch](README.de.md)

A GitHub [custom deployment protection rule](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/create-custom-protection-rules)
that asks Deploy Center. When a workflow reaches an environment with the rule, GitHub calls this small server. It reads
`deploys preview <project> --json` (deploy window, risk, budget, your rules) and the checks of the commit, then answers.

| What it finds | Answer |
|---|---|
| Window closed, over budget, a `hold` rule, or a failed check on the commit | rejected |
| Verdict `ok` or `nothing-waits`, the run's commit is the head of the project's branch, and every check passed | approved |
| Checks still running, red risk, no checks, or anything that could not be read | left waiting, with a comment saying why |

**Without `--yes` it only comments** what it would do. An approval releases a deploy, so it is never given unasked.

The risk is that of what waits on the project's production branch compared with what is live. So only a run of that
branch's newest commit is approved: any other commit (a re-run of an old workflow, another branch or a tag) is left
waiting with a comment, for a person. The checks are those of the run's commit; the asking run itself is not counted.

## Set it up

You need a machine that stays on, has `deploys` with its logins and Node 22 or newer, and an HTTPS address that GitHub
can reach (a reverse proxy or a tunnel in front of this server, which listens on `127.0.0.1`). Custom protection rules
are available for public repositories, and for private ones on GitHub Enterprise.

1. Create a [GitHub App](https://github.com/settings/apps/new): webhook URL `https://<your address>/webhook`, a webhook
   secret; repository permissions **Deployments** read and write, **Checks** read, **Commit statuses** read,
   **Actions** read; subscribe to the event **Deployment protection rule**. Generate a private key and install the App
   on the repository.
2. In the repository: Settings, Environments, your environment, **Deployment protection rules**, enable the App.
3. Say which environment is which project, in `rules.json`:

   ```json
   { "me/shop": { "production": "shop-web" } }
   ```

4. Start it. Key and secret come from files (or `GITHUB_APP_PRIVATE_KEY` and `GITHUB_WEBHOOK_SECRET`), never from the
   command line:

   ```bash
   export GITHUB_APP_ID=123456
   export GITHUB_APP_PRIVATE_KEY_FILE=~/keys/app.pem
   export GITHUB_WEBHOOK_SECRET_FILE=~/keys/webhook.txt
   node integrations/protection-rule/server.mjs --config rules.json         # comments only
   node integrations/protection-rule/server.mjs --config rules.json --yes   # approves and rejects
   ```

| Option or variable | Meaning |
|---|---|
| `--allow-red-risk` | approve a red risk too |
| `--allow-no-ci` | approve a commit that has no checks |
| `--port`, `--host` | default `8787` on `127.0.0.1` |
| `DEPLOYS_BIN` | the `deploys` to run (default: from `PATH`) |
| `DEPLOYS_GATE_RECHECK_SECONDS`, `DEPLOYS_GATE_WAIT_MINUTES` | how often and how long it looks again while checks run (60 and 30) |

When it stops looking (the wait is over, or an error), it says so in a comment and names **Redeliver**. Requests that are
still open are kept in `rules.json.pending.json` next to the config (or `DEPLOYS_GATE_STATE`; no secret in it) and taken
up again at the next start. If GitHub cannot be reached at all (wrong key, no network), there is no comment and the
request stays in the file until a later start.

A request is answered only with a correct signature (else 401); a repository or environment that is not in
`rules.json` gets 404. To ask again, use **Redeliver** on the delivery in the App's settings.

Tested here against a stand-in GitHub API (`integrations/tests/protection-rule.test.mjs`). Not tested: with a real App.
