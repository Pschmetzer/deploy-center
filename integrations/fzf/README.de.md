# Ein Projekt mit fzf auswählen

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit tmux-Popup: [Ein Projekt mit fzf wählen und deployen](https://deploycenter.app/de/anleitungen/ein-projekt-mit-fzf-waehlen-und-deployen/).

`deploys-fzf.sh` setzt alle Projekte in eine [fzf](https://github.com/junegunn/fzf)-Liste: zuerst Fehlgeschlagenes,
dann was baut, dann was wartet, mit der Zahl der Commits, dann was live ist. Die Vorschau zeigt `deploys why` für die
Zeile, auf der du stehst: was es aufhält, und den Befehl, der es aufhebt. Enter gibt das Projekt als `plattform:name`
aus, sodass die Auswahl in andere Befehle passt. Für alle, die im Terminal leben und keine Projektnamen tippen wollen.

```text
  ⏳ shop-web  vercel  4 Commit(s) warten      │ shop-api: the newest build failed. deploys logs shop-api
> ✗ shop-api  render  fehlgeschlagen           │
  Enter: ausgeben  Strg-L: Log  Strg-O: öffnen …
```

## Installieren

Es braucht `fzf` und `jq` (`brew install fzf jq`) und die `deploys`-CLI, die es in Deploy Center.app findet, sonst im
PATH.

```bash
mkdir -p ~/.local/bin
cp integrations/fzf/deploys-fzf.sh ~/.local/bin/
chmod +x ~/.local/bin/deploys-fzf.sh
```

## Benutzen

```bash
deploys-fzf.sh                          # eins auswählen; gibt vercel:shop-web aus
deploys logs "$(deploys-fzf.sh)"        # das Build-Log des ausgewählten
deploys diff "$(deploys-fzf.sh)"        # was zwischen live und dem Branch liegt
```

| Taste | Was sie tut |
|---|---|
| Enter | Gibt das Projekt aus und endet. |
| Strg-L | Das neueste Build-Log in deinem Pager (`$PAGER`, Standard `less -R`), Schlüssel von der CLI maskiert. |
| Strg-O | Öffnet die Website des Projekts (`deploys open`). |
| Strg-R | Liest die Projekte neu. |
| Strg-D | Fragt „shop-web (vercel) jetzt in Produktion deployen? [j/N]“; nur `j`, `ja`, `y` oder `yes` führt `deploys vercel deploy shop-web --yes` aus. Alles andere startet nichts. |
| Esc | Endet, ohne etwas auszugeben (Exit 130). |

## Einstellungen

| Variable | Was sie tut |
|---|---|
| `DEPLOYS` | Die CLI, die läuft. Standard: die in Deploy Center.app, dann `deploys` im PATH. |
| `DEPLOYS_LANG` | `de`: Liste, Kopfzeile und Frage auf Deutsch. |
| `DEPLOYS_FZF_OPTS` | Weitere fzf-Optionen, zum Beispiel `--height 60% --reverse`. |

## Sicherheit

Liste und Vorschau lesen nur (`deploys status --json --no-github`, `deploys changed --json`, `deploys why`). Das
Einzige, was etwas startet, ist Strg-D, und es fragt vorher im Terminal; eine Sperre, der Beobachter-Modus oder eine
fehlende Freigabe hält es trotzdem mit dem Grund der CLI an. Tests: `integrations/tests/run.sh` (ein Ersatz-`deploys`,
kein Netz).
