# Docs

Die deutsche Übersicht der Seiten in diesem Ordner. Englisch: [README.md](README.md). Seiten ohne deutsche Fassung
sind mit *(englisch)* markiert.

| Seite | Wofür |
|---|---|
| [FIRST-START.de.md](FIRST-START.de.md) | Die Tour beim ersten Start, Schritt für Schritt |
| [DEPLOY-FROM-APP.de.md](DEPLOY-FROM-APP.de.md) | Was du vor und während eines Deploys aus der App siehst |
| [JOURNAL.de.md](JOURNAL.de.md) | Das Deploy-Journal: prüfen, CSV-Export, Monatsbericht |
| [SEARCH.de.md](SEARCH.de.md) | Suchoperatoren, gespeicherte Suchen, Repo-Gruppen, gemergte Fixes |
| [SETTINGS.de.md](SETTINGS.de.md) | Die Einstellungen, mit je einem Beispiel |
| [SAFE-START.de.md](SAFE-START.de.md) | Sicher ausprobieren: erst schauen, dann ein Projekt, dann alle |
| [MIGRATING.de.md](MIGRATING.de.md) | Von Auto-Deploy zu einem Deploy am Tag: finden, was baut, eine Regel vereinbaren, abschalten, Sicherheitsnetze |
| [RECIPES.de.md](RECIPES.de.md) | Kurze Antworten auf „wie mache ich …“: ein Deploy am Tag, keine Deploys am Freitag, kann das raus, zurück, was hat es gespart |
| [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md) | Was die App liest, speichert und sendet, in einfacher Sprache |
| [ENTERPRISE.de.md](ENTERPRISE.de.md) | Im Unternehmen: alle Seiten für Teams, Rollen, Einführung in 30 Minuten, Checkliste vor der Produktion, bekannte Grenzen |
| [COMPLIANCE.de.md](COMPLIANCE.de.md) | SOC 2, ISO 27001, NIS2, DORA: bei welchen Kontrollen die App hilft, Richtlinien-Vorlagen, Logs für ein SIEM |
| [AUDIT.de.md](AUDIT.de.md) | Das Audit-Log des iPhones: was eine Zeile enthält, wo es liegt, wie du es prüfst, alle Ereignisse |
| [SECURITY-QUESTIONNAIRE.de.md](SECURITY-QUESTIONNAIRE.de.md) | Kurze Antworten für eine Lieferantenprüfung, die Software-Stückliste der iPhone-App |
| [MDM.de.md](MDM.de.md) | Verwaltete iPhones: verwaltete App-Konfiguration (jeder Schlüssel), Policy-Codes, Firewall-Hosts und Offboarding |
| [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md) | Deploys, die sich bündeln lassen: grüne CI, Health-Check mit Rollback, Deploy-Fenster, Risiko-Ampel |
| [AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md) | Was das Abschalten von Auto-Deploy ändert und wie du es wieder einschaltest |
| [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md) | Die Fehlermeldungen der App und was zu tun ist |
| [CLI.de.md](CLI.de.md) | Eine kurze Übersicht der `deploys`-Befehle; die vollständige Referenz ist [CLI.md](CLI.md) *(englisch)* |
| [FAQ.de.md](FAQ.de.md) | Kurze Antworten |
| [GLOSSARY.de.md](GLOSSARY.de.md) | Ignored Build Step, Preview, Blueprint und andere Begriffe |
| [ZAHLEN.md](ZAHLEN.md) | Wie wartende Commits und PRs gezählt werden |
| [ERSPARNIS.md](ERSPARNIS.md) | `deploys simulate` und `deploys ledger`: was Auto-Deploy kostet, was das Abschalten gespart hat (Schätzungen) |
| [TEAM.de.md](TEAM.de.md) | Team-Modus: eine gemeinsame `deploy-center.json`, Beobachter, das Vier-Augen-Prinzip |
| [CHANGE-MANAGEMENT.de.md](CHANGE-MANAGEMENT.de.md) | Change-Management: Changes an der Produktion einordnen, freigeben, planen, zurückrollen und belegen |
| [KEYS.de.md](KEYS.de.md) | Schlüssel und Tokens: Rechte, ein Schlüssel je Gerät, Abläufe, Wechsel, Single Sign-on, MDM-Schlüssel |
| [GUARD.de.md](GUARD.de.md) | Der Wächter, der Auto-Deploy wieder abschaltet, und Auto-Deploy für ein paar Stunden erlauben |
| [PERF.de.md](PERF.de.md) | Der Leistungswächter: wie voll der Mac ist, schwere Prüfungen, die auf Platz warten, verwaiste Prozesse |
| [EXTRAS.de.md](EXTRAS.de.md) | Die Zusatzbefehle in `lib/x-*.sh` (`deploys more`) und wie man einen dazulegt |
| [CLAUDE-WATCH.de.md](CLAUDE-WATCH.de.md) | Claude-Code-Sitzungen im Blick: Tokens und geschätzte Kosten je Sitzung, Projekt, Modell und Tag; passendes Modell, Schleifen, zu lange Sitzungen, Tagesbericht |
| [LOCAL-SESSIONS.de.md](LOCAL-SESSIONS.de.md) | Der Zähler für lokale Claude-Code-Sitzungen auf diesem Mac |
| [PRS.de.md](PRS.de.md) | Pull Requests pflegen: frei von Merge-Konflikten halten und mergen, sobald die Checks grün sind (`deploys prs`) |
| [REPOS.de.md](REPOS.de.md) | Repos pflegen: lokale Checkouts auf dem Stand von origin/main, gemergte Branches zurück auf main |
| [CLAUDE-IN-APP.de.md](CLAUDE-IN-APP.de.md) | Claude in der App mit deinem eigenen Schlüssel: Fehler erklären, Release Notes, Ship-Check |
| [SCAN.de.md](SCAN.de.md) | Bug-Scan: Claude Code sieht ein Repo durch und öffnet einen Fix-PR; die Sicherheitsprüfung |
| [AUTOFIX.de.md](AUTOFIX.de.md) | Ein fehlgeschlagener Build geht an eine Claude-Code-Routine, der Fix wird nach deinem Merge deployt |
| [WORKLOG.de.md](WORKLOG.de.md) | Was Sitzungen an einem Pull Request geprüft haben: aufgesetzt, Typprüfung, Tests, Modell; neben dem Pull Request, nie eine Sperre |
| [STATE.de.md](STATE.de.md) | Das Gedächtnis eines Projekts auf diesem Mac: Entscheidungen, bekannte Fehler mit Fix, Regeln; Claude-Code-Sitzungen bekommen es zum Start |
| [TASKS.de.md](TASKS.de.md) | Aufgaben: eigene Prompts an eine Claude-Code-Routine, einmal, stündlich, täglich oder wöchentlich |
| [CLAUDE-CODE.de.md](CLAUDE-CODE.de.md) | Deploy Center mit Claude Code: das Plugin, ein CLAUDE.md-Block, das Sicherheitsmodell |
| [ARCHITECTURE.de.md](ARCHITECTURE.de.md) | Wie die Teile zusammenpassen: App, CLI, Hosts, Schlüsselbund, iPhone, Widgets, MCP, auf einer Seite |
| [NEW-MAC.de.md](NEW-MAC.de.md) | Umzug auf einen neuen Mac: Einstellungen exportieren, importieren, Schlüssel neu anlegen |
| [UNINSTALL.de.md](UNINSTALL.de.md) | Die App, den Schlüssel und alles, was sie gespeichert hat, entfernen |
| [GITLAB.de.md](GITLAB.de.md) | GitLab als Quelle neben GitHub: `glab` oder `GITLAB_TOKEN`, dein eigenes GitLab |
| [providers/README.de.md](providers/README.de.md) | Welcher Hoster was kann: eine Tabelle, dann eine Seite je Hoster, etwa [Vercel](providers/vercel.de.md) und [Render](providers/render.de.md) |
| [IPHONE.de.md](IPHONE.de.md) | Die iPhone-App: mit dem Mac verbinden, mit Face ID deployen und zurückrollen, Mitteilungen, Widgets |
| [IPHONE-DATA.de.md](IPHONE-DATA.de.md) | Die iPhone-App für IT und Datenschutz: Datenfluss, jeder API-Aufruf, was auf dem Gerät bleibt, Netze und MDM |
| [PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md) | DSGVO-Vorlagen für Firmen mit der iPhone-App: Verzeichnis der Verarbeitungstätigkeiten, DSFA, Löschkonzept |
| [REMOTE.de.md](REMOTE.de.md) | Den Mac vom iPhone steuern: signierte Befehle, Klassen ein- oder ausschaltbar, live standardmäßig aus |
| [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md) | Die Mac-Widgets und die iPhone-App: woher sie ihre Daten haben, wie man sie baut |
| [PROVIDERS.de.md](PROVIDERS.de.md) | Eine Plattform hinzufügen: eine Datei in `providers/`, der Vertrag, die Tests |
| [GITHOSTS.de.md](GITHOSTS.de.md) | Einen Git-Host hinzufügen (Bitbucket, Gitea, …): Repo-Slug, Funktionen, Tests |
| [../README-CLI.de.md](../README-CLI.de.md) | Die CLI für sich: Installation unter Linux, WSL und in CI, Schlüssel, Docker |
| [GOOD-FIRST-ISSUES.de.md](GOOD-FIRST-ISSUES.de.md) | Kleine Aufgaben für einen ersten Pull Request |
| [LISTED-IN.md](LISTED-IN.md) | Awesome-Listen und Verzeichnisse, in denen Deploy Center steht (nur Englisch) |
| [../examples/README.de.md](../examples/README.de.md) | Deployen ohne Mac (CI) |
| [../integrations/README.de.md](../integrations/README.de.md) | Die Erweiterungen: Prompt, Raycast, Alfred, SwiftBar, Editoren, Benachrichtigungen und mehr |
| [IDEAS.md](IDEAS.md) *(englisch)* | Fixes und Ideen aus dem Lesen des ganzen Repos, mit Aufwand, Nutzen und dem Pull Request dazu |
| [RELEASING.md](RELEASING.md) *(englisch)* | Mac-App und CLI veröffentlichen: Zertifikat, Notarisierung, Sparkle, Homebrew, was tun, wenn ein Schritt scheitert (für Maintainer) |
| [APP-STORE.md](APP-STORE.md) *(englisch)* | Die iPhone-App veröffentlichen (für Maintainer) |

Welche Seiten es auf Deutsch gibt und was bei einer Änderung mitzuziehen ist, steht unter „Language“ in
[README.md](README.md).
