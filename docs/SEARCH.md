# Search and saved searches

The search field above the list filters projects as you type. It looks at names, repos, notes, branch and commit text. While you search, the field shows how many rows match ("3/41").

A shorter walk-through with examples: [Search many projects with operators](https://deploycenter.app/guides/search-many-projects-with-operators/).

## Operators

Put operators next to ordinary words. Everything that is not an operator is searched as text.

| Operator | Shows |
| --- | --- |
| `is:failed` | projects whose last build failed |
| `is:waiting` | projects with commits waiting to go live |
| `is:running` | projects building or deploying right now |
| `is:stale` | projects whose oldest waiting commit is older than the reminder's days in Settings (7 without one) |
| `age:>3d` | the same with your own number of days |
| `is:migration` | waiting projects whose changes touch database migrations |
| `is:pinned` | pinned projects |
| `is:auto` | projects the host deploys on every push (auto-deploy on) |
| `has:note` | projects with a note of yours |
| `color:red` | projects you marked with that color |
| `branch:dev` | projects whose production branch contains the text |
| `pr:42` (or `pr:#42`) | projects where pull request 42 waits, or that one of their deploys took live |
| `host:render` (or `platform:render`) | only one host; the name is the CLI name of the platform, such as `vercel` or `render` |
| `repo:my-repo` | projects of one repo |

Examples (made-up names):

```text
is:failed host:render        failed Render services
is:waiting repo:my-shop      what waits in one repo
is:failed checkout           failed projects that mention "checkout"
```

An operator with an unknown host name is searched as plain text. A word in double quotes is never an operator: `"is:failed"` looks for that text, and `"my app"` is one phrase. A word that looks like a mistyped operator (`is:faild`) gets a "Did you mean is:failed?" button under the field. In demo mode, repo and branch names cannot be searched.

In the iPhone app, `is:vulnerable` (German `ist:verwundbar`) shows projects whose repository has open critical or high Dependabot alerts. The phone reads them from GitHub only while the search has this term, with a token that may read Dependabot alerts. Repositories it cannot read are left out, also by `-is:vulnerable`, and a line above the list says how many.

## Saved searches

The bookmark button next to the field keeps the current search, such as `is:failed host:render`. Click a saved search to run it again, or remove it. A saved search is only text on this Mac; running it never deploys anything.

## Repo groups

Projects that share a repo sit under one repo header. Click a header to fold it (the state is remembered). A header counts its failed projects and offers **Tick N failed** next to **Tick N waiting** when only some failed. **More → Collapse all repo groups** and **Expand all repo groups** do all headers at once.

## In the command palette

The command palette has **Failed only (on/off)** and one line per saved search. A line fills the search box; nothing runs. Option-Command-F does the same as **Failed only**. Right-click a repo header for **Show only this repo**, which fills the search with `repo:name`.

## Searching the logs

The command palette has **Search the logs of failed projects**: one search over the logs of every failed project. Without a search text it groups the failures by the same error line, so ten projects that fail the same way show up as one group. It only reads.

## Merged fixes

When an [Autofix](AUTOFIX.md) pull request is merged, its row stands out until the fix is live. **More → Tick the N merged fixes** ticks all of them. It only ticks; deploying still needs your click.

## Copy the list

**More → Copy list of waiting projects** puts a Markdown list of what waits to go live on the clipboard. In demo mode the names are masked.
