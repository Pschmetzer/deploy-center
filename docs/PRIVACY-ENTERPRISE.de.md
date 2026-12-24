# Datenschutz im Unternehmen (DSGVO): Vorlagen für die iPhone-App

Für eine Firma, die ihren Leuten die iPhone-App von Deploy Center gibt: welche personenbezogenen Daten die App berührt,
wer wofür verantwortlich ist, und Vorlagen für das Verzeichnis der Verarbeitungstätigkeiten (Art. 30 DSGVO), eine
Datenschutz-Folgenabschätzung und ein Löschkonzept. Das sind Startpunkte zum Anpassen, keine Rechtsberatung; es
entscheidet eure oder euer Datenschutzbeauftragte.

Die technischen Fakten hinter dieser Seite (Hosts, API-Aufrufe, jeder Ort, an dem Daten auf dem Gerät liegen) stehen in
[IPHONE-DATA.de.md](IPHONE-DATA.de.md); zur Mac-App und zur CLI siehe [SECURITY-MODEL.de.md](SECURITY-MODEL.de.md).

## Wer verantwortlich ist

- **Deploy Center (das Projekt)** betreibt keinen Server und erhält keine Daten aus der App: kein Konto, keine Telemetrie,
  keine eigenen Absturzberichte, kein Push-Dienst. Für euren Einsatz der App ist es weder Verantwortlicher noch
  Auftragsverarbeiter.
- **Eure Firma** ist Verantwortliche, wenn sie ihre Leute die App für die Arbeit nutzen lässt: sie bestimmt den Zweck
  (Release-Arbeit) und die Mittel (welche Konten, welche Geräte, welche MDM-Vorgaben).
- **Vercel, Render und GitHub** verarbeiten die Projektdaten in euren Konten dort. Eure Verträge mit ihnen (ihre
  Auftragsverarbeitungsverträge) decken das ab; die App liest und schreibt nur über ihre APIs, mit den Schlüsseln, die ihr
  ihr gebt.
- **Apple** stellt iOS, den iCloud-Schlüsselbund (Ende-zu-Ende-verschlüsselt), Spotlight, Siri und den App Store.
  Absturzberichte, die Apple mit Einwilligung der Person sammelt, gehen an Apple und anonymisiert über App Store Connect
  an den Entwickler; die App selbst sendet keine.

## Personenbezogene Daten, die die App berührt

| Daten | Herkunft | Gezeigt | Auf dem Gerät gehalten |
|---|---|---|---|
| Commit-Autoren (Namen, Logins) | GitHub, Vercel, Render | in den wartenden Commits und im Verlauf | im Verlaufs-Cache (Metadaten) |
| Commit-Texte (können Personen oder Tickets nennen) | GitHub, Vercel | in den wartenden Commits | nicht im Verlaufs-Cache; in zugestellten Mitteilungen höchstens die erste Zeile |
| Wer einen Deploy gestartet hat (Login, Name) | Vercel, Render | im Verlauf | im Verlaufs-Cache |
| E-Mail-Domains oder -Adressen in Build-Logs | das Build-Log | im Log, maskiert, wo die Maske sie erkennt | das letzte fehlgeschlagene Log von bis zu 8 Projekten, maskiert |
| Der eigene Kontoname der Person bei jedem Host | die Schlüsselprüfung | in den Einstellungen | Schlüssel-Zustand (kein Schlüssel) |
| Notizen, die die Person je Projekt tippt | die Person | im Projekt | bis zum Löschen |

Standort, Kontakte, Fotos, Gesundheitsdaten, Werbe-IDs oder Geräte-IDs werden weder gelesen noch gehalten. Die Antwort im
App Store ist „Keine Daten erfasst“ (`docs/APP-STORE.md`), und das Datenschutz-Manifest `ios/App/PrivacyInfo.xcprivacy`
erklärt kein Tracking und keine erfassten Daten; `ios/Tests/check-hosts.py` schlägt fehl, wenn sich das ändert.

## Vorlage: Verzeichnis der Verarbeitungstätigkeiten (Art. 30 DSGVO)

