# Den Mac vom iPhone steuern

Die iPhone-App kann diesen Mac bitten, zu tun, was `deploys` kann: Claude-Sessions ansehen und ihnen schreiben, Pull
Requests mergen und, wenn du es einschaltest, deployen und zurückrollen. Das iPhone bekommt nie eine Shell. Es signiert
einen Befehl aus einer festen Liste; der Mac prüft ihn noch einmal und führt einen festen `deploys`-Befehl aus. Diese Seite ist
die Spezifikation; `deploys remote` ist die Mac-Seite (`lib/x-remote.sh`).

## Übertragung

Der iCloud-Schlüsselbund, in Gegenrichtung zum [Phone-Feed](IPHONE.de.md): dieselbe Zugriffsgruppe wie Schlüssel und Feed,
also kein neues Entitlement und kein neuer Host. Das iPhone schreibt je Befehl ein Item `cmd.<uuid>`; die Mac-App sieht alle 5
Sekunden nach, gibt das Item an `deploys remote exec` auf stdin und schreibt die Antwort als `ack.<uuid>` (gekürzt, maskiert).
Alte `cmd`- und `ack`-Items werden nach einem Tag entfernt. Läge die mittlere Verzögerung je über 30 Sekunden, wäre CloudKit der
nächste Schritt; sonst ändert sich nichts.

## Kopplung

1. Das iPhone erzeugt einen P-256-Schlüssel in der Secure Enclave (er verlässt sie nie) und zeigt den öffentlichen Schlüssel.
2. Die Mac-App zeigt den Fingerabdruck dieses Schlüssels (`deploys remote fingerprint`): SHA-256 der DER-Form, in Vierergruppen
   Hex. Du vergleichst mit dem iPhone und bestätigst am Mac.
3. `deploys remote pair <gerät> --name <name> --fingerprint <fp>` legt den öffentlichen Schlüssel nur auf diesem Mac unter
   `<config>/remote/devices/` ab, nicht synchronisiert. Ohne den bestätigten Fingerabdruck wird nichts gekoppelt.
4. `deploys remote unpair <gerät>` entfernt ihn. Das iPhone ist danach unbekannt.

Bei mehreren Macs in einem iCloud-Konto lässt die App eines Macs, der das iPhone nie gekoppelt hat, dessen Befehle liegen:
keine Antwort, damit sie dem gekoppelten Mac nicht im Weg steht. Ein Befehl nennt keinen Mac, also kopple ein iPhone nur
mit einem Mac: zwei gekoppelte Macs würden ihn beide ausführen.

## Ein Befehl

Ein JSON-Objekt, nie ein Geheimnis darin:

```
{"args":{},"dev":"phone-a","exp":1797606240,"iat":1797606000,"id":"7b2f...","pin":null,"seq":12,"v":1,"verb":"status"}
```

Kanonische Form: Schlüssel sortiert, keine Leerzeichen, UTF-8, `/` nicht maskiert. Das iPhone signiert den SHA-256 genau dieser
Bytes (ECDSA P-256, DER). Zum Mac geht der Umschlag `{"c":"<der kanonische Text>","s":"<Base64-Signatur>"}`; der Mac prüft die
Bytes von `c` unverändert, es gibt also nichts zu normalisieren.

Der Mac prüft in dieser Reihenfolge: Signatur, Gerät, `v` ist 1, `exp` in der Zukunft und höchstens 5 Minuten nach `iat`, `iat`
höchstens eine Minute voraus, `seq` über dem letzten dieses Geräts, eine `id`, die er nicht im Journal hat, die Klasse an, das
Verb, seine Argumente (feste Form: kein freies Argument, keins beginnt mit `-`) und bei `live` die Pin. Ein Befehl, der Signatur
und Zeit besteht, verbraucht sein `seq`, was danach auch geschieht.

### Schlüsselbund-Items (je eines, gleicher Dienst und gleiche Gruppe wie die Schlüssel)

