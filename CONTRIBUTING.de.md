[English](CONTRIBUTING.md) · **Deutsch**

# Mitmachen

Das ist die deutsche Fassung von [CONTRIBUTING.md](CONTRIBUTING.md). Maßgeblich ist der englische Text. Kleine, gezielte Pull Requests sind am leichtesten zu prüfen. Bei einer größeren Änderung zuerst ein Issue öffnen.

Wer entscheidet, und was passiert, wenn der Maintainer ausfällt: [GOVERNANCE.de.md](GOVERNANCE.de.md).

## Regeln

- Keine echten Projektnamen, Team-IDs, Domains oder Pfade in Commits, Issues oder Screenshots (das Repo ist öffentlich). Screenshots im **Demo-Modus** machen (Einstellungen → Allgemein → „Demo-Modus“): Er ersetzt Projekte, Repos und Domains durch Platzhalter.
- Texte sind Englisch und Deutsch: in Swift `L("English", "Deutsch")`.
- Nichts startet einen Build ohne ausdrücklichen Klick oder einen Befehl mit `--yes`.
- Die CLI bleibt mit bash 3.2 kompatibel (macOS): kein `declare -A`, kein `mapfile`, kein `${x,,}` (`scripts/check-bash32.sh` prüft das). Deklarieren und Zuweisen trennen, wenn der Wert aus einem Befehl kommt (`local x; x="$(cmd)"`, shellcheck SC2155), sonst bleibt ein fehlschlagender Befehl unbemerkt.
- Für alles, was Nutzer bemerken, eine Datei `changes/<branch>.md` mit einer `- `-Zeile unter 500 Zeichen anlegen ([changes/README.md](changes/README.md)). `CHANGELOG.md` und die Version fasst `scripts/bump.sh` an, nicht der Pull Request. Die Notizen gehen unverändert in den Update-Dialog und das GitHub-Release (`scripts/check-docs.py` warnt bei langen). Ein Release mit vielen Zeilen darf mit `### Highlights` beginnen (drei bis fünf Punkte für das Update-Fenster) und den Rest unter `### All changes` setzen. Das Update-Fenster zeigt nur den ersten Punkte-Block unter `### Highlights` (ohne Leerzeilen dazwischen) und einen Link; das GitHub-Release nimmt den ganzen Abschnitt und wird vor GitHubs Größengrenze mit einem Link auf `CHANGELOG.md` gekürzt. Eine Überschrift darf ein Datum tragen (`## 0.11.0 - 2027-01-05`).
- Commits mit einer No-Reply-Adresse (`…@users.noreply.github.com`): Autorenadressen bleiben öffentlich.

## Lizenz deines Beitrags

Deploy Center steht unter der MIT-Lizenz. Mit einem Pull Request stimmst du zu, dass dein Beitrag unter derselben Lizenz steht. Es gibt kein CLA.

## Bauen

Die Python-Skripte (`scripts/*.py`) brauchen **Python 3.9 oder neuer** (das `python3` der Command Line Tools ist 3.9). Nur die Standardbibliothek wird verwendet.

Nötig sind macOS 15 und `swiftc` (Xcode oder die Command Line Tools) plus `jq`. Die übrigen Werkzeuge (`gh`, `node`, `shellcheck`, `actionlint`, `ruff`) stehen im `Brewfile`: `brew bundle`. Es gibt kein Xcode-Projekt: `build.sh` übersetzt `app/*.swift` und `shared/*.swift` in eine universelle App (Widgets und die iOS-App: [docs/WIDGETS-IOS.de.md](docs/WIDGETS-IOS.de.md)).

```bash
./build.sh
```

```bash
./build.sh --install
```

Der erste Befehl baut `build/Deploy Center.app`; `--install` kopiert sie zusätzlich nach `~/Applications`, baut dabei nur für die Architektur dieses Macs und packt kein Zip (`--universal` baut beide und packt es). `./build.sh --typecheck` prüft nur die Typen in `app/`, `widgets/` und `shared/` für die Architektur dieses Macs (Sekunden: kein Linken, keine Signatur, nichts in `build/`); `./build.sh --prune` behält nur die zwei neuesten Zips in `build/`. Ohne Developer-ID-Zertifikat wird die App ad hoc signiert: Sie läuft, aber macOS lehnt sie als Anmeldeobjekt ab.

