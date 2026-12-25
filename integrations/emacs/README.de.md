# Deploy Center für Emacs

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Deploy-Status und Deploys von Hand in Emacs](https://deploycenter.app/de/anleitungen/deploy-status-und-deploys-in-emacs/).

Was bei Vercel, Render und jedem anderen Host, den `deploys` kennt, wartet, baut oder fehlgeschlagen ist, direkt in Emacs:
eine Projektliste, „Warum ist es nicht live?“, das Build-Log, „Ist dieser Commit schon live?“ und `✗1 ⚙1 ⏳3` in der
Modeline. Es liest mit `deploys status --json --no-github` und `deploys changed --json`, wie das Neovim-Plugin und der
Prompt-Baustein. Der einzige Befehl, der etwas startet, `deploy-center-deploy`, fragt vorher mit `yes-or-no-p`. Emacs 27.1
oder neuer, keine weiteren Pakete.

## Installieren

Aus einem Klon dieses Repos:

```elisp
(add-to-list 'load-path "~/src/deploy-center/integrations/emacs")
(require 'deploy-center)
(deploy-center-mode-line-mode 1)   ; optional: die Zahlen in der Modeline
```

Mit `use-package`:

```elisp
(use-package deploy-center
  :load-path "~/src/deploy-center/integrations/emacs"
  :commands (deploy-center deploy-center-deploy)
  :config (deploy-center-mode-line-mode 1))
```

Es braucht die `deploys`-CLI. Gesucht wird in `deploy-center-cli`, dann in `$DEPLOYS`, dann in `Deploy Center.app` unter
`/Applications` oder `~/Applications`, dann im `exec-path` (auch `/opt/homebrew/bin` und `/usr/local/bin`).

## Befehle

| Befehl | Was er tut |
|---|---|
| `M-x deploy-center` | Die Liste: zuerst fehlgeschlagen, dann baut, dann wartet (mit der Zahl der Commits), dann live. Darin: `w` oder `RET` warum es nicht live ist, `l` das Build-Log, `d` deployen (fragt vorher), `g` neu lesen, `q` schließen. |
| `M-x deploy-center-why` | `deploys why`: was ein Projekt aufhält (Snooze, Sperre, Fenster, ein Fehlschlag, eine Halte-Regel) und der Befehl, der es aufhebt. |
| `M-x deploy-center-log` | `deploys logs`: das neueste Build-Log. |
| `M-x deploy-center-is-live` | `deploys is-live`: auf welchen Projekten ein Commit oder `#42` live ist, seit wann. Leer: `HEAD` des Repos in `default-directory`. |
| `M-x deploy-center-deploy` | Fragt „… jetzt in Produktion deployen?“ mit `yes-or-no-p` (du tippst `yes`) und führt dann `deploys <host> deploy <projekt> --yes` aus. Alles andere startet nichts. |
| `M-x deploy-center-mode-line-mode` | `✗1 ⚙1 ⏳3` in der Modeline, nichts, solange alles live ist. |

Projektnamen werden ergänzt, sobald die Liste gelesen ist. Ein Name, den es auf zwei Hosts gibt, heißt `plattform:name`.

Die Modeline wartet nie: Sie zeigt, was das letzte Lesen fand, und startet ein Lesen im Hintergrund, wenn das älter als
`deploy-center-refresh` Sekunden ist.

## Einstellungen

`M-x customize-group RET deploy-center`:

| Option | Standard | |
|---|---|---|
| `deploy-center-cli` | nil | Pfad zu `deploys`; nil: `$DEPLOYS`, die App, `exec-path` |
| `deploy-center-lang` | nil | `"de"` oder `"en"`; nil: `$DEPLOYS_LANG`, dann `$LANG` |
| `deploy-center-refresh` | 300 | Sekunden, bis die Modeline neu liest; auch, wie oft sie es erneut versucht, wenn die CLI fehlt oder scheitert |
| `deploy-center-timeout` | 60 | Sekunden, bis ein lesender Befehl abgebrochen wird (ein Deploy bekommt 300) |

Die CLI läuft mit `NO_COLOR=1` und ohne Terminal. Schlüssel bleiben, wo die CLI sie hält (Schlüsselbund oder Umgebung);
das Paket sieht sie nie.

## Tests

`integrations/tests/emacs.sh` führt ERT in Emacs im Batch-Modus gegen ein Ersatz-`deploys` aus (kein Netz, keine Konten):
die Reihenfolge der Liste und der Listen-Buffer, ein Name auf zwei Hosts, why, log, is-live, dass „nein“ nichts startet und
„ja“ nur den Deploy des Anbieters, deutsche Texte, eine CLI, die fehlschlägt, und eine, die fehlt, der Modeline-Modus und
dass die Datei ohne Warnung kompiliert. Nicht getestet: in deiner eigenen Emacs-Einrichtung.
