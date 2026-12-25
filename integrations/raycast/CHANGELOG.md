# Deploy Center Changelog

## [Initial Version] - {PR_MERGE_DATE}

- **Waiting Deploys**: projects with commits or pull requests that are not live, with the age of the oldest. Deploy (after a confirmation), open the site or dashboard, copy release notes, or show the project in Deploy Center.
- **AI tools**: ask Raycast AI what waits or how the deploys are doing (`@deploy-center`). It can deploy one waiting project after you confirm the project and the commit; if the branch moved since, nothing starts.
- **Search Projects**: every project with its state and every action in one place (deploy, stop a build, the log, a rollback preview, site, dashboard, release notes); what changes something asks first.
- **Deploy Status**: projects that are building, and projects whose newest deploy failed. For a building one: Stop Build (where the host can cancel, after a confirmation). For a failed one: Show Log (the newest build log, secrets masked) and Copy Build Error (the first error block with a short prompt).
- **Deploy Costs**: what the next deploy would start and what it would cost per project, as an estimate. Only reads.
- **Is It Live?**: a commit or pull request (`#42`), per project: live since when, or not yet. Copies the summary or the deploy command; only reads.
- **Site Checks**: DNS, search engines, security headers, redirects, mixed content, cookies, caching, compression, head tags, TLS versions, missing pages, security.txt, images, the sitemap and accessibility of the production sites in one run, with what needs a look. Copies it as Markdown; only reads.
- **Repo Checks**: security alerts, secret and code scanning, branch protection, risky workflows, runtimes, repo hygiene and bot pull requests of the projects' repos in one run (`deploys repo-check`). Copies it as Markdown; only reads.
- **Rollback Preview**: pick a project on a host that can roll back and see the live deploy and the one production would go back to (named by Vercel and Render themselves, a guess from the history elsewhere; previews and failed builds are skipped). **Roll Back Production** asks first, naming that deploy.
- **Deploy All Changed**: shows every project with waiting commits, and deploys exactly those after a confirmation, in one `deploys deploy-changed` run. If the CLI would start a different set by then, nothing starts. After a run the list is read again and "Deploy All" stays off.
- Every platform `deploys` knows, not only Vercel and Render; a name on two platforms is passed as `platform:name` to notes and open.
- A timeout ends the CLI and everything it started. "Not logged in" only from the CLI's errors (an HTTP 401/403), never from a commit text.
- **Snooze…** (Waiting Deploys, Search Projects; ⌘⇧Z): leave a waiting project out for 6 hours to a week (`deploys snooze`), with Undo in the toast. It deploys nothing.
- **Certificates**: the TLS certificate of every project's address with the days it has left, expired and soon-to-expire first. Only reads.
- **Costs**, **Search Journal** and **Guard Status**, and a **Costs Menu Bar** with this month's charges, the deploy freeze and the guard. They only read: nothing starts, rolls back or runs the guard from them.
- The deploy question adds what `deploys preview` knows: risk, a closed deploy window, a hold rule, the budget and your checklist (preference **Show the deploy preview**).
- **Show Waiting Changes** (Waiting Deploys, Search Projects; ⌘⇧W): why a project counts as changed and the commits and files that are not live yet. Reads only.
- **Why Is It Not Live?** (Waiting Deploys, Search Projects for a waiting or failed project; ⌘⇧Y): what holds it back, each with the command that clears it (`deploys why`). Copy Commands copies them; reads only.
- The menu bar counts what waits as Waiting Deploys does: ignored and snoozed projects are left out. Deploy Status marks "changes waiting" the same way; Deploy Status, Deploy Project and Rollback Preview no longer ask GitHub. A commit sum with an unknown count says "12+ commits".
- Waiting Deploys and Deploy Status show the last list at once and read it again in the background.
