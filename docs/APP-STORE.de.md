[English](APP-STORE.md) · **Deutsch**

# Die iOS-App im App Store: Checkliste

Deploy Center für iPhone und iPad ist kostenlos, ohne In-App-Käufe. Die Liste hat zwei Teile: was im Repo fertig ist und was nur der Inhaber im Apple-Developer-Konto tun kann. Die Entscheidungen hinter der App stehen in [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md).

## Im Repo fertig

| Punkt | Wo |
|---|---|
| Xcode-Projekt (App + Widget-Erweiterung) | `ios/DeployCenter.xcodeproj` (Ordner `ios/App`, `ios/Common`, `widgets`, `shared`) |
| Simulator-Build, Archiv und Export | `ios/build.sh`, `ios/build.sh --archive` (Build-Nummer aus der UTC-Zeit) |
| Logikprüfungen ohne Gerät | `ios/test.sh`: die „wartet“-Regel, Rollback-Ziele, GitHub-Abfragen, gegen erfundene Antworten |
| Nicht auf Mac oder Apple Vision Pro angeboten | `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = NO`, `SUPPORTS_XR_DESIGNED_FOR_IPHONE_IPAD = NO`; der Schalter im Store ist getrennt, siehe unten |
| Privacy-Manifest | `ios/App/PrivacyInfo.xcprivacy`: kein Tracking, keine erhobenen Daten, UserDefaults-Grund `CA92.1` (die eigenen Einstellungen der App) und Datei-Zeitstempel-Grund `C617.1` (das Alter der gespeicherten Liste im eigenen Container der App, `Background.loadLast`). In Runde 12 gegen den Code geprüft: Beide werden benutzt, keine andere API mit Begründungspflicht. Die Widget-Erweiterung hat kein eigenes Manifest: Sie liest eine JSON-Datei aus dem App-Group-Container und nutzt keine API, die einen Grund braucht. Nutzen App oder Widgets eine weitere solche API (Datei-Zeitstempel, Boot-Zeit, freier Platz, aktive Tastaturen), ihren Grund ins Manifest dieses Targets eintragen |
| Face-ID-Nutzungstext | `NSFaceIDUsageDescription` in den Build-Einstellungen des Targets |
| Hintergrundaktualisierung | `ios/Config/Info.plist` (`BGTaskSchedulerPermittedIdentifiers`, `UIBackgroundModes: fetch`) |
| Exportkonformität | `ITSAppUsesNonExemptEncryption = NO` (nur HTTPS über das System) |
| App-Icon | `ios/App/Assets.xcassets/AppIcon.appiconset`, 1024 px, ohne Alpha, aus dem Mac-Icon |
| Launch Screen | erzeugt (`UILaunchScreen`), Systemhintergrund |
| Layout für iPhone und iPad, Dunkelmodus | `NavigationSplitView`, Systemfarben; im Simulator geprüft (`ipad-13-4-dark.png`) |
| Dynamic Type, VoiceOver | System-Textstile, skalierte Icons, die Zusammenfassung in zwei Zeilen bei Bedienungshilfen-Größen (geprüft); zusammengefasste Elemente, **VoiceOver noch nicht geprüft** |
| Demo-Modus für die Prüfung (Richtlinie 2.1) | „Try the demo“ auf dem ersten Bildschirm, oder Einstellungen → Demo-Modus |
| Store-Texte, Englisch und Deutsch | `ios/AppStore/en.md`, `ios/AppStore/de.md` |
| Hinweise für die Prüfung | `ios/AppStore/en.md`, Abschnitt „Notes for App Review“ |
| Screenshots, iPhone 6,9" und 6,3", iPad 13" | `ios/AppStore/screenshots/` (Demo-Daten, native Größe) |
| Datenschutzerklärung mit iOS-Abschnitt | `site/datenschutz.html` (Deutsch, verbindlich), URL https://deploycenter.app/datenschutz.html; englische Übersetzung `site/privacy.html`, URL https://deploycenter.app/privacy.html |

### Prüfungsrisiken und wie damit umgegangen wird

- **2.1 Vollständigkeit der App:** Ein Prüfer hat kein Konto bei Vercel oder Render.
  - Der Demo-Modus zeigt jeden Bildschirm.
  - In der Demo wird ein Deploy oder Rollback nach Face ID simuliert.
  - Die Prüfhinweise sagen das.
