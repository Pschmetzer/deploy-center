# Sicherheitsfragebogen: kurze Antworten für Einkauf und Sicherheitsteam

Die Fragen, die eine Lieferantenprüfung (CAIQ-lite, SIG-lite oder ein eigener Bogen der Firma) meist stellt, beantwortet
für die iPhone-App von Deploy Center und, wo es abweicht, für Mac-App und CLI. Kopiert die Antworten, die ihr braucht;
die verlinkten Seiten haben die Einzelheiten. Deploy Center ist Open Source (MIT), jede Antwort lässt sich also im Code
nachprüfen.

## Firma und Produkt

| Frage | Antwort |
|---|---|
| Was ist es? | Eine Mac-App, eine Bash-CLI und eine iPhone/iPad-App, um Deploys auf Vercel, Render und anderen Hosts zu sehen und zu starten, mit den eigenen Schlüsseln der Person |
| Gehosteter Dienst? | Nein. Es gibt keinen Server von uns, kein Konto und keinen Mandanten; alles läuft auf den Geräten der Person |
| Quellcode | Öffentlich auf GitHub, MIT-Lizenz |
| Zertifizierungen | Keine. Deploy Center ist ein Werkzeug, kein Dienst; wie es bei euren Kontrollen hilft, steht in [COMPLIANCE.de.md](COMPLIANCE.de.md) |
| Unterauftragsverarbeiter | Keine. Die Hosts, die ihr verbindet (Vercel, Render, GitHub), sind eure eigenen Lieferanten |

## Daten

| Frage | Antwort |
|---|---|
| Welche Daten erhält der Anbieter? | Keine. Keine Telemetrie, Analyse, Absturzberichte oder Push-Dienst ([IPHONE-DATA.de.md](IPHONE-DATA.de.md)) |
| Wo liegen Kundendaten? | Nur auf den Geräten der Person; die Hosts halten eure Projektdaten in euren Konten dort |
| Verarbeitete personenbezogene Daten | Namen und Logins von Commit-Autoren und Deployern, Commit-Texte, nur auf dem Gerät ([PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md)) |
| Verschlüsselung bei der Übertragung | TLS zu den APIs der Hosts, App Transport Security ohne Ausnahmen |
| Verschlüsselung im Ruhezustand | iOS-Datenschutz; Schlüssel im Schlüsselbund (`…ThisDeviceOnly`), Caches bis zur ersten Entsperrung geschützt und nicht im Backup |
| Aufbewahrung und Löschung | [PRIVACY-ENTERPRISE.de.md](PRIVACY-ENTERPRISE.de.md#löschkonzept) |
| Datenresidenz | Die App hält nichts außerhalb des Geräts; die Regionen der Hosts stellt ihr in euren Konten ein |

## Zugriff und Anmeldung

| Frage | Antwort |
|---|---|
| Wie melden sich Nutzer an? | Mit den API-Schlüsseln oder Tokens der Hosts, die jede Person selbst erstellt; Single Sign-on und MFA sind die der Hosts (deren SAML/SSO gilt für diese Schlüssel) |
| Privilegierte Aktionen | Deploy, Abbruch und Rollback brauchen auf dem iPhone einen Tipp, eine Bestätigung und Face ID oder den Gerätecode |
| Rollen | Team-Datei (`deploy-center.json`) mit Freigaben und Beobachtern; auf verwalteten iPhones eine Rolle per MDM (Betrachter, Deployer, Admin) |
| Sitzungen | Keine Sitzung bei uns. Die App kann sich nach einer eingestellten Zeit mit Face ID sperren |
| Schlüsselablage | Nur im Schlüsselbund; nie in Logs, Exporten, dem Journal oder einer Kommandozeile |

## Anwendungssicherheit

| Frage | Antwort |
|---|---|
| Sichere Entwicklung | Jede Änderung über einen Pull Request; automatische Prüfungen für Hosts, Face ID vor schreibenden Aufrufen, Schlüssel auf dem Gerät, keine Geheimnisse in Logs (`ios/Tests/check-*.py`), Lint und Tests ([CONTRIBUTING.md](../CONTRIBUTING.md)) |
| Fremdkomponenten in der iPhone-App | Keine; nur Apples Frameworks (unten). `ios/Tests/check-deps.py` schlägt bei einem Paket fehl |
| Penetrationstests | Keine beauftragt. Bedrohungsmodell und angesprochene Hosts stehen in [SECURITY.md](../SECURITY.md) |
| Meldung von Schwachstellen | Ein privates Security Advisory auf GitHub ([SECURITY.md](../SECURITY.md#report-a-problem)). Ziel: eine erste Antwort binnen 7 Tagen, eine Korrektur in einem neuen Release, sobald sie fertig ist; Veröffentlichung nach der Korrektur oder nach 90 Tagen |
| Sicherheitskorrekturen sichtbar? | Changelog-Zeilen zu Sicherheitskorrekturen beginnen mit `Security:` |
| Zertifikats-Pinning | Nein: die Hosts wechseln Zertifikate ohne Ankündigung; TLS prüft iOS |
| Geräteverwaltung (MDM) | Managed App Configuration (`ios/Config/managed-app-config.xml`), Per-App-VPN und Managed Open In funktionieren wie gewohnt |

## Software-Stückliste (iPhone-App)

Keine Fremdbibliotheken, keine Swift-Pakete, kein CocoaPods oder Carthage. App und Widgets nutzen nur Apples
Frameworks: `ActivityKit`, `AppIntents`, `AVFoundation` (Kamera für den QR-Code; Mikrofon und Stimme von „Sprechen“), `MediaPlayer` (die Kopfhörertaste), `NaturalLanguage` (welche Stimme einen Text liest), `Speech` (Sprache zu Text, auf dem Gerät, wo iOS die Sprache dort kann, sonst bei Apple), `BackgroundTasks`, `CFNetwork` (nur ob ein Proxy gesetzt ist, für die Diagnose), `Charts` (zeichnet das Diagramm der Deploy-Historie), `CoreImage` (zeichnet einen QR-Code), `CoreSpotlight`,
`Combine` (beobachtet Änderungen in der Gruppenspalte), `CommonCrypto` (leitet den Schlüssel eines mit Passwort gesperrten QR-Codes ab), `CoreTransferable` (teilt ein Protokoll als Datei), `CryptoKit`, `Foundation`, `GameController` (ist eine Hardware-Tastatur verbunden), `LocalAuthentication` (Face ID), `MetricKit` (Absturzberichte, die auf dem iPhone bleiben), `Network` (Netzzustand),
`os` (Protokoll ohne Geheimnisse), `SafariServices` (öffnet eine Vorschau in der App), `Security` (Schlüsselbund), `SwiftUI`, `TipKit`, `UIKit`, `UniformTypeIdentifiers`,
`UserNotifications`, `WidgetKit`. `ios/Tests/check-deps.py` hält diese Liste und den Code zusammen.

## Build

Die iPhone-App wird mit Xcode aus `ios/DeployCenter.xcodeproj` gebaut: iOS 18.0 und neuer, Swift-Sprachmodus 5,
User-Script-Sandboxing an, keine Build-Phase, die etwas herunterlädt. Dieselben Quellen und dieselbe Xcode-Version ergeben
denselben Code; App-Store-Builds signiert Apples Verteilungsprozess, ihre Bytes weichen also von einem lokalen Build ab.
Die Release-Builds der Mac-App sind notarisiert und lassen sich prüfen ([integrations/VERIFY.de.md](../integrations/VERIFY.de.md)).
