# Guides that are missing

Questions people search for that no guide on <https://deploycenter.app/guides/> answers yet. Each line is a small contribution task: one short guide in the existing format (answer sentence first, steps, code, trade-offs, FAQ), written from [`examples/guide-template.md`](../examples/guide-template.md) with `python3 scripts/new-guide.py`. Take one, tick the box in your pull request and read [CONTRIBUTING.md](../CONTRIBUTING.md) first: examples use made-up project names, texts are English (add the German twin when you can), in every example, say which commands only read and which start a build or a deploy (`deploys deploy <project>`, anything with `--yes`).

Done when: `python3 -I scripts/check-site.py` and `python3 -I scripts/check-links.py` pass, the guide is in `site/sitemap.xml`, and [ANSWERS.md](ANSWERS.md) links it where it answers a forum question.

- [x] **Turn off Render pull request previews**: <https://deploycenter.app/guides/turn-off-render-pull-request-previews/>
- [x] **Turn off Vercel preview deployments per branch**: <https://deploycenter.app/guides/turn-off-vercel-preview-deployments-per-branch/>
- [x] **Turn off Netlify deploy previews and branch deploys**: <https://deploycenter.app/guides/turn-off-netlify-deploy-previews-and-branch-deploys/>
- [x] **Why does Vercel build my commit twice?**: <https://deploycenter.app/guides/why-does-vercel-build-my-commit-twice/>
- [x] **Vercel deployment limit reached: what now?**: <https://deploycenter.app/guides/vercel-deployment-limit-reached/>
- [x] **Turn off auto-deploy for all Vercel projects with a shell loop**: <https://deploycenter.app/guides/turn-off-auto-deploy-for-all-vercel-projects-with-a-script/>
- [x] **Dependabot and Renovate without the build bill**: <https://deploycenter.app/guides/dependabot-and-renovate-fewer-preview-builds/>

How to add one: [GOOD-FIRST-ISSUES.md](GOOD-FIRST-ISSUES.md) (task 10) describes the folder layout, `examples/guide-template.md` is the template.
