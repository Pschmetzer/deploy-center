# Compliance: wie Deploy Center bei SOC 2, ISO 27001, NIS2 und DORA hilft

Deploy Center ist nicht zertifiziert, und wer es nutzt, wird dadurch nicht konform. Was es einem Team gibt: Deploys, die
einen bewussten Tipp oder Befehl brauchen, Freigaben, Freezes, ein Journal mit Hash-Kette, ein Audit-Log auf dem iPhone und
Befehle, die die Nachweise sammeln, nach denen Prüfer fragen. Diese Seite ordnet das gängigen Kontrollen zu, damit ein Team
sagen kann, woher seine Nachweise kommen. Was zählt, entscheidet eure Prüferin oder euer Prüfer.

Die Befehle für die Prüfungen selbst: [TEAM.de.md](TEAM.de.md) (`deploys compliance`, `deploys compliance evidence`),
[JOURNAL.de.md](JOURNAL.de.md) und `deploys audit`.

## Verantwortungsteilung

| Teil | Verantwortlich für |
|---|---|
| Deploy Center (Mac-App, CLI, iPhone-App) | vor Deploy, Rollback oder Abbruch fragen; die gegebenen Team-Regeln prüfen; Journal und Audit-Log schreiben; Schlüssel aus Logs und Exporten heraushalten |
| Die Hosts (Vercel, Render, GitHub) | die Sicherheit ihrer Plattform, ihre eigenen Audit-Logs, den Zugang zu euren Konten, Datenresidenz, Verfügbarkeit |
| Eure Firma | wer welchen Schlüssel und welche Rolle bekommt, die Team-Regeln (`deploy-center.json`), Branch-Schutz, Reviews, die MDM-Vorgaben der iPhones, Aufbewahrung und Prüfung der Nachweise |

Was die App nicht leistet: sie ist kein SIEM, führt kein zentrales Log (jeder Mac und jedes iPhone führt sein eigenes),
erzwingt nichts beim Host (wer einen Schlüssel hat, kann im Dashboard des Hosts trotzdem deployen; `deploys compliance`
findet solche Deploys hinterher) und betreibt kein Identitätsmanagement. Der Beobachter-Modus verhindert Versehen; er ist
keine Zugriffskontrolle.

## SOC 2 (Trust Services Criteria 2017, überarbeitete Points of Focus 2022)

