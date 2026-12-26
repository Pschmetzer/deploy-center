# Der Chat in der Mac-App

Schreib, was erledigt werden soll. Der Chat findet das Projekt und gibt die Arbeit an Claude-Code-Sitzungen in der Cloud. Er beantwortet auch Fragen, zum Beispiel was darauf wartet, live zu gehen.

## Wo du ihn findest

**Fenster → Chat** im Hauptfenster oder **Alle Sitzungen …** im Menü. In diesem Fenster wählst du links **Neuer Chat** oder einen früheren Chat.

Der Chat braucht das Claude Code CLI und mindestens ein gespeichertes, angemeldetes Claude-Konto (`deploys prs claude add arbeit`, siehe [PRS.de.md](PRS.de.md)). Die eigene Anmeldung des CLI allein wird nicht benutzt.

## Tasten

- Return sendet, ⇧Return beginnt eine neue Zeile.
- Esc oder der Stopp-Knopf beendet die laufende Antwort.
- ⌘N öffnet einen neuen Chat.
- ⌘V fügt ein kopiertes Bild oder eine kopierte Datei ein; eine Datei auf das Feld ziehen tut dasselbe. Bilder sieht der Chat. Jede andere Datei kommt als Pfad hinein; zum Lesen fragt dich der Chat dann. Eingefügte Bilder liegen in `~/.config/deploys/chat-images` und verschwinden, wenn du den Chat löschst.

## Seitenleiste

- Ganz unten: wie viel der Woche alle Konten zusammen noch frei haben (der Durchschnitt, unabhängig vom Abo). Ein Klick zeigt jedes Konto und wann sein neues Kontingent beginnt.

## Modell

Das Menü **Modell** im Eingabefeld bietet Haiku, Sonnet (Standard) und Opus. Deine Wahl antwortet im Chat und geht an die Sitzungen mit, die er startet. Nennt deine Nachricht ein anderes Modell, soll der Chat dieses für die Sitzungen nehmen. Eine Sitzung, die über eine [Claude-Routine](TASKS.de.md) startet, läuft mit dem Modell dieser Routine.

## Mehrere Claude-Konten

Der Chat verteilt die Arbeit mit `deploys dispatch start`. Jede Sitzung geht an das Konto mit den wenigsten vergebenen Sitzungen im Verhältnis zum freien Kontingent. Ein gespeichertes Konto startet selbst Sitzungen, sobald du es einmal freigegeben hast: **Aufgaben verteilen > Konten freigeben …** (`deploys dispatch approve`). Ein Konto mit einer [Claude-Routine](TASKS.de.md) bekommt Sitzungen über die Routine, ohne diesen Schritt.

Der Chat selbst hängt nicht an einem Konto: Ist sein Konto voll oder abgemeldet, macht das nächste mit dem neuesten Teil des Gesprächs weiter.

Eine Aufgabe, die keinen Platz findet, wartet. **Aufgaben verteilen** zeigt sie, und dort kannst du sie zurücknehmen. Sie startet beim nächsten Lauf der Verteilung: wenn du weitere Aufgaben verteilst, mit `deploys dispatch tick --yes`, oder alle 10 Minuten nach `deploys dispatch schedule on`. Beide Befehle starten auch Sitzungen für die offenen Punkte deiner Backlog-Dateien.

Regeln für jede Aufgabe gehören in `~/.config/deploys/dispatch-rules.md` (`deploys dispatch rules edit`), etwa „- Halte Pull Requests klein.“. Ihr Text wird an den Brief jeder Sitzung angehängt, auf jedem Konto. Schreib dort nie Geheimnisse hinein: So ein Text wird abgelehnt, und bis er weg ist, startet nichts.

## Cloud-Sitzungen ohne Anmeldung

Bei einer Sitzung, die Deploy Center vergeben hat, zeigt das Fenster ihre Aufgaben und die Pull Requests, die sie geöffnet hat, mit dem, was Claude hineingeschrieben hat. Das wird mit `gh` von GitHub gelesen, eine Anmeldung bei claude.ai ist dafür nicht nötig. Es ist nicht das Gespräch der Sitzung.

**Dieser Sitzung schreiben** öffnet die Seite auf claude.ai, die je Konto einmal nach der Anmeldung fragt. Cloud-Sitzungen, die Deploy Center nicht gestartet hat, können auch in der Liste stehen, ihre Aufgaben und Pull Requests werden aber nicht auf diese Weise gezeigt.

## Was er darf

Von selbst vergibt der Chat Aufgaben oder nimmt sie zurück und liest: den Stand deiner Projekte (zum Beispiel `deploys status`, `changed`, `why`, `logs`) sowie Pull Requests und Issues auf GitHub (`gh pr view`, `gh issue list`).

Bei allem anderen zeigt eine Karte den genauen Befehl oder Pfad, und nach deiner Antwort macht der Chat weiter:

- **Erlauben**: dieses eine Mal.
- **Immer erlauben**: genau dieser Befehl, oder das Lesen in diesem Projekt. Das Menü **Modell** listet das unter **Immer erlaubt** auf; ein Klick dort, und der Chat fragt wieder.
- **Ablehnen**: Es läuft nichts.

Für Befehle, die live stellen, zurückrollen, mergen, pushen, löschen oder senden oder ein Skript starten, gibt es kein **Immer erlauben**. Danach fragt der Chat jedes Mal. Was in einem Skript steht, zeigt die Karte nicht, also lies, was du erlaubst. Dateien mit Schlüsseln (`.env`, `*.pem`, `~/.ssh` und andere) sind ohne Rückfrage gesperrt. Das gilt für das Lesen des Chats und für Befehle wie `cat`, nicht für ein Skript, das du erlaubst.

Er startet Sitzungen, ohne vorher zu fragen, und sie verbrauchen dein Kontingent. Den Sitzungen wird gesagt, dass sie Pull Requests öffnen und nie deployen oder mergen. Wo Auto-Deploy noch an ist oder der von dir eingeschaltete [PR-Wächter](PRS.de.md) einen Pull Request mergt, kann ein Merge ohne dich live gehen: siehe [AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md).