In `deploys` temporäre Dateien und Sperren mit `trap_fn` aufräumen (führt Funktionen beim Beenden aus), nicht mit Text an `trap` oder `eval`. Zustandsdateien über `atomic_write` schreiben.

Die Logik liegt in einem Bash-Skript, `deploys`, das die App aufruft; es läuft auch allein (`./deploys` ohne Argumente zeigt die Hilfe). Jede Plattform ist eine Datei in `providers/` (etwa `vercel.sh` oder `netlify.sh`), die `deploys` einliest. Eine neue Plattform ist eine neue Datei dort samt Fixtures; sonst ändert sich nichts. Siehe [docs/PROVIDERS.de.md](docs/PROVIDERS.de.md). `providers/` neben `deploys` lassen (oder `DEPLOYS_DIR` setzen).

## Tests

Alle Suiten auf einmal, mit Zusammenfassung am Ende (kein Netz, keine echten Projekte):

```bash
bash tests/all.sh            # CLI, Team, Installation, Release, App (auf macOS) und Integrationstests
bash tests/all.sh --quick    # ohne App- und Integrationstests (kein Swift-Build, kein node)
bash tests/all.sh --list     # die Suiten, eine je Zeile (die Liste ist tests/suites.txt)
# Eine neue Suite braucht auch eine Zeile in tests/ok-baseline.txt (80 % ihrer `ok`-Zeilen); scripts/check-tests.py verlangt sie.
bash tests/all.sh --only team   # nur die Suiten, deren Pfad „team“ enthält
bash tests/all.sh --changed  # nur die Suiten, deren Quellen sich gegen origin/main geändert haben (tests/suites-map.txt)
```

Die Integrationstests brauchen zuerst `npm ci` in `integrations/mcp` und `integrations/vscode`.

**Nur deine Änderung:** `scripts/precheck.sh`, dann `bash tests/all.sh --changed` (oder `--only <name>`). Pull Requests werden hier oft gemergt, bevor CI gelaufen ist, also führe das selbst aus. Auf einem ausgelasteten Mac eine Prüfung nach der anderen laufen lassen, nicht parallel ([docs/PERF.de.md](docs/PERF.de.md) hält schwere Befehle zurück). Ein Test, der nur manchmal besteht: `scripts/flaky-check.sh --runs 3 --only <name>` führt ihn mehrmals aus und listet die Zeilen, die abweichen. `scripts/coverage.sh` braucht bash 4.1 oder neuer: auf dem Mac `brew install bash`, dann `bash scripts/coverage.sh` mit der Homebrew-bash vor `/bin` im `PATH`.

`scripts/ci-local.sh` führt die folgenden Prüfungen vor einem Merge aus, und sie müssen bestehen. GitHub Actions ist für dieses Repo aus, sonst führt sie also nichts aus. Der Workflow `.github/workflows/ci.yml` listet dieselben Prüfungen (die zwei für persönliche Daten und Dateigrößen unter Ubuntu, shellcheck und die Tests unter macOS):

```bash
scripts/precheck.sh                 # vor einem Pull Request (etwa zwei Minuten): lint.sh und die Prüfungen für Doku, Man-Seite und Texte
scripts/lint.sh                     # alle Lint-Schritte auf einmal: shellcheck, actionlint, check-public, check-size, plutil
scripts/check-public.sh             # keine persönlichen Daten in versionierten Dateien
scripts/check-size.sh               # Zeilen-Obergrenzen für deploys, lib/, providers/ und die Swift-Dateien
actionlint .github/workflows/*.yml docs/deploy-on-label.yml examples/*.yml integrations/*/examples/*.yml
scripts/lint.sh shellcheck          # shellcheck, ein Prozess je Datei und mehrere gleichzeitig (Sekunden, nicht Minuten)
plutil -lint scripts/*.plist.example
swiftc -typecheck scripts/make-icon.swift
bash tests/script-tests.sh          # die Regeln in deploys, und tests/providers/*.sh
scripts/coverage.sh --only perf     # welche Zeilen von deploys, lib/, providers/ diese Suiten ausführen (bash 4.1+; COVERAGE_FUNCTIONS=1 listet ungetestete Funktionen)
bash tests/team-tests.sh            # Team-Modus
bash tests/install-tests.sh         # install.sh, das Release-Tarball, die Homebrew-Formula
bash tests/release-tests.sh         # Release-Gate, bump.sh, Seitenprüfungen, check-public, Homebrew-Cask
bash tests/app-tests.sh             # die Regeln in der App, auf Englisch und Deutsch
bash tests/ios-rule-tests.sh        # die „wartet“-Regel in deploys und in der iPhone-App stimmen überein
REQUIRE_ALL=1 bash integrations/tests/run.sh   # braucht npm ci in integrations/mcp und integrations/vscode; --only mcp,action führt einzelne Teile aus
./build.sh --widgets                # ad hoc signiert, universell, mit den Widgets
```

