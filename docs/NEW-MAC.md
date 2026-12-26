# Set up Deploy Center on a new Mac

[Deutsch](NEW-MAC.de.md)

The counterpart of [UNINSTALL.md](UNINSTALL.md). Your settings move in one file; your keys do not, because no export ever contains one. Nothing here starts a build or a deploy.

## 1. On the old Mac: export the settings

```bash
deploys settings export --out ~/Desktop/deploy-center-settings.json
```

The file holds rules, window, budget, groups, prices, the remembered Vercel repos and your notes: never keys or webhook URLs. `deploys settings list` names what travels. Deploy hooks, webhook URLs, your own login pages, balance accounts, Claude accounts, team repos (`deploys team add`) and the journal do not. A file the export says it "Left out" (something in it looks like a key or an e-mail address) you copy from `~/.config/deploys` by hand. If `deploys settings backup schedule on` was on, the dated files in `config/backups` are the same export (`deploys settings backups` lists them). Move the file to the new Mac with AirDrop or a USB stick, not by e-mail or chat: it names your projects.

## 2. On the new Mac: install and look

```bash
brew tap pschmetzer/tap && { brew trust pschmetzer/tap 2>/dev/null; brew install --cask deploy-center; }
```

Open the app once; the [first-start tour](FIRST-START.md) can be skipped. For the `deploys` commands below, click **Settings → Help → Install the deploys command**.

## 3. Bring the settings back

```bash
deploys settings diff ~/Desktop/deploy-center-settings.json   # what would change, field by field
deploys settings import ~/Desktop/deploy-center-settings.json --yes
```

Without `--yes` the import only shows what it would write. A file it replaces is kept as `<name>.bak.<time>` (and as `<name>.bak` when there is none yet). The team repos and observer mode travel too.

## 4. Make the keys again

Keys stay in the keychain of the old Mac, so make or paste them again, one per host: in the app under Settings, or `deploys <host> set-key` (it reads the key from stdin). Make fresh tokens for the new Mac and, once it works, revoke the old Mac's at the host (see [UNINSTALL.md](UNINSTALL.md#5-optional-revoke-access)). `deploys creds` then shows, per host, where its key comes from and whether it works, without ever printing a key.

## 5. Check

- `deploys doctor` lists what is missing.
- `deploys jobs` shows which background jobs are on. The import does not turn a job on that is not on yet; switch each one on again where you want it.
- The [journal](JOURNAL.md) stays on the old Mac; copy its file only if you want the history.