| Kriterium | Was Deploy Center beiträgt |
|---|---|
| CC6.1 logischer Zugriff | Schlüssel je Person und Gerät im Schlüsselbund (`…ThisDeviceOnly` auf dem iPhone); Face ID vor jeder Änderung auf dem iPhone; Rollen in der Team-Datei und per MDM (Betrachter, Deployer, Admin); Schlüsselverwaltung in [KEYS.de.md](KEYS.de.md#für-prüfer-soc-2-cc61) |
| CC6.2 Zugänge anlegen und entfernen | `deploys keys` (welcher Schlüssel, woher, wie alt, letzte Prüfung); Schlüsselalter auf dem iPhone mit Erinnerung nach 90 Tagen; Beobachter in `deploy-center.json` |
| CC6.3 geringste Rechte | die Rollenmatrix in [TEAM.de.md](TEAM.de.md); Schlüssel nur fürs iPhone; das iPhone kann keine Umgebungsvariablen, Domains, Mitglieder oder Schlüssel ändern ([IPHONE-DATA.de.md](IPHONE-DATA.de.md#api-aufrufe)) |
| CC6.6 Schutz vor externen Bedrohungen | die App spricht nur mit den gelisteten API-Hosts (in CI geprüft); App Transport Security ohne Ausnahmen; Deep Links starten nichts |
| CC6.7 Datenübertragung | nur TLS, vom iPhone an drei Hosts (plus `github.com` für die Anmeldung mit Code); Schlüssel nur im `Authorization`-Header |
| CC6.8 nicht autorisierte Software | `deploys branch-protection` (Reviews und Checks Pflicht, kein Force-Push), `deploys org-hygiene`, `deploys repo-access`, `deploys actions-audit`, `deploys vulns`, `deploys scan-alerts` |
| CC7.1 Konfigurationsänderungen erkennen | der [Guard](GUARD.de.md) bemerkt wieder eingeschaltetes Auto-Deploy und schaltet es aus; `deploys env-check` und `deploys env-age` für Änderungen an Umgebungsvariablen |
| CC7.2 Überwachung | Mitteilungen bei fehlgeschlagenen Builds, das Journal, das Audit-Log des iPhones, `deploys error-watch` |
| CC7.3, CC7.4 Vorfälle | `deploys incident` (Freeze, Anhalten, Notiz), Rollback vom iPhone mit Face ID, das Journal als Zeitleiste |
| CC8.1 Change Management | Freigaben (Vier-Augen-Prinzip), ablaufende Freigaben, Freezes und Deploy-Fenster, `--force` nur mit Begründung, das Journal mit Hash-Kette, `deploys cab` |
| A1.2 Verfügbarkeit | Rollback vom iPhone, Notizen der Bereitschaft, `deploys slo` |

## ISO/IEC 27001:2022 (Anhang A)

| Kontrolle | Was Deploy Center beiträgt |
|---|---|
| A.5.15 Zugriffssteuerung, A.5.18 Zugriffsrechte | Team-Datei mit Beobachtern und Rollen, Prüfung mit `deploys keys`, MDM-Rolle auf dem iPhone |
| A.8.2 privilegierte Zugriffsrechte | Deploy, Rollback und Auto-Deploy-Schalter nur nach Face ID; `--force` mit Begründung protokolliert |
| A.8.15 Protokollierung | das Journal (Hash-Kette, `deploys journal verify`), das Team-Journal, das Audit-Log des iPhones (dieselbe Kette, `deploys audit verify`, seine Ereignisse in [AUDIT.de.md](AUDIT.de.md)) |
| A.8.16 Überwachung | `deploys compliance` (Deploys an den Regeln vorbei), Mitteilungen, `deploys audit summary`, `deploys audit gaps` |
| A.8.25–A.8.28 sichere Entwicklung | Branch-Schutz und Pflicht-Reviews (`deploys branch-protection`, `deploys org-hygiene`), Warnungen zu Abhängigkeiten und Code-Scans |
| A.8.32 Änderungssteuerung | Freigaben, Freezes, Deploy-Fenster, das Journal, `deploys compliance evidence` |

## NIS2 (Richtlinie (EU) 2022/2555, Art. 21)

Art. 21 Abs. 2 verlangt Maßnahmen des Risikomanagements. Deploy Center hilft bei: d) Sicherheit der Lieferkette
(Branch-Schutz, Warnungen zu Abhängigkeiten, keine Fremdbibliotheken in der iPhone-App), e) Sicherheit bei Entwicklung und
Wartung (Freigaben, Freezes, Journal), b) Bewältigung von Sicherheitsvorfällen (`deploys incident`, Rollback vom iPhone),
i) Zugriffskontrolle (Schlüssel je Gerät, Rollen, Face ID) und j) Mehr-Faktor-Authentifizierung (die der Hosts; die App
ergänzt Face ID auf dem iPhone).

## DORA (Verordnung (EU) 2022/2554, Finanzsektor)

Art. 9 Abs. 4 lit. e verlangt ein dokumentiertes IKT-Änderungsmanagement mit festgehaltenen Freigaben. Journal und
Team-Journal halten fest, wer was wann deployt hat, mit welchen Freigaben oder welcher `--force`-Begründung;
`deploys compliance evidence` legt den Zeitraum, die geltenden Regeln und eine reproduzierbare Stichprobe von
Produktions-Deploys mit ihren Freigaben in einen Ordner, mit SHA-256-Prüfsummen. Mit `gh` liegen auch der Branch-Schutz jedes Repos zum Stichtag
(`branch-protection.json`) und die Commits, die im Zeitraum eine Teamdatei geändert haben (`team-file-changes.json`),
dabei. Art. 12 (Datensicherung) unterstützt
`deploys journal backup`.

## BSI IT-Grundschutz

OPS.1.1.6 (Software-Tests und -Freigaben): Freigaben vor der Produktion (`"approvals"`), CI-Checks vor einem Deploy,
`--when-green` in der CLI und das Journal als Nachweis der Freigabe. CON.8 (Software-Entwicklung): Branch-Schutz und
Reviews (`deploys branch-protection`).

## Logs für ein SIEM