Die übrigen CI-Jobs:

- **ios:** die iPhone-App und ihre Widgets ([ios/README.de.md](ios/README.de.md)), für den Simulator ohne Signatur gebaut (`xcodebuild … -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO build`), und `bash ios/Tests/run.sh` (die Log-Maskierung gegen die des Skripts, ohne Simulator).
- **linux-cli:** `script-tests.sh`, `team-tests.sh`, `release-tests.sh` und `ios-rule-tests.sh` unter Ubuntu (GNU-Werkzeuge, bash 5).
- **cli-install:** `tests/install-tests.sh` mit `dash` und mit bash als `sh`.
- **integrations:** `REQUIRE_ALL=1 bash integrations/tests/run.sh` unter Ubuntu (MCP-Server, Action, notify, digest, statuspage, badge, Hooks, Claude-Code-Plugin). Ein Teil, der nicht laufen kann, lässt den Job fehlschlagen.
- **docker:** Das Image in `integrations/docker/` baut und findet seine Provider.
- **vscode:** `integrations/vscode`: `npm ci`, `npm run typecheck`, `npm test`, `npm run package`.
- **raycast:** `integrations/raycast`: `ray build` (offline), ESLint und Prettier.
- **docs:** `python3 scripts/build-docs.py`, `python3 scripts/check-links.py site`, `python3 scripts/check-site.py` (Titel, kanonische Links, JSON-LD, Sitemap), `python3 -I scripts/check-strings.py` (jedes `L(English, Deutsch)` hat beide Texte) und `python3 -I scripts/check-release.py` (`VERSION`, Startseite und Appcast nennen dasselbe Release; sonst schlägt der Job fehl).
- **public-commits:** bei einem Pull Request `scripts/check-public.sh --stdin` über die Commit-Nachrichten.
- **changelog:** bei einem Pull Request, der `deploys` oder `app/` ändert, aber nicht `CHANGELOG.md`, eine Warnung. Das Label `no-changelog` schaltet sie stumm.

Die Quellen der App übersetzt CI (`./build.sh --widgets`). Für eine schnellere Prüfung beim Arbeiten an der App nur die Typprüfung:

```bash
swiftc -parse-as-library -swift-version 5 -typecheck app/*.swift shared/*.swift
```

`script-tests.sh` prüft die Regeln in `deploys` mit einem Ersatz für `gh`, ohne Netz. Es führt auch `tests/providers/*.sh` aus, den Provider-Vertrag, gegen die Fixtures in `tests/fixtures/<p>/`. `app-tests.sh` übersetzt die Quellen der App (ohne `App.swift`) mit den Dateien in `tests/app/` (eine je Thema, `main.swift` führt sie aus; `tests/cli/` enthält die CLI-Ende-zu-Ende-Tests auf dieselbe Weise).

Die Regeln der [sicheren Deploys](docs/SAFE-DEPLOY.de.md) (`--when-green`, das Fenster, `verify`, die Risiko-Ampel) laufen in `script-tests.sh`
mit Attrappen für `gh`, `curl` und `vercel`. `DEPLOYS_NOW="fri 16:00 2026-11-13"` setzt die Zeit, die die Fenster-Regeln lesen (nur mit
`DEPLOYS_TESTING=1`), `DEPLOYS_JOURNAL`, wohin die Journalzeilen gehen.

Ein neues oder umbenanntes Feld in einer `--json`-Antwort gehört auch in ihr Schema in `docs/schema/`: `bash tests/json-schema-tests.sh`
vergleicht beide mit dem, was die Befehle ausgeben.

## Eine Integration hinzufügen

- Ein Ordner `integrations/<name>/` mit `README.md` und `README.de.md`.
- Tests in `integrations/tests/run.sh` mit dessen Attrappen (kein Netz, keine echten Konten).
- Eine Zeile in `integrations/README.md` und `integrations/README.de.md`; eine Seite auf der Website braucht
  außerdem einen Eintrag in `PAGES` in `scripts/build-docs.py`.
