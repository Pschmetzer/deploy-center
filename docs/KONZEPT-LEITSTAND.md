# Konzept: Leitstand für Claude Code

Stand 20.12.2026. Leitfaden dafür, welche neuen Funktionen wir bauen und welche nicht.

## Ziel und Versprechen

**Zielgruppe:** Entwickler, die mit Claude Code arbeiten, vor allem mit mehreren Sitzungen gleichzeitig (lokal und in der Cloud) und mit Projekten, die live gehen.

**Versprechen in einem Satz:** Der Leitstand für Claude Code. Sieh, was deine Agenten tun, und bring ihre Arbeit sicher live.

**Das Problem, das wir lösen:** Wer fünf oder zwanzig Agenten laufen lässt, verliert den Überblick. Welche Sitzung wartet auf mich, welche hängt, welche PRs kollidieren, was kostet das, was ist live, und warum ist der Mac voll? Claude Code selbst beantwortet das pro Sitzung, nicht über alle hinweg.

**Erfolg heißt:** Ein Claude-Code-Entwickler öffnet morgens zuerst unsere App, nicht GitHub, den Host oder zehn Terminals.

## Leitfragen für jedes neue Feature

Ein neues Feature wird nur gebaut, wenn es alle fünf Fragen mit Ja beantwortet:

1. **Kreislauf:** Hilft es bei einem der vier Schritte Sehen, Steuern, Einsammeln oder Ausliefern? Wenn nicht, wird es ein Extra oder gar nicht gebaut.
2. **Sitzungsübergreifend:** Bringt es etwas, das Claude Code in einer einzelnen Sitzung nicht kann? Was Anthropic sowieso in jede Sitzung einbaut, bauen wir nicht nach.
3. **Zeit oder Geld:** Spart es dem Nutzer messbar Zeit, Tokens, Build-Minuten oder einen Fehler im Live-Betrieb?
4. **Ohne Anleitung:** Versteht ein neuer Nutzer es in zehn Sekunden, ohne Doku? Komplexität darf es unter der Haube geben, nicht auf der Oberfläche.
5. **Nicht doppelt:** Gibt es das schon? Vorher `git grep` und `git log origin/main --grep` im Repo und die Ideenlisten in `docs/IDEEN-*.md` prüfen. Vorhandenes wird besser sichtbar gemacht, nicht neu gebaut.

**Regel für die Oberfläche:** Die Hauptansicht zeigt höchstens vier Bereiche (die vier Schritte). Alles andere liegt unter „Extras“, in der Befehlspalette (⌘K) oder in der CLI.

## Der Kreislauf

Jedes Feature gehört zu genau einem der vier Schritte. Vieles davon gibt es schon. Es ist aber auf über 150 Befehle und viele Fenster verstreut.

| Schritt | Frage des Nutzers | Gibt es schon (Auszug) |
|---|---|---|
| **1. Sehen** | Was machen meine Agenten gerade? | Sitzungszähler lokal und Cloud, wartende Sitzungen, Tokens und Kosten pro Sitzung, Sitzungen im Kreis, Modell passt zur Aufgabe, Mac-Last (grün, gelb, rot) |
| **2. Steuern** | Wie greife ich ein? | Nachricht an Sitzung, hängende Läufe beenden, fertige Sitzungen archivieren, Leistungswächter mit Warteschlange, Fernsteuerung vom iPhone, Aufgaben-Routinen |
| **3. Einsammeln** | Wie kommt die Arbeit sauber zusammen? | PR-Pflege mit Konfliktlösung und Merge, Speed-Modus, Review-Queue, Autofix bei roten Builds, Bug-Scan, Sicherheits-Check |
| **4. Ausliefern** | Was geht wann live, und was kostet es? | Auto-Deploy aus, Deploy per Klick für 16 Hosts, Kosten und Ersparnis, Rollback, Deploy-Fenster, Health-Check, Seiten-Checks |

**Folgerung:** Die größte Lücke ist nicht ein fehlendes Feature, sondern die eine Ansicht, die alle vier Schritte auf einen Blick zeigt.

## Neue Features

Bei jedem Punkt gilt Leitfrage 5: Manches gibt es in Teilen schon als `x-*`-Befehl. Dann wird es zusammengeführt und sichtbar gemacht, nicht neu gebaut.

### Stufe 1: Macht die App zum Produkt