| Feld | Eintrag (anpassen) |
|---|---|
| Bezeichnung der Verarbeitung | Release-Management auf Mobilgeräten mit Deploy Center |
| Verantwortlicher | <eure Firma, Anschrift, Kontakt> |
| Datenschutzbeauftragte(r) | <Name, Kontakt> |
| Zweck | Builds und Deploys der Web-Projekte der Firma beobachten; Deploys in der Bereitschaft starten, abbrechen und zurückrollen |
| Rechtsgrundlage | Art. 6 Abs. 1 lit. f DSGVO (berechtigtes Interesse am Betrieb der Dienste der Firma), für Beschäftigte auch Art. 88 DSGVO mit § 26 BDSG bzw. der geltenden nationalen Regel; eine Betriebsvereinbarung, wo es eine gibt |
| Betroffene Personen | Beschäftigte und Auftragnehmer, die Code committen oder deployen |
| Datenkategorien | Namen und Logins von Commit-Autoren und Deployern, Commit-Texte, Zeitpunkte von Deploys, Build-Logs (maskiert) |
| Empfänger | Keine aus der App. Die Hosts (Vercel, Render, GitHub) als Auftragsverarbeiter der Firma nach ihren eigenen Verträgen |
| Übermittlung in Drittländer | Über die Hosts, die die Firma gewählt hat (siehe unten); keine aus der App |
| Löschfristen | Auf dem Gerät: siehe Löschkonzept unten |
| Technische und organisatorische Maßnahmen | Schlüssel nur auf dem Gerät (`ThisDeviceOnly`), Face ID vor jeder Änderung, App-Sperre, verborgene Namen, kein Server, nur TLS, MDM-Vorgaben, Audit-Log auf dem Gerät ([IPHONE-DATA.de.md](IPHONE-DATA.de.md)) |

## Vorlage: Datenschutz-Folgenabschätzung (kurz)

Eine DSFA ist für diese Verarbeitung meist nicht Pflicht (keine umfangreiche Überwachung, keine besonderen Kategorien).
Macht eure Firma trotzdem eine, sind das die Risiken und Maßnahmen zum Start:

| Risiko | Wahrscheinlichkeit ohne Maßnahmen | Maßnahmen in der App | Maßnahmen der Firma |
|---|---|---|---|
| Ein verlorenes iPhone zeigt Projekt- und Autorennamen | mittel | App-Sperre mit Face ID, „Beim Öffnen entsperren“ für Mitteilungen, verborgene Namen, Widgets schwärzen im gesperrten Zustand | MDM: Gerätecode verlangen, `requireAppLock`, `hideProjectNames` |
| Ein gestohlener Schlüssel deployt oder rollt zurück | gering | Schlüssel `ThisDeviceOnly`, Face ID vor jeder Änderung, kein Schlüssel in Backups, Logs oder Exporten | Schlüssel nur fürs iPhone mit den geringsten Rechten, Rotation, Widerruf beim Ausscheiden |
| Die App wird genutzt, um einzelne Beschäftigte zu beobachten | gering | standardmäßig keine Statistik je Person; Zahlen je Person nur ab einer Gruppengröße | Betriebsvereinbarung; keine Auswertung je Person |
| Daten gelangen beim Teilen in eine nicht verwaltete App | mittel | geteilte Logs maskiert; Export nur nach einem Tipp | MDM „Managed Open In“ |
| Übermittlung in ein Drittland | je nach Hosts | die App spricht nur mit den drei Hosts | Verträge mit den Hosts (Standardvertragsklauseln / Data Privacy Framework) |

## Hosts und wo sie sitzen

Die App sendet Daten nur an die Hosts, die die Person verbunden hat. Allgemein (die aktuellen Bedingungen jeweils
prüfen):

| Host | Sitz | Hinweis |
|---|---|---|
| Vercel | USA | Auftragsverarbeitungsvertrag und EU-Übermittlungsbedingungen in Vercels Rechtstexten |
| Render | USA | Auftragsverarbeitungsvertrag in Renders Rechtstexten |
| GitHub | USA (Microsoft) | Data Protection Agreement in den Kundenbedingungen von GitHub |

