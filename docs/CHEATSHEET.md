# Cheat sheet

The commands of a normal week on one page. On the website, print it or save it as a PDF from the browser. Every command: [CLI.md](CLI.md).

## Look (changes nothing)

| Command | What it shows |
| --- | --- |
| `deploys changed` | what is on GitHub but not live, per project |
| `deploys changed --why` | why it waits, and the next step |
| `deploys plan` | what a deploy of everything would start, and an estimate |
| `deploys status` | what runs, what failed, what is live |
| `deploys history <project>` | its last deploys |
| `deploys risk <project>` | migrations, env files and lockfiles in what waits |
| `deploys notes <project>` | release notes of what waits |
| `deploys open <project>` | its site (`--dashboard`, `--repo`) |

## Deploy

| Command | What it does |
| --- | --- |
| `deploys deploy <project> --wait` | one project, and follows it until it is live |
| `deploys deploy-changed` | lists what it would deploy; starts nothing |
| `deploys deploy-changed --yes --when-green` | everything that changed and whose CI passed |
| `deploys cancel <project>` | stops a build that runs |
| `deploys rollback <project> --dry-run` | names the deploy it would go back to; without `--dry-run` it goes back |

## When something is red

| Command | What it does |
| --- | --- |
| `deploys logs <project> --errors` | the part around the first error |
| `deploys failing` | every project whose newest build failed |
| `deploys doctor --text` | your tools, logins and keys |
| `deploys env-diff <project>` | variable names in production that preview lacks, and the other way |

## Auto-deploy and closed times

| Command | What it does |
| --- | --- |
| `deploys vercel autodeploy-off --all` | pushes no longer build (also `render`) |
| `deploys vercel autodeploy-on <project>` | back on for one project |
| `deploys guard schedule on` | turns it off again wherever it comes back |
| `deploys freeze add fri 15:00` | no deploys from Friday 15:00 |

## With every command

`--json` for scripts, `deploys help <command>` for its options, `deploys exit-codes` for what an exit code means.
