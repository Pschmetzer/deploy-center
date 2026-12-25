# GitLab as a source

Deploy Center counts what is merged but not live: the commits between the live commit and the
branch, the merge requests among them, and the merge requests still open. For a project whose
repo is on GitLab (gitlab.com or your own GitLab) it now reads GitLab for this, the same way it
reads GitHub. The app needs no change: `vercel json`, `render json`, `changed --json` and
`details` give the same fields for both.

A shorter walk-through with examples: [Projects on GitLab: what waits, and its merge requests](https://deploycenter.app/guides/projects-that-deploy-from-gitlab/).

## Set up

Either of these works. With both, glab is used.

**glab** (the GitLab CLI):

```bash
brew install glab
```

```bash
glab auth login
```

For a self-managed GitLab, log in with `glab auth login --hostname git.example.com`.

**A token**, without glab: a personal access token with the `read_api` scope, kept in the
macOS keychain. It is tried on `GITLAB_HOST` first and saved only when GitLab takes it:

```bash
pbpaste | deploys gitlab set-token     # deploys gitlab forget-token removes it
```

`GITLAB_TOKEN` still works and wins over the keychain (for CI or Linux), but it puts the token in
plain text in your shell profile.

For a self-managed GitLab, also say where it is:

```bash
export GITLAB_HOST=git.example.com
```

The token is sent only to `GITLAB_HOST` (gitlab.com when unset), never to another host a repo URL
names, and it goes to curl on stdin, so it never shows in the process list. The app starts the
script itself and takes only `PATH` from your login shell, so `GITLAB_HOST` and `GITLAB_TOKEN` from your shell
profile do not reach it: in the app, use glab, whose login is stored by glab itself. `deploys` in a terminal reads
the variables from your shell as usual.

A second self-managed GitLab needs a token of its own. Without glab, save it in the keychain under
the host's name (the command asks for it, so it is not in your shell history); it goes to that host only:

```bash
security add-generic-password -a "$USER" -s deploy-center-gitlab:git.example.org -w
```

After a `429` the request waits as long as GitLab says (`Retry-After`, at most a minute).

Check it:

```bash
deploys doctor
```

`gitlabCli` says whether glab is installed, `gitlabLoggedIn` whether glab is logged in to
`GITLAB_HOST` or `GITLAB_TOKEN` is accepted there. `deploys where` shows the GitLab user.

## Which repos count as GitLab

Each platform says where a project deploys from. Vercel's Git link has a type (`github`,
`gitlab`); Render gives the repo URL. In the JSON, `.repo` is:

| Repo | `.repo` |
|---|---|
| GitHub | `owner/name`, as before |
| gitlab.com | `gitlab.com/group/subgroup/name` |
| Self-managed GitLab | `git.example.com/group/name` |

A host is GitLab when it is `gitlab.com`, the host in `GITLAB_HOST`, one listed in
`DEPLOYS_GITLAB_HOSTS` (several hosts, spaces between), or has `gitlab` in its name. Any other
host (Gitea, Bitbucket Data Center, ...) is neither: those projects stay "branch head unknown", as before.
Repos on bitbucket.org are read too (below).

## What is read

All reads go to `https://<host>/api/v4/projects/<group%2Fname>/`, through `glab api --hostname <host>`
or curl.

| What | GitLab API | Same as on GitHub |
|---|---|---|
| Branch head | `repository/commits/<branch>` | `repos/…/commits/<branch>` |
| Commits waiting | `repository/compare?from=<live>&to=<branch>` | `compare/<live>...<branch>` |
| Ahead, behind, diverged | `repository/merge_base` of both; when live is not an ancestor, the comparison the other way gives `behindBy` | `status`, `behind_by` |
| Merged MRs in that range | `See merge request group/name!12` or `(!12)` in the message; for up to 10 commits without one, `repository/commits/<sha>/merge_requests` (merged only). Each MR is counted once. | `(#12)`, `Merge pull request #12`, `commits/<sha>/pulls` |
| Open MRs | `merge_requests?state=opened&per_page=100`; drafts from `draft`, bots by name (Renovate, Dependabot, `project_…_bot`, `…-bot`) | `pulls?state=open` |
| Details: commits and authors | the comparison: `author_name`, `committed_date`, `web_url` | `author.login`, `commit.committer.date` |
| Details: files and lines | the comparison's `diffs`; `+` and `-` lines counted | `files[].additions`, `deletions` |
| Details: CI of the branch head | `repository/commits/<sha>/statuses`: one per job; `failed`/`canceled` failed, `running`/`pending`/`created` running | check runs |