Die App führt kein zentrales Log. Damit die Deploy-Einträge in Splunk, Elastic oder Sentinel landen, schreibt sie ein Mac
(oder ein CI-Runner), der die Journale sieht, in eine Datei, die der Datei-Forwarder des SIEM liest:

```bash
deploys audit list --days 1 --ecs >> /var/log/deploycenter/audit.ndjson
```

`--ecs` schreibt eine JSON-Zeile je Eintrag mit Feldnamen nach Elastic Common Schema:

| ECS-Feld | Aus |
|---|---|
| `@timestamp` | wann es geschah (UTC) |
| `event.action` | deploy, rollback, cancel, refused, approval, force, key, settings, note |
| `event.outcome` | success oder failure, soweit bekannt |
| `event.code` | der Ereignis-Code des iPhones (`deploy.started`, `policy.refused` …) |
| `event.dataset` | `deploycenter.audit` |
| `user.name` | wer (Login) |
| `service.name` | das Projekt |
| `labels.platform`, `labels.source`, `labels.origin`, `labels.result` | Host, woher der Eintrag kommt (mac, iphone, team, ci), wie er gestartet wurde, das Ergebnis-Wort des Journals |
| `message` | das Detail, maskiert |

CEF oder LEEF werden nicht geschrieben: moderne SIEM lesen JSON-Zeilen direkt. Audit-Logs vom iPhone kommen mit
`deploys audit import <Datei>` dazu (die Kette muss stimmen).

### Das Audit-Log des iPhones am Mac

1. Die Log-Datei vom iPhone auf den Mac bringen. Diese Version der App hat keinen Export-Bildschirm, und die
   Dateien-App sieht das Log nicht, deshalb geht das noch nicht; die App schreibt nichts von selbst in iCloud. Die
   nächsten zwei Schritte funktionieren mit einer Log-Datei, sobald Sie eine haben.
2. `deploys audit import <Datei>` prüft die Kette und kopiert die Datei nach `~/.config/deploys/audit`. Dasselbe Log
   noch einmal wird übersprungen; ein seitdem gewachsenes Log bringt nur seine neuen Einträge.
3. `deploys audit imports` listet die importierten Logs und je Log die Geräte. Ein Gerät ist ein 12-stelliger Hash der
   Installations-ID der App, nie ein Name oder eine Seriennummer; zwei iPhones einer Person erscheinen als zwei Geräte.

## Freigaben und SOC 2 CC8.1

CC8.1 verlangt, dass Änderungen an der Produktion autorisiert, getestet und freigegeben sind, bevor sie live gehen.
Mit einer `deploy-center.json`, die `approvals` setzt:

- braucht ein Produktions-Deploy mit `deploys deploy` (Mac, CI) Freigaben von Personen außer dem Deployer, die pushen
  dürfen, für den Commit, der live geht (Reviews auf GitHub oder ein Label der freigebenden Person) ([TEAM.de.md](TEAM.de.md));
- ist der freigegebene Commit der, den die CLI deployt (festgenagelt); Freigaben können ablaufen (`approvalsValidHours`), nur für
  den neuesten Commit zählen (`dismissStale`), eine Begründung brauchen (`approvalComment`), grüne Checks auf dem Branch
  (`requireGreenMain`), einen Besitzer des geänderten Codes (`requireCodeOwner`) oder eine mehr für heikle Pfade und mehr an
  bestimmten Tagen (`sensitivePaths`, `approvalsByDay`);
- geben Bots nie frei, und `membersOnly` hält Personen außerhalb der Organisation heraus;
- braucht ein Deploy trotz fehlender Freigabe `--force` mit Grund und steht im Team-Journal;
- listen `deploys compliance` und `deploys audit gaps` Produktions-Deploys ohne Freigabe in ihrer Nähe, etwa eines aus
  dem Dashboard des Hosts.