| Account | Geschrieben von | Inhalt |
| --- | --- | --- |
| `pair.<device>` | iPhone | `{"dev","name","pem"}`: der zu koppelnde öffentliche Schlüssel; den Fingerabdruck berechnet der Mac selbst |
| `cmd.<uuid>` | iPhone | der Umschlag `{c, s}` |
| `ack.<uuid>` | Mac | das Ergebnis von `deploys remote exec --json` (zuerst `{"state":"accepted"}`) |
| `remote.state` | Mac | `{v, at, classes}` alle zwei Minuten: „Mac zuletzt gesehen“ |

`deploys remote exec` endet mit 0, sobald es ein Ergebnis ausgegeben hat; alles Weitere sagt der Zustand im JSON. Items, die älter als ein Tag sind, werden entfernt.

### Auf dem iPhone

Einstellungen → Mac-Fernsteuerung: „Mit dem Mac koppeln“ schreibt `pair.<device>` und zeigt den Fingerabdruck; der Mac zeigt denselben. „Verbindung testen“ sendet `status`. Der Signaturschlüssel entsteht in der Secure Enclave (im Simulator, der keine hat, ein Software-Schlüssel) und verlässt das Gerät nie; Face ID wird in der App verlangt, bevor ein Befehl der Klasse session, ops oder live signiert wird. Jeder Befehl wird als gesendet, angenommen, erledigt, fehlgeschlagen oder abgelehnt (mit Grund) angezeigt; eine Antwort wird auf dem iPhone noch einmal maskiert und lässt sich durchsuchen, kopieren und teilen. „Mac zuletzt gesehen“ kommt aus `remote.state`. Sessions: Liste laden, eine Zeile wischen, um ihr zu schreiben oder sie zu stoppen.

## Klassen

Jede ist am Mac ein- oder ausschaltbar (`deploys remote classes set <klasse> on|off`, und in den Einstellungen der Mac-App).

