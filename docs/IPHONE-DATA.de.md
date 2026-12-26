# Die iPhone-App: Datenfluss, Netzwerk und was auf dem Gerät bleibt

Für Datenschutzbeauftragte, die IT-Abteilung oder eine Sicherheitsprüfung: was die iPhone- und iPad-App von Deploy
Center sendet, an wen, was sie auf dem Gerät behält, wie lange, und was ein Firmennetz erlauben muss. Das Modell des
ganzen Produkts in einfacher Sprache steht in [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md); eine Vorlage für die
DSGVO-Unterlagen in [PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md).

Kurz: Die App spricht mit drei API-Hosts, mit den Schlüsseln, die du eingetragen hast, und, nur mit der optionalen
[Mac-Fernsteuerung](REMOTE.de.md), mit deinem eigenen Mac (iCloud-Schlüsselbund und eigenes Netz oder Tailscale). Es gibt
keinen Server von uns, kein Konto, keine Analyse, keinen Dienst für Absturzberichte und keinen Push-Dienst. `ios/Tests/check-hosts.py`
und `ios/Tests/check-gates.py` halten das im Code fest: ein neuer Host oder ein API-Aufruf, der in den Tabellen unten
fehlt, lässt die Prüfungen scheitern.

## Datenfluss

| Quelle | Ziel | Daten | Zweck | Schutz |
|---|---|---|---|---|
| iPhone-App | Vercel-API (`api.vercel.com`) | dein Vercel-Schlüssel; Abfragen zu Projekten, Deployments und Namen von Umgebungsvariablen | Liste, Verlauf, Build-Logs, Deploy, Abbruch, Rollback | TLS (App Transport Security ohne Ausnahmen), Schlüssel nur im `Authorization`-Header |
| iPhone-App | Render-API (`api.render.com`) | dein Render-Schlüssel; Abfragen zu Diensten und Deploys | dasselbe für Render | wie oben |
| iPhone-App | GitHub-API (`api.github.com`) | dein GitHub-Token; Abfragen zu Commits, Vergleichen, Pull Requests und Checks | was wartet, CI-Stand | wie oben |
| Mac (Deploy Center) | iPhone, über den iCloud-Schlüsselbund oder einen QR-Code | die Schlüssel, die du übergeben willst | Einrichtung des iPhones | Ende-zu-Ende-Verschlüsselung des iCloud-Schlüsselbunds; der QR-Code ist nicht verschlüsselt ([SECURITY.md](../SECURITY.md#iphone-link)) |
| Mac | iPhone, über den iCloud-Schlüsselbund (Kopplungs-Eintrag) | ein kleiner Stand: Projekte, Zustände, Team-Regeln, wie ausgelastet der Mac ist (Stufe und Zahl der wartenden Checks) | die Sicht des Macs auf dem iPhone | wie oben; nur bekannte Felder werden gelesen (`shared/PhoneLink.swift`) |
| iPhone-App | dein Mac, über den iCloud-Schlüsselbund (Fernsteuerung) | vom Geräteschlüssel des iPhones signierte Befehle und die Antworten des Macs | [Fernsteuerung](REMOTE.de.md), optional | Ende-zu-Ende-Verschlüsselung des iCloud-Schlüsselbunds; signiert |
| iPhone-App | dein Mac, über das eigene Netz oder Tailscale | der Mac-Bildschirm als Bilder, zurück Tippen und Text; das Wake-on-LAN-Paket (UDP 9 und 7) | den Mac-Bildschirm sehen, den Mac wecken | Bildschirm: TLS 1.3 nur mit genau dem Zertifikat des Macs; das Weckpaket trägt keinen Befehl |
| iPhone-App | Widgets, Live Activities (App Group) | ein Stand mit Projektnamen und Zuständen und wie ausgelastet der Mac ist | Home- und Sperrbildschirm | nur auf dem Gerät, `snapshot.json` in der App Group, nicht im Backup |
| iPhone-App | iOS (lokale Mitteilungen, Spotlight, Siri, Handoff) | Projektnamen, Zustände, der Projektschlüssel | Mitteilungen, Suche, Kurzbefehle | auf dem Gerät; siehe unten |
| iPhone-App | Safari / dein Browser oder eine Safari-Ansicht in der App (Vorschauen, Pull Requests) | ein Link, den du angetippt hast (Dashboard, Domain, Vorschau, Statusseite, Hilfe) | Seite öffnen | die App ruft diese Seiten nicht selbst ab; die Safari-Ansicht hat eigene Daten, getrennt von denen der App |

Vom iPhone geht nichts an Deploy Center, an Anthropic oder an sonst jemanden.

## API-Aufrufe

Jeder Aufruf der App. `{}` steht für eine ID, ein Repo oder einen Commit. Aufrufe, die etwas ändern (POST, PATCH), laufen
nur nach einem Tipp und Face ID (oder dem Gerätecode); `ios/Tests/check-security.py` prüft, dass jeder davon hinter
`authenticate(` liegt, und `ios/Tests/check-gates.py`, dass diese Tabelle und der Code übereinstimmen.

| Methode | Host | Pfad | Was | Fragt vorher |
|---|---|---|---|---|
| `GET` | api.vercel.com | `/v2/user` | wem der Schlüssel gehört | - |
| `GET` | api.vercel.com | `/v2/teams` | deine Rolle im gewählten Team und sein Tarif, wenn du den Schlüssel testest | - |
| `GET` | api.vercel.com | `/v2/teams/{}` | der Name des Teams | - |
| `GET` | api.vercel.com | `/v10/projects` | die Projekte | - |
| `GET` | api.vercel.com | `/v9/projects/{}` | das Live-Deployment der Produktion | - |
| `GET` | api.vercel.com | `/v1/projects/{}/rolling-release` | ob ein Rolling Release läuft, und sein Prozentsatz | - |
| `GET` | api.vercel.com | `/v10/projects/{}/env` | Namen der Umgebungsvariablen (`decrypt=false`, nie Werte) | - |
| `GET` | api.vercel.com | `/v6/deployments` | Deployments und Verlauf | - |
| `GET` | api.vercel.com | `/v13/deployments/{}` | Zustand eines Deployments | - |
| `GET` | api.vercel.com | `/v3/deployments/{}/events` | das Build-Log (maskiert, bevor es gezeigt oder behalten wird) | - |
| `POST` | api.vercel.com | `/v13/deployments` | Produktions-Deploy starten | Tipp, Bestätigung und Face ID |
| `PATCH` | api.vercel.com | `/v12/deployments/{}/cancel` | laufenden Build abbrechen | Tipp, Bestätigung und Face ID |
| `POST` | api.vercel.com | `/v1/projects/{}/rollback/{}` | auf ein früheres Deployment zurückrollen | Tipp, Bestätigung und Face ID |
| `POST` | api.vercel.com | `/v1/projects/{}/rolling-release/approve-stage` | die nächste Stufe eines Rolling Release freigeben | Tipp, Bestätigung und Face ID |
| `GET` | api.render.com | `/owners` | die Namen der Workspaces | - |
| `GET` | api.render.com | `/services` | die Dienste | - |
| `GET` | api.render.com | `/services/{}` | ein Dienst | - |
| `GET` | api.render.com | `/services/{}/env-vars` | Namen der Umgebungsvariablen (Werte werden weder gezeigt noch behalten) | - |
| `GET` | api.render.com | `/services/{}/deploys` | Deploys und Verlauf | - |
| `GET` | api.render.com | `/services/{}/deploys/{}` | Zustand eines Deploys | - |
| `GET` | api.render.com | `/logs` | Build- und App-Log eines Deploys | - |
| `POST` | api.render.com | `/services/{}/deploys` | Deploy starten | Tipp, Bestätigung und Face ID |
| `POST` | api.render.com | `/services/{}/deploys/{}/cancel` | laufenden Deploy abbrechen | Tipp, Bestätigung und Face ID |
| `POST` | api.render.com | `/services/{}/rollback` | zurückrollen | Tipp, Bestätigung und Face ID |
| `POST` | api.render.com | `/services/{}/{}` | Dienst pausieren, fortsetzen oder neu starten | Tipp, Bestätigung und Face ID |
| `PATCH` | api.render.com | `/services/{}` | Auto-Deploy aus- oder einschalten | Tipp und Face ID |
| `GET` | api.github.com | `/user` | wem das Token gehört | - |
| `GET` | api.github.com | `/rate_limit` | wie viel vom Stundenlimit übrig ist | - |
| `GET` | api.github.com | `/user/teams` | deine Teams, für die Freigabe-Liste | - |
| `GET` | api.github.com | `/repos/{}/pulls/{}/files` | die Dateien eines Pull Requests, der auf dich wartet, für seine Änderungsklasse | - |
| `GET` | api.github.com | `/user/orgs` | die Organisationen, die das Token sieht, um die zu nennen, die ein Repository braucht | - |
| `GET` | api.github.com | `/repos/{}/commits/{}` | der neueste Commit des Branches | - |
| `GET` | api.github.com | `/repos/{}/compare/{}...{}` | die Commits, die seit dem Live-Stand warten | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/pulls` | der Pull Request eines Commits | - |
| `GET` | api.github.com | `/repos/{}/pulls` | offene Pull Requests des Branches | - |
| `GET` | api.github.com | `/repos/{}` | ob das Repo lesbar ist, wenn es keine Teamdatei zeigt | - |
| `GET` | api.github.com | `/repos/{}/contents/{}` | die deploy-center.json des Repos (im Ordner des Projekts, sonst in der Wurzel): Teamregeln, vor einem Deploy geprüft, Runbook-, Monitoring- und Vorfall-Links, Schweregrade | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/check-runs` | CI-Checks | - |
| `GET` | api.github.com | `/repos/{}/environments` | Environments und ihre Schutzregeln, unter „Geltende Regeln“ | - |
| `GET` | api.github.com | `/repos/{}/deployments` | die neuesten Deployments, um wartende Reviews zu finden | - |
| `GET` | api.github.com | `/repos/{}/deployments/{}/statuses` | ob so ein Deployment auf ein Review wartet | - |
| `GET` | api.github.com | `/repos/{}/commits` | der neueste Commit von deploy-center.json, um eine Änderung der letzten 24 Stunden zu nennen | - |
| `GET` | api.github.com | `/repos/{}/commits/{}/status` | Commit-Status | - |
| `GET` | api.github.com | `/repos/{}/pulls/{}/reviews` | die Reviews der Pull Requests des Commits, vor einem Produktions-Deploy (Freigaben, verlangte Änderungen) | - |
| `GET` | api.github.com | `/repos/{}/issues` | offene Issues, die den Commit nennen, wegen ihrer deploy-approved-by:-Labels | - |
| `GET` | api.github.com | `/repos/{}/issues/{}/events` | wer ein deploy-approved-by:-Label gesetzt hat | - |
| `GET` | api.github.com | `/repos/{}/collaborators/{}/permission` | ob jemand, der freigibt, pushen darf (nur dann zählt es) | - |
| `GET` | api.github.com | `/orgs/{}/members/{}` | ob die Person eines Labels Mitglied ist (nur mit membersOnly) | - |
| `GET` | api.github.com | `/orgs/{}` | 2FA-Pflicht und Basisrechte, unter „Org-Hygiene“ | - |
| `GET` | api.github.com | `/orgs/{}/members` | Zahl der Mitglieder, Inhaber und Mitglieder ohne 2FA; wer der wartenden Autoren Mitglied ist | - |
| `GET` | api.github.com | `/orgs/{}/teams/{}/members` | wer in einem GitHub-Team ist, für die Freigabeliste | - |
| `GET` | api.github.com | `/orgs/{}/outside_collaborators` | Zahl der externen Mitarbeiter | - |
| `GET` | api.github.com | `/orgs/{}/installations` | Zahl der installierten GitHub-Apps und derer mit allen Repositories | - |
| `GET` | api.github.com | `/repos/{}/branches/{}` | ob der Produktionszweig geschützt ist, unter „Repository-Schutz“ | - |
| `GET` | api.github.com | `/repos/{}/branches/{}/protection` | die klassischen Schutzregeln | - |
| `GET` | api.github.com | `/repos/{}/rules/branches/{}` | die geltenden Rulesets | - |
| `GET` | api.github.com | `/repos/{}/keys` | Zahl der Deploy-Schlüssel, Alter und Schreibrecht | - |
| `GET` | api.github.com | `/repos/{}/hooks` | die Hostnamen der Webhooks (Adressen werden nicht behalten) | - |
| `GET` | api.vercel.com | `/v5/user/tokens/current` | ob der Schlüssel einem Team oder dem Konto gehört und wann er endet (Schlüssel-Test) | - |
| `GET` | api.vercel.com | `/v3/events` | die neuesten Konto- oder Team-Ereignisse, mit maskierten Geheimnissen | - |
| `GET` | api.vercel.com | `/v3/teams/{}/members` | Mitglieder des Teams, je Rolle gezählt (keine Namen) | - |

Die Org- und Repository-Abfragen brauchen mehr, als der empfohlene Nur-Lese-Schlüssel haben mag; dann steht dort
„mit diesem Schlüssel nicht lesbar“. Nach einem weiteren Schlüssel wird nie gefragt.

Die vollständige Antwort auf „was kann die App bei den Hostern ändern“: einen Deploy starten, abbrechen und zurückrollen, einen
Render-Dienst pausieren, fortsetzen und neu starten, und Renders Auto-Deploy schalten. Sie kann keine Projekte anlegen
oder löschen, keine Umgebungsvariablen, Domains, Mitglieder oder Schlüssel ändern, und sie erzeugt nie einen
Vercel-Share-Link oder einen Protection-Bypass.

Wie die App mit ihnen spricht:

- Eine Sitzung mit `URLSessionConfiguration.ephemeral`: kein Cookie-Speicher, kein URL-Cache auf der Platte. Keine
  Hintergrund-URLSession (die gäbe die Daten an einen System-Dienst); der Abruf im Hintergrund nutzt `BGTaskScheduler`
  und dieselbe Sitzung.
- User-Agent `DeployCenter-iOS/<Version>`, kein Gerätemodell, keine Systemversion.
- Ein Lese-Aufruf (GET), der an einer Zeitüberschreitung oder einer verlorenen Verbindung scheitert, wird bis zu dreimal
  wiederholt; ein schreibender Aufruf nie automatisch (er hat vielleicht schon einen Build gestartet). `Retry-After` und
  GitHubs `x-ratelimit-reset` werden beachtet.
- GitHub-Antworten mit ETag werden nur im Arbeitsspeicher gehalten, damit eine wiederholte Abfrage kein Limit kostet.
- Abfragen beginnen erst, wenn der erste Schlüssel gespeichert ist: ohne Schlüssel stellt die App keine einzige Anfrage.
- Keine IP-Literale, die App funktioniert also in reinen IPv6-Netzen. Kein Zertifikats-Pinning: die Hosts wechseln
  Zertifikate ohne Ankündigung, und eine App mit Pinning würde dann ausfallen.

## Daten auf dem iPhone

| Was | Wo | Schutz | Gelöscht |
|---|---|---|---|
| Deine API-Schlüssel | Schlüsselbund, Dienst `app.deploycenter.ios` | `…ThisDeviceOnly` (nicht in iCloud, nicht im Backup); mit `strictKeys` nur lesbar, solange das Gerät entsperrt ist | Einstellungen → „Alle Schlüssel von diesem Gerät entfernen“, App löschen |
| Die Kopplung mit dem Mac (übergebene Schlüssel und Stand) | Eintrag des Macs im iCloud-Schlüsselbund | Ende-zu-Ende-verschlüsselt durch Apple | am Mac (iPhone-Kopplung ausschalten) |
| Letzte Projektliste für einen Start ohne Netz | `last-projects.json` (Application Support) | bis zur ersten Entsperrung, nicht im Backup | bei jedem Abruf ersetzt; „Alle Schlüssel entfernen“ |
| Letztes fehlgeschlagenes Build-Log von bis zu 8 Projekten, maskiert | `failed-logs.json` (Application Support) | bis zur ersten Entsperrung, nicht im Backup | ältestes fällt weg; „Alle Schlüssel entfernen“ |
| Absturz- und Hänger-Berichte, die iOS der App gibt (Art, Versionen, Stack; kein Freitext), höchstens 10 | `crash-reports.json` (Application Support) | bis zur ersten Entsperrung, nicht im Backup | nach 30 Tagen; „Alle Schlüssel entfernen“; verlassen das iPhone nur mit „Berichte teilen“ |
| Stand für die Widgets | `snapshot.json` (App Group) | bis zur ersten Entsperrung, nicht im Backup | bei jedem Abruf ersetzt |
| Zahl der Pull Requests, die auf deine Freigabe warten, und wann sie gelesen wurde (keine Namen) | `approvals.json` (App Group) | bis zur ersten Entsperrung | beim nächsten Lesen ersetzt; ohne GitHub-Token; „Alle Schlüssel entfernen“ |
| Freigabe-Liste: der Filter „nur meine“ und die gewählten Kunden | `approvalsOnlyMine`, `approvalsMyClients` | App-Einstellungen | durch dich; „Alle Schlüssel entfernen“ |
| Der Deploy-Bericht, den du teilst | `deploy-report.pdf` | temporärer Ordner, nicht in Backups | der nächste Bericht ersetzt ihn; iOS leert den Ordner |
| Deploy-Verlauf (Metadaten wie wer den Deploy gestartet hat, kein Log-Text), bis zu 300 Projekte | `history-cache.json` (früher: `historyCache.v1`) | Datei in Application Support, nicht im Backup | ältestes fällt weg; nach 30 Tagen (7/30/90 in den Einstellungen, MDM retentionDays); „Alle Schlüssel entfernen“ |
| Namen der Umgebungsvariablen je Projekt (nie ein Wert), für offline | `envNameCache.v1` | App-Einstellungen | ersetzt beim nächsten Lesen; „Alle Schlüssel entfernen“ |
| Profilpunkte je Projekt und Monat (nur Zahlen), höchstens 24 Monate | `profileHistory` | App-Einstellungen | älteste Monate fallen weg; „Alle Schlüssel entfernen“ |
| Mitteilungsverlauf, höchstens 100 Einträge | `noteInbox` | App-Einstellungen | nach 30 Tagen; „Alle Schlüssel entfernen“ |
| Vorfälle (Zeitachse, Notizen, Auswirkung, Ursache; maskiert), höchstens 50 | `incidents` | App-Einstellungen | die ältesten beendeten zuerst; „Alle Schlüssel entfernen“ |
| Welche Vorfälle heute erinnert wurden | `incidentsReminded` | App-Einstellungen | letzte 100 |
| Wann ein Projekt zuletzt von diesem iPhone zurückgerollt wurde und auf welchen Commit (eine Woche lang gibt es dafür die Postmortem-Vorlage) | `lastRollbacks` | App-Einstellungen | eine Woche, beim nächsten Rollback |
| „Ich habe Bereitschaft“ bis | `onCallUntil` | App-Einstellungen | endet von selbst |
| Kunden-Etikett je Projekt (nur auf diesem iPhone) | `clientLabels` | App-Einstellungen | durch dich; „Alle Schlüssel entfernen“ |
| Kunden, die erst nach Face ID erscheinen | `clientsFaceID` | App-Einstellungen | durch dich; „Alle Schlüssel entfernen“ |
| Wandanzeige: Bildschirm bleibt an, und ob das Angebot beantwortet ist | `wallMode`, `wallModeOffered` | App-Einstellungen | bis geändert |
| Audit-Log dieses iPhones (was hier getan wurde, Vorfälle), mit Hash-Kette, maskiert | `audit-YYYY-MM.jsonl` (ältere Versionen: `audit.jsonl`); kurz `audit.probe`, nur Leerzeichen, um zu sehen, ob sich das Log schreiben lässt | Application Support, nicht im Backup | bleibt; bei gewählten 90 oder 365 Tagen (oder per MDM) gehen ältere Monatsdateien |
| Notizen je Projekt und ihre Daten | `projectNotes`, `projectNotesAt` | App-Einstellungen | durch dich; „Alle Schlüssel entfernen“ |
| Mac-Fernsteuerung: Ausgang, ausgeführte Befehle, Favoriten | `remoteLog`, `remoteShellHistory`, `remoteFavs` | App-Einstellungen | „Verlauf löschen“, „Leeren“ bei den Daten der App, „Alle Schlüssel entfernen“ (Favoriten: App löschen) |
| Verfolgte Builds | `followedRuns` | App-Einstellungen | wenn der Build endet |
| Letzte Suchen | `recentSearches` | App-Einstellungen | durch dich |
| Sperre und Datenschutz | `lockGraceMinutes`, `lockOnOpen`, `biometricsOnly`, `strictKeys`, `typeToConfirm`, `holdToConfirm`, `lastSeenRole` (um einen Rollenwechsel zu melden), `roleLocal` (der Schalter „Nur ansehen“), `approvalNoteAt` (wann zuletzt für eine Mitteilung nach wartenden Freigaben gefragt wurde), `keyStrict.*` (ob ein Schlüssel mit strengem Schutz geschrieben wurde), `keyTestAttempts.*` (abgelehnte Schlüssel-Tests), `keyHealth.expiry.*` und `keyExpiryNoted.*` (wann ein Token endet und was gemeldet wurde), `maskNames`, `noSpotlight`, `maskIPs`, `historyRetentionDays`, `hideAuthors`, `noCommitCache` (Commit-Texte werden nicht auf dem Gerät gespeichert), `alwaysCover`, `roleLocal`, `undoSeconds`, `idleLockMinutes`, `biometryStateHash`, `auditLogCommitTitles`, `auditRetentionDays`, `auditInstallID` (eine Zufalls-Kennung; ihr Hash benennt dieses Gerät in einem Audit-Export), `screenshotHintAt`, `securityCheckLast` (Ampeln des Sicherheits-Checks beim letzten App-Update) | App-Einstellungen | App löschen |
| Mitteilungen | `notify`, `backgroundWifiOnly`, `notifyFailuresOnly`, `notifyMutedProjects`, `focusFailuresOnlySince`, `focusMuteAllSince`, `focusPinnedOnlySince`, `noteFailureTimes`, `notesMutedUntil`, `quietOn`, `quietFrom`, `quietTo`, `quietWeekend`, `summaryOn`, `summaryTime`, `eveningOn`, `eveningTime`, `focusFailuresOnlySince`, `liveForForeignBuilds`, `badgeFailed`, `badgeApprovals`, `notesAskDeclined`, `enterpriseNotesOff` | App-Einstellungen | App löschen |
| Was schon gemeldet wurde (damit nichts doppelt kommt) | `failureReminded`, `staleNoted`, `queueNoted`, `feedNoted`, `causeMemo`, `lastChangeAt`, `lastSeenAt`, `healthSeenOutages`, `healthTrend` | App-Einstellungen | überschrieben; „Alle Schlüssel entfernen“ |
| Listen-Einstellungen | `costLine`, `listSort`, `swipeOff`, `recentDays`, `linksInApp`, `envSort`, `envGrouping`, `logWrap`, `logLineNumbers`, `logFontStep`, `logJumpToError`, `hintFeedback`, `badgeOff`, `resetTipsOnLaunch`, `groupByRepo`, `onlyChanged`, `collapsedRepos`, `rowDensity`, `pinnedProjects`, `snoozedProjects`, `todayCardDark`, `hapticsOff`, `showTips`, `showHealthCard`, `liveSectionCollapsed`, `autopilotCollapsed`, `insightsTipHidden`, `pullsHideBots`, `pullsOrder`, `autoHintDismissedCount` | App-Einstellungen | App löschen |
| Zustand von Schlüsseln und Limits | `keyHealth.limits`, `accessReview.confirmedAt`, `keySavedAt.<host>`, `githubLimitUntil`, `keyRefusedNotedOn`, `leakedKeys` (Host und Fingerabdruck von Schlüsseln, die du als bekannt gemeldet hast, nie ein Schlüssel), `providerLoadedAt`, `keyHealth.reminderAt`, `keyHealth.expiry.` + host (wann ein Token endet), `keyExpiryNoted.` + host (welche Erinnerung kam), `keyStrict.` + key (ob ein Schlüssel unter strengem Schutz gesichert wurde) | App-Einstellungen | mit dem Schlüssel; „Alle Schlüssel entfernen“ |
| Einrichtung und Rundgang | `setupPending`, `setupLaterNoted`, `demo`, `demoTourDone`, `demoTourOpened`, `demoTourLog`, `adminCardClosed`, `whatsNewSeen`, `ignoreLink`, `ignoreMacLink`, `usedQRCodes` (IDs der letzten 20 QR-Codes, keine Schlüssel) | App-Einstellungen | App löschen |
| Zeitpunkte für Hintergrund und Widgets | `backgroundLastRun`, `widgetReloadAt` | App-Einstellungen | überschrieben |
| Einstellungen fürs Sprechen über Kopfhörer | `talkLanguage`, `talkMusic`, `talkHeadsetMic` (Wahl von Sprache, Musik und Mikrofon; kein Ton, kein Text) | App-Einstellungen | App löschen |
| Vorgaben deiner Firma (MDM) | `com.apple.configuration.managed` (gelesen), `com.apple.feedback.managed` (geschrieben: Probleme mit diesen Vorgaben und das Ergebnis des Sicherheits-Checks) | App-Einstellungen, von iOS gesetzt | mit dem MDM-Profil |

„Alle Schlüssel entfernen“ ist Einstellungen → „Alle Schlüssel von diesem Gerät entfernen“: das leert auch die Liste, die
Caches, den Widget-Stand, die Mitteilungen und die Notizen. Einstellungen bleiben, bis die App gelöscht wird.
„App-Einstellungen“ ist die eigene UserDefaults-Datei der App. iOS schützt sie mit der Standard-Schutzklasse der App
(lesbar nach der ersten Entsperrung seit dem Start des iPhones). `scripts/check-device-data.py` prüft, dass jeder
Schlüssel und jede Datei aus dem Code eine Zeile dieser Tabelle hat.

Was in der App Group liegt: nur `snapshot.json` (Projektnamen, Zustände, die nächsten Schritte einiger Builds),
`approvals.json` (eine Zahl und ihre Zeit) und der Filter der Widgets. Widgets und Live Activities lesen ihn; sie haben keine Schlüssel und stellen keine Anfragen.

### Backups und ein neues iPhone

Ein iCloud- oder Finder-Backup enthält die App-Einstellungen. Es enthält keinen Schlüssel (`ThisDeviceOnly`), keine
zwischengespeicherte Liste, kein Build-Log und keinen Widget-Stand (alles vom Backup ausgenommen). Auf einem neuen iPhone
aus einem Backup kommen Einstellungen, Notizen und Mitteilungsverlauf zurück; die Schlüssel trägst du neu ein oder
übergibst sie neu (iPhone-Kopplung des Macs, QR-Code oder Tippen).

### Teamdaten vom Mac (Snapshot-Version 2)

Die Mac-App schreibt für ihre Widgets eine kleine Snapshot-Datei. Version 2 kann einen optionalen Block `team` tragen
(Rolle, Freeze, Änderungsfenster, Bereitschaft, Budgets, Freigaben je wartendem Projekt, Besitzer und Kostenstellen,
Ersparnis, Hygiene-Punktzahl) und eine `widgetPolicy` (Namen, Commits oder Kosten ausblenden). Leser der Version 1
überspringen beide Blöcke; eine Datei der Version 1 liest sich als `team == nil`. Die Datei bleibt unter 64 KB:
gekappt werden Projekte, der Teamblock bleibt.

- Das iPhone ruft die Teamdatei selbst ab (`deploy-center.json` im Ordner des Projekts, sonst im Wurzelordner des Repos); das ist der Hauptweg. Das Kopplungs-Item im
  Schlüsselbund trägt nur Schlüssel, nie Teamdaten, und für den Snapshot gibt es keinen iCloud-Container; der
  Teamblock des Macs ist nur eine Ergänzung.
- Ein Teamblock, der älter als eine Stunde ist, wird nicht verwendet. Ohne frische Quelle lehnt die App ab (fail
  closed), mit Grund.
- Weichen die Regeln des Macs und des iPhones ab (unterschiedliche Abrufzeiten), zeigt die App den Unterschied je
  Projekt.
- `deploys policy rules <Datei>` gibt die Regeln aus, die eine Teamdatei jedem Projekt gibt; ein Test prüft, dass die
  iPhone-App dieselbe Datei zu denselben Regeln liest.

## Lokale Funktionen: Mitteilungen, Live Activities, Siri, Spotlight, Handoff

- **Mitteilungen** sind lokal: die App plant sie selbst nach einem Abruf im Hintergrund. Es gibt keinen Push-Dienst und
  kein Geräte-Token; `registerForRemoteNotifications` steht nicht im Code (`check-gates.py`). Mit „Beim Öffnen
  entsperren“ oder verborgenen Namen tragen sie keinen Projektnamen.
- **Live Activities** werden mit `pushType: nil` gestartet und von der App aktualisiert; kein Push-Token verlässt das
  Gerät.
- **Siri und Kurzbefehle** antworten auf dem Gerät aus den Daten der App. iOS verarbeitet womöglich, was du zu Siri
  sagst; die App gibt dafür nichts weiter.
- **Spotlight**: der Index liegt auf dem Gerät (nicht in iCloud) und enthält Projektname, Plattform, Domain und ein von dir
  gesetztes Kunden-Etikett (keines, das Face ID verlangt), keinen
  Commit-Text. Abschalten unter Einstellungen → Datenschutz (`noSpotlight`) oder per MDM; verborgene Namen entfernen ihn.
- **Handoff** und das Antippen einer Mitteilung tragen nur den Projektschlüssel (`userInfo` = `project`), geprüft von
  `check-gates.py`.

## Für die IT: Netze, VPN und Geräteverwaltung

- **Firewall und Proxy**: `api.vercel.com`, `api.render.com` und `api.github.com` über HTTPS (443) erlauben. Links, die
  jemand antippt, öffnen im Browser (`vercel.com`, `dashboard.render.com`, `github.com`, Statusseiten,
  `deploycenter.app`). Die Mac-Seite braucht mehr Hosts (CLI, Update-Prüfung, zusätzliche Anbieter): siehe
  [SECURITY.md](../SECURITY.md); die Regeln getrennt halten.
- **TLS-Inspektion**: ein Firmen-Proxy, der TLS neu signiert, braucht sein Stammzertifikat installiert und als
  vertrauenswürdig markiert (per MDM). Ohne das zeigt die App einen Zertifikatsfehler; eine Ausnahme dafür hat sie nicht.
- **Per-App-VPN**: die App nutzt das normale URL-Ladesystem von iOS, ein Per-App-VPN oder ein Always-on-VPN greift also
  ohne Sonderbehandlung.
- **DNS über HTTPS / TLS-Profile** per MDM greifen ebenso; die App macht nirgends eigenes DNS.
- **WLAN und Mobilfunk**: dieselben Anfragen über beide. Den Abruf im Hintergrund steuert iOS (Hintergrundaktualisierung,
  Datensparmodus); ein typischer Abruf von 20 Projekten sind einige Dutzend Anfragen und einige hundert Kilobyte, ein Tag
  Hintergrundabrufe deutlich unter 10 MB. Build-Logs sind die großen Antworten (bis einige MB) und laden nur beim Öffnen.
- **Managed Open In**: Teilen nutzt das normale Teilen-Blatt; eine „Managed Open In“-Regel deines MDM gilt also für
  exportierte Dateien und geteilte Logs.
- **iCloud-Schlüsselbund**: die iPhone-Kopplung des Macs nutzt einen Eintrag im iCloud-Schlüsselbund, Ende-zu-Ende
  verschlüsselt durch Apple. Eine Firma, die den iCloud-Schlüsselbund auf verwalteten Geräten verbietet, übergibt
  Schlüssel per QR-Code oder lässt sie eintippen.
- **Datenresidenz**: die App speichert nichts außerhalb des Geräts. Wo Vercel, Render und GitHub deine Projektdaten
  halten, stellst du in deinen Konten dort ein; die App ändert daran nichts.
- **Statusseiten und Dashboards** öffnen nur im Browser, wenn du sie antippst; die App ruft sie nie ab.
- **Captive Portals und offline**: ohne Netz zeigt die App ihre letzte Liste mit deren Alter und einen Offline-Hinweis,
  nicht einen Fehler je Projekt. Eine WLAN-Anmeldeseite, die statt der API antwortet, wird als solche benannt („im WLAN
  anmelden“).
- **Schutz bei jedem Aufruf**: eine Weiterleitung wird nur auf denselben Host über HTTPS verfolgt (der Schlüssel geht nie
  woandershin), eine Antwort über 8 MB wird nicht gelesen, nur Lese-Aufrufe werden wiederholt (mit Backoff und Jitter,
  `Retry-After` wird beachtet), ein schreibender nie.
- **Netzwerk-Protokoll**: die letzten 200 Aufrufe (Host, Methode, Pfad mit ersetzten IDs, Status, Dauer, Bytes; kein
  Header, keine Query, kein Body) bleiben nur im Speicher und gehen mit Aufrufen je Abruf und Fehlern nach Art (DNS, TLS,
  Zeitüberschreitung, HTTP) in den Diagnose-Text. „Alle Schlüssel entfernen“ leert es.
- **MDM-Grenzen**: `requestTimeoutSeconds` (10–120, für langsame Proxys), `minRefreshMinutes` (kürzester automatischer
  Abruf, schont das API-Limit des Teams), `retentionDays` (wie lange der Deploy-Verlauf bleibt) und `maskIPs`.

Die Vorgaben, die ein MDM für die App setzen kann (Rolle, Sperre, verborgene Namen, was vom iPhone aus erlaubt ist),
beschreibt `ios/Config/managed-app-config.xml`. Netzprobleme im Firmennetz:
[TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md#iphone-im-firmennetz).