Die iPhone-App wendet dieselben Regeln vor Face ID an (`approvals`, `approvalsValidHours`, `blockOnChangesRequested`,
`approvalsFromGroups`, `approvalsByDay`, `iphone.approvals`): Sie liest die Reviews und Labels des Commits, der live
gehen würde, und deployt genau diesen Commit. Ist GitHub nicht lesbar, lehnt sie ab, nie „freigegeben“; jede Ablehnung
steht mit ihrem Code im Audit-Log des iPhones ([POLICY.de.md](POLICY.de.md)). Ein `--force` hat sie nicht.
`requireCodeOwner`, `hotfixApprovals`, `approvalComment`, `sensitivePaths`, `requireSignedCommits` und `cooldownMinutes`
wendet sie noch nicht an: Wo ein Team sich darauf stützt, Produktion vom Mac oder aus CI deployen oder Deploys vom Handy
per verwalteter Konfiguration abschalten (`allowDeployFromPhone: false`) ([MDM.de.md](MDM.de.md)).

Nachweise: das Team-Journal (`approved`, `forced`, `asked`), `deploys audit export`, `deploys compliance evidence`.

## Das Audit-Log, SOC 2 CC7.2 und ISO 27001 A.8.15

CC7.2 verlangt, dass das System auf Auffälligkeiten überwacht wird; A.8.15, dass Tätigkeiten protokolliert, die
Protokolle geschützt und ausgewertet werden. Deploy Center führt das Journal, das Team-Journal und das Audit-Log des
iPhones ([AUDIT.de.md](AUDIT.de.md)):

- jede Zeile des Journals und des iPhone-Logs trägt den SHA-256 der Zeile davor; `deploys audit verify` nennt die Zeile,
  an der eine Änderung oder Löschung die Kette gebrochen hat;
- Texte werden vor dem Schreiben maskiert: Kein Schlüssel, Token oder Passwort erreicht ein Log, und nichts
  Biometrisches wird gespeichert;
- das Log des iPhones bleibt im eigenen Container der App; diese Version hat noch keinen Bildschirm, der es exportiert;
- auf dem Mac sind Ablehnungen (fehlende Freigabe, Freeze, Beobachter) und erzwungene Deploys Journal-Zeilen, damit
  Versuche ebenso sichtbar sind wie Aktionen. Das iPhone-Log kennt dieselben Einträge und mehr (Schlüsseländerungen,
  fehlgeschlagene Entsperrungen, MDM-Änderungen), schreibt in dieser Version aber nur Vorfälle, Ablehnungen und die Freigaben, mit denen ein Produktions-Deploy geprüft wurde; die Spalte „Schon
  geschrieben“ in [AUDIT.de.md](AUDIT.de.md) nennt welche;
- `deploys audit list --ecs` gibt eine JSON-Zeile je Eintrag für ein SIEM, `deploys audit summary` eine Monatszählung.

## Aufbewahrung und Uhrzeit

Prüfer schauen bei SOC 2 meist auf einen Zeitraum von 12 Monaten; Journal und Team-Journal mindestens so lange behalten.
Das Journal wird nie von selbst gekürzt; `deploys journal backup --keep 400 --dir <Archiv>` behält Kopien. Importierte
iPhone-Logs bleiben in `~/.config/deploys/audit`, bis sie entfernt werden: `deploys audit retention` listet sie nach
Alter, `--days 400 --prune --yes` löscht ältere. Zeitstempel kommen von der Uhr des Geräts:
automatische Zeit anlassen (macOS: Systemeinstellungen → Allgemein → Datum & Uhrzeit, nutzt NTP; iOS: Automatisch
einstellen).

## Richtlinien-Vorlagen für kleine Teams

Kopieren, kürzen, eure Namen eintragen. Eine Richtlinie, an die sich niemand hält, ist schlechter als eine kurze, an die
sich alle halten.

### Change Management

1. Produktions-Deploys laufen über Deploy Center (Mac, CLI mit `--yes` oder iPhone-App). Auto-Deploy von
   Produktions-Branches bleibt aus.
2. Jeder Produktions-Deploy eines Projekts mit `"approvals": 1` braucht die Freigabe einer zweiten Person mit
   Schreibrecht, auf dem neuesten Commit, erteilt innerhalb von `approvalsValidHours`.
3. Keine Deploys während eines Freezes (`deploy-center.json` `"freeze"`) oder außerhalb des Deploy-Fensters, außer nach der
   Notfall-Richtlinie.
4. Produktions-Deploys nennen ihr Ticket (`--ticket OPS-123` oder das Ticket im Commit); `"requireTicket": true` macht
   das zur Regel. `deploys change tickets` listet die Deploys je Ticket.