| Klasse | Standard | Was |
| --- | --- | --- |
| `read` | an | `status`, `list`, `changed`, `prs`, `speed.status`, `freeze.status`, `phone-feed`, `jobs`, `deploy-at.list` (geplante Deploys); Fehlersuche: `doctor`, `perf.status`, `failing`, `sim.status`, `local-sessions`, `remote.journal`, `why`, `explain`, `error-kind`, `logs` (50, 100 oder 200 Zeilen) und `diagnose`, das Paket der harmlosen Abfragen in einer maskierten Antwort (24000 Zeichen) |
| `session` | an | `session.list`, `session.show`, `session.send` (Text über stdin), `session.stop`, `talk.open <Schlüssel>`, `talk.close` (siehe Sprechen). Ab hier verlangt das iPhone Face ID. |
| `ops` | an | `prs.run`, `speed.on`, `speed.off`, `sim.test`, `feed.refresh` (Phone-Feed jetzt schreiben), `control.abort` (hängenden Test einer Session beenden), `autofix.dismiss`, `deploy-at.cancel` (einen geplanten Deploy zurücknehmen; nichts startet), `todo.tick` (einen Punkt deiner Liste abhaken), `jobs.set` (nur prs, prs-cloud, autofix, autofix-persist, guard, loadguard, tasks, nightly, morning, evening) |
| `live` | **aus** | `deploy <projekt> <sha>`, `rollback <projekt> <id>` |
| `shell` | **aus** | `shell.run <Befehl>`: ein beliebiger Befehl, als du, im Home-Ordner, höchstens 60 Sekunden, ohne Eingabe, Ausgabe schon beim Lesen bei 8000 Zeichen gekürzt (so füllt `yes` nichts) und maskiert; beim Zeitlimit endet die ganze Prozessgruppe, Kindprozesse eingeschlossen; jeder Befehl steht mit Text im Journal. Nur bewusst am Mac einzuschalten (`deploys remote classes set shell on --yes`, Warnung in der App). Das iPhone verlangt für jeden Face ID. Ein Befehl, der autoship oder `speed set deploy` nennt, wird abgelehnt, nachdem die Zeile so aufgelöst ist, wie die Shell sie liest (`auto''ship`, `"auto"ship`, `auto\ship` und `AUTOSHIP` sind alle autoship). Ebenso eine Zeile, die Wörter erst beim Laufen baut (`eval`, `source`, `xargs`, ein Decoder wie `base64 -d`, eine Shell, die aus einer Pipe oder mit `-c` liest, Escapes wie `$'\x61'`, Klammerlisten, `${…}`-Operationen, eine an Buchstaben geklebte Ersetzung), und ein `deploys`-Befehl mit `$`, Backtick oder Platzhalter. Weiter eine Best-Effort-Regel, keine Mauer: ein freier Befehl hat deine Rechte, und zwei Befehle nacheinander (erst ein Skript schreiben, dann ausführen) kommen an jeder Prüfung einer einzelnen Zeile vorbei. |
| `mac` | **aus** | `app.list`, `app.open|front|quit <App>`, `volume.set <0-100>`, `brightness.set <0-100>` (braucht `brew install brightness`), `dnd.set on|off` (startet die Kurzbefehle „Deploy Center DND on“ / „Deploy Center DND off“, die du anlegst), `awake.set on|off` (caffeinate, höchstens 8 Stunden), `awake.status`. Jedes wird zu `deploys mac …`, ein fester Befehl; der App-Name ist ein Argument (Buchstaben, Ziffern, Leerzeichen, `. _ + & -`). |
| `power` | **aus** | `mac.lock` (Display aus; sperrt sofort, wenn macOS das Passwort sofort verlangt), `mac.sleep`, `mac.restart`, `mac.shutdown`. Das iPhone fragt „Das jetzt am Mac tun?“ und dann Face ID. Neustart und Ausschalten kann eine App aufhalten, die zum Sichern fragt. |
| `mac` (mehr) | **aus** | `clip.get`, `clip.set <Text>` (2000 Zeichen), `sys.stats` (CPU, RAM, Swap, Platte, Akku, Top-Prozesse), `proc.kill <pid>` (nur eigene Prozesse, ab Id 100), `shortcut.list`, `shortcut.run <Kurzbefehl>` (nur Kurzbefehle auf deiner Liste: `deploys mac shortcuts add <Name>`). |
| `files` | **aus** | `file.find <Name>`, `file.get <Ordner/Pfad>`, `file.put <Ordner/Pfad> <base64>` in den Ordnern, die du freigibst (`deploys mac folders add <Name> <Ordner>`; zuerst keiner). Kein `..`, kein Link aus dem Ordner, nie überschreiben. Der Kanal trägt Text: eine Datei bis 12 KB kommt aufs iPhone, bis 6 KB auf den Mac. Größere Dateien: ⏭, sie brauchen einen zweiten Transport. `video.export <Schnitt>`: exportiert einen der letzten Videoschnitte des Mac; siehe unten. |
| `screen` (mehr) | **aus** | `screenshot`: ein kleines JPEG (bis 16 KB) vom Bildschirm; braucht Bildschirmaufnahme für Deploy Center. |
| `panic` | **an** | `panic`: Display sperren, alle Claude-Sessions bitten zu stoppen, alle Klassen aus außer `read` und `panic`. Das iPhone fragt vorher, dann Face ID. Die Klassen schaltest du am Mac wieder ein. |

Ein `live`-Befehl trägt `pin: {project, sha}` (beim Rollback ist die sha die Deploy-ID), das seinen Argumenten entsprechen muss.
Der Mac fragt noch einmal selbst, ohne dem iPhone zu trauen: ist das Deploy-Fenster offen (`deploys freeze status`), und sehen die
wartenden Zeilen nach einem Geheimnis aus (`deploys secrets`). Eine Abweichung lehnt den Befehl ab.

Nie über den Kanal, was auch gesendet wird: `speed set deploy on`, `autoship on`, `readonly off`, ein freier `deploys`-Befehl.
Es sind keine Verben. `deploys remote verbs` listet jedes Verb mit Klasse und Argumenten.