## Differences from GitHub

- **Cache.** As gh does for GitHub, comparisons and the list of open MRs are kept for five minutes
  (`<config>/cache/gitlab-api`, only you can read it), and a commit asked for by its full sha for a day, so a
  second reload costs few requests. `DEPLOYS_GITLAB_CACHE_SECS=0` asks GitLab every time. Branch heads,
  approvals and pipelines are never cached.
- **No budget of its own.** GitLab has no hourly budget like GitHub's. The one check that exists
  is GitHub's: when fewer than 300 GitHub requests are left in the hour, a reload reads only the
  branch heads, for GitLab repos too.
- **Never a floor.** GitHub lists at most 250 commits of a comparison; GitLab lists them all, so
  `pendingPartial` is always false.
- **Open MRs in the details have no CI state** (`ci: "none"`): GitLab's list of merge requests
  does not carry their pipelines, and asking for each one would cost a call per MR.
- **Bots** are told by name, since GitLab marks few users as bots in these answers.
- `.gitlab-ci.yml` counts as a risky file in the details, next to `.github/workflows/`.
- `deploys triggers` reads `.gitlab-ci.yml` on the default branch; files it includes are not followed.

## Approvals (two-person rule)

`approvals` (docs/TEAM.md) works for a GitLab repo too: name it as the project's repo (`gitlab.com/group/name`, in
`overrides.json` or in a team file in a GitHub repo), or let Deploy Center take the GitLab link Vercel names.
`deploys team ask` and the deploy read the merge requests of the branch's head:

- an approval of a merge request, or the label `deploy-approved-by:<username>` added by that user on the merge request or
  on an open issue that names the commit (12 characters);
- not yours, not the merge request author's, not a bot's, and only from members with Developer or higher;
- `dismissStale`: only approvals given after the newest push; `approvalComment`: only with a written comment there;
  `blockOnChangesRequested`: a reviewer who asked for changes (GitLab 17 or newer);
- GitLab's approvals carry no time, so it is that of the "approved this merge request" note (`approvalsValidHours`).

What cannot be read stops the deploy. `requireCodeOwner` is not checked for GitLab yet and stops it too. The team file
itself is read from GitHub only, and the iPhone app counts approvals on GitHub only.

## Vercel projects on GitLab

Turning auto-deploy off (`deploys vercel autodeploy-off`) remembers a GitLab link as
`{"type":"gitlab","repo":"gitlab.com/group/name","projectId":…,"ref":…}`, and
`deploys vercel deploy` then sends Vercel a GitLab `gitSource` with that project id. For a
project disconnected before, say where it deploys from:

```bash
deploys vercel map web gitlab.com/group/name main
```

This looks up the project id on GitLab, so glab or `GITLAB_TOKEN` must work for that host.

## Without lib/githost.sh

The GitLab code lives in `lib/githost.sh`, next to `deploys` (and inside the app, under
`Contents/Resources/lib/`). An older copy of `deploys` alone, without that folder, still reads
GitHub as before; GitLab projects then stay "branch head unknown".

## Bitbucket Cloud

Repos on bitbucket.org show the branch head, the commits and pull requests that wait, and the risk, like GitLab
repos (`changed`, `list`, `details`, `risk`). Public repos need nothing. For private ones set `BITBUCKET_TOKEN`
(a repository or workspace access token with read access to repositories and pull requests; with an API token of
your account also set `BITBUCKET_EMAIL`), or save it: `pbpaste | deploys bitbucket set-token`.

Not read for Bitbucket: the CI state (shown as unknown), `secrets`, `check` and autofix, and Bitbucket Data
Center. Not checked against a live account: written from the API description and tested with stand-ins.
