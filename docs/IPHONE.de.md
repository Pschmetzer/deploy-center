# Die iPhone-App

Deploy Center für iPhone und iPad zeigt, was bei Vercel und Render wartet, baut und fehlschlug, und deployt oder rollt
ein Projekt nach Face ID zurück. Die App spricht mit deinen Schlüsseln direkt mit den Hosts und GitHub: kein Konto und
kein Server von uns. Wie sie gebaut ist und warum, steht in [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md).

Kürzer und mit Beispielen: [Vom iPhone deployen und zurückrollen, mit Face ID](https://deploycenter.app/de/anleitungen/vom-iphone-deployen-und-zurueckrollen/).

## Mit dem Mac verbinden

Die Mac-App gibt ihre Schlüssel ans Telefon weiter. Zwei Wege:

- **iCloud-Schlüsselbund.** Am Mac: Einstellungen → iPhone → „Mit der iPhone-App verbinden (iCloud-Schlüsselbund)“.
  Die Schlüssel kommen Ende-zu-Ende-verschlüsselt auf deine Geräte mit demselben Apple Account. Die iPhone-App zeigt
  dann „Mit dem Mac verbunden (iCloud-Schlüsselbund)“. Schaltest du den Schalter am Mac aus, sind sie überall weg.
- **QR-Code.** Am Mac: Einstellungen → iPhone → „QR-Code fürs iPhone zeigen …“. Unter dem Code kannst du ihn mit einem Passwort sperren, das du am Telefon eintippst; ein Foto des Bildschirms enthält dann keinen Schlüssel. Am iPhone: „Mit dem Mac verbinden …“
  → „Code scannen …“, prüfen, was er enthält, dann „Verbinden“. Der Code steht 60 Sekunden da, enthält die Schlüssel
  unverschlüsselt und wird von der App nach 90 Sekunden abgelehnt. Zeig ihn niemandem, auch nicht in einer
  geteilten Bildschirmansicht.

Ohne Mac zeigt „Demo ausprobieren“ erfundene Projekte; im Demo-Modus erreicht nichts einen Host.

## Was die Liste zeigt

Jedes Projekt der verbundenen Konten: was gemergte Commits hat, die nicht live sind, was baut, was fehlschlug. Ein
Projekt öffnet seine Details: den Live-Commit, was wartet, die letzten 15 Produktions-Deploys und bei einem
fehlgeschlagenen Build das Build-Log ab kurz vor dem ersten Fehler, mit maskierten Schlüsseln. „Fehlerhilfe öffnen“
öffnet den passenden Abschnitt von [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md). „Zum Fehler springen“ scrollt zur
ersten Fehlerzeile; „Fehler teilen“ teilt das Projekt, die wahrscheinliche Ursache und die Zeilen um den Fehler (das
maskierte Log, nie einen Schlüssel). Die Links öffnen die Seite, das Dashboard des Hosts, das Repository und „Neues
GitHub-Issue“, das GitHubs eigenes Formular ist: Die App selbst sendet nichts.

„Letzte Deploys“ (die Uhr oben) ist die Zeitleiste aller Projekte. Sie beginnt mit „Heute“: wie viele
Deploys heute live gingen und fehlschlugen und welche Projekte warten.

Unter der Übersicht zeigt eine Karte den Zustand der schon gelesenen Projekte („Zustand 86 von 100 (gut)“) und die
offenen Ausfälle: Projekte, deren neuester Deploy fehlschlug, und seit wann. Ein Tipp öffnet das Projekt. Für jeden
Host mit einem Ausfall gibt es einen Link zu seiner Statusseite („Ist Vercel gestört? Statusseite“), um gleich zu sehen, ob es
am Host liegt. Die Karte nutzt nur die schon geladenen Verläufe; öffne ein Projekt, um seinen Verlauf zu lesen.

Ist der Mac über den iCloud-Schlüsselbund verbunden, zeigt eine Karte „Autopilot“ in der Liste, was der Mac zuletzt
gemeldet hat: offene Pull Requests, heute gemergt, heute live, Speed-Modus an oder aus, Konflikte, wann die Platte des
Macs voll ist und ob Claude am Limit ist (und bis wann), mit dem Alter dieses Stands. Sie sagt auch, wie ausgelastet der Mac ist („Mac ist rot, 4 Checks warten“); ein Stand über
75 Minuten heißt „Mac meldet sich nicht“. Das Widget „Mac“ zeigt dasselbe auf dem Home- und Sperrbildschirm. Der Mac
übergibt eine Änderung höchstens alle zehn Minuten, das iPhone liest sie, wenn die App aufgeht oder iOS sie aktualisieren
lässt: ein frischer Stand, kein Live-Wert. „Wie geht's dem Mac“ (Siri, siehe [REMOTE.de.md](REMOTE.de.md)) fragt den Mac selbst.
Die Karte zeigt nur, startet nichts und
verschwindet, sobald der Stand einen Tag alt ist.

**Deploy-Ziel.** Ist am Mac ein Ziel gesetzt (`deploys slo set 99.9`), sagt die Liste, wie viel vom Fehlerbudget
verbraucht ist, beim Projekt mit dem höchsten Verbrauch: Bei 99,9 % dürfen 0,1 % der Deploys fehlschlagen, ein
Fehlschlag von 2.500 sind also 40 %. **Einblicke** listet jedes Projekt (die schlechtesten 20) über die letzten 30
Tage. Gezählt werden gelungene Deploys, nicht die Erreichbarkeit der Seite.

## Deployen und zurückrollen

Nichts startet ohne Face ID (oder den Gerätecode). Die Frage vor dem Deploy zeigt das Ziel, **Produktion**, groß und rot: Dorthin geht jeder Deploy vom iPhone.

- **Deployen …** bei einem wartenden Projekt deployt seinen neuesten Commit; „Alle … wartenden deployen …“ nennt jedes
  wartende Projekt und deployt alle nach einer Bestätigung und einer Face-ID-Frage.
- **Wieder live …** bei einem gebauten Deploy im Verlauf ist ein Rollback dorthin; **Zurückrollen …** geht
  zum Deploy davor zurück.
- **Rolling Release (Vercel):** Die Projektdetails zeigen den Rollout. „Auf … % weiterschalten“ gibt die nächste Stufe
  frei, wenn Vercel darauf wartet; „Rollout abbrechen …“ rollt auf den Deploy davor zurück. Beides fragt nach Face ID,
  und die Teamregeln gelten wie bei einem Deploy oder Rollback.
- **Render:** „Dienst pausieren …“, „Dienst fortsetzen …“ und „Dienst neu starten …“, jeweils mit Face ID.

Ein hier gestarteter Deploy oder Rollback steht auf dem Sperrbildschirm und in der Dynamic Island, solange die App läuft.
„Build abbrechen …“ bei einem laufenden Deploy öffnet die App, die genau wie ihr eigener Abbrechen-Knopf nach Face ID fragt.

Face ID fällt auf den Gerätecode zurück. „Zum Deployen und Entsperren nur Face ID oder Touch ID (kein Code)“ in den Einstellungen
nimmt diesen Rückweg weg, damit niemand deployen kann, der dir beim Eingeben des Codes zugesehen hat; den Code wieder
zu erlauben fragt nach Face ID. Ist weder Face ID noch Touch ID eingerichtet, bleibt der Code der Weg hinein.

Die App verfolgt einen Deploy, den sie gestartet hat, bis zu einer Stunde, auch wenn sie zwischendurch geschlossen wurde:
Der nächste Start nimmt ihn wieder auf, mit seiner Live-Aktivität. Im Hintergrund gibt iOS der App nur kurz Zeit (ab
iOS 26 eine Aufgabe, deren Fortschritt das System zeigt); zugesagt ist beides nicht, darum kommt das Ende auch als
Mitteilung.

### Vorfälle und Bereitschaft

Ein fehlgeschlagenes Projekt bietet in seinen Details **Vorfall starten**: eine Zeitachse (Rollbacks, Deploys, Notizen,
Schweregrad, Anbieter-Ausfall), Texte zum Teilen (Eskalation, Statusseiten-Entwurf, Zusammenfassung, Postmortem) und ein
Ende mit Auswirkung und Ursache. Daneben stehen die Runbook-, Monitoring- und Vorfall-Links der Teamdatei.
Nach einem Rollback ohne offenen Vorfall bieten die Projektdetails eine Woche lang **Postmortem-Vorlage teilen** an.
**Zurückrollen …** an einer Fehler-Mitteilung öffnet die Rollback-Frage. **Ich habe Bereitschaft** in den Einstellungen
lässt Prod-Fehler durch Stummschaltung, Ruhezeiten und Fokus. Siehe [Team-Modus](TEAM.de.md), Abschnitt „Vorfälle“.

## Mitteilungen, Widgets und Siri

- **Mitteilungen.** Eine Aktualisierung im Hintergrund sagt, wenn etwas Neues wartet oder ein Build fehlschlug, je
  Projekt („Mitteilungen“ im Projekt). Die Mitteilung hat „Heute stumm“ und bei einem wartenden Projekt „Mit
  Face ID deployen“, das die App öffnet und dort nach Face ID fragt. „Mitteilen bei“ in den Einstellungen ist „Wartendem und Fehlern“ oder „Nur Fehler“. Ein
  Fehler kommt mit Ton; die Nachricht, dass etwas wartet oder live ging, kommt leise, ohne Ton und ohne den Bildschirm
  einzuschalten. Die Einstellungen zeigen auch, wann iOS die Prüfung im Hintergrund zuletzt laufen ließ, denn wie oft,
  entscheidet iOS.
  Die Mitteilung zu einem fehlgeschlagenen Projekt mit Domain ist zeitkritisch: Sie kommt durch einen Fokus, der solche
  Mitteilungen zulässt (abschalten: „Zeitkritische Mitteilungen“ in den iOS-Einstellungen).
  Die Mitteilung zu einem fehlgeschlagenen Build hat auch „Erneut mit Face ID deployen“. Würde eine Regel diesen Deploy
  ablehnen (Rolle, Organisation, `deploy-center.json`, Freigaben), fehlt die Aktion und die Mitteilung sagt warum;
  dasselbe wird noch einmal geprüft, bevor die Frage aufgeht. „Kennzeichen am App-Symbol“ zählt wartende Pull Requests,
  fehlgeschlagene Projekte oder offene Freigaben (wartende Projekte, denen noch Freigaben fehlen, höchstens alle
  15 Minuten gelesen), oder nichts.
  Mit „Strenger Schutz der Schlüssel“ gibt es keine Prüfung im Hintergrund: Solange die App im Hintergrund ist,
  wird kein Schlüssel gelesen, ein Deploy wird nur bei offener App verfolgt, und „Jetzt prüfen“ antwortet mit dem
  letzten Stand.
- **Widgets.** „Deploy Center“ (was wartet), „Deploy Center, gefiltert“ (eine Plattform oder nur fehlgeschlagene Deploys), „Fehlgeschlagene Deploys“, „Offene Ausfälle“ und „Mac“ (wie ausgelastet der verbundene Mac ist) auf dem Home-Bildschirm; ab iOS 18 Steuerelemente
  für das Kontrollzentrum, den Sperrbildschirm und die Aktionstaste: was wartet, „Fehlgeschlagene Deploys“, „Projektstand“
  für ein Projekt deiner Wahl und „Jetzt aktualisieren“. Widgets halten keine Schlüssel. Ein wartendes Projekt im Widget hat einen Deploy-Knopf, der nur
  die Frage der App dazu öffnet; der Deploy startet nach einem Tipp dort und Face ID.
- **Freigaben.** Der Siegel-Knopf über der Liste zeigt die offenen Pull Requests deiner Projekte, die dich anfragen,
  persönlich oder über ein GitHub-Team (für Teams braucht das Token `read:org`), jeweils mit Änderungsklasse (Notfall,
  normal oder Standard, aus Titel und Dateien). „Nur meine Kunden und Teams“ lässt Team-Anfragen und die gewählten Kunden
  übrig. Ein Tipp öffnet den Pull Request auf GitHub; in der App wird nichts freigegeben. Das kleine Widget „Freigaben“
  zeigt ihre Zahl.
- **Siri und Kurzbefehle.** „Was wartet in Deploy Center“, „Fehlgeschlagene Deploys in Deploy Center“ und „Heute live in
  Deploy Center“ antworten aus dem zuletzt gespeicherten Stand, mit seinem Alter. „Ist <Projekt> live in Deploy Center“
  nennt auch, warum ein Deploy gesperrt ist („Freeze bis Montag“): Dafür werden die Teamregeln auf GitHub gefragt wie
  beim Deploy-Knopf (höchstens 5 Sekunden, nicht bei strengem Schlüsselschutz). Deployen per Sprache gibt es nicht.
- **Ideen für Kurzbefehle.** In der Kurzbefehle-App heißen die Aktionen von Deploy Center „Was auf einen Deploy wartet“,
  „Fehlgeschlagene Deploys“, „Heute live“, „Jetzt prüfen und sagen, was wartet“ und „Einen Deploy vorbereiten“. Die ersten drei und „Jetzt prüfen und sagen, was wartet“ geben auch eine
  Zahl zurück (wartende Pull Requests, fehlgeschlagene Projekte, heute live gegangene Projekte), die ein „Wenn“ prüfen
  kann. Sie brauchen das entsperrte iPhone und antworten aus dem zuletzt gespeicherten Stand; „Jetzt prüfen und sagen, was wartet“ liest
  vorher deine Projekte (höchstens 10 Sekunden). Fünf zum Ausprobieren:
  1. *Fehler vorlesen, wenn ich nach Hause komme:* Persönliche Automation „Ankommen“ zu Hause, dann „Fehlgeschlagene
     Deploys“; davor „Wenn die Zahl größer als 0 ist“, damit das iPhone still bleibt, wenn nichts fehlschlug.
  2. *Morgenliste:* Persönliche Automation „Tageszeit“ 8:00, dann „Jetzt prüfen und sagen, was wartet“. Fürs Büro dort
     „Ankunft“ statt der Uhrzeit nehmen: Beim Hereinkommen hörst du, was wartet.
  3. *Ein Projekt per Action-Taste deployen:* „Einen Deploy vorbereiten“ mit gewähltem Projekt. Das öffnet nur die Frage;
     nichts startet, bis du mit Face ID bestätigst.
  4. *Nur Fehler, während ich arbeite:* Einstellungen → Fokus → ein Fokus (Arbeit, Schlafen …) → Fokusfilter →
     „Mitteilungen von Deploy Center“ → „Nur Fehler“. Solange dieser Fokus an ist, meldet die Hintergrundprüfung nur
     fehlgeschlagene Builds.
     „Nur angeheftete Projekte“ hält Mitteilungen über die anderen zurück; sie stehen im Mitteilungsverlauf.
  5. *Ein NFC-Tag am Schreibtisch:* Persönliche Automation „NFC“ mit dem Tag, dann „Ist ein Projekt live?“ für ein
     Projekt; es gibt Ja oder Nein zurück, also kann „Wenn … falsch ist“ mit „Ein Projekt öffnen“ folgen. Es braucht
     das entsperrte iPhone.
  6. *Jeden Morgen der Stand im Firmen-Chat:* Persönliche Automation „Tageszeit“ 8:30, dann „Deploy-Stand als JSON“ (Projekte,
     Fehler und wartende Änderungen als JSON-Text, [docs/status-export.schema.json](status-export.schema.json), Version 1),
     dann „Wörterbuchwert abrufen“ `counts.failed` und „Teilen“ oder „Inhalte von URL abrufen“ an den Webhook von Teams oder
     Slack. Das JSON kommt aus dem zuletzt gespeicherten Stand; mit ausgeblendeten Namen stehen „Project 1“, „Project 2“ darin.
- **Chats und Tickets.** Die Zusammenfassung eines Vorfalls geht über das Teilen-Blatt nach Slack (mrkdwn) oder Teams
  (Markdown): „Zusammenfassung in einen Chat teilen“. Die App selbst postet nichts. Ein Ticket-Schlüssel im Commit
  (`OPS-123`), ein ServiceNow-Change (`CHG0012345`) und ein Issue (`#42`) öffnen sich aus dem Menü des Commits, wenn dein
  MDM `ticketBaseUrl` und `changeBaseUrl` setzt ([MDM.de.md](MDM.de.md)); Issues verlinken auf das Repo bei GitHub. Keine
  Tracker-Adresse ist in die App eingebaut.
- **Kunden.** **Kunde …** im Menü eines Projekts gibt ihm einen Kunden (sonst ist die Kostenstelle vom Mac der Kunde).
  Ab zwei Kunden zählt eine Zeile über der Liste jeden Kunden, die mit Fehlern zuerst; ein Tipp oder `kunde:nord` zeigt
  nur einen Kunden, und ein Kunde kann erst nach Face ID erscheinen. Siehe [Agenturen und Kunden](TEAM.de.md#agenturen-und-kunden).
- **Spotlight.** Projektnamen stehen in Spotlight und öffnen das Projekt. „Projekte nicht in Spotlight zeigen“ in den
  Einstellungen nimmt sie heraus; Demo-Projekte kommen nie hinein. Ein Projekt mit Kunden-Etikett wird auch darüber
  gefunden, außer der Kunde verlangt erst Face ID.

## Schlüssel und Datenschutz

Die Schlüssel bleiben im Schlüsselbund des iPhones. Ein am Telefon eingetragener Schlüssel geht vor dem vom Mac: Die
Einstellungen schlagen ein feingranulares GitHub-Token mit Nur-Lese-Rechten vor, wenn das gh-Token des Macs schreiben
darf. „Alle Schlüssel von diesem Gerät entfernen …“ löscht sie am Telefon; der Mac behält seine. Gib jedem Schlüssel den kleinsten Bereich und eine kurze
Laufzeit: ein Vercel-Token für ein Team, das abläuft, ein Nur-Lese-GitHub-Token. Die App sammelt keine
Daten ([Datenschutz](https://deploycenter.app/datenschutz.html)). „Fehler melden …“ in den Einstellungen öffnet ein
GitHub-Issue mit Version, System und dem, was verbunden ist, nie einem Schlüssel oder Projektnamen.
„Schlüssel testen“ fragt Vercel, Render und GitHub, wem jeder Schlüssel gehört (bei Vercel auch das Team), damit sich
ein Tippfehler oder ein abgelaufenes Token dort zeigt und nicht als leere Liste. Die App folgt der Sprache des iPhones;
„Sprache …“ öffnet die iOS-Einstellungen, wo Deploy Center → Sprache eine andere nur für diese App wählt.

„App sperren“ fragt nach Face ID, wenn die App wieder nach vorn kommt. „Sperren nach“ legt fest, wie lange sie
weg sein darf, bevor sie wieder fragt: sofort, nach 5 oder 10 Minuten. Eine längere Wartezeit schützt weniger, darum fragt
auch das Umstellen darauf nach Face ID.

„Projektnamen verbergen“, um das Telefon anderen zu zeigen, setzt überall Platzhalter statt der Namen: in der Liste,
in Widgets, Mitteilungen, auf dem Sperrbildschirm, in Siri-Antworten, Schnellaktionen und Spotlight (das dann nichts
enthält). Ist „App sperren“ an, sind die Namen außerhalb der App ebenfalls verborgen. Die Namen wieder
zeigen fragt nach Face ID.

### Wofür jeder Schlüssel gebraucht wird

Das iPhone ruft die APIs der Hosts selbst auf, mit den Schlüsseln aus seinem Schlüsselbund; dazwischen ist kein
Server. Änderungen laufen nur über `ios/App/Client*.swift` (`ios/Tests/check-security.py` prüft das), und jede fragt
vorher nach Face ID oder dem Code.

| Aktion auf dem iPhone | Schlüssel | Was sie aufruft |
| --- | --- | --- |
| Liste, Status, Verlauf, Build-Log, Vorschauen, Build-Minuten | Vercel | liest Projekte und Deployments (`GET /v10/projects`, `/v6/deployments`, `/v3/deployments/…/events`) |
| Deployen, neu deployen | Vercel | `POST /v13/deployments` |
| Build abbrechen | Vercel | `PATCH /v12/deployments/…/cancel` |
| Zurückrollen, Rollout abbrechen | Vercel | `POST /v1/projects/…/rollback/…` |
| Rollout weiterschalten | Vercel | `POST /v1/projects/…/rolling-release/approve-stage` |
| Liste, Status, Verlauf, Build-Log | Render | liest Dienste, Deploys und Logs (`GET /services`, `/services/…/deploys`, `/logs`) |
| Deployen, abbrechen, zurückrollen | Render | `POST /services/…/deploys`, `…/deploys/…/cancel`, `…/rollback` |
| Dienst pausieren, fortsetzen, neu starten | Render | `POST /services/…/suspend`, `resume`, `restart` |
| Auto-Deploy an oder aus | Render | `PATCH /services/…` |
| Was wartet, offene Pull Requests, ihre Checks | GitHub | nur lesend: Commits, Vergleich, Pull Requests, Check-Runs, Commit-Status |

- **Vercel-Tokens lassen sich nicht aufs Lesen beschränken.** Ein Vercel-Token gilt für das Team, das man beim
  Anlegen wählt. Dem iPhone ein eigenes Token mit Ablaufdatum geben, dann lässt es sich widerrufen, ohne den Mac
  anzufassen.
- **Render-Schlüssel: so viel, wie das iPhone tut.** Was ein Schlüssel darf und welchen Workspace er erreicht, legen
  Renders eigene Schlüssel-Einstellungen fest ([API keys](https://render.com/docs/api-keys)). Nur Zusehen braucht Lesen
  von Diensten, Deploys und Logs; Deployen, Abbrechen, Zurückrollen, Pausieren, Fortsetzen, Neustarten und Auto-Deploy
  brauchen die Rechte, sie zu ändern. Das iPhone hält einen Render-Schlüssel und listet die Dienste, die er erreicht.
- **GitHub braucht nur Lesen.** Ein feingranulares Token mit Lesezugriff auf Contents, Pull requests, Commit statuses
  und Checks, für die Repositorys der Projekte, reicht. Ohne Checks zählen nur die Commit-Status, ein fehlschlagender
  Check-Run kann dann fehlen. Die Einstellungen warnen, wenn ein klassisches Token einen schreibenden Scope hat (`repo`,
  `public_repo`, `workflow` und ähnliche).

## Firmen-iPhones (MDM, verwaltete Apple-Accounts, BYOD)

Eine Firma richtet die App mit ihrer Geräteverwaltung (Intune, Jamf, Kandji …) über die verwaltete App-Konfiguration
ein; die Schlüssel und was sie bewirken stehen in [KEYS.de.md](KEYS.de.md) und `ios/Config/managed-app-config.xml`.

- **Verwaltete Apple-Accounts** haben oft keinen iCloud-Schlüsselbund, die Verbindung zum Mac über iCloud bringt also
  nichts. Stattdessen den QR-Code des Macs nehmen (er geht ohne iCloud) oder einen eigenen Schlüssel für das iPhone, was
  ohnehin besser ist: ein Schlüssel je Gerät.
- **Benutzerregistrierung (BYOD)**: ein privates iPhone hält Firmen-Apps und ihre Daten in einem eigenen Volume, das die
  Firma löschen kann, ohne die Daten der Person anzufassen. Die Schlüssel der App liegen in ihrem Schlüsselbund, „nur
  dieses Gerät“, bleiben also bei der verwalteten App und gehen mit ihr, wenn die Firma sie entfernt. Sie sind nie in
  einem Backup.
- Auf einem privaten iPhone mischt eine Verbindung zu einem privaten Mac private und Firmen-Schlüssel. Für verwaltete
  Geräte ausschalten: `allowMacLink = false` (und `allowLinkedKeys = false`, damit ein Schlüssel aus einer früheren
  Verbindung nicht benutzt wird).
- `showCosts = false` blendet Build-Kosten, Budgets und Ersparnis am Gerät aus, für Personen, die nicht sehen sollen, was
  die Hosts berechnen.
- `reportRecipients` (bis zu 20 E-Mail-Adressen) trägt ein, an wen ein geteilter Deploy-Bericht geht.

## Konten und Teams

Die App liest einen Schlüssel je Anbieter. Ein Vercel-Schlüssel liest das daneben eingetragene Team (oder das einzige
Team des Schlüssels); der Mac gibt sein Team mit, und ein Mac, der mehrere Teams liest, kann die Liste mitgeben. Ein
Projekt wird an der ID des Anbieters erkannt (`Vercel/prj_…`), darum teilen sich zwei Projekte namens `shop` in zwei
Teams nie eine Anheftung, eine Stummschaltung oder eine Notiz.

**Einstellungen › Wer bin ich wo** zeigt je Anbieter, wem der Schlüssel gehört, Team oder Workspaces und bei Vercel die
Rolle im Team, dazu die Rolle dieses iPhones, zum Teilen mit einem Admin. Die Seite liest nur und zeigt nie einen
Schlüssel.

Mehrere Konten je Anbieter (ein Etikett wie „Kunde Nord“, eine Farbe, pausieren, entfernen) sind in der Logik der App
vorbereitet und kommen in einer späteren Version in die Einstellungen. Was dafür schon feststeht:

- höchstens 20 Konten, jedes mit eigenem Etikett; zwei Konten mit gleichem Etikett werden genannt;
- jeder Kontoschlüssel hat einen eigenen Schlüsselbund-Eintrag, und der Schlüssel einer älteren Version zieht ohne
  Verlust dorthin um;
- ein Konto entfernen löscht nur dessen Schlüssel und Cache; „Gerät abgeben“ löscht alle Schlüssel, Einstellungen und Dateien;
- eine exportierte Einstellungsdatei trägt Etiketten, nie Schlüssel, und kein Etikett eines als Firmenkonto markierten
  Kontos; ein Import legt Konten pausiert an, damit nichts gelesen wird, bevor du einen Schlüssel eintippst;
- ein Konto, das 60 Tage nicht benutzt wurde, wird zum Entfernen angeboten, und die Diagnose zählt Konten je Anbieter,
  ohne Namen.

Anheftungen, Stummschaltungen und Notizen bleiben auf dem Gerät: ein zweites iPhone mit denselben Schlüsseln hat eigene.

### Welche Rolle jeder Anbieter braucht

| Anbieter | Zum Ansehen | Zum Deployen und Zurückrollen |
|---|---|---|
| Vercel | jede Team-Rolle, auch Viewer | Member, Developer (nur Previews) oder Owner; Viewer und Billing nicht |
| Render | Viewer | Developer oder Admin |
| GitHub | Lesezugriff auf Contents, Pull requests, Commit statuses und Checks | dasselbe (das iPhone pusht nie) |

### Rollen auf dem iPhone

Das iPhone kennt sechs Rollen: Beobachter (schaut nur), Notfall (rollt zurück und bricht ab), Entwickler (Previews),
Release-Manager (Produktion, ein Projekt nach dem anderen), Deployer (alles außer den Regeln) und Admin. Heute kommt die
Rolle vom MDM deiner Organisation (`role`: `viewer`, `deployer` oder `admin`); ohne MDM deployt das iPhone wie bisher.
Jeder Deploy, Rollback, Abbruch und jede Render-Dienstaktion fragt sie vor Face ID, und eine Ablehnung nennt Rolle und
Herkunft. In den Einstellungen kann dieses iPhone außerdem auf „Nur ansehen (Beobachter)“ gestellt werden: sofort an,
wieder aus nur nach Face ID. Die Knöpfe verschwinden, und eine Zeile über der Liste sagt es. Ist dein Mac im Beobachter-Modus (`deploys readonly on`,
`DEPLOYS_READONLY`, `deploys vacation` oder die Beobachter-Liste des Teams) und das iPhone mit ihm gekoppelt, lehnt auch
das iPhone Deploys, Rollbacks und Abbrüche ab. Das Wort des Macs gilt einen Tag; Modus am Mac abschalten und zum
Aktualisieren ziehen. Sobald das iPhone `deploy-center.json` liest und in den Einstellungen eine Rolle anbietet, gewinnt die strengste
davon: jede kann nur Rechte wegnehmen.

Die Rolle ist keine Zugriffskontrolle: der Schlüssel kann, was seine Rolle beim Anbieter erlaubt. Ein iPhone, das nur
schauen soll, bekommt dort einen Schlüssel mit Viewer-Rolle. Vercel hat kein Lese-Token, darum den Schlüssel mit einem
Team-Mitglied in der Viewer-Rolle erstellen; bei Render reicht Viewer, bei GitHub ein Token mit Lesezugriff.

Die Rolle beim Anbieter ist die echte Grenze: das iPhone blendet einen Deploy-Knopf aus, der nur ein 403 bekäme. Ein
GitHub-Token, das eine Organisation nicht sieht, lässt deren Pull Requests leer; die App nennt die Organisation.

## Richtlinien und Sicherheit

Die Regeln, die ein Deploy durchläuft, an einer Stelle: das Gerät (Code), die Geräteverwaltung deiner Organisation,
deine Rolle, der am Mac gesetzte Freeze (`deploys freeze`, Stand des letzten Feeds vom Mac; Rollbacks bleiben
frei), die Teamdatei (`deploy-center.json`: Freeze, Fenster, Freigaben und die weiteren Regeln
[der Team-Seite](TEAM.de.md#weitere-regeln)), dann das Ticket. Ein Projekt aus einem privaten Repo braucht ein GitHub-Token, das es lesen darf: ohne kann das
iPhone nicht erkennen, ob es eine Teamdatei gibt, und ein Deploy ist gesperrt. Ein gesperrter Knopf bleibt sichtbar, mit Schloss und
Grund in Worten statt Codes; Codes stehen in der Diagnose und im Audit-Log. Für Firmen:
[ENTERPRISE.de.md](ENTERPRISE.de.md) und [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md).

- Eine Mitteilungsaktion, ein Link oder ein Handoff für einen Commit öffnet nur das Projekt, wenn jetzt ein anderer wartet.
- Bricht die Verbindung ab, während ein Deploy angefragt wird, schreibt das Audit-Log „unklar“ und ergänzt das Ergebnis später.
- **Einstellungen → Audit-Log** listet, was auf diesem iPhone getan wurde, ein Abschnitt je Tag. Es öffnet mit heute;
  „Alle“ zeigt die älteren Tage. Ein Tipp öffnet einen Eintrag mit allen Angaben; ein abgelehnter klappt die Gründe auf.
  Es liest nur. Mit verborgenen Namen fehlen Projekt, Login und Einzelheiten.
- Ein schwacher Akku ist kein Grund zum Abbrechen: Hat der Host die Anfrage, läuft der Deploy dort, nicht auf dem iPhone.

## Was die iPhone-App nicht kann

| Fehlt | Warum |
|---|---|
| Andere Hosts als Vercel und Render | die Mac-App und die CLI decken mehr Hosts ab; die iPhone-App und ihre Widgets lesen nur diese beiden (und GitHub) |
| Push-Mitteilungen | es gibt keinen Server von uns, der sie schickt: die App prüft im Hintergrund, wenn iOS es erlaubt, ein Hinweis kann also spät kommen |
| Ein Deploy per Sprache | Siri antwortet aus dem zuletzt gespeicherten Stand; ein Deploy braucht immer einen Tipp und Face ID |
| Eine Apple-Watch-App | gibt es nicht |
| CarPlay | bewusst: hier gibt es nichts für unterwegs am Steuer |
| Funktionen für den Apple Pencil | bewusst: es gibt nichts zu zeichnen oder von Hand zu schreiben |
| Betrieb auf einem Mac mit Apple-Chip oder auf Apple Vision Pro | in der App abgeschaltet: der Mac hat eine eigene App, und die Vision Pro ist nicht getestet |
| Schlüssel in Widgets | Widgets halten keine Schlüssel; ein Deploy-Knopf im Widget öffnet nur die Frage der App |

## Wenn etwas nicht geht

| Was du siehst | Übliche Ursache | Lösung |
|---|---|---|
| Vom Mac kommt nichts an | iCloud-Schlüsselbund (Passwörter) ist aus, oder Mac und iPhone nutzen verschiedene Apple Accounts | Passwörter in iCloud auf beiden einschalten, oder den QR-Code nehmen |
| „Der Schlüssel vom Mac wurde abgelehnt“ | das Vercel-Token des Macs fürs Telefon wurde gelöscht oder ist abgelaufen | in der Mac-App ein neues machen (Einstellungen → iPhone) |
| Der QR-Code wird abgelehnt | er ist älter als 90 Sekunden | am Mac einen neuen zeigen |
| Keine Mitteilungen | sie sind für Deploy Center aus | die App sagt „Mitteilungen sind für Deploy Center aus.“, darunter „iOS-Einstellungen öffnen …“ |
| Hinweise kommen spät oder gar nicht | Hintergrundaktualisierung ist für Deploy Center aus, oder der Stromsparmodus ist an; es gibt keinen Server, nur iOS entscheidet, wann die App prüfen darf | Hintergrundaktualisierung ein- und Stromsparmodus ausschalten; die Einstellungen der App sagen, was es ist |
| Keine Live-Aktivität für einen Deploy | „Live-Aktivitäten sind in iOS für Deploy Center ausgeschaltet“ (die Einstellungen der App zeigen das) | in den iOS-Einstellungen für Deploy Center einschalten; das Ende des Deploys kommt trotzdem als Mitteilung |
| Ein Widget zeigt nichts oder alte Zahlen | Widgets zeigen den zuletzt gespeicherten Stand mit seinem Alter, und iOS entscheidet, wie oft sie neu laden | die App öffnen oder im Kontrollzentrum „Jetzt aktualisieren“ tippen |

Mehr in [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md) und den [FAQ](FAQ.de.md).
