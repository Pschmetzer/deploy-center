# Answers for forums

Short, sourced answers to the questions that come up again and again in host forums, on Reddit, in Discord and on Stack Overflow. Each answer says the fix in a sentence or two and links the guide that has the steps, the code and the trade-offs. Use them as they are or shorten them; always keep the link, so the next reader finds the full page.

Rules for answering: say what you tested, never paste a real project name, token or team ID, and say what each command does before you suggest it: `deploys plan`, `deploys list` and `deploys doctor` only read, while `deploys deploy <project>` and anything with `--yes` can start a build or a deploy; add `--dry-run` to look first. The guides are the source of every answer here; if a guide changes, change the answer in the same pull request. Links are to <https://deploycenter.app>.

## Stop the host building on every push

**"Vercel builds every push and my minutes are gone."**
Vercel can stop building in three ways: disconnect the Git repository, set `git.deploymentEnabled` in `vercel.json`, or add an Ignored Build Step. Pick by what you still want from Git. Steps and trade-offs: [Disable Vercel auto-deploy](https://deploycenter.app/guides/disable-vercel-auto-deploy/). A script for the Ignored Build Step, with the pitfalls that make it build anyway: [Vercel's Ignored Build Step](https://deploycenter.app/guides/vercel-ignored-build-step/).

**"How do I turn off auto-deploy on Render?"**
In the service settings, with `autoDeployTrigger: off` in `render.yaml`, or with one PATCH to the Render API. Then deploy by hand or from a deploy hook. [Render: auto-deploy off](https://deploycenter.app/guides/render-auto-deploy-off/).

**"How do I stop Netlify building every push?"**
Use *Stop builds*, or an `ignore` command that lets only build-hook builds through. [Netlify: stop builds](https://deploycenter.app/guides/netlify-stop-builds/).

**"Bots and agents open branches and each one builds a preview."**
Skip the preview build for those branches: [Skip Vercel previews for bots and agents](https://deploycenter.app/guides/skip-vercel-previews-for-bots-and-agents/); for Netlify, Cloudflare and Render: [Skip preview builds for bots](https://deploycenter.app/guides/skip-preview-builds-for-bots-netlify-cloudflare-render/).

**"I turned it off and want it back."** [Turn auto-deploy back on](https://deploycenter.app/guides/turn-auto-deploy-back-on/).

## Cost

**"What does my Vercel bill consist of, and how do I cut it?"**
Find what you pay for first, then build less, then pick the right build machine, then functions, images and bandwidth. [Reduce Vercel costs](https://deploycenter.app/guides/reduce-vercel-costs/); the other hosts: [Reduce build costs on Netlify, Render and Cloudflare](https://deploycenter.app/guides/reduce-build-costs-netlify-render-cloudflare/).

**"How many build minutes does a push start?"** [See how many builds a push starts before you push](https://deploycenter.app/guides/see-how-many-builds-a-push-starts-before-you-push/). The savings Deploy Center claims are explained, with their assumptions, in [SAVINGS.md](SAVINGS.md).

## Something is wrong after a deploy

**"My commit is not live."** One answer lists the usual causes (a snooze, a lock, a deploy window, a failed build, a hold rule, nothing new) with the command that clears each: [Why is my project not live](https://deploycenter.app/guides/why-is-my-project-not-live/). To check a single commit: [Is my commit live yet](https://deploycenter.app/guides/is-my-commit-live-yet/).

**"How do I go back to the last good deployment?"** From the dashboard or the command line, then check the site: [Roll back on Vercel or Render](https://deploycenter.app/guides/roll-back-vercel-render-deployment/); Netlify, Cloudflare, DigitalOcean, Coolify and Amplify: [Roll back on the other hosts](https://deploycenter.app/guides/roll-back-netlify-cloudflare-digitalocean-coolify-amplify/).

**"The build failed and the log is long."** [Read a failed build log quickly](https://deploycenter.app/guides/read-a-failed-build-log-quickly/).

## If the answer is about Deploy Center itself

An error text from the app or from `deploys`: search [TROUBLESHOOTING.md](TROUBLESHOOTING.md) for the words you see; each heading is a message, word for word. A first look at your setup: `deploys doctor`. What the tool reads, stores and sends: [SECURITY-MODEL.md](SECURITY-MODEL.md).

## Keeping this page honest

- Every link goes to a guide or doc that exists; `python3 -I scripts/check-links.py` checks them.
- No answer promises a saving, a speed or a result the guide does not show.
- A host not listed above has no guide yet: see [MISSING-GUIDES.md](MISSING-GUIDES.md) and add it there first.