- Sie startet Build, Deploy oder Rollback nur nach einem ausdrücklichen Klick oder mit `--yes`.
- Mit eigenen Abhängigkeiten (`package.json`): ein Lockfile und ein Eintrag in `.github/dependabot.yml`.
  Auch `.github/CODEOWNERS` prüfen.

## Website

`site/` ist die statische Website (deploycenter.app), veröffentlicht vom Workflow „Website“. Die Doku-Seiten unter `site/docs/` werden aus dem Markdown dieses Repos erzeugt und nicht versioniert.

```bash
python3 scripts/build-docs.py
python3 scripts/check-links.py site
python3 scripts/check-site.py
python3 -m http.server -d site 8000
```

Der erste Befehl schreibt `site/docs/` und den Doku-Teil von `site/sitemap.xml` und setzt `VERSION` in `site/index.html` ein. Die Prüfungen brauchen kein Netz. Der letzte liefert die Seite unter http://localhost:8000 aus.

Ein neuer Ratgeber beginnt als eine Textdatei, englisch und deutsch: Kopiere `examples/guide-template.md` (darin steht, was ein Ratgeber braucht), fülle sie aus und starte

```bash
python3 scripts/new-guide.py my-guide.md
```

Das schreibt beide Seiten mit ihrem JSON-LD, die Karten, beide Sitemap-Einträge und die Zeile in `llms.txt`. Gastbeiträge sind willkommen: Themen stehen in `docs/MISSING-GUIDES.md`, und `author: Dein Name` in der Datei setzt deinen Namen unter den Ratgeber. Die Textdatei gehört nicht in den Commit. Was das Skript schreibt, für eine Änderung von Hand:

- ein Ordner `site/guides/<slug>/index.html`, im Rahmen der anderen Ratgeber;
- eine Karte in `site/guides/index.html` und ein `ListItem` dafür im ItemList-JSON-LD der Seite;
- der deutsche Zwilling in `site/de/anleitungen/<slug>/index.html`, mit Karte in `site/de/anleitungen/index.html` und `hreflang`-Links zwischen den beiden Seiten;
- beide Adressen in `site/sitemap.xml` und eine Zeile in `site/llms.txt`;
- die Links zu verwandten Ratgebern desselben Themas.

Die Ratgeberliste im Fußbereich ist eine feste Auswahl und wächst nicht mit jedem Ratgeber. `check-site.py` nennt eine fehlende Karte, einen ItemList-, Sitemap- oder `llms.txt`-Eintrag. Eine neue Doku-Seite ist eine Zeile in `PAGES` in `scripts/build-docs.py`.

## Übersetzen

Für Übersetzungen brauchst du kein Swift. Welches deutsche Wort zu welchem englischen gehört, und wann „Deploy Center“ oder `deploys` steht: [docs/i18n/TERMS.md](docs/i18n/TERMS.md).

- **Ein deutscher Text in der App klingt falsch:** Den englischen Text in `app/`, `shared/`, `widgets/` oder `ios/App/` suchen. Daneben steht der deutsche in `L("English", "Deutsch")`; ändere die deutsche Hälfte. `python3 -I scripts/check-strings.py` prüft, dass beide da sind.
- **Einer Doku-Seite fehlt die deutsche Fassung:** `docs/X.md` nach `docs/X.de.md` kopieren, übersetzen und im deutschen Teil von `docs/README.md` aufführen. `scripts/build-docs.py` veröffentlicht sie unter `/de/docs/`. Befehle, Optionen und Dateinamen bleiben, nur der Fließtext wird übersetzt.
- **Eine dritte Sprache:** Die App hat dafür noch keinen Platz. Beginne mit der Wortliste:

  ```bash
  python3 -I scripts/export-strings.py --json > strings.json   # jedes Paar: Datei, Zeile, Englisch, Deutsch
  ```

  Öffne in der Kategorie „Ideas“ eine Diskussion mit der Sprache und wie viele Texte du übernehmen würdest. Die Sprache hinzuzufügen ist eine Änderung an der App (heute nimmt `L(…)` zwei Texte); sie beginnt, sobald jemand bereit ist, die Übersetzung aktuell zu halten.

## Releases (Maintainer)