## Was läuft

Ein fester argv für `deploys`, keine Shell (`status` ist `deploys status --json --no-github`). Der Text einer Nachricht geht über
stdin. Jeder Befehl hinterlässt eine Zeile in `<config>/remote/journal.jsonl` (Zeit, ID, Gerät, Verb, Stand, Grund; kein Text).
Der Beobachtermodus (`deploys readonly on`) gilt weiter: der Kindbefehl lehnt ab.

`deploys remote exec --json` antwortet `{id, state, reason, exit, argv, output}`, `state` ist `done`, `failed`, `rejected` oder
`dry-run` (`--dry-run` prüft und führt nichts aus und verbraucht kein `seq`). Die Ausgabe ist maskiert und bei 4000 Zeichen gekürzt.

Das iPhone zeigt jeden Befehl als gesendet, angenommen, erledigt oder abgelehnt (mit Grund) und wann der Mac zuletzt gesehen wurde.

## Sprechen

Einstellungen → Mac fernsteuern → **Sprechen** am iPhone: einstecken, Kopfhörer auf. Die Play-Taste nimmt auf, der Chat von Deploy
Center am Mac antwortet, und das iPhone liest die Antwort und jede Mitteilung des Macs vor. Der Mac muss wach sein, mit
offenem Deploy Center.

Der gekoppelte Schlüssel kann bei gesperrtem iPhone nicht signieren. Deshalb nennt `talk.open` (damit signiert, nach Face ID,
Klasse `session`) dem Mac die öffentliche Hälfte eines zweiten Schlüssels, der nur für diese Sitzung entsteht und im Speicher des iPhones bleibt.
Gesagtes reist als `say.<uuid>`: `{"c","s"}` wie ein Befehl, mit `c` = `{"at","lang","n","session","text"}`, signiert mit diesem Schlüssel. Der
Mac nimmt es nur für die offene Sitzung an, mit `n` über dem letzten und höchstens 5 Minuten alt, und löscht es. Antworten und Neues
sind die letzten 20 Zeilen eines Eintrags, `talk.feed`. Eine Sitzung endet nach 6 Stunden, wenn die Mac-App endet, wenn das iPhone entkoppelt
wird und wenn die Klasse `session` ausgeschaltet wird. Per Stimme vom iPhone geht nichts live: Das braucht den signierten Befehl `deploy` mit seinem Pin.

Das Mikrofon bleibt während der Sitzung offen, weil iOS keiner App erlaubt, im Hintergrund eine Aufnahme zu beginnen; verwendet wird nur, was
nach einem Druck gesagt wird. iOS macht daraus auf dem Gerät Text, wo es die Sprache dort kann, sonst macht es Apple; keine Aufnahme wird aufgehoben. Mit „Meine Musik weiterspielen“ gehört die Play-Taste der Musik: Sprich dann über den Kurzbefehl „Mit Claude sprechen“.

## Videos vom Mac

Einstellungen → Mac fernsteuern → **Videos** am iPhone zeigt die letzten Videoschnitte des Mac (bis zu zwölf, mit Ordnernamen)
mit einem Knopf **Exportieren**. Das braucht die Klasse `files`; ist sie aus, nennt der Mac dem iPhone keine Namen. Der Befehl
trägt eine Kennung, nie einen Pfad, und nur ein zuletzt geöffneter Schnitt lässt sich exportieren. Der Mac schreibt den zuletzt
gesicherten Stand in der dort gewählten Qualität und legt das fertige Video in iCloud Drive in den Ordner `Deploy Center`, mit
Datum im Namen; überschrieben wird nichts. **Dateien öffnen** am iPhone führt dorthin. Das Video geht in deine eigene iCloud und
zählt zu deren Speicher; lösche es dort, wenn du fertig bist. Deploy Center muss am Mac offen und iCloud Drive eingeschaltet
sein. macOS fragt am Mac eventuell einmal, ob Deploy Center iCloud Drive nutzen darf; bis du es erlaubst, schlägt der Export fehl.

