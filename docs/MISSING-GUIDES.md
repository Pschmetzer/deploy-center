# Guides that are missing

Questions people search for that no guide on <https://deploycenter.app/guides/> answers yet. Each line is a small contribution task: one short guide in the existing format (answer sentence first, steps, code, trade-offs, FAQ), written from [`examples/guide-template.md`](../examples/guide-template.md) with `python3 scripts/new-guide.py`. Take one, tick the box in your pull request and read [CONTRIBUTING.md](../CONTRIBUTING.md) first: examples use made-up project names, texts are English (add the German twin when you can), in every example, say which commands only read and which start a build or a deploy (`deploys deploy <project>`, anything with `--yes`).

Done when: `python3 -I scripts/check-site.py` and `python3 -I scripts/check-links.py` pass, the guide is in `site/sitemap.xml`, and [ANSWERS.md](ANSWERS.md) links it where it answers a forum question.

- [ ] **Turn off Render pull request previews** (`render-pull-request-previews-off`): the setting in the dashboard and `previews.generation` in `render.yaml`.
- [ ] **Turn off Vercel preview deployments per branch** (`vercel-preview-deployments-per-branch-off`): `git.deploymentEnabled` per branch, and what the Ignored Build Step does instead.
- [ ] **Turn off Netlify deploy previews and branch deploys** (`netlify-deploy-previews-off`): the two settings apart; `netlify-stop-builds` covers only *Stop builds* and `ignore`.
- [ ] **Why does Vercel build my commit twice?** (`vercel-builds-my-commit-twice`): the Git integration plus a GitHub Actions deploy, a second connected project, a push and a pull request event.
- [ ] **Vercel deployment limit reached: what now?** (`vercel-deployment-limit-reached`): what the limit counts, how to see it, how to build less until it resets.
- [ ] **Turn off auto-deploy for all Vercel projects with a shell loop** (`vercel-auto-deploy-off-all-projects`): list the projects, remember the repo, disconnect Git, write the undo script; what `deploys vercel autodeploy-off --all` does underneath.
- [ ] **Dependabot and Renovate without the build bill** (`dependabot-renovate-without-build-costs`): `groups`, a schedule and `automerge` in one page, with config snippets for both tools; the existing bot-branch guide covers only the build step.

How to add one: [GOOD-FIRST-ISSUES.md](GOOD-FIRST-ISSUES.md) (task 10) describes the folder layout, `examples/guide-template.md` is the template.
