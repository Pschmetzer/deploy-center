# GitHub Action: deploy-center changed

[Deutsch](README.de.md)

Runs `deploys changed --json` on a Linux runner and gives you the result as outputs. It deploys
only when the workflow sets `deploy: true`, and then it runs `deploys deploy-changed --yes` for the
projects that deploy from **this** repository (input `repo`), not for every project the tokens can see.

```yaml
- uses: Pschmetzer/deploy-center/integrations/action@<tag or commit SHA>
  id: dc
  with:
    vercel-token: ${{ secrets.VERCEL_TOKEN }}
    render-api-key: ${{ secrets.RENDER_API_KEY }}
    repos-json: ${{ vars.DEPLOYS_REPOS_JSON }}   # your ~/.config/deploys/vercel-repos.json
    # deploy: true                               # only where a person asked for it
- env:   # outputs through env, never inside run: (a project name must not become shell code)
    COUNT: ${{ steps.dc.outputs.count }}
    NAMES: ${{ steps.dc.outputs.names }}
  run: echo "$COUNT waiting: $NAMES"
```

Pin the action to a full commit SHA or a release tag, not to `main`. Tags up to `v0.9.1` do not
have the inputs `repo`, `only`, `exclude`, `dry-run` and `setup` yet: there `deploy: true` starts
every changed project the tokens can see. The action gets your Vercel and Render tokens, and a
branch runs whatever is pushed to it next. Dependabot or
Renovate can keep the tag current. Give the job a `timeout-minutes`: a wrong Render key fails after a short while with 401 or 403, and the timeout covers a host that does not answer.

