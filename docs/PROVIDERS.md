# Providers: adding a platform

Each platform `deploys` can deploy to is one file: `providers/<p>.sh`. Today these are
`vercel.sh` and `render.sh` (on by default), and `netlify.sh`, `cloudflare.sh`, `workers.sh` (Cloudflare Workers Builds, with Cloudflare's token), `argocd.sh`, `amplify.sh`,
`digitalocean.sh`, `coolify.sh`, `fly.sh`, `railway.sh`, `heroku.sh`, `firebase.sh`, `ghpages.sh` (GitHub Pages, deployed by a workflow dispatch), `deno.sh` (Deno Deploy: apps, revisions, logs and cancel; it starts nothing), `koyeb.sh` (Koyeb, a redeploy of the service), `northflank.sh` (Northflank, a build of the service's branch), `scalingo.sh` (Scalingo, a deployment of the linked branch), `azureswa.sh` (Azure Static Web Apps, read-only), `cloudrun.sh` (Cloud Run, a redeploy of the latest revision), `clevercloud.sh` (Clever Cloud, a deployment of the application), `platformsh.sh` (Platform.sh / Upsun, a redeploy of the production environment) and `hook.sh` (a generic deploy hook), each off until turned on
(`ls providers` is the list). `deploys` sources every `providers/*.sh` at start. There is no
list to edit to load it: adding the file adds the provider, and its id is the file name without `.sh`.
The shared commands (`changed`, `deploy-changed`, `status`, `watch`, `logs`, `open`, `explain`,
`doctor`, `where`, `list`) call only the functions below. Other parts of the repository still keep
their own lists of hosts: see the [checklist](#checklist-for-a-new-provider).

The script finds the folder next to itself, following symlinks (a `~/bin/deploys` link keeps
working). `DEPLOYS_DIR` overrides this; the Docker image sets it to `/usr/local/lib/deploys`.
`build.sh` copies `providers/` into the app's `Contents/Resources/`.

## On and off

Vercel and Render are on by default. Every other provider is off until someone turns it on:

```bash
deploys providers enable netlify
```

```bash
deploys providers disable render
```

The choice is stored in `${DEPLOYS_CONFIG:-~/.config/deploys}/providers.json` as
`{"enabled":["netlify","render","vercel"]}`. Without that file (or with one that cannot be read),
the defaults apply: the providers whose `_meta` says `"defaultOn":true`. Only Vercel and Render
may say that, so a new provider adds nothing to anyone's window until it is turned on.

`list`, `changed`, `status`, `deploy-changed` and name lookups touch only providers that are
**on and ready**. A provider that is off is never called and never asked for a key. Even
`deploys providers --json` does not ask it whether it is set up (`"ready": null`). A command
addressed to it directly (`deploys netlify json`) is refused with the line that turns it on.
A Vercel or Render user who never runs `enable` sees exactly what they saw before.

`deploys providers --json` lists every provider: its `_meta` plus `enabled` and `ready`. The app
shows tabs only for the enabled ones, and a switch in Settings for the others.

## The functions

`<p>` is the provider id. Every function is required (`tests/providers/contract.sh` checks that
they exist). Where a capability is `false` in `_meta`, the function still exists and calls
`die "<label> cannot …"` without sending anything. A host whose API can start nothing at all
(Azure Static Web Apps) says `"deploy":false` in `caps`; `_deploy_json` then refuses like the others.

| Function | Prints / does |
|---|---|
| `<p>_meta` | One JSON object: `{id, label, noun, deployMeans, defaultOn, keyEnv:[…], keychain, caps:{off, sha, cancel, rollback, logs, preview}}`. `noun` is what one item is called ("project", "service"), used in usage lines and errors. `deployMeans` (required, unless `caps.deploy` is false) says what `deploy` does: `build` (new code from the repository is built or synced), `rebuild` (what is already defined or deployed there is built again: Koyeb, Deno Deploy), `restart` (what is already there runs again, nothing is built: Fly.io, Heroku, Cloud Run, Platform.sh) or `release` (an existing version is made live: Firebase Hosting). `deploy --dry-run`, its `--json` and the integrations show it; a provider that is not `build` also says so on stderr when it starts. **One line, written with `printf`, not jq**: `deploys` greps it (`meta_flag`, `meta_str`, `key_of`), also where jq is missing. `contract.sh` checks that it is one valid line. Extra keys are allowed: Cloudflare and Amplify add `name`, `default`, `billing`, `needs`, `profileEnv`; `auth` says how Vercel logs in; `runtimeLogs` and `onDryRun` are flags `deploys` reads. |
| `<p>_ready` | Exit 0 when this Mac is set up for it (a key, a CLI login). Never prints a key. |
| `<p>_json` | A JSON array, one entry per project (fields below), sorted by name. No GitHub calls: the core adds branch heads and `changed`. |
| `<p>_has <name>` | Exit 0 and **print the id** (what the other functions take) when a project of that name (or id) exists: `lookup` uses that output, so a `_has` that only sets the exit code breaks `deploys deploy p:name`. Example: `netlify_has shop` prints `site-shop`. Exit 1 when there is none; Vercel exits 2 when it could not be asked. |
| `<p>_off <id>\|--all` | Turn auto-deploy on push off. Print one line per project. `--all`: every project, one failure does not stop the rest, the exit code counts them. (Amplify's `--all` means "the other branches too"; `deploys amplify off --all` is per app.) |
| `<p>_deploy_json <id> [--sha S] [--preview]` | Start a deploy; print `{id, url, state, phase}` (`url` may be null). Take the start lock with `start_lock "<p>-<id>"`. |
| `<p>_status <id> <deployId>` | **One TSV line**, `deployId<TAB>phase<TAB>rawState`, of one deploy (for example `d-shop-3<TAB>ready<TAB>ready`), never JSON: `watch` reads the first line only, and a `{` there used to loop for ever. A JSON variant for people is `<p>_cli_status`. |
| `<p>_latest <id> [--preview]` | The same line for the newest deploy (production, or any target with `--preview`); `none<TAB><TAB>none` when there is none (not an error: `watch` says "no deploy"). |
| `<p>_cancel <id> <deployId>` | Cancel; print `{id, state, phase}` (a `message` for people may come along). A `deployId` that goes into an API path is checked first (letters, digits, `-`, `_`): `deploys cancel <name> <id>` checks only the name, and `../x` must never reach a POST. `contract.sh` tries `../x` and `a/b?c` on `_cancel`, `_status` and `_cli_status`. |
| `<p>_rollback <id>` | Production back to the deploy that was live before; print `{id, state}` (and `phase`, `message`). The app reads it from `deploys <p> rollback <id> --yes`, so no `_cli_rollback` with prose. |
| `<p>_rollback_target <id>` | Optional, reads only: the deploy `_rollback` would go back to, `{id, sha, createdAt (epoch seconds), wasLive, liveId}`; `deploys rollback <p> --dry-run` shows it. Let `_rollback` call it, so the two never pick different deploys. Without it the dry run shows the last deploys instead. Vercel, Render, Netlify, Cloudflare Pages, Amplify, Coolify, Heroku, Railway and Firebase Hosting have it (Amplify and Coolify rebuild or redeploy that deploy's commit). |
| `<p>_logs <id> <lines> [deployId]` | The end of a build log, plain text. All three positional: `deploys logs` passes an empty `deployId` for the newest. A provider whose `_meta` says `"runtimeLogs":true` (Vercel, Render, Coolify) takes `--runtime` in the third place for the running app's own log instead. |
| `<p>_env_names <id>` | Optional, reads only: `[{key, targets}]` of the project's environment variable names, never a value (take only the key inside the same jq pipe as the request). `env-check` uses it (Vercel, Render). A host with one environment and no preview also defines `<p>_env_single`, so `env-diff` does not compare it with a preview that does not exist. |
| `<p>_url <id> [--dashboard]` | The site's address, or the project's page at the platform. |
| `<p>_set_key` | Read a key from stdin, try it, save it in the keychain as `deploy-center-<p>`. |
| `<p>_doctor` | One JSON object of checks (`{"<p>Key":true, …}`). Its fields join `deploys doctor`. Prefer `printf`; a provider whose checks carry free text (an error line) may build it with `jq -n` for the escaping (Netlify, Cloudflare, Amplify, Coolify, DigitalOcean do), and then `doctor` without jq loses only its fields. Providers with `"provider"` in it also give `expiresAt` (Unix seconds, when the key ends) and `rateLimit` (`{remaining, resetAt}`, Unix seconds) from the call the doctor makes anyway, `null` where the platform does not say (below). |

Optional flag `--no-cache` on `<p>_deploy_json`: build without the host's cache (Render `clearCache`, Netlify `clear_cache=true` on the hook, DigitalOcean `force_build`, Coolify `force=true`). A host that cannot refuses it with `die` before sending anything; never ignore it silently.

Optional: `<p>_pin <id>` for a provider that needs calls to find a project (Amplify): the id `_status` and `_latest`
can use without looking it up again. `deploys watch` asks for it once.

Optional: `<p>_where` (lines for `deploys where`), `<p>_history <id> <n>` (a table for
`deploys history`, header `WHEN (UTC)  STATE  COMMIT  TRIGGER  TOOK` and `-` for what the host does not say; every
provider but Fly.io and the hook has one), `<p>_usage <argc> <verb>` (usage lines for verbs with more arguments), and
`<p>_cli_<verb>` for a command people type whose output is not the contract's. For example,
`vercel_cli_status` keeps the JSON that `deploys vercel status <id>` always printed, and
`<p>_cli_status` / `<p>_cli_latest` do the same for Netlify, Cloudflare, Amplify, DigitalOcean
and Coolify (their `_status_json` / `_latest_json`).
`vercel_on` and `render_on` (`deploys vercel|render autodeploy-on <p>|--all`) take `--dry-run`:
they only read and print what they would switch back on, one line each, or with `--json`
`{provider, dryRun:true, items:[{name, id, action:"on"|"skip"|"already", reason}], on, skipped}`
(FEA-110, for "turn everything back on" in docs/UNINSTALL.md). The flag goes after the target
(`autodeploy-on --all --dry-run`: `deploys` checks the third word as a name). Their `_meta` says
`"onDryRun":true`; a caller checks that first, because an older provider ignores `--dry-run` and
really switches everything on.
`<p>_env_values <id> <production|preview>` (Vercel, Render; optional) prints `{vars:[{key, value}], unreadable:[key]}` for `deploys env pull`; values go from pipe to pipe, never into an argument. `<p>_env_targets <id>` and `<p>_env_set <id> <file>` (Vercel; optional) are what `deploys env push` needs: `[{key, type, branch, targets}]`, and creating or updating the `[{key, value, type, target}]` of the file.

`<p>_previews <id>` and `<p>_preview_delete <id> <deployId>` (Vercel, Netlify, Cloudflare Pages; optional) are what `deploys prune` needs: `[{id, createdAt, url, branch, protected}]` of the finished preview deployments, never production; delete exits 0, 3 (left alone: in use) or 1.

`<p>_env_ages <id>` (Vercel; optional) prints `[{key, targets, type, updatedAt, createdAt}]` (Unix seconds) of the project's environment variables for `deploys env-age`. Names and dates only: the function keeps just these fields in the same pipe as the request, so a value never leaves it.
`<p>_cli_previews <id>` (Vercel, Netlify, Cloudflare, Firebase preview channels, Render preview instances; optional) prints `[{id, pr, branch, url, phase, at, …}]`: the newest preview deployment per pull request, or per branch where the host names no PR. It only reads, and the host does not say whether a PR is still open.
Platform extras that are not part of the contract stay where they are: `vercel unpause` (resume a paused project; asks first), `vercel promote` (a finished build that is not live yet, `readySubstate` STAGED; asks first and warns when a Deployment Check has not passed; `watch` waits for running checks), `vercel map`,
`vercel team`, `costs`, `triggers`.

### Key end and rate limit in the doctor

| Provider | `expiresAt` | `rateLimit` |
|---|---|---|
| Cloudflare | `expires_on` of `GET /user/tokens/verify` (only a token with an end date) | `Ratelimit: "default";r=…;t=…` (`resetAt` = now + t) |
| Netlify | null (the API does not say) | `X-RateLimit-Remaining`, `X-RateLimit-Reset` of `GET /user` |
| DigitalOcean | null | `ratelimit-remaining`, `ratelimit-reset` of `GET /v2/account` (per hour) |
| Coolify | null | `X-RateLimit-Remaining`; `resetAt` null (Laravel sends a reset only with a 429) |
| Amplify | null (an SSO session end would need the credentials read out) | null |
| Fly.io, Railway, Firebase Hosting, Deno Deploy, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh | null | null (the API sends neither in a form read here) |
| Scalingo | null | null |
| Heroku | null | `RateLimit-Remaining` (`resetAt` null: Heroku sends no reset) |
| GitHub Pages | null | `resources.core` of `GET /rate_limit` (`remaining`, `reset`) |
| Vercel, Render, Hook | left out: their fields also join the top level of `deploys doctor` | left out |

The headers come from the provider's own curl code (`<P>_HEADERS=<file>` makes `<p>_call` keep
them; `http_call` does not), and `tests/fixtures/ratelimit/` holds header files for the parsers.

### Shared helpers

`deploys` defines `die`, `mtime`, `b64d`, `start_lock`, `key_of` and `CONFIG_DIR` before it
sources the providers, and they use those. A provider that its own tests source alone defines
a stand-in behind `declare -F die >/dev/null || die() { … }`, so the one in `deploys` always wins
(`tests/providers/contract.sh` fails on a `<p>_die`, `<p>_mtime` or `<p>_lock` copy).

### HTTP calls

A provider that talks to an HTTP API with a bearer key uses `http_call` from `lib/http.sh` when
`deploys` has loaded it (`declare -F http_call`), with `HTTP_AUTH` and `HTTP_FIX` as locals,
and its own curl code otherwise (the file run on its own). The key goes to curl on stdin either
way. Today Coolify, DigitalOcean (calls without a body), Cloudflare (JSON calls), Fly.io, Deno Deploy, Koyeb,
Northflank, Scalingo, Clever Cloud, Platform.sh (its token exchange has its own curl code), Firebase Hosting and GitHub Pages do this. Heroku, Railway, Netlify and Render have their own curl code
for every call, and DigitalOcean (calls with a body) and Cloudflare (form uploads) for those (below). All of it asks
for `https` only (`--proto =https --proto-redir =https`; Coolify, which may run on plain http on purpose, excepted), sends `deploy-center-cli` as its name, and removes its
temporary files when Ctrl-C or `kill` ends a call.
They keep their own code where `http_call` would lose something:

- a request body that may hold env values (DigitalOcean specs; both ways write it to a 0600 file, never an argument);
- a form upload (Cloudflare `--form-string`);
- `Retry-After` and other response headers (Render, Netlify, and the doctors' rate limits);
- a call without the key (Netlify build hooks).

`<p>_call`'s promise stays the same: Coolify and DigitalOcean return 1 with the reason on
stderr (without `Error:`), Cloudflare ends the command. `tests/fixtures/http/stub.sh` gives the
provider tests an `http_call` (the real one when `lib/http.sh` is there).

A list that comes in pages is read with `http_paginate <page|link|cursor> <path> <call…>` (`lib/http.sh`), which
runs `<call…> GET <path>` for each page and prints one array. It fails on a pointer that does not move, on more than
100 pages and on an answer that is not a list, and in `link` mode it never follows an address on another host. The
comment above the function names its settings; `deno_projects` is an example.

### Capabilities and rate limits

A capability that `_meta.caps` reports as `false` must end in `die "<host> cannot <thing>"` **without
any API call** (the contract tests may put a stub `curl` in front that must not be called).
`deploys providers --json` shows the capabilities next to each provider.

Which header asks a run to wait, where a provider reads one:

| Provider | Header |
| --- | --- |
| everything on `http_call` (Coolify, DigitalOcean, Cloudflare calls) | `Retry-After`, a number of seconds, at most 60, or an HTTP date (`http_retry_after` in `lib/http.sh`) |
| Render | `Retry-After`, a number of seconds: up to 60 is waited out, more is reported at once (like `http_call`) |
| Railway (queries) | `Retry-After`, the same rule |
| Netlify | `Retry-After`, and `X-RateLimit-Reset` |
| Cloudflare (doctor, remaining calls) | `Ratelimit` (the structured header, `r=` and `t=`) |
| Coolify (doctor, remaining calls) | `X-RateLimit-Remaining`, `X-RateLimit-Reset` (also without `X-`) |

Locks around a provider's own state file are `file_lock` / `file_unlock` (a lock file made with
`set -C`), never `mkdir`: the Rust coreutils of Ubuntu 26.04 answer a second `mkdir` of an
existing folder with success when two run at once.

### Dispatch

`deploys <p> <verb> [args]` runs `<p>_cli_<verb>` if it exists, else `<p>_<verb>` for a contract
verb (`-` becomes `_`, and `autodeploy-off` is `off`). `on` and `autodeploy-on` run `<p>_on`
where the provider has one, and `list` is `json` where it has no `<p>_cli_list`. A verb it does
not have is refused with the list of its commands; `deploys --help` lists them for every
provider that is on, from the same functions (so a provider's own command, like
`cloudflare_cli_selftest`, shows up there by being defined). `<p>_setup_hint` (optional) is the
next step `deploys providers enable <p>` prints while the provider is not set up; `<p>_notice` (optional) is
printed on every enable (a host that is ending). `<p> json` adds the branch heads and the
`changed` rule to `<p>_json`. `--json` turns `<p> list` into `<p> json` and `<p> deploy` into
`<p> deploy-json`. Every older spelling keeps working (`vercel json`, `render deploy-json`, and
`"$0" "$1" deploy-json` from autofix).

### `_json` fields

`{name, id, auto, deployable, paused, repo, ref, domain, url, dashboardUrl, lastAt, lastState,
lastSha, lastMsg, fetchError, phase}`. Every key is present; unknown values are `null`.

- `id`: what the other functions take. For Vercel it is the project name; for Render the `srv-` id.
- `auto`: a push still deploys it (`null`: not known, the platform's own Git connection is not read). `deployable`: this tool can start a deploy (the repo is known).
  Vercel: only a repo written down counts. A project connected to Git without one is `deployable:false`
  with `repoUnknown:true` and is never built from its live link (`deploys vercel map` writes it down).
- `repo` is `owner/name` on GitHub, `ref` the branch. Both are needed for "changed".
- `rootDir` (optional): the folder of a monorepo the project builds from (Vercel's root directory, Render's
  `rootDir`, Netlify's base directory). Where the compared commits list their paths, a project with one counts as
  changed only when a path lies under its folder or under no project's folder of that repo, whatever the host (shared
  code, the lockfile); otherwise it gets `rootUntouched:true` and waits for nothing. Leave it `null` for a project at the top.
- `lastSha`, `lastMsg`: what is live. `lastAt` (Unix seconds): when the live deploy was made on Vercel; on the other
  hosts when the newest attempt was, which the app shows next to its state. `liveAt` (optional, Unix seconds): when
  what is live was made, where the host says (Render, Netlify, Cloudflare, Amplify, Coolify, DigitalOcean); `changed`
  and `idle` read `liveAt` before `lastAt`. `lastState`: the platform's own word for the newest attempt, kept raw for
  display.
- `fetchError`: why the live deploy could not be read. A project with one is never counted as
  changed and never as up to date.
- `phase`: see below. Extra fields (`latestState`, `latestSha`, `type`) are welcome.
- `latestId`: the id of the newest attempt (what `_status` and `_logs` take), `latestSha` its commit where the host
  says. A row with a `phase` has a `latestId` (`contract.sh` checks it; the hook has no ids): the app and autofix
  read them.
- `lastBy`, `lastSource` (optional; Vercel): who started the live deploy (the Vercel user, else the commit author) and how (`git`, `cli`, hook). The app shows them as "Last deployed by".
- `fetchWarn` (optional): something that could not be read but does not make the row wrong
  enough for `fetchError`, for example Amplify's custom domains (the address shown may be the
  default one). The app shows it quietly at the row.
- `triggeredSha` (optional, hook): `lastSha` is then the branch head when the hook fired, not a
  commit seen live (the host may build another one). It still counts the commits since the
  trigger; the app need not call it live. A hook's `phase` is `queued` for `HOOK_QUEUED_SECS`
  (180) after a good trigger, then `ready`; its `_status` line is `ready` at once, since
  `watch` would learn nothing more by waiting.

### Phase

`phase` is one of `queued`, `building`, `ready`, `failed`, `canceled`. It is `null` only when there
is no deploy at all, or the platform answered a state the provider does not know. Each provider
maps its own states. `CHANGED_RULE`, `watch` and `status` read only `phase`; `lastState` stays
raw. A deploy that was replaced before it went live (Render `deactivated`) ends as `canceled`.

### bash 3.2

`deploys` runs under macOS's `/bin/bash` 3.2. There `"${x:-{\}}"` is the text `{\}`, not `{}`:
an empty variable then breaks `--argjson` and with it the whole list. Set the default on a line of
its own and check it (`[ -n "$x" ] || x='{}'`, then `jq -e 'type == "object"'`).
`tests/providers/vercel.sh` fails when that pattern shows up in `providers/` or `lib/githost.sh`.

## Overrides

For tests and unusual setups; none is needed in normal use.

| Variable | What |
|---|---|
| `DEPLOYS_VERCEL_TEAM` | The Vercel team id, instead of the remembered one |
| `DEPLOYS_VERCEL_TIMEOUT` | Seconds one `vercel` call may take (60) |
| `DEPLOYS_VERCEL_ANY_SHA` | `1`: a production `--sha` that GitHub says is not on the remembered branch (a fork, another branch) is deployed anyway; without it, refused (FEA-042) |
| `NETLIFY_API`, `CLOUDFLARE_API_BASE`, `DIGITALOCEAN_API` | Another API address (test servers); `https://` only: anything else is refused and the calls fail without sending the key |
| `DEPLOYS_NETLIFY_POLLS` | How often a Netlify start looks for its new deploy |
| `DEPLOYS_NETLIFY_ACCOUNT` | The Netlify account (team) slug: list only its sites, not those of every team the token can see |
| `DEPLOYS_CLOUDFLARE_SELFTEST_TRIES` | Rounds of the Cloudflare self-test (5 s each) |
| `DEPLOYS_CLOUDFLARE_TOGGLE` | Cloudflare: switch push builds on just for a start |
| `DEPLOYS_CLOUDFLARE_SELFTEST_TTL` | Seconds a Cloudflare self-test counts for its project (30 days) |
| `DEPLOYS_GITLAB_TIMEOUT` | Seconds one `glab api` call may take (60) |
| `DEPLOYS_GITLAB_CURL` | Ask GitLab with curl even when `glab` is there |
| `DEPLOYS_RENDER_NAME_TTL` | Seconds Render keeps service names for lookups (60; 0 = never) |
| `DEPLOYS_RENDER_ANY_SHA` | `1`: `--sha` may name a commit that is not on the service's branch (default: refused) |
| `DEPLOYS_NETLIFY_RULE_TTL` | Seconds between GitHub checks of an unconfirmed Netlify rule (600) |
| `DEPLOYS_AMPLIFY_PARALLEL` | Amplify apps read at once in a list (4) |
| `DEPLOYS_AMPLIFY_LOG_BYTES` | Bytes read from the end of each Amplify log step (262144) |
| `DEPLOYS_HOOK_STORE` | `keychain` or `file`: where hook URLs are kept (file: tests, Linux) |
| `FLY_API`, `RAILWAY_API`, `HEROKU_API`, `FIREBASE_API`, `GHPAGES_API`, `DENO_API`, `KOYEB_API`, `NORTHFLANK_API`, `SCALINGO_API`, `SCALINGO_AUTH`, `AZURESWA_API`, `CLOUDRUN_API`, `CLEVERCLOUD_API`, `PLATFORMSH_API`, `PLATFORMSH_AUTH` | Another API address (test servers); `https://` only, like the three above |
| `DENO_DEPLOY_ORG` | The Deno Deploy organization id (or `{"org":"<id>"}` in `deno.json` in the config folder) |
| `FLY_ORG`, `FIREBASE_PROJECT` | The Fly.io organization (default `personal`) and the Firebase project whose sites are listed |
| `AZURE_SUBSCRIPTION_ID` | The Azure subscription whose static web apps are listed (or `{"subscription":"<id>"}` in `azureswa.json` in the config folder) |
| `CLOUDRUN_PROJECT`, `CLOUDRUN_REGIONS` | The Google Cloud project and the regions (spaces or commas) whose Cloud Run services are listed (or `project` and `regions` in `cloudrun.json`) |
| `DEPLOYS_GHPAGES_SITES` | GitHub Pages sites, `owner/repo[:workflow.yml[@branch]]` separated by spaces (or `deploys ghpages add`) |
| `DEPLOYS_RAILWAY_POLLS`, `DEPLOYS_GHPAGES_POLLS` | How often a Railway redeploy or a GitHub workflow dispatch looks for its new deployment or run (5, 6) |

## Hosts whose API cannot build

Not every platform lets an API start a build from a commit. The providers for such hosts say what
"deploy" means in their `_meta` caps and their page, and refuse the rest before anything is sent
(`die "<label> cannot …"`, which `contract.sh` checks):

| Provider | `deploy` is | Refused |
|---|---|---|
| `fly` | a restart of the started machines on their current image (a start of the stopped ones when none runs); `--group <process group>` limits it to one group, `FLY_WAIT_SECS` (1 to 600, default 60) is how long each machine may take to start again; a started machine with a critical health check counts as failed | `--sha`, `--preview`, `--no-cache`, `off`, `cancel`, `rollback`, `logs` |
| `railway` | `serviceInstanceDeployV2` of the branch's newest commit (or `--sha`); a redeploy of the newest deployment when the service has no repository | `--preview`, `--no-cache`, `off` |
| `heroku` | a restart of the dynos (a deploy id is a release id; `status` also looks at the dynos) | `--sha`, `--preview`, `--no-cache`, `off`, `cancel` |
| `firebase` | releasing the newest finished version that is newer than the live one and was live before | `--sha`, `--preview`, `--no-cache`, `off`, `cancel`, `logs` |
| `koyeb` | a redeploy of the service with its current definition | `--sha`, `--preview`, `--no-cache`, `off`, `rollback` (`cancel` stops a deployment that is still being made; `logs` reads the build log, `--runtime` the service log) |
| `northflank` | a build of the service's branch (or `--sha`); an image-only service has no build | `--preview`, `--no-cache`, `off`, `rollback` (`cancel` aborts a build that is still running; `logs` reads the build log) |
| `clevercloud` | a deployment of the commit Clever Cloud has (or `--sha`, a full commit id) | `--preview`, `off`, `rollback`, `logs` (`cancel` stops a deployment that is still running) |
| `platformsh` | a redeploy of the production environment with the code it has | `--sha`, `--preview`, `--no-cache`, `off`, `rollback` (`cancel` and `logs` work on activities) |
| `cloudrun` | a new revision from the template with the images pinned to the latest revision's digests | `--sha`, `--preview`, `--no-cache`, `off`, `cancel`, `logs` (`rollback` moves all traffic to an earlier ready revision) |
| `azureswa` | not available (`caps.deploy` is false: the provider only reads) | `deploy`, `--sha`, `--preview`, `--no-cache`, `off`, `cancel`, `rollback`, `logs` |
| `scalingo` | a manual deployment of the linked repository's branch; an app without one is deployed with `git push` | `--sha`, `--preview`, `--no-cache`, `cancel`, `rollback` (`off` switches the link's auto-deploy off; `logs` reads the deployment's output) |
| `deno` | nothing (its API has no redeploy) | `deploy`, `rollback`, `--sha`, `--preview`, `off` (`cancel` stops a build; `logs` reads the build log) |
| `ghpages` | a `workflow_dispatch` of the site's workflow on its branch | `--sha`, `--preview`, `--no-cache`, `off`, `rollback`, `logs` |

A GraphQL API (Railway) has one URL for every call, so `tests/fixtures/railway/POST_graphql_v2.json`
answers every query with all fields at once, and the provider reads the ones it asked for.
Railway makes its own single-try POSTs instead of `http_call` (which asks again after a 429).

## Keys

`key_of <p>` (in `deploys`) returns the provider's key: the first variable in `keyEnv` that is
set, else the keychain item `deploy-center-<p>` (`security find-generic-password -a "$USER"
-s deploy-center-<p> -w`). It prints nothing and fails when there is none. Send the key to curl on
stdin (`-K -`), never as an argument. Render also reads its older keychain name `render-api-key`,
inside `render.sh`.

## Names

`deploys logs web` finds the provider through, in order:

1. `p:name` written out (`render:web`);
2. `names.json` in the config folder, `[{name, platform, id}]` (plus `repo`, and `rootDir` with the time it was
   read, which other hosts' lists use for a day), written by every list read. A
   name found on two enabled providers is refused, with the `p:name` to use instead;
3. `<p>_has <name>` on each provider that is on and ready.

The plain `names` file (one name per line) stays for tab completion and `deploys ignore`.

## Functions run under xargs

`bash -c` under `xargs -P` sees only exported functions. A provider that reads in parallel
exports its worker: `export -f render_last_of`. Simpler, and what Amplify, Heroku, Fly.io, Deno Deploy, Firebase
Hosting and GitHub Pages do: a background subshell per item (it sees every function), `parallel_limit 4` of them at
a time (`DEPLOYS_PARALLEL`), a file each, read once at the end. `contract.sh` checks that `DEPLOYS_PARALLEL=1` gives
the same list.

## Tests

1. Add `tests/fixtures/<p>/`:
   - `HOST`: the API's host name, for example `api.render.com`.
   - `env`: sourced before the tests. It holds stand-in keys and `CONTRACT_ID`, `CONTRACT_NAME`
     and `CONTRACT_DEPLOY`, which `_has`, `_status`, `_latest`, `_deploy_json` and `_url` are
     called with.
   - `expect.json`: `{"<name>": "<phase>"}` for every project in the list fixture.
   - `config/` (optional): files copied into the config folder first. A provider that is off by
     default needs `providers.json` there (`{"enabled":["<p>","render","vercel"]}`).
   - `CONTRACT_DONE` (optional, in `env`): a sed script that turns the files of
     `CONTRACT_DEPLOY` into a finished deploy, for the `deploys watch` check (the default fits
     Render and Vercel).
   - `bin/` (optional): stand-ins for a provider's own CLI, put on the PATH (Amplify: `aws`).
   - One file per API call: `<METHOD>_<path>.json`, where `<path>` is the URL path and query with
     every character other than letters, digits, `.` and `-` as `_` (for example
     `GET_v1_services_limit_100.json`). The file holds the body, a newline and the HTTP status.
2. `tests/lib/fake-curl.sh` answers from those files and logs `curl METHOD URL` to `$CALLS`.
   `CURLSTUB=401|503|down` simulates errors. A provider that uses a CLI (like Vercel) gets a
   stand-in like `tests/lib/fake-vercel.sh`. The aws CLI (Amplify) is answered by
   `tests/lib/fake-aws.sh` from `AWS_<service>_<command>[_<app id>[_<job id>]].json` files.
   A provider without `env` fails the contract; it is not skipped.
3. `tests/providers/contract.sh` runs for every `providers/*.sh`. It checks the functions, `_meta`,
   the fields and the phases of `_json`, the TSV lines, that a missing capability is refused
   without a call, and the on/off rules. `tests/script-tests.sh` runs every `tests/providers/*.sh`;
   a provider may add its own file there.
4. `shellcheck --severity=warning providers/*.sh` must be clean (CI runs it).

The fixtures are public: only stand-in names (`example`, `alpha`, `web`), never a real project,
team id, domain or key.

## Checklist for a new provider

- `providers/<p>.sh` with every function, `"defaultOn":false` in `_meta`.
- `tests/fixtures/<p>/`, and `bash tests/script-tests.sh` passes.
- A `- ` line in `changes/<branch>.md` (not in `CHANGELOG.md`).

The app reads `deploys providers --json`, so the new host gets its tab and its switch in Settings
without a change. The places below name hosts by hand. Go through them and add yours where it
applies. To find entries this list misses, search for an existing host: `git grep -niE "koyeb|amplify"`.

**CLI (`deploys`, `lib/`)**

| Where | What is listed |
| --- | --- |
| `deploys`, `provider_doc_url` | the docs page, when its address is not `/docs/<p>/` |
| `deploys`, `safe_arg` | hosts whose names hold a `/` |
| `deploys`, `af_mask` | token prefixes that are cut out of logs |
| `lib/names.sh`, `resolve_service` | hosts that take ids: the shape of an id, so a name is looked up |
| `lib/words.sh` | extra flags of `off`, `on`, `add`, `remove` |
| `lib/x-pin.sh` | what `pin restore` can roll back to |
| `lib/x-dns-check.sh` | the DNS targets of the host |
| `lib/x-probe.sh`, `lib/x-redirect-check.sh`, `lib/domains.sh` | the host's own domains (`*.example.app`) |
| `lib/x-provider-status.sh` | the status page |
| `lib/risk.sh` | the token variable a hook must not get, deploy commands in workflows, config files of the host |
| `lib/x-env-reach.sh` | token variables that count as a hosting token |

**Mac app and iPhone app**

| Where | What is listed |
| --- | --- |
| `app/Tool.swift`, `envPrefixes` | the prefix of the host's variables. Without it, a key from the environment does not reach the script from the app |
| `app/Providers.swift` | status page, label, "coming soon" |
| `app/SessionLogins.swift`, `SessionAccess.closed` | the console's domain, which a session never gets to |
| `ios/App/ApprovalInbox.swift` | the config file pattern, the same as in `lib/risk.sh` |

**Integrations**

| Where | What is listed |
| --- | --- |
| `integrations/mcp/server.mjs`, `integrations/raycast/src/lib/text.ts`, `integrations/vscode/src/cli.ts` | environment variables handed on to `deploys` |
| `integrations/vscode/src/cli.ts`, `model.ts` | capabilities and names |
| `integrations/raycast/src/lib/text.ts`, `ui.tsx` | names and colors |
| `integrations/vscode/package.json`, `integrations/raycast/package.json`, `integrations/claude-code/.claude-plugin/plugin.json` | keywords |
| `integrations/alfred/deploys-error.sh` | names |
| `integrations/hooks/pre-push` | hosts that build every pushed branch |

**Docs, website and checks**

| Where | What is listed |
| --- | --- |
| `docs/providers/<p>.md` and `<p>.de.md`, `docs/providers/README.md` and `.de.md` | the host's page and the overview |
| `docs/PROVIDERS.md` and `PROVIDERS.de.md` | the list at the top, the tables above |
| `docs/UNINSTALL.md` and `.de.md` | the keychain item `deploy-center-<p>` |
| `scripts/build-docs.py` | `PAGES`, the German description, the trademark line |
| `scripts/check-docs.py` | `PROVIDER_NAMES`. It fails until the name is in the files of `HOST_LISTS` |
| `scripts/check-site.py` | `KNOWN_HOSTS`, when a page names the host's domain |
| `.github/ISSUE_TEMPLATE/platform-request.yml` | the hosts that are there already |

Then run `python3 scripts/build-man.py` and `python3 scripts/build-facts.py`, which read `providers/`,
and `python3 scripts/check-docs.py`.
