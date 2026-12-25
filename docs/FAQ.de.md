# FAQ (Deutsch)

Die deutsche Fassung von [FAQ.md](FAQ.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

## Was kostet es?
Nichts. Deploy Center ist kostenlos und Open Source (MIT). Du zahlst deinen Hosts (Vercel, Render und die zuschaltbaren: Netlify, Cloudflare Pages, AWS Amplify, DigitalOcean, Coolify, Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Cloudflare Workers, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy) für die Builds, die du startest, und es werden weniger.
`deploys simulate` schätzt, was Auto-Deploy dich im Monat kostet, `deploys ledger`, was das Abschalten gespart hat: [SAVINGS.de.md](SAVINGS.de.md).

## Deployt es von allein etwas?
Nein, nicht solange du keine Automatik einschaltest. Es deployt, wenn du **Deploy** drückst oder einen `deploys`-Befehl ausführst. Vier Dinge deployen von selbst, jedes ist aus, bis du es einschaltest: geplante Deploys (`deploys schedule`, `deploys deploy-at`, oder [`scripts/daily-deploy.plist.example`](../scripts/daily-deploy.plist.example) auf dem Mac bzw. [examples/](../examples/) für CI), der Speed-Modus mit `deploys speed set deploy on` (dann deployt er die Änderungen nach jeder Runde, [PRS.de.md](PRS.de.md)), Autoship (`deploys autoship`, für Projekte und Commit-Muster, die du einstellst) und Autofix (es deployt seinen gemergten Fix, solange der Build noch rot ist, [AUTOFIX.de.md](AUTOFIX.de.md)). Die tägliche Erinnerung in den Einstellungen ist nur eine Mitteilung, und nur wenn etwas wartet. Die Liste aller Hintergrundjobs steht in [SECURITY.md](../SECURITY.md#what-starts-a-build-and-what-runs-on-its-own).

## Was passiert, wenn ich Auto-Deploy abschalte?
Siehe [AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md). Kurz: Vercel verliert die Git-Verbindung (das Repo wird gemerkt), bei Render wird Auto-Deploy auf *Off* gestellt, und ein Push baut nichts.

## Kann ich zurück?
Ja: `deploys vercel autodeploy-on <projekt>` verbindet Git wieder aus dem gemerkten Repo, `deploys render autodeploy-on <service>` stellt Auto-Deploy auf *On Commit* (beide mit `--all`; mit `--dry-run` siehst du vorher, was sich ändern würde). Die Dashboards gehen auch. Siehe [AUTO-DEPLOY.md](AUTO-DEPLOY.md#back-to-auto-deploy).

## Wo liegt mein Render-Schlüssel?
In deinem macOS-Schlüsselbund, als Eintrag `deploy-center-render`. `deploys` gibt ihn über stdin an `curl`, er steht also nicht in der Prozessliste, und sendet ihn nur an api.render.com. Der Schlüssel gibt vollen Zugriff auf dein Render-Konto, und Render kennt keine engeren Schlüssel: leg einen eigenen nur für Deploy Center an (Account settings → API keys), dann kannst du ihn allein widerrufen, ohne andere Werkzeuge zu stören, und tausche ihn ab und zu (`deploys creds --max-age 90` sagt, wann).

## Sendet die App Daten irgendwohin?
Keine Telemetrie, kein Konto, kein Server von uns. Sie spricht mit deinen Hosts über deine Anmeldungen, mit GitHub über dein `gh`-Login, mit deinen eigenen Seiten für Logos und die Prüfung nach einem Deploy, mit den öffentlichen Statusseiten von Vercel, Render und GitHub (ein einfaches GET, nichts von dir) und einmal am Tag mit `deploycenter.app/appcast.xml`, um zu sehen, ob eine neue Version da ist; das Update selbst kommt von GitHub (Einstellungen → **Automatisch nach Updates suchen** schaltet die tägliche Prüfung ab). Claude bekommt maskierten Text oder Code nur, wenn du Claude in der App (eigener Schlüssel), Autofix, einen Bug-Scan oder die PR-Pflege (dein Claude-Konto) einschaltest. Bei `deploys codex` liest OpenAI Codex den Code deiner Repos, wenn du es startest oder planst; zweite Meinung, Erklärungen und Fixes nutzen Claude. Der Sicherheitscheck fragt, wenn du ihn startest, `api.osv.dev` nach deinen Paketen. Mehr: [SECURITY.md](../SECURITY.md#what-is-sent-where) (englisch).

## Brauche ich die GitHub-CLI?
Zum Deployen nein. Um zu sehen, was wartet (wartende Commits und PRs, **Alle mit Änderungen anhaken**, `deploys changed` und `deploy-changed`), ja: Das liest GitHub über `gh`.

## GitLab oder Bitbucket?
GitLab ja: Für ein Projekt, dessen Repo auf gitlab.com oder deinem eigenen GitLab liegt, wird das Wartende (Commits, gemergte und offene Merge Requests) über `glab` oder `GITLAB_TOKEN` von GitLab gelesen. Siehe [GITLAB.de.md](GITLAB.de.md). Bitbucket und andere Hosts noch nicht: Bei diesen Projekten ist der Branch-Stand unbekannt.

## Wie stelle ich die App auf Englisch oder Deutsch?
Einstellungen → Allgemein → **Sprache**: English, Deutsch oder die Sprache des Macs (Standard). Es gilt nach einem Neustart (**Jetzt neu starten** steht gleich dabei); die Widgets folgen. Meldungen der `deploys`-CLI bleiben englisch.

## Wie aktualisiere ich?
Die App prüft einmal am Tag (Einstellungen → Allgemein → **Automatisch nach Updates suchen**) und über **Nach Updates suchen …** im App-Menü. Sparkle zeigt, was neu ist, und installiert, sobald kein Deploy läuft. Mit Homebrew: `brew upgrade --cask --greedy deploy-center`.

## Windows oder Linux?
Die App braucht macOS 15 oder neuer. Das Skript `deploys` ist bash und läuft unter Linux und in WSL (installiere es in der Linux-Distribution): `curl -fsSL https://deploycenter.app/install.sh | sh`. In CI kommt der Schlüssel aus `RENDER_API_KEY` statt aus dem Schlüsselbund. Siehe [examples/](../examples/). Auf einem Linux-Desktop zeigt ein [Waybar-Modul](../integrations/prompt/README.de.md) die Zahlen in der Leiste, und ein [rofi- oder dmenu-Menü](../integrations/rofi/README.de.md) listet die Projekte, wo der Mac die Menüleiste hat. Eine Anleitung: [Deploy-Status unter Linux: Waybar, rofi und tmux](https://deploycenter.app/de/anleitungen/deploy-status-auf-dem-linux-desktop-waybar-rofi-und-tmux/).

## Ich habe ein Vercel-Projekt getrennt, bevor ich Deploy Center benutzt habe. Es steht „Repo unbekannt“.
Sag ihm, woher das Projekt deployt: `deploys vercel map mein-projekt ich/mein-repo main`.

## Mein Login hat mehrere Vercel-Teams.
`deploys vercel team <id>` wählt eins. Die Fehlermeldung nennt die IDs.

## Ein Monorepo baut bei jedem Deploy jedes Projekt.
Nimm Vercels Ignored Build Step, siehe [GLOSSARY.de.md](GLOSSARY.de.md#ignored-build-step).

## Ein Build lief, obwohl Auto-Deploy aus ist.
Führe `deploys triggers` aus. Es listet Builds der letzten 24 Stunden, die niemand von hier gestartet hat, GitHub-Workflows, die deployen, und Render-Blueprints mit Auto-Sync.

## Wie werden „wartende Commits“ und „wartende PRs“ gezählt?
Siehe [NUMBERS.de.md](NUMBERS.de.md).

## Wo sehe ich, was deployt wurde, und kann ich es exportieren?
Das Deploy-Journal auf deinem Mac listet jeden Deploy. `deploys journal export` schreibt es als CSV, `deploys journal report` als Monatsbericht in Markdown. Siehe [JOURNAL.de.md](JOURNAL.de.md).

## Wie finde ich schnell die fehlgeschlagenen Render-Dienste?
Tippe `is:failed host:render` ins Suchfeld und speichere es mit dem Lesezeichen-Knopf. Siehe [SEARCH.de.md](SEARCH.de.md).

## Wie lese ich ein fehlgeschlagenes Build-Log schnell?
Öffne das Projekt und sein Build-Log. **Nur Fehler** behält die Zeilen um Fehler herum; **Zum ersten Fehler**, **Voriger Fehler** und **Nächster Fehler** springen zwischen ihnen; **Mehr laden** zeigt bis zu 2000 Zeilen statt der letzten 200. **Neu seit letztem Erfolg** vergleicht mit dem letzten Build, der live ging, und zeigt nur die Warnungen und Fehler, die er nicht hatte, meist genau das, was kaputtging. **Für Claude kopieren** kopiert einen Prompt mit dem Fehler und dem Log drumherum. Eine bekannte Meldung hat einen Link zur Seite mit Lösungen. Das Log zu lesen ändert nichts.

## Wie prüfe ich meine Produktionsseiten nach einem Deploy?
`deploys site-check` führt fünfzehn Checks jeder Produktionsseite auf einmal aus: DNS, Suchmaschinen, Sicherheits-Header, Weiterleitungen, gemischte Inhalte, Cookies, Cache, Kompression, Head-Tags, TLS, fehlende Seiten, security.txt, Bilder, Sitemap und Barrierefreiheit. Es zeigt eine Zeile je Check und endet bei einem Problem mit Exit 1, passt also in ein Skript nach einem Deploy. In der Mac-App führt die Karte „Seiten-Checks“ unter Einstellungen → Plattformen dasselbe aus. Die [Anleitungen](https://deploycenter.app/de/anleitungen/#sites) haben zu jedem Check eine Seite mit den Lösungen. Es liest nur.

## Wie prüfe ich meine GitHub-Repos auf Sicherheitslücken?
`deploys repo-check` prüft die Repos deiner Projekte in einem Lauf: offene Sicherheitswarnungen, Secret- und Code-Scanning, Branch-Schutz, Actions-Rechte und -Pinning, Laufzeiten, Ordnung und Bot-Pull-Requests. `--markdown` druckt eine Liste zum Einfügen in ein Issue. Es ändert nichts auf GitHub; die [Anleitung](https://deploycenter.app/de/anleitungen/github-repos-absichern-workflows-und-branch-schutz/) zeigt, wo jede Einstellung ist.

## Etwas funktioniert nicht.
Siehe [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md).

## Gibt es Vorschau-Deploys?
Wo der Host sie hat: `deploys deploy <projekt> --preview` (Vercel, Cloudflare Pages, AWS Amplify; siehe [die Host-Tabelle](providers/README.de.md)). Render, Netlify, DigitalOcean und Coolify haben hier keinen Vorschau-Deploy.

## Kann ich zurückrollen?
Ja, bei jedem Host außer einem reinen Deploy-Hook: der Rollback-Knopf in der App oder `deploys <host> rollback <projekt>`. `deploys verify` rollt von allein zurück, wenn die Seite nach einem Deploy mit 5xx antwortet, außer du gibst `--no-rollback` an. Siehe [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md).

## Was zeigt die iPhone-App auf dem Sperrbildschirm?
Mitteilungen nennen das Projekt und was passiert ist, außer „App sperren“ ist an (oder Namen sind maskiert): dann sagen sie nur, dass ein Projekt Neuigkeiten hat, und die Live-Aktivität eines Deploys sagt „Ein Deploy“. Morgen- und Abendbericht enthalten nur Zahlen. Widgets markieren Projektnamen als privat, damit iOS sie bei gesperrtem Gerät ausblenden kann. Kein Schlüssel und keine Logzeile erreicht je den Sperrbildschirm. Mehr: [SECURITY.md](../SECURITY.md#on-the-iphone-itself).

## Warum aktualisiert sich die Live-Aktivität nicht, wenn die App geschlossen ist?
Aktualisierungen bei geschlossener App brauchen Push-Mitteilungen von einem Server, und Deploy Center hat keinen: Die App spricht mit deinen Schlüsseln direkt mit den Anbietern. Die Live-Aktivität wird aktualisiert, solange die App läuft; nach 90 Sekunden ohne Aktualisierung sagt sie, wie alt sie ist.

## Gibt es eine Apple-Watch-App?
Nein. Eine Watch-App ist ein eigenes Ziel mit eigener Signierung; Mitteilungen der iPhone-App kommen wie gewohnt auf der Uhr an. Sie steht auf der Liste in [ROADMAP.md](ROADMAP.md).

## Gibt es eine iPhone-App?
Sie ist für den App Store gebaut: was wartet, Deploy und Rollback mit Face ID und Widgets, nur für Vercel und Render. Wie sie funktioniert: [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md).

## Welche Widgets gibt es?
Auf dem Mac (Rechtsklick auf den Schreibtisch → Widgets bearbeiten → Deploy Center): **Deploy Center** (wartende Pull Requests, Builds, Fehlschläge und die Ersparnis), **Heute** (Sitzungen, Deploys, Pull Requests und die Last des Macs heute), **Fehlgeschlagene Deploys**, **Offene Ausfälle** (fehlgeschlagen und ohne guten Deploy danach, mit Dauer), **Nächster geplanter Deploy**, **Mac-Last** (freier Speicher und Platz, Wärme, die Lastbremse, „Platte voll in N Tagen“) und **Rückstau** (offene Pull Requests, heute gemergt, der Trend und der Speed-Modus). Ab macOS 26 zeigt ein Steuerelement im Kontrollzentrum, ob der Speed-Modus an ist. Auf dem iPhone: „Deploy Center“, „Deploy Center, gefiltert“ (eine Plattform oder nur fehlgeschlagene Deploys), „Fehlgeschlagene Deploys“, „Offene Ausfälle“ und „Mac“ (wie ausgelastet der verbundene Mac ist) und ab iOS 18 Steuerelemente ([IPHONE.de.md](IPHONE.de.md)). Widgets zeigen nur und halten keine Schlüssel; ein Tipp öffnet die App.

## Kann mein Team es nutzen?
Ja, ohne Server: eine gemeinsame `deploy-center.json` je Repo, Beobachter-Modus und eine optionale Zwei-Personen-Regel. Siehe [TEAM.de.md](TEAM.de.md).

## Brauche ich einen Anthropic-Schlüssel?
Nur für Claude in der App (Fehler erklären, Release-Notes, Ship-Check). Autofix nutzt stattdessen eine Claude-Code-Routine. Siehe [CLAUDE-IN-APP.de.md](CLAUDE-IN-APP.de.md).

## Wo finde ich die Schritt-für-Schritt-Anleitungen?
Auf der Website: [alle Anleitungen auf Englisch](https://deploycenter.app/guides/), die [deutschen Anleitungen](https://deploycenter.app/de/anleitungen/) (Build-Minuten, Deploy-Warteschlange, automatischer Rollback, Monorepo-Regeln, Deploy-Freeze, Statusseite, täglicher Deploy, Risiko-Prüfung), die [Vergleiche](https://deploycenter.app/de/vergleich/) und der [Blog](https://deploycenter.app/de/blog/).

## Wie sperre ich Deploys am Freitagnachmittag?
`deploys freeze add fri 15:00 --reason "kein Deploy vor dem Wochenende"` schreibt eine Sperrzeit in `window.json`, ohne JSON zu bearbeiten; `deploys freeze` listet die Regeln nummeriert und sagt, ob Deploys gerade gesperrt sind. In einer Sperrzeit starten `deploy`, `deploy-changed --yes` und das Deploy der App nicht. Eine fertige Datei: [examples/config/window-friday-freeze.json](../examples/config/window-friday-freeze.json). Siehe [SAFE-DEPLOY.md](SAFE-DEPLOY.md#3-deploy-window--freeze) (englisch).

## Kann ich trotzdem in einer Sperrzeit deployen?
Ja, mit einer Begründung: `deploys deploy-changed --yes --force "Hotfix für die Anmeldeseite"`. Jedes so gestartete Projekt bekommt einen `forced`-Eintrag im Journal mit Sperrzeit und Begründung. Vorschauen, Rollbacks und `verify` hält eine Sperrzeit nie auf, denn ein Rollback ist eine Reparatur.

## Zu welchem Tag gehört eine Sperrzeit über Mitternacht, und welche Zeitzone gilt?
Eine Regel wie `"from": "22:00", "to": "06:00"` gehört zu dem Tag, an dem sie beginnt. Es gilt die Uhr dieses Macs, außer `window.json` nennt eine Zone: `{"tz": "Europe/Berlin", "deny": [...]}`. `deploys window` warnt vor Schlüsseln, Zeiten und Tagen, die es nicht versteht ([CLI.de.md](CLI.de.md)).

## Wie führe ich vor oder nach einem Deploy ein Skript aus?
Lege eine ausführbare Datei namens `pre-deploy*` oder `post-deploy*` in `~/.config/deploys/hooks.d`. Sie bekommt `DEPLOYS_PLATFORM`, `DEPLOYS_PROJECT`, `DEPLOYS_SHA` und nach dem Start `DEPLOYS_STATE`. Ein `pre-deploy`-Hook mit Exit-Code ungleich 0 stoppt diesen Start; ein `post-deploy`-Hook kann nichts stoppen. Drei Beispiele stehen in [examples/config/hooks.d/](../examples/config/hooks.d/), die Regeln in [CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd) (englisch).

## Kann ein Repo über `hooks.d` ein Skript auf meinem Mac starten?
Nein. Hooks werden nur aus deinem eigenen Konfigurationsordner gelesen, nie aus einem Repo oder einer gemeinsamen `deploy-center.json`. Eine Hook-Datei, in die die Gruppe oder andere schreiben dürfen oder die einem anderen Konto gehört (root ausgenommen), läuft nicht; die Meldung sagt, was du mit `chmod` ändern musst.

## Was, wenn ein Hook hängt?
Nach `DEPLOYS_HOOK_TIMEOUT` Sekunden (Standard 300; `0` heißt ohne Grenze) wird der Hook gestoppt und gilt als fehlgeschlagen. Bei einem `pre-deploy`-Hook heißt das: Der Start wird abgelehnt. Die Grenze setzt `perl`, `timeout` oder `gtimeout` auf dem Rechner voraus; ohne eines davon läuft ein hängender Hook ohne Limit und kann den Start blockieren.

## Ist `hooks.d` dasselbe wie `deploys hooks install`?
Nein. `deploys hooks install` legt einen Git-`pre-push`-Hook in ein Repo, der zeigt, welche Builds ein Push starten würde. `hooks.d` hat mit Git nichts zu tun: Seine Skripte laufen um ein Deploy herum, das du aus Deploy Center startest.

## Kann ich begrenzen, was Builds im Monat kosten?
Ja, für Vercel: `deploys budget set 50` (Dollar im Monat; auch `--strict`). Das ist eine Prüfung, keine harte Obergrenze: Sie nutzt die Kosten bis gestern plus eine Schätzung, ein Monat kann also trotzdem über der Zahl enden. Bevor `deploy-changed --yes` etwas startet, addiert es die Kosten dieses Monats bis gestern und die Schätzung des Plans; über dem Budget hält es an, außer du gibst `--force "Grund"` an, was ins Journal kommt. Ohne `--strict` warnt es und macht weiter, wenn die Kosten nicht lesbar sind; mit `--strict` hält es an. Render hat keine Abrechnungs-API und zählt nicht mit. [examples/config/budget.json](../examples/config/budget.json) ist die Datei, die es schreibt.

## Wie lasse ich reine Doku-Änderungen von allein live gehen?
Mit einer Regel in `rules.json`: `when` die geänderten Pfade nur `docs/**` sind und CI grün ist, `then` `deploy`, und das tägliche Deploy mit `--by-rules` laufen lassen. Sperrzeit und Budget zählen weiter. `deploys rules check` zeigt jede Regel gegen jedes wartende Projekt und was nicht erfüllt war. Beispiel: [examples/config/rules-docs-ship.json](../examples/config/rules-docs-ship.json). Siehe [CLI.md](CLI.md#rules) (englisch).

## Welche Regel gewinnt, wenn zwei passen, und wie schreibe ich „oder“?
Die erste aktive Regel, die auf ein Projekt passt, entscheidet. Alle Bedingungen innerhalb einer Regel müssen zutreffen (UND). Für „fünf Commits oder drei Tage“ schreibst du zwei Regeln, wie in [examples/config/rules-collect-then-ship.json](../examples/config/rules-collect-then-ship.json). Eine `deploy`-Regel ohne jede Bedingung wird ignoriert, weil sie alles deployen würde.

## Wie nehme ich ein Projekt aus der Liste?
`deploys ignore mein-projekt` lässt es aus `changed` und `deploy-changed` heraus; `deploys ignore mein-projekt --undo` zählt es wieder mit, und `deploys ignore --list` zeigt, was ignoriert wird. Ein Team kann ein Projekt für alle mit `ignored` in `deploy-center.json` ignorieren; ein Mac kann es für sich wieder mitzählen ([TEAM.de.md](TEAM.de.md)).

## Woher kommt eine Einstellung, und wo liegt mein Konfigurationsordner?
`deploys config` zeigt jede wirksame Einstellung und woher sie kommt (eine gemeinsame Datei im Repo oder dieser Mac); `--json` gibt dasselbe für Skripte aus. `deploys where` nennt den Konfigurationsordner (`~/.config/deploys` oder `DEPLOYS_CONFIG`), die Version und woher die Schlüssel kommen.

## Kann ein Teammitglied oder ein CI-Job nur ansehen und nicht deployen?
Ja: Beobachter-Modus. Setze `DEPLOYS_READONLY=1`, lege die Datei `~/.config/deploys/readonly` an (`deploys readonly on`) oder trage ein GitHub-Login unter `observers` in `deploy-center.json` ein. Alle Befehle, die nur lesen, laufen weiter; Befehle, die etwas starten, stoppen oder umschalten, lehnen ab, bevor sie etwas aufrufen. `freeze` bleibt erlaubt, da es nur Zeiten sperrt ([TEAM.md](TEAM.md#2-observer-mode), englisch).

## Hält die Zwei-Personen-Regel jemanden mit Vercel-Login auf?
Nein. Der Team-Modus hält ein Team einheitlich, erzwingt aber nichts: Wer ein Vercel- oder Render-Login hat, kann weiter im Dashboard deployen. Erzwingen geht mit den Rollen der Plattformen und dem Branch-Schutz von GitHub. Deploy Center macht den vereinbarten Weg zum einfachen und schreibt jede Ausnahme auf ([TEAM.de.md](TEAM.de.md)).

## Mein geplanter GitHub-Workflow hat ohne Fehler aufgehört.
GitHub schaltet einen `schedule:`-Workflow ab, wenn das Repo 60 Tage lang keine Aktivität hatte, und ein privates Repo, das nur das tägliche Deploy enthält, ist genau das. Schau ab und zu in den Actions-Tab und lass den Workflow melden, wenn ein Lauf fehlschlägt ([examples/README.md](../examples/README.md), englisch).

## Wie deploye ich nur, was CI bestanden hat?
`deploys deploy-changed --when-green --yes` deployt den Commit, dessen Checks bestanden haben. Auf ausstehende Checks wird gewartet (bis `--wait`, Standard 30 Minuten), rote werden übersprungen und die fehlgeschlagenen Checks genannt, und ein Commit ganz ohne Checks geht durch. In der App zeigt ein rotes CI „CI is red“, hält einen Deploy aber nicht zurück. Siehe [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md).

## Wie sehe ich, was Auto-Deploy kosten würde, bevor ich es abschalte?
`deploys simulate` schätzt einen Monat Auto-Deploy neben einem Deploy pro Tag, aus den Pushes auf GitHub und dem durchschnittlichen Build jedes Projekts; `deploys ledger` zeigt, was das Abschalten bisher gespart hat. Jede Zahl ist eine Schätzung und sagt das. Siehe [SAVINGS.de.md](SAVINGS.de.md).

## Kann ein KI-Agent für mich deployen?
Nur wenn du es erlaubst. Der MCP-Server liest standardmäßig nur; die Werkzeuge für Deploy und Rollback gibt es nur, wenn er mit `DEPLOYS_MCP_ALLOW_DEPLOY=1` gestartet wird, und selbst dann fragt er dich vor jedem. Deny-Regeln in den Einstellungen von Claude Code können sie ganz verbieten. Siehe [CLAUDE-CODE.de.md](CLAUDE-CODE.de.md).

## Stoppt das Abschalten von Auto-Deploy auch Preview-Builds?
Nicht immer, und es hängt vom Anbieter ab. Bei Netlify und Cloudflare Pages stoppt der Schalter auch Previews, wenn du sie nicht mit einer Regel behältst; bei Render sind Pull-Request-Previews eine eigene Einstellung; bei Vercel entscheidet ein Ignored Build Step pro Branch. Siehe [die Anbieter-Tabelle](providers/README.de.md).

## Was wird aus einem Vercel-Deploy-Hook, wenn ich Git trenne?
Er geht mit der Verbindung: Vercel führt Deploy-Hooks in den Git-Einstellungen des Projekts. Verbindest du das Repo wieder, lege den Hook neu an und trage die neue Adresse dort ein, wo die alte stand (ein CMS, ein Cronjob). Hooks anderer Hosts bleiben. `deploys triggers` listet, was noch einen Build starten kann. Siehe [Auto-Deploy](AUTO-DEPLOY.de.md).

## Kann ich Production abschalten und die Previews behalten?
Ja, bei Hosts, die beides trennen. **Netlify:** Die zweite Ignore-Regel auf [der Netlify-Seite](providers/netlify.de.md) überspringt nur Production-Builds nach einem Push. **Cloudflare Pages:** Production und Previews haben im Dashboard je einen Schalter; `deploys cloudflare autodeploy-off` schaltet beide ab. **Vercel:** ein [Ignored Build Step](GLOSSARY.de.md#ignored-build-step), der den Production-Branch überspringt, bei weiter verbundenem Repo. **Render:** Previews für Pull Requests sind eine eigene Einstellung neben Auto-Deploy.

## Mergt Deploy Center Pull Requests?
Nur, wenn du es einschaltest. `deploys prs` hält deine offenen Pull Requests frei von Merge-Konflikten: Es führt die Basis-Branch in einen konfliktierenden Branch, mit Claude Code, wenn git es allein nicht schafft, und lässt GitHub Branches, die zurückliegen, auf den neuesten Stand bringen. Grüne Pull Requests zu mergen ist ein eigener Schalter (`deploys prs set autoMerge on`). Beides ist aus, bis du es einschaltest. [PRS.de.md](PRS.de.md)

## Was ist der Speed-Modus?
`deploys speed on` oder der Blitz im Hauptfenster ist für einen Rückstau vieler Pull Requests gedacht: Er läuft die PR-Runden ohne die fünfminütige Pause, parallel. Nach einer Runde, die etwas gemergt hat, lässt er Autofix fehlgeschlagene Builds bearbeiten (`deploys speed set autofix off` schaltet das aus); die geänderten Projekte deployt er nur mit `deploys speed set deploy on`, das standardmäßig aus ist. Standardmäßig ist er aus. [PRS.de.md](PRS.de.md)

## Wo liegen meine Claude-Konten?
Jedes Konto, das du für diese Funktionen hinzufügst, ist ein eigener Ordner unter `claude-profiles/` im Einstellungsordner von Deploy Center, Rechte 700. `deploys prs claude remove <name>` meldet es ab und löscht den Ordner. [SECURITY.md](../SECURITY.md#keys-and-secrets)

## Was zeigt der Sitzungszähler?
`deploys local-sessions` zählt die Claude-Code-Sitzungen auf diesem Mac, markiert Aufgaben, die auf einem Repo hätten gebündelt werden sollen, Zwillinge und untätige Sitzungen, und listet die überzähligen, die du schließen kannst. [Sitzungen](LOCAL-SESSIONS.de.md)

## Wie ziehe ich Deploy Center auf einen neuen Mac um?
`deploys settings export --out <datei>` schreibt die Einstellungen dieses Macs (auch die gemerkten Vercel-Repos) ohne Schlüssel in eine Datei; `deploys settings import <datei> --yes` schreibt sie auf dem neuen Mac und behält jede ersetzte Datei als `.bak`. Das Journal zieht mit `deploys journal backup` und `restore` um, Schlüssel richtest du per Anmeldung oder Schlüsselbund neu ein. [Anleitung](https://deploycenter.app/de/anleitungen/deploy-center-auf-einen-neuen-mac-umziehen/)

## Warum verschwinden die wartenden Zahlen eine Weile?
GitHubs stündliches API-Budget für dein Login war fast aufgebraucht: Unter 300 übrigen Aufrufen werden nur Branch-Köpfe gelesen, was Änderungen hat, stimmt also weiter, aber die Zahlen warten auf den Reset. `deploys github-budget` zeigt, was übrig ist. [Anleitung](https://deploycenter.app/de/anleitungen/github-api-limit-bei-vielen-repos/)

## Kann ich `deploys` in einem Skript oder Cron-Job nutzen?
Ja. Jeder Befehl endet mit 0, wenn er fertig ist, mit 2 bei einem falschen Aufruf und mit 1 bei einem Fehler; `watch` und `deploy --wait` sagen außerdem, ob ein Deploy fehlschlug (1), sich nicht verfolgen ließ (3) oder über `--timeout` lief (4). `--json` gibt es bei jedem Befehl, der etwas auflistet. [Anleitung](https://deploycenter.app/de/anleitungen/deploys-in-skripten-exit-codes-und-json/)

## Was passiert mit Arbeit, die eine Claude-Code-Session liegen ließ?
`deploys repos stranded` listet Ordner mit Änderungen, die niemand committet oder gepusht hat, und `deploys repos rescue <ordner> --yes` schiebt sie auf einen neuen Branch mit Entwurfs-PR, ohne den Ordner anzufassen. [Repos](REPOS.de.md)

## In welchen Editoren und Launchern lässt es sich anzeigen?
VS Code, Cursor und Windsurf (eine Erweiterung), Neovim (ein Plugin), Emacs (ein Paket), JetBrains-IDEs und Zed (External Tools und Tasks), Raycast und Alfred, SwiftBar oder xbar in der Menüleiste und dein Shell-Prompt oder tmux. Jedes ruft dieselbe `deploys`-CLI auf, hält keine Schlüssel und deployt erst nach deiner Bestätigung; JetBrains, Zed, Alfred, SwiftBar und der Prompt lesen nur. [Integrationen](../integrations/README.de.md)

## Kann ein Unternehmen die iPhone-App per MDM verteilen?
Ja. Über Apple Business Manager installiert, aktualisiert und entfernt das MDM die App und schickt ihre Konfiguration: die Rolle, gesperrte Projekte, ob Deploys vom Handy erlaubt sind, die App-Sperre. Ohne MDM trägt ein Einrichtungslink einmal je Gerät die Anbieter, das Vercel-Team und das Repo der Teamdatei ein; die Regeln kommen dann aus der Teamdatei. [MDM](MDM.de.md)

## Gibt es Single Sign-on?
Nicht in Deploy Center selbst: Es hat keine Konten. Du meldest dich bei den Anbietern an (GitHub, Vercel, Render), und deren Single Sign-on gilt; ein GitHub-Token muss einmal für jede Organisation mit SAML freigegeben werden, die App zeigt den Link. Rollen kommen aus GitHub-Teams, die dein Verzeichnis abgleichen kann. [Schlüssel](KEYS.de.md), [Teams](TEAM.de.md)

## Wo liegen die Daten?
Auf jedem Gerät: Schlüssel im Schlüsselbund, Einstellungen und Journal auf dem Mac, das Audit-Log auf dem iPhone. Es gibt keinen Server von Deploy Center; die Apps sprechen direkt mit den Anbietern. [Sicherheitsmodell](SECURITY-MODEL.de.md), [Datenfluss der iPhone-App](IPHONE-DATA.de.md)

## Gibt es ein zentrales Audit-Log?
Nein. Jeder Mac führt sein Deploy-Journal und jedes iPhone sein eigenes Audit-Log, beide mit einer Hash-Kette. Sammle sie an einem Mac mit `deploys audit import` oder schicke sie als JSON-Zeilen an dein SIEM. [Compliance](COMPLIANCE.de.md), [Im Unternehmen](ENTERPRISE.de.md)

## Wie erfahre ich von neuen Versionen?
Die App schaut selbst einmal am Tag nach. Ohne App, oder per E-Mail: auf der [Seite des Repos](https://github.com/Pschmetzer/deploy-center) **Watch → Custom → Releases** wählen, oder den [Releases-Feed](https://github.com/Pschmetzer/deploy-center/releases.atom) in einem Feedreader abonnieren.
