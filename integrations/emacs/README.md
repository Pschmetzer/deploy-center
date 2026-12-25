# Deploy Center for Emacs

[Deutsch](README.de.md)

A walk-through with examples: [Deploy status and deploys by hand in Emacs](https://deploycenter.app/guides/deploy-status-and-deploys-in-emacs/).

What waits, what builds and what failed on Vercel, Render and every other host `deploys` knows, inside Emacs: a
project list, "why is it not live?", the build log, "is this commit live yet?" and `✗1 ⚙1 ⏳3` in the mode line. It
reads with `deploys status --json --no-github` and `deploys changed --json`, like the Neovim plugin and the prompt
segment. The one command that starts something, `deploy-center-deploy`, asks with `yes-or-no-p` first. Emacs 27.1 or
newer, no other packages.

## Install

From a clone of this repo:

```elisp
(add-to-list 'load-path "~/src/deploy-center/integrations/emacs")
(require 'deploy-center)
(deploy-center-mode-line-mode 1)   ; optional: the counts in the mode line
```

With `use-package`:

```elisp
(use-package deploy-center
  :load-path "~/src/deploy-center/integrations/emacs"
  :commands (deploy-center deploy-center-deploy)
  :config (deploy-center-mode-line-mode 1))
```

It needs the `deploys` CLI. It looks for it in `deploy-center-cli`, then `$DEPLOYS`, then inside `Deploy Center.app` in
`/Applications` or `~/Applications`, then on `exec-path` (also `/opt/homebrew/bin` and `/usr/local/bin`).

## Commands

| Command | What it does |
|---|---|
| `M-x deploy-center` | The list: failed first, then building, then waiting (with the number of commits), then live. In it: `w` or `RET` why it is not live, `l` the build log, `d` deploy (asks first), `g` read again, `q` close. |
| `M-x deploy-center-why` | `deploys why`: what holds a project back (snooze, lock, window, a failure, a hold rule) and the command that clears it. |
| `M-x deploy-center-log` | `deploys logs`: the newest build log. |
| `M-x deploy-center-is-live` | `deploys is-live`: on which projects a commit or `#42` is live, since when. Empty: `HEAD` of the repo in `default-directory`. |
| `M-x deploy-center-deploy` | Asks "Deploy … to production now?" with `yes-or-no-p` (you type `yes`), then runs `deploys <host> deploy <project> --yes`. Anything else starts nothing. |
| `M-x deploy-center-mode-line-mode` | `✗1 ⚙1 ⏳3` in the mode line, nothing while everything is live. |

Project names complete once the list was read. A name that exists on two hosts is written `platform:name`.

The mode line never waits: it shows what the last read found and starts one read in the background when that is older
than `deploy-center-refresh` seconds.

## Settings

`M-x customize-group RET deploy-center`:

| Option | Default | |
|---|---|---|
| `deploy-center-cli` | nil | path to `deploys`; nil: `$DEPLOYS`, the app, `exec-path` |
| `deploy-center-lang` | nil | `"de"` or `"en"`; nil: `$DEPLOYS_LANG`, then `$LANG` |
| `deploy-center-refresh` | 300 | seconds before the mode line reads again; also how often it tries again when the CLI is missing or fails |
| `deploy-center-timeout` | 60 | seconds before a reading command is stopped (a deploy gets 300) |

The CLI runs with `NO_COLOR=1` and without a terminal. Keys stay where the CLI keeps them (keychain or environment);
the package never sees them.

## Tests

`integrations/tests/emacs.sh` runs ERT in batch Emacs against a stand-in `deploys` (no network, no accounts): the
order of the list and the list buffer, a name on two hosts, why, log, is-live, that "no" starts nothing and "yes"
starts only the provider's deploy, German texts, a CLI that fails and one that is missing, the mode-line mode, and that
the file byte-compiles without a warning. Not tested: inside your own Emacs setup.
