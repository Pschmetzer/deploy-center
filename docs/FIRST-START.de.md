# Erster Start

Die deutsche Fassung von [FIRST-START.md](FIRST-START.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Was beim ersten Öffnen von Deploy Center zu sehen ist und was jeder Schritt tut. Nichts davon ändert ein Projekt, bevor du einen Knopf drückst und bestätigst.

Der Rundgang hat vier Schritte (als Beobachter drei); ist noch keine Plattform verbunden, kommt davor **Plattformen verbinden**. **Überspringen** schließt ihn, **Zurück** und **Weiter** wechseln den Schritt, und du zeigst ihn mit **Erststart-Anleitung wieder zeigen** in Einstellungen → Hilfe erneut an.

## Nach Ziel wählen

| Du willst | Fang hier an |
|---|---|
| Vercel oder Render verbinden | [Plattformen verbinden](#plattformen-verbinden) |
| erst schauen, nichts ändern | [1. Nur ansehen](#1-nur-ansehen), oder ohne Konto die [Beispielprojekte](#ohne-konto-beispielprojekte) |
| wissen, was Auto-Deploy dich kostet | [2. Ein Trockenlauf](#2-ein-trockenlauf) |
| keine Builds mehr bezahlen, die keiner wollte | [3. Erst ein Projekt](#3-erst-ein-projekt), dann [Nach dem Rundgang](#nach-dem-rundgang) |
| sehen, was noch fehlt | [die Einrichtungs-Checkliste](#wo-du-stehst-die-einrichtungs-checkliste) |
| das Wochenende sperren, die Kosten deckeln, kleine Fixes durchlassen | [Wenn dir der Rundgang nicht reicht](#wenn-dir-der-rundgang-nicht-reicht) |

## Ohne Konto: Beispielprojekte

**Hilfe → Mit Beispielprojekten ausprobieren …** (auch ein Link auf dem Einrichtungsbildschirm) öffnet ein Fenster mit erfundenen Projekten neben einer kurzen Anleitung in vier Schritten: einen Host verbinden, deine Projekte finden, was Auto-Deploy aus ändert und was „wartet“ heißt. Du kannst Beispielprojekte anhaken und **Angehakte deployen (simuliert)** drücken: sie bauen kurz und gehen live, nur in diesem Fenster. Nichts wird aus einem Konto gelesen und nichts deployt.

## Plattformen verbinden

Erscheint nur, wenn keine Plattform verbunden ist. **Vercel verbinden** oder **Render verbinden** öffnet den Einrichtungsbildschirm der Plattform; der Rundgang schließt sich und kommt wieder, sobald du verbunden bist. **Erst mit Beispielprojekten ausprobieren** braucht kein Konto.

## 1. Nur ansehen

Die App liest deine Projekte von Vercel, Render und GitHub und zeigt, wie viele noch bei jedem Push bauen. Sie ändert nichts. Fehlt etwas Nötiges, steht das dort, statt „verbunden“.

Der Rundgang nutzt deine echten Projekte, keine Demo. Für Screenshots oder eine Bildschirmfreigabe schaltest du in Einstellungen → Allgemein den **Demo-Modus** ein: Projektnamen, Repos und Domains werden durch Platzhalter ersetzt.

## 2. Ein Trockenlauf

Der zweite Schritt fragt „Was würde Auto-Deploy kosten?“: Er zählt die Pushes auf den Deploy-Branch jedes Projekts bei GitHub und rechnet jeden als einen Build zum Durchschnitt des Projekts. Du kannst 7 bis 90 Tage zurückschauen. Es ist eine Schätzung und ändert nichts. Dieselbe Schätzung ist `deploys simulate` ([SAVINGS.de.md](SAVINGS.de.md)).

## 3. Erst ein Projekt

Such dir ein Projekt aus, das ein wenig warten darf. Auto-Deploy geht nur dafür aus, du bestätigst in einem Dialog. Der Rest bleibt, wie er ist. Ein Push baut dieses Projekt nicht mehr; du deployst es aus der App.

Zurücknehmen: [AUTO-DEPLOY.md](AUTO-DEPLOY.md#back-to-auto-deploy).

## 4. Autopilot einrichten

Freiwillig, und für Beobachter nicht zu sehen. Der Speed-Modus mergt einen Stapel Pull Requests in Runden und lässt Autofix an fehlgeschlagenen Builds arbeiten (deployt nur nach `deploys speed set deploy on`), Autofix gibt einen fehlgeschlagenen Build an Claude, der einen Pull Request öffnet und nie mergt (ein gemergter Fix wird deployt, solange der Build noch rot ist), und der Morgenbericht fasst zusammen, was über Nacht geschah. Alle drei sind aus, bis du sie hier oder in den Einstellungen einschaltest; **Alle Hintergrund-Jobs zeigen …** listet die übrigen.

## Nach dem Rundgang

- Auto-Deploy für eine ganze Plattform schaltest du mit **Auto-Deploy ausschalten …** im Hinweis oben im Hauptfenster aus (ggf. die Hinweise aufklappen).
- [SAFE-START.de.md](SAFE-START.de.md) zeigt dieselben drei Schritte im Terminal.
- Fehlt eine Verbindung oder erscheint ein Fehler, such ihn wörtlich in [TROUBLESHOOTING.de.md](TROUBLESHOOTING.de.md).
- Alle Einstellungen mit je einem Beispiel: [SETTINGS.de.md](SETTINGS.de.md).

## Wo du stehst: die Einrichtungs-Checkliste

**Einstellungen → Hilfe → Einrichtung** (oder `deploys setup` im Terminal) listet sieben Schritte und ob jeder erledigt ist: die Werkzeuge, eine Plattform, Auto-Deploy aus, der Wächter, ein Deploy von Hand und zwei, die dir überlassen sind, ein Deploy-Fenster und ein täglicher Deploy. Ein offener Schritt zeigt den einen Befehl dafür, mit Kopier-Knopf. Es liest nur.

## Wenn dir der Rundgang nicht reicht

Jedes davon ist eine Datei in deinem Konfigurationsordner (`~/.config/deploys`, `deploys where` zeigt ihn) und startet nichts von allein. Fertige Dateien zum Kopieren liegen in [examples/config/](../examples/config/); `sh examples/config/validate.sh` prüft sie ohne Konto.

- **Eine Zeit sperren.** `deploys freeze add fri 15:00 --reason "kein Deploy vor dem Wochenende"`, danach `deploys freeze`, um es nachzulesen ([SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md)).
- **Kosten im Blick.** `deploys budget set 50` lässt `deploy-changed --yes` anhalten, wenn die Kosten dieses Monats bis gestern plus die Schätzung des Laufs 50 $ Vercel-Kosten überschritten; das ist eine Prüfung, keine harte Obergrenze, und ohne `--strict` läuft es weiter, wenn die Kosten nicht lesbar sind ([CLI.de.md](CLI.de.md)).
- **Kleines von allein live gehen lassen.** Eine Regel in `rules.json` und `deploys rules check`, um zu sehen, was sie täte ([CLI.md](CLI.md#rules), englisch).
- **Eigenes Skript ausführen.** Eine `pre-deploy`- oder `post-deploy`-Datei in `hooks.d` ([CLI.md](CLI.md#hooks-scripts-around-a-start-hooksd), englisch).
- **Ein Monorepo, das alles baut.** Der Ignored Build Step von Vercel: [examples/config/vercel-ignored-build-step.sh](../examples/config/vercel-ignored-build-step.sh) und das [Glossar](GLOSSARY.de.md#ignored-build-step).
- **Fragen.** [FAQ.de.md](FAQ.de.md) hat kurze Antworten, [GLOSSARY.de.md](GLOSSARY.de.md) die Wörter.