| Input | Default | |
|---|---|---|
| `deploy` | `false` | `true` starts the deploys. `dry-run` writes what would be deployed to the job summary and starts nothing. `setup` only sets up `$DEPLOYS` (and the vercel CLI) for later steps and asks nothing. Any other value only reports. |
| `only` | none | Comma-separated names or `platform:name` (`vercel:web`): only these projects count and deploy. An entry that matches no project fails the step before anything is deployed. |
| `exclude` | none | Comma-separated names or `platform:name` to leave out, also of the deploy. A plain name leaves it out on every host. An entry that matches no project fails the step. |
| `repo` | `github.repository` | With `deploy: true`, only projects whose repo is this one are started (`owner/name`, or `host/group/name` for GitLab; case does not matter). From an "ops" repo, name the app repo here. `*` starts every changed project in every repo (what `deploy: true` did in 0.9.1 and earlier). |
| `vercel-token` | none | Read by the Vercel CLI (`VERCEL_TOKEN`). Leave it empty if you have no Vercel projects. |
| `vercel-team` | none | The team id, if the token sees several teams. |
| `render-api-key` | none | Leave it empty to skip Render. |
| `github-token` | `github.token` | Reads branch heads and pull requests. Other private repos need a token that can read them. |
| `repos-json` | none | The content of `vercel-repos.json`. Without it, Vercel projects whose Git connection is off are never counted. |
| `wait` | none | With `deploy: true`: follow each started build (`deploys watch`) until it is live or failed, at most this long (`20m`, `90s`, `1h`; a plain number is minutes; up to `6h`). A failed build fails the step. Without it, `deployed` only means "started". |
| `when-green` | `false` | `true`: with `deploy: true`, only commits whose CI checks passed are started (`deploy-changed --when-green`); a project with failing or still running checks is left out. |
| `strict` | `false` | `true`: with `when-green`, a project whose checks are still running after the wait is left out (`--strict`). |
| `by-rules` | `false` | `true`: only what a `deploy` rule of `rules.json` matches is started; `hold` rules always count (`--by-rules`). Applies to `deploy: dry-run` as well. |
| `max-cost` | none | A number of US dollars: fail before anything is deployed when the estimate of the next deploy (`deploys plan --json`) is higher. An estimate, not a bill. It also fails when the limit cannot be checked: no plan, a build without a price (set `DEPLOYS_<PROVIDER>_USD_PER_MIN` in the job's `env:`), or a project whose state could not be read. |
| `allow-untrusted-event` | `false` | With `deploy: true` the action refuses events that run with secrets and that anyone can start: `pull_request_target`, `workflow_run`, `issues`, `issue_comment`, `pull_request_review(_comment)`, `discussion(_comment)`, `fork`, `watch` and `gollum`. `true` allows it. |
| `fail-on-risk` | none | `red` (or `yellow`): fail before anything is deployed when a project with changes has that risk or higher (migrations, lockfiles, config, size; see `deploys risk`). It also fails when a project's risk was not checked (nothing to compare with, output `unchecked`) or its state could not be read. Empty only reports it. |
| `dry-run` | `false` | `true`: nothing is started, even with `deploy: true`; the plan goes to the job summary and the `plan` output (like `deploy: dry-run`). One switch for a workflow that deploys on `main` and only plans on a pull request: `dry-run: ${{ github.event_name == 'pull_request' }}`. |
| `only-changed` | `false` | `true`: a quiet run when nothing waits: one line in the summary, no pull request comment, and the output `skipped` is `true`. |
| `comment-on-pr` | `false` | `true`: on a pull request, one comment with what waits, its highest risk and the plan (or what was started), updated on the next run instead of adding another. The job needs `pull-requests: write`; a comment that cannot be written warns and does not fail the run. Only names that look like project names go into it, in code spans. |
| `cost-label` | `false` | `true`: on a pull request, one label with the estimated cost of the next deploy (`deploys plan --json`): `deploy-cost: none`, `deploy-cost: <$1`, `deploy-cost: $1-10` or `deploy-cost: >$10`. The label of an earlier run is replaced; the output `cost-label` names it. An estimate, not a bill; nothing is started. Needs `pull-requests: write`; a label that cannot be set warns and does not fail the run. |
| `cost-label-steps` | `1,10` | The two dollar amounts that split the cost labels, low first: `1,10` gives `deploy-cost: <$1`, `deploy-cost: $1-10` and `deploy-cost: >$10`. |
| `notify-url` | none | A chat webhook from a secret (`${{ secrets.DEPLOYS_NOTIFY_URL }}`), several comma-separated: after `deploy: true`, one message per started project (live, failed, or still building when there was no `wait`) and per failed start, with the commit, who ran the workflow and a link to the run. Same formats as [notify](../notify/README.md) (Slack, Discord, Teams, ntfy, Telegram ...); their extra settings (`DEPLOYS_NOTIFY_PRIORITY`, `DEPLOYS_SIGNAL_NUMBER` ...) come from the job's `env:`. The URL is masked in the log and goes to curl on stdin. A message that cannot be sent warns and does not fail the run. |
| `notify-format` | guessed | The format of `notify-url` when its address does not say it (sets `DEPLOYS_NOTIFY_FORMAT`; `slack`, `discord`, `teams`, `ntfy`, `plain`, `json` ...). |
| `github-deployments` | `false` | `true`: with `deploy: true`, a GitHub deployment (environment "Production – <project>") for the commit of every started project, so the repo's Deployments list and the pull request show it. The commit is the one the host names for that deploy; where it names none, no record is written. With `wait` it ends as success or failure; without it, and when the end is not known (`timeout`, `unknown`), it stays "in progress". The token needs `deployments: write` in the project's repo; a record that cannot be written only warns. Leave it off when another service starts builds on GitHub deployments. |
| `verify` | `false` | With `deploy: true` and `wait`: check the live site of every build that went live (`deploys verify --no-rollback`). A failed check fails the step; nothing is rolled back. |
| `vercel-cli-version` | `65.12.1` | Installed only when no `vercel` is on the runner, into the runner's temp folder (no global install), without running install scripts. The Actions cache keeps only npm's downloads (per version and runner type), which npm checks again before it uses them. `scripts/bump-vercel-cli.sh` moves the default. |

**Do not set `deploy: true` under `pull_request_target` or another event that anyone can start: the job runs with your
secrets.** The action refuses these events unless `allow-untrusted-event` is `true`.

**Permissions.** `contents: read` and `pull-requests: read` are enough for reading, planning and `deploy: true` (the
`github-token` only reads; the deploys use your platform keys). `comment-on-pr` and `cost-label` need
`pull-requests: write`. Do not run the action under `pull_request_target`.

Each call of the CLI is bounded (a composite action has no `timeout-minutes` of its own): 15 minutes for reading,
30 for the starts of `deploy: true`. `DEPLOYS_ACTION_TIMEOUT` (seconds) in the job's `env:` sets another limit. The run's
summary lists what started, with its link, and what failed to start.

With `deploy: true`, write `true` and `false` in lower case. Any other value of `dry-run`, `when-green`, `strict` or
`by-rules` (such as `yes` or `True`) fails the step, and nothing is deployed.

| Output | |
|---|---|
| `cost-label` | The cost label set with `cost-label: true` (like `deploy-cost: <$1`), or empty. |
| `count` | How many projects have changes. |
| `names` | Their names, comma-separated. |
| `projects` | The JSON array from `deploys changed --json`. |
| `started`, `failed` | How many deploys were started, and how many failed to start. |
| `started-json` | With `deploy: true`: the started deploys as a JSON array of `{platform, name, id, url}` (`url` may be `null`), for a PR comment, a smoke test or a Slack step. |
| `plan` | With `deploy: dry-run`: what would be started, a JSON array of `{platform, name, action}` from `deploys deploy-changed --json`. Nothing was started. |
| `deployed` | `true` when every start succeeded and every state could be read. Otherwise the step fails, after writing the outputs. |
| `risk`, `risky` | The highest risk of what waits (`green`, `yellow`, `red`; empty when nothing was compared), and the projects that are yellow or red. |
| `unchecked` | The projects with changes whose risk was not checked. |
| `states` | With `wait`: JSON, project name to `ready`, `failed`, `timeout` or `unknown` (the platform could not be asked). |
| `skipped` | With `only-changed`: `true` when nothing waits, so later steps can skip their work. |
| `failed-builds`, `live` | With `wait`: the projects whose build failed, and `true` when every build went live in time. |

As a gate on pull requests or before a scheduled deploy, `fail-on-risk: red` turns a red risk into
a failed check, so a migration or a lockfile change gets a look first. `max-cost: 5` does the same
for the estimated cost of the next deploy.

On a pull request, `dry-run: true` with `comment-on-pr: true` shows the plan as a comment and starts
nothing; see `examples/pr-plan-comment.yml`. To answer only when asked, `examples/pr-command.yml` writes
the same comment when someone with write access comments `/deploy-center plan`.

The two-person rule in the pull request: `examples/team-approval.yml` keeps one comment with what a production deploy of
the project still needs (`deploys team ask <project> --json`: approvals needed and given). It approves and deploys nothing.

`plan` feeds an approval step: run the action with `deploy: dry-run`, show `steps.<id>.outputs.plan`
in a job summary or a message, and let a second job with `environment:` (required reviewers) run
the real `deploy: true`.

The outputs `count`, `names` and `projects` still list every changed project the tokens see; only
the deploy is limited to `repo`. How: every other project goes into `ignored.json` of the run's own
config folder (in `RUNNER_TEMP`, gone after the job), and `deploy-changed --json` is asked first what
it would start. The step fails and starts nothing when the project list cannot be read, when a name
exists in this repo and in another one (deploying it would start both), or when anything outside
`repo` would still be started.

Each step also writes a short summary to the job page. When some project's state cannot be read,
the step warns and leaves that project out. It is never counted as up to date.

The example [examples/deploy-on-marker.yml](examples/deploy-on-marker.yml) deploys only when the
last commit of a push starts with `[deploy]`, or when someone runs the workflow by hand and ticks the box.
For a time-based deploy, see [../../examples/daily-deploy.yml](../../examples/daily-deploy.yml).

Not tested yet: a run on GitHub's runners against real accounts. The steps' scripts are tested
locally with a stand-in `deploys` (`integrations/tests/run.sh`); see the table in
[../README.md](../README.md#what-is-tested-and-what-is-not).