- **4.2 Mindestfunktionalität:** Die App deployt, rollt zurück, verfolgt Builds, hat Widgets und verschickt Mitteilungen. Sie ist keine verpackte Website.
- **5.1.1 Datenerhebung:** Es gibt kein Konto und keinen Server, und Tokens bleiben auf dem Gerät. Die Datenschutz-Antwort ist „Data Not Collected“.
- **5.2 / 2.3.7 Geistiges Eigentum und Metadaten:**
  - In App und Screenshots gibt es keine Logos von Vercel, Render oder GitHub;
  - Name, Untertitel und Schlagwörter lassen Namen Dritter weg (`scripts/check-appstore.py` prüft das); Werbetext und Beschreibung nennen sie, da der Store diese nicht durchsucht; sie in den Namen aufzunehmen ist Sache des Inhabers;
  - die Namen werden nur benutzt, um zu sagen, womit die App arbeitet;
  - der Store-Text sagt, dass die App nicht mit ihnen verbunden ist.
- **2.5.1 Software-Anforderungen:** nur öffentliche APIs, keine privaten Frameworks, kein nachgeladener Code.

## Stand (2026-11-10)

| Punkt | Zustand |
|---|---|
| App-IDs `app.deploycenter.ios` und `app.deploycenter.ios.widgets`, App Group `group.app.deploycenter`, App-Store-Profile | erledigt |
| Eintrag in App Store Connect | erledigt: **„Deploy Center: Hand Deploys“** („Deploy Center“ ist im Store vergeben; der Name kann vor der Prüfung geändert werden, der Name unter dem Icon bleibt „Deploy Center“). SKU `deploycenter-ios`, Englisch (US) |
| Store-Seite, Englisch (US) und Deutsch | erledigt: Untertitel, Werbetext, Beschreibung, Schlagwörter, Support- und Marketing-URL, Copyright, je 3 Screenshots für das 6,3"-iPhone und das 13"-iPad (die deutsche Seite nutzt die englischen). Developer Tools, zweitrangig Productivity. Altersfreigabe 4+ (alles „None“). Kostenlos, in allen 175 Ländern. „Sign-in required“ aus |
| App-Datenschutz | Datenschutz-URL je Sprache; Antwort „Data Not Collected“ |
| Builds | 1.0 (1) hochgeladen; 1.0 (2), mit der Mac-Verbindung, hochgeladen und zur Prüfung eingereicht (siehe [Einreichungen](#einreichungen)). Das Projekt ist jetzt bei 1.1, neue Builds erreichen also wieder TestFlight; 1.1 ist noch nicht eingereicht |
| Auf einem Gerät geprüft | die QR-Verbindung, auf einem echten iPhone (TestFlight-Build 2, 2026-11-10, Verantwortlich: Maintainer). Noch nicht: die iCloud-Schlüsselbund-Verbindung, VoiceOver und alle Punkte der Testliste in [WIDGETS-IOS.de.md](WIDGETS-IOS.de.md) (offen seit 2026-11-10, Verantwortlich: Maintainer; einen Punkt mit Datum abhaken, wenn er probiert wurde) |

Diese Schritte des Inhabers waren vor der ersten Einreichung offen. In App Store Connect prüfen, ob sie gespeichert sind:

- App Privacy → **Publish** (deine Erklärung, dass die Antworten stimmen).
- App Information → **Content Rights** (eine rechtliche Erklärung zu Inhalten Dritter).
- Versionsseite → App Review: dein Kontakt (Name, Telefon, E-Mail) und die Prüfhinweise aus `ios/AppStore/en.md`. Ohne Kontakt lassen sich die Hinweise nicht speichern.

Das Team hat keine registrierten Geräte, deshalb wird das Archiv unsigniert erstellt und vor dem Export ad hoc mit den Berechtigungen signiert (siehe den Kommentar in `ios/build.sh`).

## Upload-Daten, einmal gespeichert (`deploys apple`)

Jede iPhone-App des Teams lädt mit denselben drei Werten von App Store Connect hoch. Einmal speichern; danach braucht es weder eine Apple-ID in Xcode noch eine Frage an den Inhaber, und xcodebuild erzeugt ein fehlendes Verteilungszertifikat selbst.

| Was | Woher | Speichern mit |
|---|---|---|
| Team-ID (10 Zeichen) | App Store Connect → Membership | `deploys apple set team <TEAMID>` |
| API-Schlüssel `AuthKey_<id>.p8` | App Store Connect → Users and Access → Integrations → App Store Connect API (einmal herunterladen, Rolle Admin oder App Manager) | `deploys apple import-key ~/Downloads/AuthKey_<id>.p8` |
| Issuer-ID (eine UUID) | dieselbe Seite, über der Schlüsselliste | `deploys apple set issuer <id>` |

Die Mac-App hat dasselbe unter Einstellungen → iPhone → „iPhone-Apps hochladen (Apple-Daten)“ (Schlüssel wählen, IDs eingeben, sehen, was fehlt). Ist etwas gespeichert, zeigt es auch das Menü in der Menüleiste. `deploys apple status` sagt, was noch fehlt. Die Werte liegen in `~/.config/deploys/apple.json`; der Schlüssel wird nach `~/.appstoreconnect/private_keys/` mit Modus 600 kopiert und nie ausgegeben. Nichts davon gehört in ein Repo.

Dann: `ios/build.sh --archive && ios/build.sh --upload`. Das Build-Skript einer anderen App bekommt die drei Optionen mit `xcodebuild -exportArchive … -allowProvisioningUpdates $(deploys apple flags)`.

### Eine neue iPhone-App, Checkliste

1. Bundle-ID registriert (Certificates, Identifiers & Profiles → Identifiers), App Group und Fähigkeiten gesetzt.
2. App-Eintrag in App Store Connect → Apps → „+“ mit dieser Bundle-ID.
3. `deploys apple status` meldet bereit.
4. Archivieren mit gesetztem `DEVELOPMENT_TEAM`, exportieren mit `method app-store-connect` und den drei Optionen oben.
5. Nach der Verarbeitung erscheint der Build in TestFlight; auf dem iPhone in der TestFlight-App aktualisieren.

## Schritte, die nur der Inhaber tun kann (vor jedem fragen)

Die Schritte 1 bis 3 sind für diese App erledigt (siehe Stand oben). Sie bleiben hier für ein neues Konto oder eine zweite App.

1. **App-IDs und die App Group.** `app.deploycenter.ios` und `app.deploycenter.ios.widgets` registrieren, beide mit der App Group `group.app.deploycenter`. `ios/build.sh --archive` nutzt `-allowProvisioningUpdates` und kann sie selbst anlegen, das erste Archiv ist also selbst eine Kontoaktion.
2. **Eintrag in App Store Connect.** New App → iOS, mit diesen Werten:

   | Feld | Wert |
   |---|---|
   | Name | Deploy Center: Hand Deploys („Deploy Center“ allein ist vergeben) |
   | Primärsprache | Englisch (US) |
   | Bundle-ID | `app.deploycenter.ios` |
   | SKU | nach Wahl |
   | Preis | kostenlos |
   | Kategorie | Developer Tools; zweitrangig: Productivity |
   | App-Datenschutz | „Data Not Collected“ |
   | Datenschutz-URL | Englisch: https://deploycenter.app/privacy.html, Deutsch: https://deploycenter.app/datenschutz.html |
   | Altersfreigabe-Fragebogen | alles „None“, ergibt 4+ |
   | Pricing and Availability | „iPhone and iPad Apps on Apple Silicon Macs“ und „Apple Vision Pro“ abschalten: Der Mac hat eine eigene App |

3. **Archivieren und hochladen.** Archivieren mit:

   ```bash
   ios/build.sh --archive
   ```

   Hochladen mit dem gespeicherten App-Store-Connect-Schlüssel (`deploys apple`), sonst mit der in Xcode angemeldeten Apple-ID:

   ```bash
   ios/build.sh --upload
   ```

   Oder `build/ios-export/DeployCenter.ipa` mit der Transporter-App hochladen, oder mit einem API-Schlüssel von App Store Connect:

   ```bash
   xcrun altool --upload-app -f build/ios-export/DeployCenter.ipa -t ios --apiKey <KEY_ID> --apiIssuer <ISSUER_ID>
   ```

   - Der Schlüssel gehört außerhalb des Repos nach `~/.appstoreconnect/private_keys/`.
   - Die Build-Nummer ist die UTC-Zeit (`YYYYMMDDHHMM`), sie wächst also mit jedem Archiv auf jedem Branch. `BUILD_NUMBER=… ios/build.sh --archive` setzt eine von Hand.
4. **TestFlight.** Den Build auf dem eigenen iPhone installieren und ein echtes Token eintragen. Dann prüfen:
   - ein Projekt deployen und zurückrollen;
   - ein Widget;
   - eine Hintergrund-Mitteilung. Um die Hintergrundaktualisierung sofort auszuführen, die App im Debugger von Xcode pausieren und eingeben:

     ```
     e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"app.deploycenter.ios.refresh"]
     ```

     dann fortsetzen. Das geht auf einem Gerät oder Simulator, der aus Xcode gestartet wurde, nicht in einem TestFlight-Build.
5. **Einreichen.** Texte und Prüfhinweise einfügen, Screenshots hinzufügen, dann zur Prüfung einreichen.

## Vor jedem Release

1. `MARKETING_VERSION` im Projekt erhöhen (die Build-Nummer kommt aus `ios/build.sh --archive`). Die iPhone-App zählt ihre Versionen selbst (1.0, 1.1 …): App Store Connect will für jede Prüfung eine neue Version, während Mac-App und CLI `VERSION` folgen. `scripts/bump.sh` lässt `ios/` absichtlich in Ruhe. Dann `ios/AppStore/whatsnew.en.md` und `whatsnew.de.md` für diese Version schreiben (erste Zeile `# 1.2`, dann der Text für „Neu in dieser Version“); `python3 -I scripts/check-appstore.py` schlägt fehl, bis sie passen, und prüft jedes Store-Feld gegen Apples Grenzen (Name und Untertitel 30, Werbetext 170, Schlagwörter 100, Beschreibung 4000).
2. `ios/test.sh` und `ios/build.sh` ausführen und die Demo auf einem iPhone- und einem iPad-Simulator ansehen. `ios/smoke.sh <DeployCenter.app>` macht den Startteil auf beiden bei Standard- und größter Textgröße und behält je einen Screenshot (CI führt es auch aus).
3. Hat sich ein Bildschirm geändert, neue Screenshots machen. Mit `-demo` starten; `-open <project>` und `-settings` öffnen einen Bildschirm direkt:

   ```bash
   xcrun simctl launch booted app.deploycenter.ios -demo -open Harbor-307
   ```

   Für die deutsche Store-Seite dasselbe auf Deutsch:

   ```bash
   xcrun simctl launch booted app.deploycenter.ios -demo -open Harbor-307 -AppleLanguages "(de)" -AppleLocale de_DE
   ```

   Dann aufnehmen:

   ```bash
   xcrun simctl io booted screenshot shot.png
   ```

   Screenshots 4 bis 6 (die Store-Seite hat Platz für zehn): die Live-Aktivität auf dem Sperrbildschirm (einen Demo-Deploy starten, das Gerät sperren), die Widgets auf dem Home-Bildschirm (klein, mittel, groß) und die Kurzbefehle-App mit „What waits to deploy“. Den deutschen Satz mit der deutschen Startzeile oben aufnehmen; die deutsche Store-Seite sollte deutsche Screenshots nutzen, nicht die englischen.

4. Die App-Vorschau aufnehmen (bis 30 Sekunden, eine je Gerätegröße): die Liste, ein Demo-Deploy mit Face ID, die Live-Aktivität. `xcrun simctl io booted recordVideo preview.mov` nimmt sie auf; App Store Connect will die genaue Pixelgröße der Geräteklasse. Neu aufnehmen, wenn sich die ersten Bildschirme ändern.

5. Bedienungshilfen, mit einem Menschen an einem Gerät (ein Simulator macht das nicht): VoiceOver einschalten und mit dem **Rotor** auf Überschriften und Aktionen durch die Liste gehen. Jede Projektzeile muss Deploy, Roll back und Domain öffnen als Aktionen anbieten; das Log muss vor seiner ersten Fehlerzeile „Error:“ lesen; „Copied“ muss einmal angesagt werden. Dann Schaltersteuerung oder Sprachsteuerung: Die Einblendung bleibt lange genug, um geschlossen zu werden.

6. Prüfen, dass die pbxproj keine Team-ID enthält:

   ```bash
   grep -nE "DEVELOPMENT_TEAM = [A-Z0-9]{10}" ios/DeployCenter.xcodeproj/project.pbxproj
   ```

   Es darf nichts ausgeben.

7. In App Store Connect → App Privacy prüfen, dass jede Sprache der Store-Seite eine eigene Datenschutz-URL hat. Ohne sie ist „Add for Review“ gesperrt.

## Einreichungen

| Datum | Version (Build) | Status |
|---|---|---|
| 2026-11-10 | 1.0 (2), mit der Mac-Verbindung | Zur Prüfung eingereicht; nach Freigabe automatisch veröffentlicht |

Jede Sprache braucht eine eigene Datenschutz-URL (App Privacy → Sprachmenü); Deutsch hatte zuerst keine und blockierte „Add for Review“ (jetzt Schritt 7 unter „Vor jedem Release“).