1. **Leitstand-Startseite.** Vier Kacheln, eine je Schritt. Jede Kachel zeigt eine Zahl und die nächste sinnvolle Aktion, etwa „3 Sitzungen warten auf dich“ oder „12 PRs bereit, 2 mit Konflikt“. Der Rest der App ist von hier aus einen Klick entfernt.
2. **Eingang „Wartet auf dich“.** Eine Liste für alles, was eine Entscheidung braucht: Rückfragen und Freigaben aus Sitzungen, PRs mit Konflikt, rote Builds, wartende Deploys. Direkt antworten, auch vom iPhone mit Push-Mitteilung.
3. **Einrichtung in fünf Minuten.** Ein Assistent findet Claude Code, die Repos und die Hosts von allein. Er startet nur lesend und schaltet Schreibrechte Schritt für Schritt frei.

### Stufe 2: Hebt uns ab

4. **Agent-Setup-Zentrale.** CLAUDE.md, Hooks, Skills, MCP-Server und Berechtigungen aller Repos an einem Ort sehen, vergleichen und angleichen. Warnt bei Widersprüchen und bei zu offenen Rechten. Teilweise vorhanden: `x-mcp-policy`, `x-mcp-shared`.
5. **Aufgaben-Verteiler.** Aufgabe eintippen, und die App bündelt sie mit verwandten Aufgaben, wählt lokal oder Cloud und das Modell, prüft Überschneidungen mit laufenden Sitzungen und offenen PRs und startet dann. Teilweise vorhanden: `x-overlap`, `x-tasks`, `x-dispatch`.
6. **Bilanz pro Sitzung.** Was kam heraus: PR gemergt, live, zurückgerollt? Was hat es gekostet? So entsteht die Kennzahl „Kosten pro gelieferter Änderung“. Teilweise vorhanden: `claude-quality`, `x-cost-per-pr`.
7. **Limit-Planer.** Nutzung über alle Claude-Konten, eine Prognose, wann ein Limit erreicht ist, und Vorschläge zum Modellwechsel. Teilweise vorhanden: Claude-Nutzung in der App, `x-opus-saver`.

### Stufe 3: Später

8. **Weitere Agenten gleichwertig:** Codex, Gemini CLI und andere im selben Leitstand.
9. **Team-Leitstand:** Wer lässt welche Agenten auf welche Repos los, mit gemeinsamen Regeln. Baut auf dem vorhandenen Team-Modus auf.
10. **Rezepte teilen:** Bewährte Abläufe (Hooks, Regeln, Routinen) als Paket exportieren und mit einem Klick bei anderen einrichten.
11. **Linux- und Windows-App:** Die CLI läuft dort schon, die Oberfläche noch nicht.

## Was wir nicht bauen

Anthropic baut Claude Code und die Desktop-App laufend aus. Was dort sowieso kommt, kostet uns nur Zeit und wird bald überflüssig.

**Nicht bauen:**
- Eine eigene Chat- oder Terminal-Oberfläche für eine einzelne Sitzung
- Eigene Agenten oder ein eigenes Modell
- Funktionen, die nur innerhalb einer Sitzung wirken (Planung, Gedächtnis, Code-Review einer Sitzung)
- „Claude“ im Produktnamen oder ein Auftritt, der nach Anthropic aussieht (Markenrecht)
- Persönliches im öffentlichen Repo (eigene Projekte und Anbindungen an private Apps)

**Unser Feld, das Anthropic voraussichtlich nicht besetzt:**
- Alles über viele Sitzungen, Konten und Repos hinweg
- Deploys, Hosting und Kosten über alle Anbieter
- Den Mac als Arbeitsplatz der Agenten: Last, Speicher, Prozesse
- Mehrere Agenten-Anbieter in einer Ansicht

## Fahrplan und Messung

**Reihenfolge:**
1. **Aufräumen:** Persönliches aus dem öffentlichen Repo nehmen, Extras von der Hauptansicht trennen, Namen festlegen und prüfen (Domain, GitHub, App Store, Homebrew).
2. **Stufe 1 bauen:** Startseite, Eingang „Wartet auf dich“, Einrichtung in fünf Minuten. Dazu eine neue Startseite im Netz und ein neues README.
3. **Veröffentlichen und messen**, erst dann Stufe 2.
4. **Stufe 2** in der Reihenfolge, die die Messung nahelegt.

**Woran wir Erfolg messen:**
- Zeit von der Installation bis zur ersten nützlichen Anzeige (Ziel: unter fünf Minuten)
- Anteil der Nutzer, die die App an fünf von sieben Tagen öffnen
- Erledigte Einträge im Eingang pro Tag
- Gesparte Build-Minuten und Tokens pro Nutzer
- GitHub-Sterne und Homebrew-Installationen

Messen nur mit Einwilligung und ohne Inhalte aus Repos oder Sitzungen.
