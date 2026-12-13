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
- **QR-Code.** Am Mac: Einstellungen → iPhone → „QR-Code fürs iPhone zeigen …“. Am iPhone: „Mit dem Mac verbinden …“
  → „Code scannen …“, prüfen, was er enthält, dann „Verbinden“. Der Code steht 60 Sekunden da, enthält die Schlüssel
  unverschlüsselt und wird von der App nach fünf Minuten abgelehnt. Zeig ihn niemandem, auch nicht in einer
  geteilten Bildschirmansicht.

Ohne Mac zeigt „Demo ausprobieren“ erfundene Projekte; im Demo-Modus erreicht nichts einen Host.

## Was die Liste zeigt

Jedes Projekt der verbundenen Konten: was gemergte Commits hat, die nicht live sind, was baut, was fehlschlug. Ein
Projekt öffnet seine Details: den Live-Commit, was wartet, die letzten 15 Produktions-Deploys und bei einem
fehlgeschlagenen Build das Build-Log ab kurz vor dem ersten Fehler, mit maskierten Schlüsseln. „Fehlerhilfe öffnen“
öffnet den passenden Abschnitt von [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md). „Zum Fehler springen“ scrollt zur
ersten Fehlerzeile; „Fehler teilen“ teilt das Projekt, die wahrscheinliche Ursache und die Zeilen um den Fehler (das
maskierte Log, nie einen Schlüssel). Die Links öffnen die Seite, das Dashboard des Hosts, das Repository und „Idee als
GitHub-Issue notieren“, das GitHubs eigenes Formular ist: Die App selbst sendet nichts.

„Letzte Deploys“ (die Uhr oben) ist die Zeitleiste aller Projekte. Sie beginnt mit „Heute im Überblick“: wie viele
Deploys heute live gingen und fehlschlugen und welche Projekte warten.

Unter der Übersicht zeigt eine Karte den Zustand der schon gelesenen Projekte („Zustand 86 von 100 (gut)“) und die
offenen Ausfälle: Projekte, deren neuester Deploy fehlschlug, und seit wann. Ein Tipp öffnet das Projekt. Für jeden
Host mit einem Ausfall gibt es einen Link zu seiner Statusseite („Statusseite von Vercel“), um gleich zu sehen, ob es
am Host liegt. Die Karte nutzt nur die schon geladenen Verläufe; öffne ein Projekt, um seinen Verlauf zu lesen.

Ist der Mac über den iCloud-Schlüsselbund verbunden, zeigt eine Karte „Autopilot“ in der Liste, was der Mac zuletzt
gemeldet hat: offene Pull Requests, heute gemergt, heute live, Speed-Modus an oder aus, Konflikte, wann die Platte des
Macs voll ist und ob Claude am Limit ist (und bis wann), mit dem Alter dieses Stands. Sie zeigt nur, startet nichts und
verschwindet, sobald der Stand einen Tag alt ist.

## Deployen und zurückrollen

Nichts startet ohne Face ID (oder den Gerätecode):

- **Deployen …** bei einem wartenden Projekt deployt seinen neuesten Commit; „Alle … wartenden deployen …“ nennt jedes
  wartende Projekt und deployt alle nach einer Bestätigung und einer Face-ID-Frage.
- **Wieder live schalten …** bei einem gebauten Deploy im Verlauf ist ein Rollback dorthin; **Zurückrollen …** geht
  zum Deploy davor zurück.
- **Render:** „Dienst pausieren …“, „Dienst fortsetzen …“ und „Dienst neu starten …“, jeweils mit Face ID.

Ein hier gestarteter Deploy oder Rollback steht auf dem Sperrbildschirm und in der Dynamic Island, solange die App läuft.
„Build abbrechen …“ bei einem laufenden Deploy öffnet die App, die genau wie ihr eigener Abbrechen-Knopf nach Face ID fragt.

## Mitteilungen, Widgets und Siri

