# Sicherheitsmodell: was Deploy Center liest, speichert und sendet

Die deutsche Fassung von [SECURITY-MODEL.md](SECURITY-MODEL.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Kürzer und mit Beispielen: [Was Deploy Center liest, speichert und sendet, und wo deine Schlüssel liegen](https://deploycenter.app/de/anleitungen/was-deploy-center-liest-speichert-und-sendet/).

Deploy Center ist eine Mac-App und ein Bash-Skript, die als du laufen, mit deinen eigenen Logins. Es gibt keinen Server, kein Konto und keine Telemetrie. Diese Seite ist die Kurzfassung; [SECURITY.md](../SECURITY.md) im Hauptverzeichnis hat das ganze Bedrohungsmodell, jeden Host, mit dem es spricht, und wie man ein Problem meldet.

## Was es liest

- **Deine Hosts**: Projekt- und Service-Listen, Deploys, Build-Logs und die Auto-Deploy-Einstellung von Vercel, Render und den Hosts zum Zuschalten ([providers/README.de.md](providers/README.de.md)), über den Login der `vercel`-CLI oder einen API-Key, den du angegeben hast.
- **Deine Git-Hosts**: Commits, Vergleiche, Pull Requests, Check-Runs und Workflow-Dateinamen von GitHub (Login der `gh`-CLI) und für Repos dort von GitLab ([GITLAB.de.md](GITLAB.de.md)). Quellcode auf deiner Platte liest es nicht von selbst; für einen Bug-Scan oder Sicherheitscheck startet es Werkzeuge auf einem Klon, den du gewählt hast ([SCAN.de.md](SCAN.de.md)). Bei `deploys codex` liest die Codex CLI eine temporäre Kopie des Standard-Branches.
- **Deine eigenen Seiten**: ihre Icons und ein einfaches GET nach einem Deploy, wenn du `deploys verify` nutzt.
- **Die Konfiguration auf deinem Mac**: `~/.config/deploys` (siehe unten) und die CLI-Logins, die schon da sind.

Alles, was von außen kommt (Projektnamen, Commit-Nachrichten, Build-Logs, eine `deploy-center.json` in einem Repo), gilt als Daten, nie als Code: Es geht als Argument an `jq`, erst nach einer Namensprüfung in API-Pfade und beim MCP-Server als einfache Argumentliste.

## Was es speichert

| Was | Wo | Hinweis |
|---|---|---|
| Der Render-Key, das Claude-Routine-Token, dein Anthropic-Key, die Keys der zuschaltbaren Hosts (u. a. Fly.io, Railway, Heroku, Firebase Hosting, GitHub Pages, Koyeb, Northflank, Scalingo, Azure Static Web Apps, Cloud Run, Clever Cloud, Platform.sh, Deno Deploy), Deploy-Hook-URLs | der macOS-Schlüsselbund, Einträge `deploy-center-…` | Beim Setzen von stdin gelesen, an `curl` über stdin weitergegeben. Nie ein Kommandozeilenargument, nie ausgegeben. In CI kommen sie aus Umgebungsvariablen. |
| Aus welchem Repo und Branch ein Vercel-Projekt deployt hat, die Ignorierliste, Einstellungen, Sperren | `~/.config/deploys` (Modus `0700`) | Keine API-Keys darin. Behalte `vercel-repos.json`, bis Git wieder verbunden ist ([AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md)). |
| Was App und CLI gestartet, zurückgerollt oder abgebrochen haben | das Deploy-Journal, eine Zeile je Eintrag, per Hash verkettet | Verlässt den Mac nie; Fehlertexte sind maskiert ([JOURNAL.de.md](JOURNAL.de.md)). |
| App-Einstellungen | die Einstellungen der App | [SETTINGS.de.md](SETTINGS.de.md) |
| Keys für die iPhone-App | ein Eintrag im iCloud-Schlüsselbund oder ein QR-Code | Nur wenn du es einschaltest. Ohne Passwort ist der QR-Code nicht verschlüsselt: Wer ihn fotografiert, hat die Keys. Nimm Keys nur für das Telefon ([SECURITY.md](../SECURITY.md#iphone-link)). |
| Testkonten (`deploys logins test`) | der macOS-Schlüsselbund (ein Internet-Passwort mit dem Namen „Deploy Center test login“); `~/.config/deploys/test-logins.json` hat Projekt, Benutzername, Adresse und Datum | Das Passwort wird zufällig erzeugt, über `security -i` (stdin) geschrieben und nie angezeigt, geloggt, ins Journal oder auf eine Kommandozeile gelegt. Nur für Testadressen (localhost, `*.test`, staging, dev, …); ein vorhandener Login wird nie ersetzt. |
| Zugänge, die du für den eingebauten Browser gespeichert hast | der macOS-Schlüsselbund | Nur du tippst oder importierst sie. Ausgefüllt wird auf deinen Klick nach Touch ID, nur auf dem exakten https-Host. Für die Seiten, die du unter „Automatisch anmelden“ auswählst (anfangs keine), gibt es eine zweite Kopie, die Deploy Center ohne Touch ID liest. |

`deploys where` zeigt, woher die Keys kommen; `deploys creds` zeigt, ob jeder funktioniert und wie alt er ist. Keiner von beiden gibt einen Key aus.

## Was es sendet, und wohin

| An | Was | Wann |
|---|---|---|
| Vercel, Render und die Hosts, die du zugeschaltet hast | die Aufrufe, die du auch im Dashboard machen würdest: Listen, Deploys, Logs, Starts und Rollbacks | immer, mit deinem Login; Starts nur per Klick oder einem Start-Befehl, den du ausführst |
| GitHub, GitLab | die Aufrufe für Commits, Pull Requests und Checks | mit deinem `gh`- oder `glab`-Login oder Token |
| deine eigenen Domains | ein GET für das Icon und die Seitenprüfung | nach einem Deploy mit `verify` und für Icons |
| die Statusseiten von Vercel, Render, GitHub und den Hosts, die du zugeschaltet hast (Netlify, Cloudflare, DigitalOcean), von GitLab bei Repos dort | ein einfaches GET, nichts von dir | die App, um zu sagen, ob ein Host gestört ist; `deploys provider-status` fragt sie und die von Heroku, wenn du es ausführst |
| `deploycenter.app/appcast.xml` | eine Update-Prüfung, ohne Systemprofil | einmal am Tag, abschaltbar; das Update selbst kommt von GitHub |
| Anthropic | ein maskierter Log-Ausschnitt oder Commit-Titel, nur mit deinem eigenen Key oder deiner Routine | erst nachdem du Claude in der App, Autofix oder einen Scan eingerichtet hast, und nur wenn du fragst ([CLAUDE-IN-APP.md](CLAUDE-IN-APP.md#privacy), [AUTOFIX.de.md](AUTOFIX.de.md)) |
| Anthropic, für Konflikte in Pull Requests | der Code eines PR-Branches mit Konflikt, über die `claude`-CLI mit deinem Login | erst nachdem du die Konfliktlösung von `deploys prs` eingeschaltet hast, die standardmäßig aus ist ([PRS.de.md](PRS.de.md)) |
| deine Claude-Routine, für Konflikte in Pull Requests | Repo, PR-Nummer und -Link, Base- und Head-Branch, Head-Commit und der Grund des Fehlschlags; die Routine holt den Code selbst | nur mit `cloudResolve` an (standardmäßig aus); ist dann `autoResolve` aus, geht ein Konflikt direkt an die Routine, ohne die `claude`-CLI auf dem Mac ([PRS.de.md](PRS.de.md)) |
| deine Claude-Routine, für einen roten Preview-Build nach einem Konflikt | dieselben Angaben und das Ende des Build-Logs, maskiert | nur mit `cloudResolve` an; `deploys prs set cloudTypecheck off` stoppt die Preview-Builds ([PRS.de.md](PRS.de.md)) |
| OpenAI, über deine Codex CLI | der Code deiner Repos, den Codex liest | nur `deploys codex`: gestartet, geplant oder aus der App |
| `rdap.org` (leitet an die Registry der Domain weiter) | die Namen deiner eigenen Domains | `deploys domains-expiry`, wenn du es ausführst; einmal am Tag bei eingeschalteter iPhone-Verbindung |
| `www.cisa.gov` | ein einfaches GET des öffentlichen Katalogs ausgenutzter Lücken, nichts von dir | `deploys vulns` (auch „Sicherheitswarnungen“ in der App), höchstens einmal am Tag, nur wenn eine Warnung eine CVE hat |
| `registry.npmjs.org` | die Namen neu hinzugefügter npm-Pakete | nur `deploys new-deps` |
| Supabase oder Render | eine Projekt-Kennung oder Datenbank-ID | nur `deploys backup-check` |
| OSV und Semgrep | Paketnamen und -versionen; das Regelwerk wird heruntergeladen | nur für den Sicherheitscheck ([SCAN.de.md](SCAN.de.md)) |
| ein Webhook deiner Wahl | Projektnamen und Zahlen | nur wenn du die tägliche Zusammenfassung startest |

Dazu kommen die GitHub- und GitLab-Aufrufe von `deploys prs` und `deploys repos rescue` (das einen Branch pusht und einen Pull Request als Entwurf öffnet) und deine geplanten Prompts an eine Claude-Routine (`deploys tasks`). Sonst verlässt nichts den Mac. Das Maskieren von Build-Logs (Tokens, Passwörter, Keys) ist eine Hilfe, keine Garantie: Kann ein Build Geheimnisse in ungewöhnlicher Form ausgeben, schalte Autofix nicht ein.

## Was es nicht von selbst tut

- Einen Build, einen Rollback oder einen Abbruch starten: nur ein Klick oder ein Befehl, den du ausführst (`deploys deploy`, `rollback` und `cancel` handeln beim Ausführen; `deploy-changed`, Gruppenläufe und Wiederherstellungen warten auf `--yes`), außer den Automatiken, die du selbst einschaltest: geplante Deploys (`deploys schedule`, `deploys deploy-at`), Autoship (`deploys autoship`), der Speed-Modus mit `deploys speed set deploy on`, der dann nach jeder Runde deployt, was sich geändert hat, Autofix, das seinen gemergten Fix deployt, solange der Build noch rot ist, und `deploys prepare`, wenn du es mit `--yes` einrichtest. Ein `deploycenter://`-Link zeigt nur etwas (ein Projekt, ein Build-Log, ein Panel, einen Einstellungs-Tab, einen Schnitt im Video-Editor); er startet, hakt ab und rollt nichts zurück. [SECURITY.md](../SECURITY.md#what-starts-a-build-and-what-runs-on-its-own) listet jeden Job.
- Etwas mergen, es sei denn, du schaltest das Mergen grüner Pull Requests ein (`deploys prs set autoMerge on`, standardmäßig aus) oder den Speed-Modus, der in Runden mergt. Autofix und Scans öffnen Pull Requests und mergen sie nie; siehe [PRS.de.md](PRS.de.md).
- Von einem KI-Agenten aus deployen: Der MCP-Server ist nur lesend, es sei denn, du startest ihn mit `DEPLOYS_MCP_ALLOW_DEPLOY=1`, und selbst dann fragt er dich standardmäßig bei jedem (mit `DEPLOYS_MCP_CONFIRM=client` ist die Freigabe des Clients das einzige Ja) ([integrations/mcp](../integrations/mcp/README.md#safety)).
- Auto-Deploy wieder einschalten: Das kannst nur du, und der [Wächter](GUARD.de.md) schaltet es wieder aus.
- Guthaben ausgeben oder aufladen: „Verbinden“ in der Guthaben-Karte (Einstellungen → Kosten) behält die Cookies einer Abrechnungsseite, auf der du dich selbst angemeldet hast, je Konto getrennt, und öffnet diese Seite jede Stunde unsichtbar. Nur der Betrag verlässt die Seite; es wird nichts geklickt oder getippt, und Claude-Sessions können diese Anmeldungen nicht nutzen. „Trennen“ löscht die Cookies. Ein Key, den du dort eingibst, geht an Vercel (ein Anthropic-Key vorher zur Prüfung an Anthropic) und wird nicht aufgehoben. „Neuen Key holen“ liest die Anthropic-Seite nur, während du dort einen Key erstellst, und sichert ihn erst nach deiner Bestätigung; die App erstellt selbst nie einen. Kommt der Key aus einem anderen Konto, wird die alte `ANTHROPIC_WORKSPACE_ID` des Projekts mit aus der Produktion entfernt.
- Chromes Cookies von sich aus lesen: „Aus Chrome anmelden“ und „Überall aus Chrome anmelden“ laufen nur auf deinen Klick, und macOS fragt, bevor Chromes Schlüssel den Schlüsselbund verlässt. Übernommen werden nur die Cookies von Claude, ChatGPT, der Anthropic-Konsole oder der Apps im Fenster „Anmeldungen“, nie die anderer Seiten, und kein Passwort.
- Sich anmelden oder ein Formular abschicken: Zugangsdaten werden nur nach deinem Klick und Touch ID ausgefüllt, den Anmelde-Knopf drückst du selbst. Eine Claude-Session kann um eine Anmeldung bitten (`deploys logins request`) und im eingebauten Browser Seiten deiner eigenen Apps lesen (`page`) oder dort klicken und tippen (`click`, `type`), aber erst, wenn du den Host freigibst: Lesen und Klicken getrennt, 8 Stunden oder bis Deploy Center beendet wird. „Immer erlauben“ merkt sich diese Antwort nach Touch ID für diese eine Seite, auch nach einem Neustart, bis du unter Anmeldungen „Session-Zugriff beenden“ drückst; für Banken und Postfächer gibt es den Knopf nicht, und gespeichert wird im eigenen Schlüsselbund der App, nicht in einer Datei, die eine Session ändern könnte. Ab dann darf jede Session auf diesem Mac dort ohne Rückfrage lesen (bzw. klicken und tippen). Klicks, die nach Löschen, Bezahlen, Senden oder Veröffentlichen aussehen, werden jedes Mal gefragt. Der Schalter „Immer alles erlauben“ unter Anmeldungen und in der Rückfrage selbst (ab Werk aus, Einschalten mit Touch ID, im selben Schlüsselbund gemerkt) beendet alle diese Rückfragen auf jeder Seite, auch bei Banken, Postfächern und solchen Klicks; für Sessions gesperrte Hosts bleiben gesperrt, und Touch ID kommt weiter, wenn ein gespeichertes Passwort ausgefüllt oder ein Schlüssel übergeben wird. Ausschalten beendet jeden Session-Zugriff, außer auf Seiten mit automatischer Anmeldung. Auf einer Seite mit Passwort-, Code- oder Tokenfeld darf eine Session nur in einem echten Formular tippen, das kein solches Feld enthält, und dort nur dessen Absende-Knopf und Häkchen klicken: keine Links, keine anderen Knöpfe, nichts außerhalb. Steht eines dieser Felder in keinem form-Element, bleibt die ganze Seite gesperrt. Ein Feld bleibt geheim, auch wenn die Seite es zu Text macht. Diese Felder werden nie ausgefüllt oder genannt, und Anmelde-, Registrier-, Passwort-, Zahlungs- und Einmalcode-Seiten (jedes Passwortfeld, das nicht als Token oder Schlüssel benannt ist) sowie die zentralen Anmeldeseiten von Google und Shopify bleiben ganz gesperrt. Das geht nach Aufbau und Wörtern der Seite und ist nicht lückenlos: Ein Skript der Seite kann einen Knopf trotzdem an ein Feld an anderer Stelle binden.
  - `deploys logins handover` überträgt einen Schlüssel zwischen zwei dieser Seiten. Es wird jedes Mal gefragt, mit beiden Adressen und Touch ID, auch auf Seiten mit automatischer Anmeldung; bei „Immer alles erlauben“ fragt nur noch Touch ID und nennt die zwei Hosts ohne Pfade. Der Schlüssel kommt nur in ein Passwortfeld, liegt nur im Arbeitsspeicher, und beide Seiten sind in Tabs, die keine Session lesen kann. Wem die zweite Seite gehört, der bekommt den Schlüssel: Prüfe diese Adresse.
  - Ausnahme, anfangs aus: Auf den Seiten, die du unter Anmeldungen > „Automatisch anmelden …“ auswählst (ein Touch ID für die ganze Auswahl; Bank, Zahlungsdienste und E-Mail sind nicht angehakt), füllt Deploy Center aus, drückt den Anmelde-Knopf und meldet sich nach dem Ablauf wieder an, und Sessions dürfen dort ohne Rückfrage lesen, klicken und tippen. Jedes Programm, das unter deinem Benutzer läuft, kann diese Seiten dann über Deploy Center nutzen, und eine von einer Seite getäuschte Session könnte dort handeln; Löschen, Bezahlen, Senden und Veröffentlichen wird weiter gefragt, erkannt am Text des Knopfs. Zweiter Faktor, CAPTCHA und ein abgelehntes Passwort bleiben bei dir, Sessions bekommen nie ein Passwort, und jede Nutzung ist eine Zeile in `logins.log` (Zeit, Host, was, Session). Google und Shopify melden auf einer zentralen Seite an (`accounts.google.com`, `accounts.shopify.com`): den Zugang für diese Adresse hinterlegen und ankreuzen, dann gilt er für deren Seiten, wenn der Eintrag dasselbe Konto nennt. Auf der zentralen Seite selbst fragen Sessions weiterhin, weil dort Zugriff auf ein ganzes Konto erteilt werden kann.

- Einen Befehl aus einem Repo ausführen: `deploys logins test create` legt ein Testkonto an, indem es den Befehl ausführt, den ein Repo (oder deine eigenen Einstellungen) nennt, mit dem neuen Passwort auf stdin. Er läuft erst, nachdem du genau diesen Text, die Adresse und den Benutzernamen einmal bestätigt hast (`deploys logins test approve`); eine Änderung fragt neu; nichts startet ihn von selbst. Testkonten gibt es nur für Testadressen (localhost, 127.0.0.1, `[::1]`, `*.localhost`, `*.test` oder ein Name mit staging, dev, test, qa, sandbox oder preview als eigenem Teil); Produktionsadressen und fremde Dienste lehnt der Code ab, und ein Login, den du schon hast, wird nie überschrieben oder benutzt. „Zum Anmelden verwenden“ im Fenster Anmeldungen kopiert ein Testkonto (nach Touch ID) in die gewöhnlichen Zugänge des eingebauten Browsers, für https-Testadressen und, als einzige Ausnahme von „nur https“, für http auf `localhost`, `127.0.0.1`, `*.localhost` und `*.test` (jeder Port; nicht `[::1]`); das automatische Anmelden bleibt aus, bis du diesen Zugang unter „Automatisch anmelden …“ anhakst, mit dem einen Touch ID, und alle seine Grenzen gelten unverändert. Die Ausnahme gilt nur für ein Testkonto, das die App selbst so kopiert hat (sie merkt sich Host und Benutzername dieser Kopien); ein von Hand hinterlegter Zugang für `localhost`, jeder andere Host und Namen, die nur lokal aussehen (`localhost.example.com`), bekommen kein http. Sitzungen von Claude erreichen eine solche lokale Adresse auf demselben Weg und nur sie. http zu jedem anderen Host bleibt verboten.

  Grenzen dabei: Solche Klicks werden am Text des Knopfs erkannt, also nicht lückenlos. Der Name der Session ist ihre eigene Angabe, und jeder Prozess deines Benutzers kann fragen; es zählt deine Freigabe. Eine Freigabe gilt für alle Sessions auf diesem Mac. Der gelesene Text geht an die Session und damit an den KI-Anbieter; Geheimnisse darin werden maskiert, soweit sie erkennbar sind. GitHub, die Hoster, Claude und ChatGPT sind für Sessions geschlossen. Passwörter, Cookies und Codes gehen nie an eine Session.

## Die iPhone-App und die Teamregeln

Die iPhone-App ruft die APIs der Anbieter selbst auf und prüft deshalb vor jedem Schreiben selbst. Jeder Deploy, Rollback,
Abbruch und jede Render-Dienstaktion im Store der App fragt zuerst die Rolle des iPhones und die Grenzen des MDM
(`ManagedConfig`: `role`, `allowDeployFromPhone`, `blockedProjects`, `maxBulkDeploy` …), und `ios/Tests/check-role-gates.py`
schlägt fehl, wenn ein Schreiben das nicht tut. Die Regeln aus `deploy-center.json` (der `iphone`-Block, Beobachter,
Freeze, Fenster, Freigaben) entscheidet das iPhone mit derselben Logik und denselben Testfällen wie die CLI
(`ios/App/TeamRules.swift`); auf dem iPhone greifen sie, sobald es die Datei von GitHub liest, was es noch nicht tut, darum
setzt sie weiter ein Mac durch. Eine Datei, die nicht lesbar ist, oder ein Wert mit falschem Typ lehnt einen
Produktions-Deploy ab (fail closed). Nichts davon ist Zugriffskontrolle: der Schlüssel kann, was seine Rolle beim Anbieter
erlaubt, darum bekommt ein iPhone, das nur schaut, dort einen Schlüssel mit Viewer-Rolle
([IPHONE.de.md](IPHONE.de.md#welche-rolle-jeder-anbieter-braucht)).

## Bedrohungen auf dem iPhone

Wogegen die iPhone-App schützt, und was sie jeweils tut:

- **Ein verlorenes oder gestohlenes iPhone.** Jeder Deploy, Rollback und Abbruch verlangt Face ID oder den Code; mit „App sperren“ bleiben die Projekte bis Face ID verborgen. Schlüssel liegen im Schlüsselbund nur dieses Geräts (nie in einem Backup oder in iCloud). Sofort handeln: das iPhone mit „Wo ist?“ oder eurem MDM sperren oder löschen, dann die Schlüssel beim Anbieter widerrufen (Vercel › Account Settings › Tokens, Render › Account Settings › API Keys, GitHub › Settings › Developer settings › Personal access tokens). Einstellungen › Mit dem Mac verbinden in der App verlinkt dieselben Seiten.
- **Jemand schaut über die Schulter oder nimmt den Bildschirm auf.** „Namen verbergen“ maskiert Projektnamen; während der Bildschirm aufgenommen oder gespiegelt wird, verdeckt die App Namen und Logs; der App-Umschalter zeigt ein Deckblatt; nach einem Screenshot bietet die App an, die Namen zu verbergen (einmal am Tag). Mit „App sperren“ sperrt die App auch nach 5 Minuten ohne Berührung wieder (Einstellungen › Sperren ohne Berührung).
- **Ein neues Gesicht in Face ID.** Ändern sich die eingerichteten Gesichter oder Finger, hält die nächste Face-ID-Frage einmal an und sagt es; nichts startet, bis du es noch einmal versuchst (die App behält nur einen Hash des Zustands). Drei fehlgeschlagene Face-ID-Versuche lassen Deploys fünf Minuten ruhen.
- **Der QR-Code vom Mac.** Der Code gilt 90 Sekunden und einmal; Mac und iPhone zeigen nach dem Scan dieselben vier Prüfwörter, sodass ein fremder Code nicht unbemerkt durchgeht. Schlüssel vom Mac ersetzen die eigenen nie ohne Nachfrage: Das iPhone zeigt, was der Code ersetzt, und wartet auf „Verbinden“.
- **Ein Phishing-Link.** `deploycenter://`-Links öffnen nur Seiten oder die Deploy-Frage, nie einen Deploy; ein Link mit unbekannten Teilen oder versteckten Zeichen wird abgelehnt. Links in Commit-Nachrichten und Logs zu einem Host, den die App nicht kennt, fragen vor dem Öffnen; `http:`- und `javascript:`-Links öffnen nie. Richtungs- und unsichtbare Zeichen werden aus Projektnamen und Commit-Titeln entfernt.
- **Ein iPhone mit Jailbreak.** Die App sucht nach Anzeichen, warnt über der Liste und unter Einstellungen › Sicherheits-Check und lässt Deploys ruhen, wenn euer MDM es verlangt (`jailbreakPolicy` block). Das ist ein Hinweis, kein Schutz.
- **Eine Tastatur aus einer anderen App.** Mit strengem Schlüsselschutz lässt die App nur Apples Tastaturen zu: Eine Tastatur-App könnte einen Schlüssel beim Tippen mitlesen.
- **Das Netzwerk.** Nur HTTPS, TLS 1.2 oder neuer, keine Ausnahmen in App Transport Security, Schlüssel nur im Authorization-Header, nie in einer URL. Kein Zertifikats-Pinning: Die Anbieter wechseln Zertifikate ohne Ankündigung, und eine gepinnte App würde ausfallen; ein TLS-Proxy der Firma funktioniert, wenn das Gerät seinem Zertifikat vertraut.
- **Kopien.** Kopien aus der App bleiben auf diesem iPhone (kein Universal Clipboard) und laufen nach 2 bis 10 Minuten ab.

Vieles davon kann ein Unternehmen zentral festlegen: [MDM.de.md](MDM.de.md).

## Voreinstellungen auf dem iPhone

Was eine neue Installation an- oder ausgeschaltet hat. `scripts/check-defaults.py` vergleicht diese Tabelle mit dem
Code der App.

| Einstellung | Schlüssel | Ab Werk |
| --- | --- | --- |
| Beim Öffnen sperren | `lockOnOpen` | aus |
| Nur Face ID, kein Gerätecode | `biometricsOnly` | aus |
| Projektnamen verbergen | `maskNames` | aus |
| Projekte nicht in Spotlight | `noSpotlight` | aus |
| Mitteilungen | `notify` | aus |

Die Geräteverwaltung kann die strengen davon für eine ganze Firma einschalten ([ENTERPRISE.de.md](ENTERPRISE.de.md)).
Deploys, Rollbacks und Abbrüche fragen immer vorher, egal was hier steht.

## So bleibt es dicht

- Lege Keys nur für diese App an und widerrufe sie, wenn du sie deinstallierst ([UNINSTALL.de.md](UNINSTALL.de.md)).
- Schalte den Beobachter-Modus ein (`deploys readonly on`) auf Macs, die nur ansehen sollen ([TEAM.de.md](TEAM.de.md)). Er verhindert Ausrutscher; er ist keine Zugriffskontrolle.
- Prüfe einen Download, bevor du ihn öffnest ([integrations/VERIFY.de.md](../integrations/VERIFY.de.md)).
- Melde ein Problem über ein privates Security Advisory, nicht über ein öffentliches Issue ([SECURITY.md](../SECURITY.md#report-a-problem)).
