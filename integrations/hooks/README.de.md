# pre-push-Hook

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Vor dem Push sehen, wie viele Builds er startet](https://deploycenter.app/de/anleitungen/vor-dem-push-sehen-wie-viele-builds-er-startet/).

Vor einem Push sagt der Hook, wie viele Builds der Push bei Projekten starten würde, die noch bei jedem
Push deployen:

```
deploys: this push starts 2 build(s), auto-deploy is still on for:
  vercel  site  (production, branch main)
  render  api  (production, branch main)
```

Der Hook weiß, wie jede Plattform auf einen Push reagiert. Vercel baut mit verbundenem Git jeden Branch,
den du pushst: den Produktions-Branch als Produktion, jeden anderen als Vorschau. Render baut nur den
Branch, auf den es eingestellt ist. Welche Plattformen jeden Branch bauen, liest der Hook aus `deploys providers --json`
(die mit Vorschauen: Vercel, Cloudflare Pages, AWS Amplify); ein neuer Provider braucht hier keine Änderung. Ein
Projekt zählt, wenn sein Repository das Remote ist, in das du pushst.

```bash
integrations/hooks/install.sh path/to/repo              # oder im Repo ohne Pfad ausführen
integrations/hooks/install.sh path/to/repo --uninstall  # wieder entfernen, den alten Hook zurücklegen
```

Ein `pre-push`-Hook, den das Repo schon hat, wird nicht überschrieben: Er bleibt als `pre-push.local` erhalten und läuft
zuerst, mit denselben Argumenten und Refs, und sagt er Nein, stoppt der Push wie bisher. Ein Repo, das seine Hooks über
`core.hooksPath` ausführt (husky, lefthook, ein gemeinsamer Ordner), bleibt, wie es ist: Das Skript gibt die eine Zeile aus,
die in den `pre-push`-Hook dieses Werkzeugs gehört. Von Hand, ohne einen früheren Hook zu behalten:
`cp integrations/hooks/pre-push .git/hooks/pre-push && chmod +x .git/hooks/pre-push`.

| Einstellung | |
|---|---|
| (keine) | Warnen, dann pushen. |
| `git config deploys.prepush.block true` | Den Push stoppen, wenn er Builds starten würde. `git push --no-verify` pusht trotzdem. |
| `git config deploys.prepush.agentBuildsPerDay 10` | Ein tägliches Build-Budget für Agenten-Branches (`claude/`, `cursor/`, `codex/`, `copilot/`, `devin/`; andere Präfixe in `DEPLOYS_AGENT_BRANCHES`): Die Builds, die ihre Pushes starten, werden pro Tag in `<config>/agent-builds.json` gezählt (`DEPLOYS_CONFIG`, sonst `~/.config/deploys`), und ein Push sagt „3 of 10 build(s) today“ oder dass es überschritten ist. `DEPLOYS_AGENT_BUILDS_PER_DAY` tut dasselbe. |
| `git config deploys.prepush.blockOverBudget true` | Einen Push eines Agenten-Branches über diesem Budget stoppen. `git push --no-verify` pusht trotzdem. |
| `git config deploys.prepush.skip true` oder `DEPLOYS_PREPUSH=off` | Nicht prüfen. |

Fehlt `deploys` oder `jq`, liegt das Remote nicht auf GitHub oder schlägt etwas fehl, geht der Push ohne ein Wort
durch. Die Prüfung liest beide Plattformen (ohne GitHub-Aufrufe), rechne also mit ein paar Sekunden. Nach
`DEPLOYS_PREPUSH_TIMEOUT` Sekunden (Standard 20) gibt sie auf und lässt den Push durch.

## hook-log.sh: eine Zeile je Hook-Entscheidung, und Sitzungen, die auf dich warten

[`hook-log.sh`](hook-log.sh) ist für Claude-Code-Hooks, nicht für git. Von einem eigenen Hook eingebunden
(`. "$HOME/.claude/hooks/hook-log.sh"`, dann `dc_hook_log <hook> <entscheidung> "<grund>" "$input"`) hängt es eine Zeile an
`~/.config/deploys/hook-events.jsonl` an, für [`deploys hook-stats`](../../docs/CLAUDE-CODE.de.md). Als Claude-Code-Hook für
Notification, UserPromptSubmit, PreToolUse und SessionEnd markiert es eine Sitzung, die auf deine Erlaubnis oder Eingabe
wartet, und nimmt die Marke weg, wenn sie weitermacht, für `deploys approvals` (mit `--notify` ein Push aufs Telefon).
`deploys hook-stats --setup` zeigt die Einträge für die Einstellungen. Es blockiert und erlaubt nie etwas und endet immer mit 0.
