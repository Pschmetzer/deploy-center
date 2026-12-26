# Deploy Center auf einem neuen Mac einrichten

[English](NEW-MAC.md)

Das Gegenstück zu [UNINSTALL.de.md](UNINSTALL.de.md). Die Einstellungen ziehen in einer Datei um; die Schlüssel nicht, denn kein Export enthält einen. Nichts hier startet einen Build oder einen Deploy.

## 1. Am alten Mac: Einstellungen exportieren

```bash
deploys settings export --out ~/Desktop/deploy-center-settings.json
```

Die Datei enthält Regeln, Fenster, Budget, Gruppen, Preise, die gemerkten Vercel-Repos und deine Notizen: nie Schlüssel oder Webhook-Adressen. `deploys settings list` nennt, was mitreist. Deploy-Hooks, Webhook-Adressen, eigene Anmeldeseiten, Guthaben-Konten, Claude-Konten, Team-Repos (`deploys team add`) und das Journal reisen nicht mit. Eine Datei, die der Export als „Left out“ meldet (etwas darin sieht nach Schlüssel oder E-Mail-Adresse aus), kopierst du von Hand aus `~/.config/deploys`. War `deploys settings backup schedule on` an, sind die datierten Dateien in `config/backups` derselbe Export (`deploys settings backups` listet sie). Bring die Datei per AirDrop oder USB-Stick auf den neuen Mac, nicht per E-Mail oder Chat: sie nennt deine Projekte.

## 2. Am neuen Mac: installieren und ansehen

```bash
brew tap pschmetzer/tap && { brew trust pschmetzer/tap 2>/dev/null; brew install --cask deploy-center; }
```

Öffne die App einmal; die [Tour beim ersten Start](FIRST-START.de.md) kannst du überspringen. Für die `deploys`-Befehle unten klicke **Einstellungen → Hilfe → Befehl deploys installieren**.

## 3. Die Einstellungen zurückholen

```bash
deploys settings diff ~/Desktop/deploy-center-settings.json   # was sich ändern würde, Feld für Feld
deploys settings import ~/Desktop/deploy-center-settings.json --yes
```

Ohne `--yes` zeigt der Import nur, was er schreiben würde. Eine ersetzte Datei bleibt als `<name>.bak.<Zeit>` erhalten (und als `<name>.bak`, wenn es noch keine gibt). Auch die Team-Repos und der Beobachter-Modus reisen mit.

## 4. Die Schlüssel neu anlegen

Die Schlüssel bleiben im Schlüsselbund des alten Macs; leg sie also neu an, einen je Host: in der App unter Einstellungen oder mit `deploys <host> set-key` (liest den Schlüssel von stdin). Mach frische Tokens für den neuen Mac und widerrufe die des alten, sobald es läuft (siehe [UNINSTALL.de.md](UNINSTALL.de.md#5-optional-zugriff-widerrufen)). `deploys creds` zeigt dann je Host, woher sein Schlüssel kommt und ob er funktioniert, ohne je einen Schlüssel auszugeben.

## 5. Prüfen

- `deploys doctor` listet, was fehlt.
- `deploys jobs` zeigt, welche Hintergrundjobs an sind. Der Import schaltet keinen Job ein, der noch nicht an ist; schalte jeden dort wieder ein, wo du ihn willst.
- Das [Journal](JOURNAL.de.md) bleibt auf dem alten Mac; kopiere seine Datei nur, wenn du den Verlauf willst.
