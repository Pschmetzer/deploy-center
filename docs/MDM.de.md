# Verwaltete iPhones (MDM)

Die deutsche Fassung von [MDM.md](MDM.md).

Deploy Center für iPhone liest eine verwaltete App-Konfiguration aus deiner Geräteverwaltung (Jamf, Intune, Kandji, Mosyle oder jedes MDM mit AppConfig). Die IT legt die Regeln einmal fest; jedes verwaltete iPhone hält sich daran. Ein verwalteter Wert macht nur strenger: Er kann die App-Sperre einschalten, nie ausschalten, und er verkürzt die Kulanzzeit, verlängert sie nie. Ein Wert vom falschen Typ wird ignoriert und in der Diagnose der App genannt, damit ein Tippfehler kein iPhone still lockerer macht.

## Einrichten

1. Die App als Custom App oder aus dem App Store über Apple Business Manager verteilen (siehe [Verteilung](#verteilung)).
2. [ios/Config/managed-app-config.xml](../ios/Config/managed-app-config.xml) in die MDM-Konsole importieren. Das ist das AppConfig-Specfile-Format (appconfig.org) und ergibt ein Formular für jeden Schlüssel unten, auf Englisch und Deutsch.
3. Oder die Werte als plist hochladen: [docs/examples/managed-app-config.plist](examples/managed-app-config.plist) ist ein strenger Ausgangspunkt; was ihr nicht braucht, löschen. Bundle-ID: `app.deploycenter.ios`.
4. Jede Person trägt ihre eigenen API-Schlüssel auf dem iPhone ein. Ein Einrichtungs-Link (unten) füllt das Vercel-Team ohne Schlüssel aus.

In den Konsolen heißt die Konfiguration:

| MDM | Wo |
| --- | --- |
| Jamf Pro | Mobile Device Apps › Deploy Center › App Configuration (plist-dict einfügen) |
| Microsoft Intune | Apps › App-Konfigurationsrichtlinien › Verwaltete Geräte (Konfigurations-Designer oder XML aus der plist) |
| Kandji | Library › App Store App › Deploy Center › Managed App Configuration |
| Mosyle | Management › App Configuration › Deploy Center |
| Andere | Jedes MDM, das `com.apple.configuration.managed` (AppConfig) sendet |

Menünamen ändern sich zwischen Versionen der Konsolen; gemeint ist immer die verwaltete App-Konfiguration der Bundle-ID oben.

## Schlüssel

| Schlüssel | Typ | Wirkung |
| --- | --- | --- |
| `organizationName` | Text | Erscheint als „Verwaltet von …“ in den Einstellungen und in Ablehnungen. |
| `supportURL` | Text | Eine https://- oder mailto:-Adresse eurer IT, statt des Issue-Trackers des Projekts. |
| `role` | Text | viewer (nur ansehen), deployer oder admin. Viewer blendet Deploy, Rollback und Abbruch aus. |
| `requireAppLock` | true/false | Face ID oder Code beim Öffnen; die Person kann es nicht ausschalten. |
| `maxLockGraceMinutes` | Zahl | 0 bis 60. Die Person kann kürzer wählen, nicht länger. |
| `biometricsOnly` | true/false | Der Gerätecode bestätigt keinen Deploy. |
| `strictKeyProtection` | true/false | Schlüssel nur lesbar, solange das Gerät entsperrt ist (keine Prüfung im Hintergrund). |
| `typeToConfirm` | true/false | Bevor die App deployt, muss der Projektname (bei mehreren: ihre Anzahl) eingetippt werden. Nicht bei einem Befehl an den Mac. |
| `allowDeployFromPhone` | true/false | false: die App zeigt nur; Rollbacks folgen allowRollbackFromPhone. |
| `allowRollbackFromPhone` | true/false | false: kein Rollback von diesem Gerät. |
| `allowSettingsExport` | true/false | false: die Einstellungsdatei kann nicht geteilt werden (sie enthält nie Schlüssel). |
| `allowDiagnosticsShare` | true/false | false: der maskierte Diagnosetext kann nicht geteilt werden. |
| `hideProjectNames` | true/false | Namen werden in App, Widgets und Mitteilungen maskiert. |
| `allowSpotlight` | true/false | false: Projekte bleiben aus Spotlight heraus. |
| `allowMacLink` | true/false | false: Schlüssel werden nicht über den iCloud-Schlüsselbund vom Mac übernommen. |
| `allowMacRemote` | true/false | false: die [Mac-Fernsteuerung](REMOTE.de.md) ist aus: keine Befehle an einen Mac, keine Kopplung. Ist sie an, gelten für Deploy und Rollback über den Mac Rolle, `allowDeployFromPhone`, `allowRollbackFromPhone`, `blockedProjects`, `freezeCalendar` und `workHours` wie beim direkten, und sie stehen im Audit-Protokoll. Gesendet werden sie nur für ein Projekt, das dieses iPhone führt, damit auch `allowedProviders`, `vercelTeamIds`, `renderOwnerIds` und die Team-Regeln gelten. |
| `allowDemoMode` | true/false | false: der Demo-Modus mit erfundenen Projekten ist aus. |
| `allowedProviders` | Liste | Beliebige aus vercel, render, github. Schlüssel für andere werden nicht genutzt. |
| `vercelTeamIds` | Liste | Nur diese Team-IDs werden gelesen (keine privaten Projekte). Bei genau einer gilt sie, solange kein Team eingetragen ist: man tippt nur den Schlüssel. |
| `githubOrgs` | Liste | Nur Repositories dieser Besitzer werden gelesen. |
| `blockedProjects` | Liste | Namen oder ein Präfix mit * am Ende (shop-*). |
| `keyMaxAgeDays` | Zahl | 1 bis 3650. Ein älterer Schlüssel wird gemeldet und in der App genannt. |
| `maxBulkDeploy` | Zahl | 1 bis 500, für „Live stellen“ mit mehreren Projekten. |
| `undoWindowMinSeconds` | Zahl | 0 bis 30, bevor ein Deploy wirklich startet. Die Person kann länger wählen. |
| `minimumAppVersion` | Text | Wie 1.2, 1.2.3 oder 1.2.3 (45) mit Build. Eine ältere App deployt und rollt nicht zurück und sagt, dass ein Update nötig ist (Code `DC-P001`). |
| `notificationPreview` | Text | none, counts oder full. Das Strengere aus dieser und der Wahl der Person gilt. |
| `githubFineGrainedOnly` | true/false | true: ein klassisches GitHub-Token (ghp_) wird abgelehnt; fein granulare Tokens laufen ab und lassen sich auf Lesen begrenzen. |
| `allowLinkedKeys` | true/false | false: Schlüssel aus der Mac-Kopplung werden nicht benutzt; jedes Gerät braucht einen eigenen. |
| `githubOAuthClientId` | Text | Die Client-ID der GitHub-App oder OAuth-App deiner Organisation (öffentlich, kein Geheimnis). Schaltet die Anmeldung mit Code ein. |
| `allowKeyEdit` | true/false | false: ein am Gerät eingetragener Schlüssel lässt sich dort nicht ersetzen; Löschen bleibt möglich, und ein fehlender Schlüssel lässt sich eintragen. |
| `allowedEmailDomains` | Liste | Ohne Wirkung: Die App liest keine E-Mail-Adressen von den Hosts. Private Konten haltet ihr mit `vercelTeamIds`, `renderOwnerIds` und `githubOrgs` draußen. |
| `allowedLinkHosts` | Liste | Die Links aus deploy-center.json (Runbook, Monitoring, Vorfall-Tool, Kontakt) dürfen nur auf diese Hosts zeigen (`example.com` oder `*.example.com`); andere werden nicht gezeigt. |
| `ticketBaseUrl` | Text | Ein Ticket-Schlüssel in einer Commit-Nachricht (`OPS-123`) verlinkt auf diese https-Adresse mit dem Schlüssel dahinter (Jira: `https://example.atlassian.net/browse/`; Linear genauso). Ohne sie steht der Schlüssel als Text da. |
| `changeBaseUrl` | Text | Eine ServiceNow-Change-Nummer in einer Commit-Nachricht (`CHG0012345`) verlinkt auf diese https-Adresse mit der Nummer dahinter. |
| `allowShareSheet` | true/false | Aus: kein Teilen-Blatt für Listen, Logs oder den Rückblick. |
| `allowWidgetsDetails` | true/false | Aus: Widgets zeigen nur Zahlen, keine Projektnamen oder Commit-Texte. |
| `allowLiveActivities` | true/false | Aus: kein Build auf dem Sperrbildschirm oder in der Dynamic Island. |
| `allowQRLink` | true/false | Aus: Schlüssel werden nicht vom QR-Code eines Macs übernommen. |
| `renderOwnerIds` | Liste | Nur diese Render-Workspaces (tea-…), mit Komma getrennt. Leer: alle. |
| `teamFileRepo` | Text | owner/name des einen Repos, dessen deploy-center.json die Teamregeln für alle Projekte enthält. |
| `auditRetentionDays` | Zahl | 1 bis 3650. Die Person kann länger aufbewahren, nicht kürzer. |
| `auditLogLocked` | true/false | An: das Audit-Log auf dem iPhone lässt sich nicht leeren. |
| `supportEmail` | Text | E-Mail-Adresse eurer IT, wenn keine Support-Adresse gesetzt ist. |
| `workHours` | Text | Wie mon-fri 08:00-18:00: Produktions-Deploys vom iPhone nur dann. |
| `timeZone` | Text | Wie Europe/Berlin, für Arbeitszeit und Freeze-Kalender. Leer: UTC für Freezes, die des iPhones für die Arbeitszeit. |
| `jailbreakPolicy` | Text | warn (Hinweis) oder block (keine Deploys), wenn das iPhone Anzeichen eines Jailbreaks zeigt. |
| `complianceProfile` | Text | small, agency oder regulated: „Geltende Regeln“ zeigt, wie viele Punkte dieses Profils die Teamdatei erfüllt ([POLICY.de.md](POLICY.de.md)). Ohne den Schlüssel werden alle drei gezeigt. Blockiert nichts. |
| `minimumOSVersion` | Text | Wie 17.5. Ein älteres iOS deployt nicht und sagt, dass ein Update nötig ist. |
| `screenshotProtection` | true/false | An: Namen und Logs werden verdeckt, solange der Bildschirm aufgenommen oder gespiegelt wird. |
| `managedPasteboard` | true/false | An: Kopien aus der App laufen nach 2 statt bis zu 10 Minuten ab (nicht die aus der Build-Log-Ansicht: 10 Minuten); zusätzlich die iOS-Einschränkung für verwaltetes Einfügen setzen. |
| `feedbackDisabled` | true/false | An: die App zeigt keinen Link für Feedback an das Projekt. |
| `allowedDeployTargets` | Liste | preview, production. Nur preview: Produktions-Deploys bleiben auf dem Mac. |
| `readOnlyProjects` | Liste | Namen oder Muster (shop-*, *-prod): sichtbar, nie vom iPhone deployt oder zurückgerollt. |
| `requireApprovals` | Zahl | 0 bis 5 Freigaben für einen Produktions-Deploy, mindestens; deploy-center.json kann mehr verlangen. |
| `freezeCalendar` | Liste | Zeiträume wie 2026-12-20/2027-01-02 oder 2026-12-20T18:00/2027-01-02T08:00: dann keine Produktions-Deploys. |
| `showCosts` | true/false | false: Build-Kosten, Budgets und Ersparnis werden am Gerät nicht gezeigt. |
| `retentionDays` | Zahl | 1 bis 365: Tage, die der Deploy-Verlauf auf dem iPhone bleibt; ältere werden beim Start gelöscht. Leer: 7/30/90 nach Wahl der Person, 30 als Standard. |
| `requestTimeoutSeconds` | Zahl | 10 bis 120: wie lange eine Anfrage wartet, für langsame Firmen-Proxys. Leer: 30. |
| `minRefreshMinutes` | Zahl | 1 bis 1440: kürzester automatischer Abruf, wenn die App zurückkommt, schont das API-Limit des Teams. Ziehen zum Aktualisieren geht weiter. |
| `maskIPs` | true/false | An: geteilte Build-Logs und Fehlertexte verbergen IPv4- und IPv6-Adressen. Die Person kann es nicht ausschalten. |
| `reportRecipients` | Liste | E-Mail-Adressen, an die der geteilte Deploy-Bericht geht (höchstens 20). |
>
Listen können echte Listen sein oder ein Text mit Kommas (manche Konsolen kennen keine Listen). Muster in `blockedProjects` und `readOnlyProjects` wirken wie die Rollen in deploy-center.json: der genaue Name in beliebiger Schreibung, `shop-*` (beginnt mit), `*-prod` (endet mit) oder `*` (alle).

Es gibt mit Absicht keinen Schlüssel für einen API-Schlüssel oder Token (`githubOAuthClientId` ist eine öffentliche Client-ID, kein Geheimnis): Jede MDM-Administratorin kann jeden Wert lesen, und viele Konsolen speichern sie unverschlüsselt. Schlüssel werden auf dem iPhone eingetippt und bleiben in dessen Schlüsselbund (nur dieses Gerät). Auch `analyticsDisabled` gibt es nicht: Die App hat keine Analyse, Telemetrie oder Absturz-Übertragung, die man abschalten müsste.

Was eine Person gewählt hat, bleibt, wenn es strenger ist als der verwaltete Wert. Die Einstellungen zeigen einen verwalteten Schalter ausgegraut mit „Von deiner Organisation festgelegt“; die Seite „Verwaltete Einstellungen“ listet jeden gesetzten Schlüssel.

## Was die Person sieht

- Einstellungen › Schutz beginnt mit „Verwaltet von <organizationName>“; das öffnet eine Seite mit jedem Wert, den ihr gesetzt habt (Schlüssel, die diese Version nicht kennt, stehen mit Namen da, falsche Werte mit Grund). Dieselbe Seite verlinkt eure `supportURL` oder `supportEmail`, und Einstellungen › Über bietet „IT kontaktieren“ statt des Fehlerformulars des Projekts.
- Ein Schalter, den ihr festlegt (`requireAppLock`, `biometricsOnly`, `hideProjectNames`), steht an und ausgegraut da, mit „Von <organizationName> festgelegt“; `maxLockGraceMinutes` verkürzt die Wartezeit bis zur Sperre.
- Über der Projektliste: der dringendste Policy-Code als Banner (ein `block`-Code lässt Deploy und Rollback ruhen, bis er behoben ist), ein Freeze aus `freezeCalendar` mit seinem Ende und Anzeichen eines Jailbreaks.
- Einstellungen › Sicherheits-Check zeigt Gerätecode, Face ID, die Sperre, strengen Schutz, das Alter der Schlüssel, die iOS-Version und Anzeichen eines Jailbreaks als Ampel und schickt euch die Liste ohne Namen.
- Die App liest eine neue Konfiguration, sobald das MDM sie schickt: Namen verschwinden, Widgets und Spotlight folgen, Banner und Rückmeldung sind neu.

## Der Einrichtungs-Link

Statt eines Schlüssels in AppConfig einen Link wie `deploycenter://setup?v=1&providers=vercel,github&vercelTeam=team_acme&githubOrg=acme` schicken. Das iPhone fragt zuerst und nennt, was es speichert: nur das Vercel-Team (Anbieter, Organisationen und Team-Repos werden gegen die verwaltete Konfiguration geprüft, nicht gespeichert); ein anderes gespeichertes Team wird nur auf deine Bestätigung ersetzt. Dann öffnet es die Einstellungen, wo jede Person ihre eigenen Schlüssel einträgt. Ein Link, der etwas enthält, das wie ein Schlüssel aussieht (`token=`, ein bekanntes Schlüssel-Präfix, ein langer Zufallswert), wird ganz abgelehnt. Auf einem verwalteten iPhone kann ein Link nicht mehr verlangen, als die verwaltete Konfiguration erlaubt. `deploys phone-setup-link` schreibt solche Links.

## Policy-Codes

Die App prüft die verwalteten Regeln gegen das iPhone und zeigt den dringendsten Befund als Banner mit Handlungsanweisung. „block“ schaltet Deploy- und Rollback-Knöpfe ab, bis es behoben ist; „warn“ zeigt nur das Banner. Die Codes gehen an das MDM zurück (unten) und bleiben gleich, damit euer Support danach suchen kann.

| Code | Schwere | Bedeutung |
| --- | --- | --- |
| `DC-P001` | block | App-Version unter minimumAppVersion |
| `DC-P002` | block | iOS-Version unter minimumOSVersion |
| `DC-P003` | warn | ein Schlüssel älter als keyMaxAgeDays |
| `DC-P004` | block | kein Gerätecode |
| `DC-P005` | warn oder block (jailbreakPolicy) | Anzeichen eines Jailbreaks |
| `DC-P006` | block | klassischer GitHub-Token, obwohl githubFineGrainedOnly an ist |
| `DC-P007` | warn | ein Schlüssel für einen Anbieter, den allowedProviders auslässt |
| `DC-P008` | warn | die Kette des Audit-Logs ist gebrochen |
| `DC-P009` | warn | verwaltete Einstellungen mit falschen Werten |
| `DC-P010` | block | biometricsOnly ohne eingerichtetes Face ID oder Touch ID |
| `DC-P011` | warn | ein Schlüssel erreicht ein Vercel-Team oder einen Render-Owner außerhalb der erlaubten |
| `DC-P012` | warn | requireAppLock ist an, die Sperre gilt noch nicht |

## Rückmeldung an das MDM

Die App schreibt ihren Zustand nach `com.apple.feedback.managed`, jedes Mal, wenn sie nach vorn kommt, und wenn sich die Konfiguration ändert; die meisten MDMs zeigen ihn je Gerät an. Nur Zustand, nie Namen, Logins oder Schlüssel:

| Feld | Bedeutung |
| --- | --- |
| `appVersion`, `appBuild`, `versionOK` | Die Version, ihr Build und ob sie `minimumAppVersion` erfüllen |
| `providersWithKey` | Welche Anbieter einen Schlüssel haben (vercel, render, github), nicht der Schlüssel |
| `keyAgeDaysMax`, `keyTooOld` | Alter des ältesten Schlüssels und ob er älter als `keyMaxAgeDays` ist |
| `keyEndsInDays` | Tage, bis der am frühesten endende Schlüssel nicht mehr gilt (GitHub fein granular, Vercel) |
| `auditChainOK` | Ob die Hash-Kette des Audit-Logs hält |
| `policyViolations` | Die Policy-Codes, die gerade gelten |
| `securityCheck` | Das Ergebnis des Sicherheits-Checks: `green`, `yellow` oder `red` |
| `securityFindings` | Welche Prüfungen nicht grün sind (`passcode`, `biometrics`, `lock`, `strict`, `keys`, `os`, `integrity`), ohne Texte |
| `configProblems`, `unknownKeys` | Wie viele Werte falsch waren, und Schlüssel, die diese Version nicht kennt (nur Namen) |
| `reportedAt` | Wann die App es geschrieben hat |

## Netzwerk

Die App spricht nur mit drei Hosts, alle über HTTPS (TLS 1.2 oder neuer, keine Ausnahmen in App Transport Security):

- `api.vercel.com`
- `api.render.com`
- `api.github.com`

Ist `githubOAuthClientId` gesetzt, spricht die Anmeldung mit Code zusätzlich mit `github.com` (`/login/device/code`, `/login/oauth/access_token`).

Diese in Firewall oder Proxy freigeben. Die iCloud-Verbindung zum Mac nutzt den iCloud-Schlüsselbund, den eure Apple-Einstellungen regeln; mit `allowMacLink` schaltet ihr sie ab. Ein Per-App-VPN ist nicht nötig (die APIs sind öffentlich), funktioniert aber, wenn eure Richtlinie alle verwalteten Apps hindurchleitet. Ein TLS-Inspektions-Proxy mit eigenem Zertifikat funktioniert, wenn das Gerät diesem Zertifikat vertraut; die App pinnt keine Zertifikate, weil die Anbieter ihre ohne Ankündigung wechseln.

## Teilen und Kopieren

Mit `allowShareSheet` aus wird nichts aus der App geteilt. Wenn Teilen an ist, im MDM „Managed Open In“ setzen, damit Logs und Listen nur in verwalteten Apps geöffnet werden. Kopien aus der App bleiben auf diesem iPhone (kein Universal Clipboard) und laufen ab: Logs, Diagnosen und Listen nach 2 Minuten; Namen, Domains, SHAs und Kopien aus der Build-Log-Ansicht nach 10. `managedPasteboard` verkürzt sie auf 2 Minuten (nicht die aus der Build-Log-Ansicht), und die iOS-Einschränkung `requireManagedPasteboard` (mit „Dokumente aus verwalteten Quellen in nicht verwalteten Zielen erlauben“ aus) hält Eingefügtes in verwalteten Apps.

## Verteilung

Über Apple Business Manager: die kostenlose App unter Apps und Bücher beziehen und nach Gerät oder Person zuweisen, oder sie als Custom App für eure Organisation anfragen. Mit verwalteter Verteilung kann das MDM die App installieren, aktualisieren und entfernen und die Konfiguration oben senden.

- **App-Store-App mit Volumenkauf (VPP).** Der übliche Weg: unter Apps und Bücher die kostenlose App für die nötige Zahl an Lizenzen „kaufen“, das Standort-Token mit dem MDM verbinden und die App Geräten (ohne Apple Account auf dem Gerät) oder verwalteten Apple Accounts zuweisen. Updates kommen über den App Store; `minimumAppVersion` hält eine zu alte App zurück.
- **Custom App.** Nur sinnvoll, wenn eure Organisation einen eigenen Build braucht (eigener Name, eigenes Icon, beim Bauen festgelegte Einstellungen). Sie ist privat für eure Apple-Business-Manager-Organisation, aus diesem Repository gebaut (MIT), mit eurem Team signiert und von euch hochgeladen; die Updates liefert ihr dann auch selbst. Die meisten Firmen brauchen sie nicht: Die verwaltete Konfiguration oben deckt die Einstellungen ab.
- **TestFlight für eine Pilotgruppe.** Für eine neue Version vor allen anderen: Ein selbst hochgeladener Build (Custom App) geht per E-Mail oder öffentlichem Link an TestFlight-Tester; sie brauchen die TestFlight-App und einen eigenen Apple Account, und ein TestFlight-Build endet nach 90 Tagen. Verwaltete Konfiguration erreicht TestFlight-Builds nicht in jedem MDM; testet die Richtlinien-Schlüssel mit der App-Store-App auf einem Testgerät.
- **Unterstützte Versionen.** Die App läuft auf iOS und iPadOS 18 und neuer (das Deployment-Ziel des Xcode-Projekts). Ein neues großes iOS hebt das Minimum frühestens ein Jahr nach seinem Erscheinen; die Release-Notes sagen es vorher. Mit `minimumOSVersion` verlangt ihr mehr.
- **Sicherheits-Updates.** Releases, die etwas Sicherheitsrelevantes beheben, stehen in einem eigenen Feed: [deploycenter.app/security.xml](https://deploycenter.app/security.xml) (Atom). Die App selbst ruft dafür nichts ab; abonniert ihn im Feed-Reader oder Ticketsystem und hebt dann `minimumAppVersion`.
- **Team-iPads an der Wand (Kiosk).** Das iPad betreuen (supervised), die App zuweisen und den Einzel-App-Modus dafür einschalten (oder eine Person startet den geführten Zugriff). Die App bietet dann einmal an, den Bildschirm anzulassen („Wandanzeige“, auch in den Einstellungen neben „Ich habe Bereitschaft“), nur solange sie vorn und entsperrt ist. `requireAppLock` nur in einem geschlossenen Raum aus, `hideProjectNames` an, wenn Besuch vorbeikommt.

## Wenn ein iPhone geht

- Entfernt das MDM die App, sind App und Dateien weg. Einträge im Schlüsselbund (die API-Schlüssel) können bis zum Löschen des Geräts bleiben. Wird ein iPhone weitergegeben: Gerät löschen oder vorher die Schlüssel in den Einstellungen der App entfernen.
- Die Schlüssel der Person in jedem Fall beim Anbieter widerrufen: Vercel › Account Settings › Tokens, Render › Account Settings › API Keys, GitHub › Settings › Developer settings › Personal access tokens.
- Ein verlorenes iPhone: mit dem MDM oder „Wo ist?“ sperren oder löschen, dann die Schlüssel wie oben widerrufen. Die App verlangt Face ID oder den Code für jeden Deploy, ein gesperrtes iPhone deployt also nicht.

Mehr dazu, was die App speichert: [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md); jeder API-Aufruf: [IPHONE-DATA.de.md](IPHONE-DATA.de.md); die Reihenfolge der Prüfungen vor einem Deploy: [POLICY.de.md](POLICY.de.md); Schlüssel im Unternehmen: [KEYS.de.md](KEYS.de.md).
