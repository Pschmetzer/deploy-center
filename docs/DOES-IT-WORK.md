# Does it work?

Five commands that tell you whether Deploy Center is set up. They only read: none starts a build, a deploy or a rollback.
The sample output is from a fresh Linux machine where nothing is connected yet, so you also see what "not yet" looks like.

## 1. Tools and logins

```bash
deploys doctor --text
```

```
ok   jq
FIX  gh (GitHub CLI)   -> apt-get install -y gh   (older Debian/Ubuntu: https://github.com/cli/cli/blob/trunk/docs/install_linux.md)
FIX  gh is logged in   -> gh auth login
ok   perl
ok   curl
ok   the settings folder is writable
```

Working: no line starts with `FIX`. Every `FIX` line ends with the command that fixes it. `off` marks an optional piece.
On macOS the lines differ a little. To make a script fail on a `FIX`: `deploys doctor --text --strict`.

## 2. Which platforms are on

```bash
deploys providers
```

```
ID            PLATFORM                   STATE  ACCESS
amplify       AWS Amplify Hosting        off    -
...
render        Render                     on     not set up
vercel        Vercel                     on     not set up
```

Working: each platform you use is `on` and no longer `not set up`. Switch one on with `deploys providers enable netlify`.

## 3. The keys

```bash
deploys creds
```

```
PLATFORM  KEY FROM  STATE             KEY AGE  NOTE
Render    missing   not set up        -
Vercel    login     setup incomplete  -
```

Working: `STATE` is `ok` for each platform you use, and the command exits with 0. `missing` or `rejected` mean: set the key
again (for example `deploys render set-key`); `unreachable` means the host could not be asked. It never prints a key.

## 4. Your projects

```bash
deploys changed
```

Working: a table of your projects with what is merged and not live, or a note that nothing waits. An error here usually means
GitHub is not logged in (step 1) or a key is missing (step 3).

## 5. The live sites

```bash
deploys certs
```

Working: one row per project with the days its certificate has left, and exit code 0. A host that cannot be reached is shown
as `unknown`, which is not a failure.

## When a step fails

See [Troubleshooting](TROUBLESHOOTING.md). For an issue on GitHub, `deploys where --support` prints a block without keys.