## Siri, Mac aufwecken, Widgets, Watch

- **Siri und Kurzbefehle** (`ios/App/RemoteIntents.swift`): „Wie geht's dem Mac in Deploy Center“ (`perf.status`, ein Lesen), „Alle Sessions stoppen in Deploy Center“ (`session.stopall`, Klasse session, Face ID) und „Mac sperren mit Deploy Center“ (`mac.lock`, Klasse power, Face ID). Jeder wartet bis zu 24 Sekunden auf den Mac und sagt die Antwort; ist die Klasse am Mac aus, sagt er das. Nichts deployt.
- **Wake-on-LAN**: Die Mac-App legt die Adresse der Netzwerkkarte und die Broadcast-Adresse des Netzes (`deploys mac wolinfo`) in `remote.state`; der Knopf „Mac aufwecken“ am iPhone schickt das Magic Packet (UDP, Port 9 und 7) an diese Broadcast-Adresse. Es klappt im selben Netz, wenn am Mac „Bei Netzwerkzugriff aufwecken“ an ist. Allein über Tailscale lässt sich ein schlafender Mac nicht wecken: ein schlafender Mac hat kein Tailscale. Das iPhone meldet „Gesendet“ oder zeigt den Fehler des Systems. iOS erlaubt einen Broadcast nur Apps mit Apples Multicast-Recht (`com.apple.developer.networking.multicast`, bei Apple zu beantragen); das Projekt hat es nicht, auf einem echten iPhone ist also bis dahin eine Fehlermeldung zu erwarten. Nicht echt gelaufen (es braucht einen schlafenden Mac).
- **Widgets und Live-Aktivität**: Die Build-Widgets und die Live-Aktivität eines laufenden Builds gibt es schon (`DeployCenterWidgets`, `Common/DeployActivity.swift`). ⏭ Eine Live-Aktivität für eine laufende Claude-*Session*: Eine Live-Aktivität wird nur von der App im Vordergrund oder per Push aktualisiert, und dieser Kanal hat bewusst keinen Push-Server (nichts außerhalb von iCloud). Die Session-Liste und die Antworten bleiben im Remote-Bildschirm.
- **Apple Watch**: ⏭ Eine Watch-App ist ein zweites App-Target mit eigener Signierung und Provisionierung; ohne Watch lässt sie sich hier weder bauen noch prüfen. Der Notstopp geht vom iPhone (Befehl `panic` und der Siri-Satz, den auch Siri auf der Watch an die Kurzbefehle des iPhones weitergibt).

## Was hier nicht getestet ist

Die Übergabe über iCloud zwischen echtem Mac und echtem iPhone lässt sich ohne beide nicht testen. Die Tests decken die Mac-Seite
mit Fake-Schlüsseln und einem Ersatz für `deploys` ab.

## Stand und Übergabe (für die nächste Session)

Fertig: Pakete 1 bis 6 und 8 (CLI, Swift-Format mit Testvektoren, Mac-App-Postfach mit Kopplung und Schaltern, iPhone-Schlüssel, Kopplung,
Ausgang, Fehlersuche, `ops`, `live` mit Pin, Befehlsliste, Klasse `shell` mit Terminal) und Paket 7 (Mac-Bildschirm am iPhone).

Offen:

- **Paket 7, der Mac-Bildschirm am iPhone**: gebaut (`shared/ScreenLink.swift`, `app/RemoteScreen.swift`, `ios/App/RemoteScreenView.swift`, die Klassen `screen` und `control`), siehe „So funktioniert der Bildschirm“ unten. Nie echt gelaufen: braucht Bildschirmaufnahme (und zum Steuern Bedienungshilfen) für Deploy Center, ein echtes iPhone im gleichen Netz oder Tailscale und die installierte Mac-App. Bilder sind JPEG mit 5 pro Sekunde, höchstens 1280 breit; H.264 ist ein möglicher späterer Schritt.
- Nie im Simulator oder auf einem Gerät angesehen: die iPhone-Bildschirme (Einstellungen → Mac-Fernsteuerung). `deploys sim ensure` ausführen, den Klon `xcrun simctl clone "Deploy Center iPhone" "Deploy Center iPhone R"` und `ios/build.sh --run`.
- Nie über einen echten iCloud-Schlüsselbund zwischen Mac und iPhone probiert: Die erste echte Kopplung zeigt vielleicht Probleme bei Item-Größen, Verzögerung oder Zugriffsgruppe; Journal (`deploys remote journal`) und Ausgang des iPhones zeigen, was ankam.
- Die Deploy-Center-App vom iPhone aus neu zu starten hat noch kein CLI-Verb (die Mac-App müsste es selbst tun).
- Face ID ist eine Regel des iPhones: Der Mac kann sie nicht prüfen. Der Signaturschlüssel ist nicht an Biometrie gebunden.

Bleibt: kein Verb für `speed set deploy on` oder `autoship on`; `live` und `shell` standardmäßig aus; der öffentliche Schlüssel verlässt den Mac nie; kein Geheimnis in Befehl oder Antwort. Jedes neue Verb gehört zusammen in `rm_verb_info`, `rm_argv`, `RemoteVerb.all`, die Wörter in `ios/App/RemoteCommandsView.swift` und die Verben-Fixture, mit einem Test.

### Vom Nutzer gewünscht: ein Bereich „Fehlersuche“ auf dem iPhone (Pakete 4–6)

Feste, harmlose Verben, kein freier Shell-Befehl. Ausgabe gekürzt und maskiert (`err_mask`), auf dem iPhone durchsuchbar, kopierbar und teilbar (maskiert).

- Klasse `read`: `deploys doctor`, `perf status`, `failing`, `why <project>`, `why-not-live <project>`, `explain` / `error-kind`, `logs <project>` (letzte N Zeilen, N auf wenige Größen festgelegt), `status`, `sim status`, `local-sessions`, `control list`, die letzten Zeilen eines Session-Logs und der Zustand der Mac-App und dieses Kanals (letzte Abfrage, letzter Fehler, das Journal der letzten Befehle).
- Klasse `ops`: die Deploy-Center-App neu starten, einen hängenden Test beenden (`control abort`), `sim test`, den Phone-Feed jetzt schreiben.
- Ein Notfallknopf, „Diagnosepaket“: ein Verb, das die Lese-Punkte oben in eine maskierte Antwort sammelt.

Jedes neue Verb gehört zusammen in `rm_verb_info`, `rm_argv`, `RemoteVerb.all` und die Verben-Fixture, mit einem Test.

### So funktioniert der Bildschirm (Paket 7)

