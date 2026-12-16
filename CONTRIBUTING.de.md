[English](CONTRIBUTING.md) · **Deutsch**

# Mitmachen (Kurzfassung)

Das ist eine kurze deutsche Fassung von [CONTRIBUTING.md](CONTRIBUTING.md). Maßgeblich ist der englische Text. Kleine, gezielte Pull Requests sind am leichtesten zu prüfen. Bei einer größeren Änderung zuerst ein Issue öffnen.

## Regeln

- Keine echten Projektnamen, Team-IDs, Domains oder Pfade in Commits, Issues oder Screenshots (das Repo ist öffentlich). Screenshots im **Demo-Modus** machen (Einstellungen → Allgemein → „Demo-Modus“): Er ersetzt Projekte, Repos und Domains durch Platzhalter.
- Texte sind Englisch und Deutsch: in Swift `L("English", "Deutsch")`.
- Nichts startet einen Build ohne ausdrücklichen Klick oder einen Befehl mit `--yes`.
- Die CLI bleibt mit bash 3.2 kompatibel (macOS): kein `declare -A`, kein `mapfile`, kein `${x,,}`.
- Für alles, was Nutzer bemerken, eine Datei `changes/<branch>.md` mit einer `- `-Zeile unter 500 Zeichen anlegen ([changes/README.md](changes/README.md)). `CHANGELOG.md` und die Version fasst `scripts/bump.sh` an, nicht der Pull Request.
- Commits mit einer No-Reply-Adresse (`…@users.noreply.github.com`): Autorenadressen bleiben öffentlich.

## Lizenz deines Beitrags

Deploy Center steht unter der MIT-Lizenz. Mit einem Pull Request stimmst du zu, dass dein Beitrag unter derselben Lizenz steht. Es gibt kein CLA.

## Bauen und prüfen

```bash
./build.sh                # die Mac-App (macOS 15, swiftc, jq)
scripts/precheck.sh       # vor einem Pull Request, etwa zwei Minuten: Lint, Doku, Man-Seite, Texte
bash tests/all.sh --changed   # nur die Suiten zu deiner Änderung
```

Tests laufen ohne Netz und ohne echtes Konto. Die Logik liegt in einem Bash-Skript (`deploys`); jeder Host ist eine Datei in `providers/` ([docs/PROVIDERS.md](docs/PROVIDERS.md)). Die Website steht in `site/`; `python3 scripts/build-docs.py` und `python3 -I scripts/check-site.py` prüfen sie.

## Übersetzen

Für Übersetzungen brauchst du kein Swift:

- **Ein deutscher Text in der App klingt falsch:** Den englischen Text in `app/`, `shared/`, `widgets/` oder `ios/App/` suchen. Daneben steht der deutsche in `L("English", "Deutsch")`; ändere die deutsche Hälfte. `python3 -I scripts/check-strings.py` prüft, dass beide da sind.
- **Einer Doku-Seite fehlt die deutsche Fassung:** `docs/X.md` nach `docs/X.de.md` kopieren und übersetzen. Befehle, Optionen und Dateinamen bleiben, nur der Fließtext wird übersetzt.