## Löschkonzept

| Daten | Gehalten | Gelöscht durch |
|---|---|---|
| Schlüssel | bis zum Entfernen | Einstellungen → „Alle Schlüssel von diesem Gerät entfernen“, App löschen, MDM entfernt die App |
| Projektliste, Widget-Stand | bis zum nächsten Abruf | ersetzt; „Alle Schlüssel entfernen“ |
| Deploy-Verlauf (Metadaten) | die letzten Einträge von bis zu 300 Projekten | ältestes fällt weg; „Alle Schlüssel entfernen“ |
| Letzte fehlgeschlagene Build-Logs (maskiert) | bis zu 8 Projekte | ältestes fällt weg; „Alle Schlüssel entfernen“ |
| Mitteilungsverlauf | 30 Tage, höchstens 100 Einträge | automatisch; „Alle Schlüssel entfernen“ |
| Notizen | bis zum Löschen | die Person; „Alle Schlüssel entfernen“ |
| Einstellungen | bis die App gelöscht wird | App löschen |
| Mac-Seite: Journal, Team-Journal, importierte Audit-Logs vom iPhone | wie am Mac eingestellt (`deploys journal`, `deploys audit`) | die Person, der der Mac gehört |

Rechte der Betroffenen: alles liegt auf dem eigenen Gerät der Person, Auskunft (Art. 15), Löschung (Art. 17) und
Übertragbarkeit (Art. 20) liegen also in ihrer Hand: die Einstellungen zeigen die Daten und ihre Größe, „Alle Schlüssel
entfernen“ löscht sie, und der Einstellungs-Export schreibt eine JSON-Datei. Für Daten von Commit-Autoren bei den Hosts
steht die Firma dort ein.

## Auswertungen je Person und der Betriebsrat

Zahlen je Person (wer wie oft deployt, wer Builds kaputt gemacht hat) lassen sich als Leistungskontrolle lesen. In
Deutschland bestimmt ein Betriebsrat bei technischen Einrichtungen mit, die geeignet sind, Verhalten oder Leistung zu
überwachen (§ 87 Abs. 1 Nr. 6 BetrVG), ob das jemand beabsichtigt oder nicht. Deploy Center zeigt deshalb Team-Zahlen,
keine Ranglisten, und hält Auswertungen je Person standardmäßig aus. Bevor ihr sie in einer Firma einschaltet, bezieht
den Betriebsrat ein; eine Betriebsvereinbarung kann festhalten, was ausgewertet wird und wer es sieht. Am Mac zeigt `deploys digest --by-owner --min-group 5` (oder `DEPLOYS_MIN_GROUP=5`) nur die Summen,
solange weniger als fünf Verantwortliche eingetragen sind, damit keine Zahl auf eine Person zeigt.

## E-Mail- und IP-Adressen maskieren

Texte, die den Mac verlassen (ein Build-Log für Claude, der Nachweis-Ordner, `deploys audit list`), werden maskiert:
Schlüssel immer, E-Mail-Adressen immer (`[email]`, außer GitHub-No-Reply-Adressen und `git@`). IP-Adressen werden mit
`DEPLOYS_MASK_IPS=1` ebenfalls maskiert (IPv4 und IPv6 als `[ip]`), für Firmen, die sie als personenbezogen zählen. Die
Test-Vorlage `ios/Tests/fixtures/pii-in.txt` zeigt, was erkannt wird.

## Screenshots und Support

Für Tickets und Folien den Demo-Modus nehmen (Einstellungen → Demo-Modus): er zeigt erfundene Projekte und sendet
nichts. Ein Diagnose-Text nennt keinen Schlüssel und kein Login. Das Maskieren von Build-Logs ist eine Hilfe, keine
Garantie: lies ein Log, bevor du es teilst.

## Kontakt

Fragen zur App selbst: der Kontakt in der [Datenschutzerklärung](https://deploycenter.app/datenschutz.html). Fragen zum
Einsatz der App in einer Firma gehen an deren Datenschutzbeauftragte; die MDM-Vorgabe `supportURL` zeigt in der App die
eigene Hilfeseite der Firma.