1. Die Klassen `screen` (und `control`) sind am Mac standardmäßig aus. `screen.open` (signiert, Face ID am iPhone) führt `deploys remote screen grant` aus, das nur eine Anfrage schreibt, die 60 Sekunden gilt (`remote/screen.json`: Gerät, Steuerung ja oder nein). Die CLI lauscht auf nichts.
2. Die Mac-App sieht den angenommenen Befehl, prüft die Anfrage und öffnet einen `NWListener` nur mit TLS 1.3 und einem Zertifikat für diese Sitzung (ein Tag, Schlüssel nie aufbewahrt). Sie schreibt `screen.info` in den Kanal: Adressen des eigenen Netzes, Port, Fingerabdruck des Zertifikats, ein Einmal-Token, 60 Sekunden. Adressen außerhalb des eigenen Netzes oder von Tailscale (100.64.0.0/10) werden nie angeboten; eine Gegenstelle von außen wird beim Verbinden abgewiesen.
3. Das iPhone verbindet sich und vertraut genau diesem Fingerabdruck (keine CA). Der Mac sendet 16 Zufallsbytes; das iPhone signiert `token + challenge + fingerprint` mit seinem Secure-Enclave-Schlüssel; der Mac prüft das gegen den gespeicherten öffentlichen Schlüssel. Das Token gilt einmal. Solange sich eine Verbindung nicht angemeldet hat, belegt sie keinen Platz: Jede bekommt eine eigene Challenge und 15 Sekunden (höchstens 4 warten gleichzeitig), darf eine Anmeldenachricht und sonst nichts senden, und eine falsche Nachricht, eine schlechte Antwort oder Schweigen schließt nur diese Verbindung, nie die Sitzung. Jemand anderes im selben Netz kann weder die Sitzung beenden noch den Platz des iPhones einnehmen. Meldet sich in 75 Sekunden kein iPhone an, endet die Sitzung.
4. Danach JPEG-Bilder. Am iPhone zoomen und verschieben zwei Finger das Bild, ein Finger tippt und zieht. Tippen, Ziehen, Scrollen, eingegebener Text oder eine der Tasten Eingabe, Löschen, Esc und Tab kommt nur zurück, wenn `control` an ist und die Bedienungshilfen erlaubt sind; Positionen sind Bruchteile des Bildschirms, Text wird bei 200 Zeichen gekürzt.
5. Die Menüleiste zeigt „iPhone sieht zu“ mit „Jetzt trennen“. Eine Sitzung endet nach 30 Minuten, wenn das iPhone weg ist oder entfernt wird, oder mit `deploys remote screen revoke`. Jeder Start und jedes Ende ist eine Journalzeile (`screen: ...`).

### Spätere Pakete, vom Nutzer gewünscht (nach 6, je ein Pull Request)

7. **Mac-Bildschirm am iPhone.** Die Mac-App überträgt den Bildschirm (ScreenCaptureKit, H.264 oder MJPEG, adaptiv) über einen kleinen Listener (Network.framework). Sicherheitsmodell: nur TLS 1.3, mit einem Zertifikat, das der Mac selbst erzeugt; sein Fingerabdruck erreicht das gekoppelte iPhone über diesen Kanal (gepinnt, keine CA, kein Klartext). Zugriff nur für das gekoppelte Gerät: ein Einmal-Token je Sitzung, 60 s gültig, an den Secure-Enclave-Schlüssel des iPhones gebunden (Challenge und Response), dazu Face ID vor jedem Öffnen. Der Listener bindet nur an LAN- oder Tailscale-Schnittstellen (100.64.0.0/10), nie an eine öffentliche Adresse, und nur solange eine Sitzung angefordert ist. Unterwegs: Tailscale (WireGuard), in der App erklärt; keine Portweiterleitung, kein eigenes Relay. Adresse, Port und Token kommen über den Kanal, nicht über das Netz. Am Mac: der Schalter „Bildschirm teilen“ ist standardmäßig aus, ein Hinweis „iPhone sieht zu“ in der Menüleiste mit „Jetzt trennen“, ein Zeitlimit (zum Beispiel 30 Minuten), eine Journalzeile je Sitzung. Steuerung (Tippen = Klick, Ziehen, Tastatur, Scrollen über CGEvent) hat einen eigenen Schalter. Die Person erlaubt Bildschirmaufnahme und Bedienungshilfen am Mac. iOS braucht vielleicht `NSLocalNetworkUsageDescription` und eine Ausnahme für private Adressen in `ios/Tests/check-hosts.py`, mit Begründung.
8. **Klasse `shell`** (freie Befehle): standardmäßig aus, bewusst am Mac eingeschaltet, Face ID für jeden Befehl, als der Benutzer mit Zeitlimit ausgeführt, Ausgabe durch LogMask, jeder Befehl im Journal; ein einfaches Terminal mit Verlauf auf dem iPhone. Das ist die einzige Klasse ohne festen argv: Sie braucht eine eigene Prüfung, bevor sie gebaut wird.

Was auch hinzukommt: `speed set deploy on` und `autoship on` sind nie fernsteuerbar (eine feste Regel des Nutzers).