- **Mitteilungen.** Eine Aktualisierung im Hintergrund sagt, wenn etwas Neues wartet oder ein Build fehlschlug, je
  Projekt („Mitteilungen für dieses Projekt“). Die Mitteilung hat „Heute stumm“ und bei einem wartenden Projekt „Mit
  Face ID deployen“, das die App öffnet und dort nach Face ID fragt.
- **Widgets.** „Deploy Center“ (was wartet), „Deploy Center, gefiltert“ (eine Plattform oder nur fehlgeschlagene Deploys), „Fehlgeschlagene Deploys“ und „Offene Ausfälle“ auf dem Home-Bildschirm; ab iOS 18 Steuerelemente
  für das Kontrollzentrum, den Sperrbildschirm und die Aktionstaste: was wartet, „Fehlgeschlagene Deploys“, „Projektstand“
  für ein Projekt deiner Wahl und „Jetzt aktualisieren“. Widgets halten keine Schlüssel. Ein wartendes Projekt im Widget hat einen Deploy-Knopf, der nur
  die Frage der App dazu öffnet; der Deploy startet nach einem Tipp dort und Face ID.
- **Siri und Kurzbefehle.** „Was wartet in Deploy Center“, „Fehlgeschlagene Deploys in Deploy Center“ und „Heute live in
  Deploy Center“ antworten aus dem zuletzt gespeicherten Stand, mit seinem Alter. Deployen per Sprache gibt es nicht.

## Schlüssel und Datenschutz

Die Schlüssel bleiben im Schlüsselbund des iPhones. Ein am Telefon eingetragener Schlüssel geht vor dem vom Mac: Die
Einstellungen schlagen ein feingranulares GitHub-Token mit Nur-Lese-Rechten vor, wenn das gh-Token des Macs schreiben
darf. „Alle Schlüssel von diesem iPhone entfernen …“ löscht sie am Telefon; der Mac behält seine. Die App sammelt keine
Daten ([Datenschutz](https://deploycenter.app/datenschutz.html)). „Fehler melden …“ in den Einstellungen öffnet ein
GitHub-Issue mit Version, System und dem, was verbunden ist, nie einem Schlüssel oder Projektnamen.

„Beim Öffnen entsperren“ fragt nach Face ID, wenn die App wieder nach vorn kommt. „Sperren nach“ legt fest, wie lange sie
weg sein darf, bevor sie wieder fragt: sofort, nach 1 oder 5 Minuten. Eine längere Wartezeit schützt weniger, darum fragt
auch das Umstellen darauf nach Face ID.

„Projektnamen verbergen“, um das Telefon anderen zu zeigen, setzt überall Platzhalter statt der Namen: in der Liste,
in Widgets, Mitteilungen, auf dem Sperrbildschirm, in Siri-Antworten, Schnellaktionen und Spotlight (das dann nichts
enthält). Ist „Beim Öffnen entsperren“ an, sind die Namen außerhalb der App ebenfalls verborgen. Die Namen wieder
zeigen fragt nach Face ID.

## Wenn etwas nicht geht

| Was du siehst | Übliche Ursache | Lösung |
|---|---|---|
| Vom Mac kommt nichts an | iCloud-Schlüsselbund (Passwörter) ist aus, oder Mac und iPhone nutzen verschiedene Apple Accounts | Passwörter in iCloud auf beiden einschalten, oder den QR-Code nehmen |
| „Der Schlüssel vom Mac wurde abgelehnt“ | das Vercel-Token des Macs fürs Telefon wurde gelöscht oder ist abgelaufen | in der Mac-App ein neues machen (Einstellungen → iPhone) |
| Der QR-Code wird abgelehnt | er ist älter als fünf Minuten | am Mac einen neuen zeigen |
| Keine Mitteilungen | sie sind für Deploy Center aus | die App sagt „Mitteilungen sind für Deploy Center aus. Einstellungen öffnen …“ |

Mehr in [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md) und den [FAQ](FAQ.de.md).