5. Niemand deployt einen eigenen Commit ohne Freigabe einer zweiten Person in Produktion, außer nach der
   Notfall-Richtlinie; `deploys change sod` listet die Ausnahmen.
6. Das Journal wird monatlich mit `deploys compliance` geprüft; Fehlschläge werden nachverfolgt. Das Team-Journal ist
   wie das Journal verkettet (`deploys change verify`).

### Zugriff

1. Jede Person nutzt eigene Schlüssel, einen je Gerät, mit den geringsten Rechten, die der Host anbietet. Schlüssel fürs
   iPhone werden fürs iPhone erstellt.
2. Schlüssel werden mindestens alle 90 Tage erneuert und am Tag des Ausscheidens widerrufen.
3. `deploys keys` wird jedes Quartal geprüft und bestätigt; Beobachter stehen in `deploy-center.json`.
4. Firmen-iPhones bekommen die MDM-Vorgaben der App (App-Sperre, Rolle, verborgene Namen, wo nötig).

### Notfall-Deploy (Break Glass)

1. Bei einem Vorfall darf eine Person mit `--force` und Begründung an einer fehlenden Freigabe oder einem Freeze vorbei
   deployen.
2. Die Begründung nennt den Vorfall oder das Ticket.
3. Innerhalb von 48 Stunden prüft eine zweite Person die Änderung und vermerkt das mit
   `deploys change ack <id> "was geprüft wurde"`; `deploys change breakglass` listet jedes `--force` ohne Vermerk und
   endet mit 1 bei einem, das älter als 48 Stunden ist (ein geplanter Lauf ist die Erinnerung); `deploys compliance`
   listet jedes `--force` des Zeitraums mit Begründung.

### Ein Ein-Personen-Team

Vier-Augen-Regeln brauchen zwei Personen. Ein Ein-Personen-Team kann trotzdem: Auto-Deploy auslassen, eine feste Zeit
zwischen dem letzten Commit und einem Produktions-Deploy warten (Zeit, es noch einmal anzusehen:
`"cooldownMinutes": 30` in `deploy-center.json`), nur mit grüner CI
deployen (`--when-green`), Freezes halten und das Journal führen. Das als Kontrolle aufschreiben und der Prüferin so
sagen; das ist ehrlich und wird bei sehr kleinen Teams meist akzeptiert.

## Lieferkette (SLSA)

[SLSA](https://slsa.dev) beschreibt, wie weit man der Herkunft eines Builds trauen kann. Deploy Center baut selbst nichts,
erreicht also keine SLSA-Stufe; es zeigt, was Host und GitHub ohnehin festhalten:

| Was | Woher | Was Deploy Center zeigt |
| --- | --- | --- |
| Herkunft eines Builds | GitHub-Attestations (`actions/attest-build-provenance`) | bescheinigt, nicht bescheinigt oder unbekannt |
| Gepinnte Actions | `deploys actions-audit` | Actions, die nicht auf einen Commit festgelegt sind |
| Offene Alerts | Dependabot, Secret Scanning, Code Scanning | Anzahl nach Schwere, nie der Inhalt |
| Was sich ändert | die wartenden Commits | Lock-Dateien, CI-Workflows, die Teamdatei, CODEOWNERS, `vercel.json`/`render.yaml`, `[skip ci]` |
| Ein umgeschriebener Zweig | Vergleich des Live-Commits mit dem Zweig | „womöglich per Force-Push überschrieben“ |
| Stückliste (SBOM) | `sbomUrl` in `deploy-center.json` | der Link, in `deploys changes` |

`blockOnCriticalAlerts` in der Teamdatei hält Produktions-Deploys an, solange ein kritischer Alert offen ist. Eine
Build-Stufe (SLSA Build L2 oder L3) ist eine Eigenschaft deiner CI und deines Hosts, nicht von Deploy Center.

## Was man nicht behaupten sollte

Nicht „SOC 2 zertifiziert“ oder „ISO 27001 zertifiziert“ über Deploy Center schreiben und kein Abzeichen dafür auf eine
Website setzen. Diese Normen zertifizieren Organisationen und ihre Prozesse, kein Werkzeug. Die Prüfungen der Website
lehnen solche Formulierungen ab.