`release.sh` liest `DEVELOPER_ID` und `NOTARY_PROFILE` aus der Umgebung oder aus `.release.env` im Wurzelverzeichnis des Repos (von Git ignoriert):

```bash
DEVELOPER_ID="Developer ID Application: Your Name (TEAMID)"
NOTARY_PROFILE=deploy-center
```

Die Datei wird eingelesen, ihr Inhalt läuft also als Shell-Code: Nur diese zwei Zeilen darin lassen und sie mit `chmod 600 .release.env` nur für dich lesbar machen. Sie enthält selbst kein Geheimnis (das Notar-Passwort bleibt im Schlüsselbund-Profil), aber die Team-ID darin ist persönlich: nie committen.

Erstes Release auf einem neuen Mac, einmal: das Zertifikat „Developer ID Application“ im Anmeldeschlüsselbund installieren, `xcrun notarytool store-credentials deploy-center` (fragt nach Apple-ID, Team-ID und einem app-spezifischen Passwort), den privaten Sparkle-Schlüssel übertragen (`generate_keys --account deploy-center -f <file>` aus `$(scripts/sparkle.sh)/bin`; ein neuer Schlüssel würde von installierten Kopien nicht akzeptiert), `gh auth login`, dann `./release.sh --publish --dry-run`. Der alte Mac exportiert den Schlüssel mit `generate_keys --account deploy-center -x <file>` (derselbe Ordner). Die Datei ist der private Schlüssel: lösche sie, sobald der neue Mac ihn hat (`rm -P <file>`), und committe sie nie.

1. `scripts/bump.sh patch|minor|major` (oder eine Version) setzt `VERSION`, verschiebt die Zeilen unter `## Unreleased` in `CHANGELOG.md` zur neuen Version und ändert die Version in `site/index.html`. Das committen.
2. `./release.sh` bricht ab, wenn `CHANGELOG.md` nichts für die Version in `VERSION` hat, und (mit `--publish`), wenn das Tag `vVERSION` schon existiert.
3. Es baut und signiert mit `build.sh` und nutzt `DEVELOPER_ID` (aus der Umgebung oder `.release.env`, die nicht versioniert ist).
4. Es reicht beim Notar-Dienst von Apple mit dem Schlüsselbund-Profil `NOTARY_PROFILE` ein und wartet; bricht das Warten ab, wartet es erneut auf dieselbe Einreichung.
5. Es heftet das Ticket an, prüft es mit `stapler validate` und `spctl`, packt die App als Zip nach `dist/` und gibt ihre SHA-256 aus.
6. Mit `--publish`:
   - packt das CLI-Tarball `deploys-cli-VERSION.tar.gz` und `checksums.txt` aus demselben Commit (`scripts/package-cli.sh`);
   - erstellt das GitHub-Release `vVERSION` mit Zip, dessen `.sha256`, dem Tarball und `checksums.txt`; die Notizen sind der Abschnitt dieser Version aus `CHANGELOG.md` plus die Prüfsummen;
   - lädt beide Dateien wieder herunter und vergleicht die SHA-256;
   - signiert das Zip für Sparkle (EdDSA, Schlüssel im Anmeldeschlüsselbund) und trägt es in `site/appcast.xml` ein (`scripts/appcast.py`);
   - schreibt Homebrew-Cask und -Formula in einen Klon des Taps (`scripts/homebrew-cask.sh`, `scripts/homebrew-formula.sh`). Nichts wird gepusht.
7. Von Hand: ein Pull Request mit `site/appcast.xml` (installierte Apps sehen das Update, sobald es auf `main` ist) und einer im Tap mit Cask und Formula. `release.sh` gibt die Befehle aus.

`./release.sh --publish-only` veröffentlicht das schon in `dist/` liegende Zip nach einem fehlgeschlagenen Upload.

Stoppte der Lauf, nachdem das GitHub-Release veröffentlicht, aber bevor der Appcast geschrieben war, führe `./release.sh --publish-only --force-republish` aus. Ohne `--force-republish` hält der Lauf an, weil ein veröffentlichtes Release nicht standardmäßig ersetzt wird. Mit der Option werden die Dateien des Releases durch dasselbe notarisierte Zip und `checksums.txt` ersetzt (das Skript prüft sie vorher gegen den lokalen Build), und der Lauf geht zum Sparkle-Schritt weiter (Signieren und `site/appcast.xml`). Danach den Appcast-Pull-Request öffnen (Schritt 7).
