# Claude-Code-Sitzungen im Blick

> Gekürzte Fassung: Vollständig und maßgeblich ist die englische Seite [CLAUDE-WATCH.md](CLAUDE-WATCH.md).

Was die Claude-Code-Sitzungen auf diesem Mac verbrauchen und welche davon einen Blick brauchen. Alles hier liest nur die
lokalen Verläufe (`~/.claude/projects` oder `DEPLOYS_CLAUDE_PROJECTS`) und zeigt oder meldet: Nichts wird begrenzt,
gesperrt, beendet oder archiviert. Kein Nachrichtentext wird gezeigt oder gespeichert, nur Zahlen, Modelle, Ordner und Zeiten.

## Tokens und Kosten pro Sitzung

```bash
deploys claude-usage                 # die letzten 7 Tage: je Modell, Projekt, Tag und die teuersten Sitzungen
deploys claude-usage --today         # seit Mitternacht (die Tagessumme der Menüleiste)
deploys claude-usage --days 30 --project shop-web --top 5
deploys claude-usage --session 3f2a  # eine Sitzung (ihre ID oder deren Anfang)
deploys claude-usage --today --json
```

Jede Antwort von Claude trägt im Verlauf ihre Tokens: Eingabe, Ausgabe, Cache-Schreiben und Cache-Lesen. Eine Antwort
über mehrere Zeilen (Streaming) zählt einmal, Subagenten zählen zu ihrer Sitzung. Die Zahlen sind so aktuell wie die
Verläufe: Eine laufende Sitzung zeigt, was sie bisher verbraucht hat.

Die Kosten sind eine **Schätzung zu API-Listenpreisen** in USD je Million Tokens. Ein Claude-Abo rechnet nicht pro Token
ab: Lies sie als Gewicht einer Sitzung, nicht als Rechnung. Eigene Preise gehören nach
`~/.config/deploys/claude-prices.json` (der längste Schlüssel, mit dem die Modell-ID beginnt, gilt). Ein Modell ohne
Preis zeigt `-`.

- **Mac-App:** im Menü „Menüleiste zeigt“ → „Claude-Tokens heute“ zeigt die Tagessumme neben dem
  Symbol; das Menü hat eine Zeile mit Tokens und Schätzung.
- **MCP:** `deploys_claude_usage(days?, today?, project?, top?)`.

## Passt das Modell zur Aufgabe?

Deine Regel als Vorgabe: Haiku für Kleinkram (Nachschlagen, Formatieren, Statusabfragen, einfache Fixes), Sonnet für
normale Umsetzung, Opus für Architektur und schwere oder wiederholte Fehler. `deploys model-check` findet die Sitzungen,
die davon abweichen.

```bash
deploys model-check                  # heutige Sitzungen mit Hinweis: Opus zum Nachschlagen, Haiku, das viele Dateien ändert
deploys model-check --days 3 --all   # alle Sitzungen dreier Tage, auch die passenden
deploys model-check rule             # die geltende Regel
```

Gelesen wird der Hauptverlauf jeder Sitzung (Subagenten wählen ihr Modell selbst): das Modell der meisten Antworten, die
erste Nachricht (nur mit den Wörtern der Regel verglichen, nie gezeigt oder gespeichert), die Antworten, die Werkzeuge,
die geänderten Dateien und die fehlgeschlagenen Tool-Aufrufe. Daraus wird eine Größe: **hard** (ein Wort aus
`hardWords` wie Architektur, Migration, „schon wieder“, oder 6 fehlgeschlagene Aufrufe) → Opus, **large** (8 Dateien
oder 80 Antworten) → Sonnet, **small** (höchstens 2 Dateien und 25 Antworten, dazu ein Wort aus `smallWords` oder gar
keine Änderung) → Haiku, sonst **normal** → Sonnet.

Opus bei small, normal oder large und Haiku bei large oder hard sind ein **Hinweis** (`use sonnet`), Sonnet bei small
oder hard nur eine Notiz. Jeden Schlüssel kannst du in `~/.config/deploys/model-rule.json` ändern, der Rest behält
seine Vorgabe. Umgestellt wird nichts: Eine Sitzung wechselt ihr Modell selbst mit `/model`.
MCP: `deploys_model_check(days?, all?)`.

## Sitzungen, die sich im Kreis drehen

Eine Sitzung, die denselben roten Test immer wieder startet oder denselben Aufruf wiederholt, verbraucht Tokens und
Zeit, ohne voranzukommen. Deploy Center markiert sie:

```bash
deploys control loops                # alle Sitzungen, mit oder ohne Plugin: derselbe Fehler oder Aufruf 3-mal in 10 min
deploys control list                 # Plugin-Sitzungen: ↻ davor und eine Zeile „in circles: …“
deploys control list --loops         # nur diese; Exit 1, solange sich eine im Kreis dreht
deploys control alert                # eine Mitteilung je Schleife (watch --notify ruft es jede Runde)
```

Gezählt werden in den letzten 600 Zeilen jedes Verlaufs im Zeitfenster **derselbe Fehler** (als Fehler markierte
Tool-Ergebnisse mit gleichem Text, Zahlen und Leerzeichen zählen nicht) und **derselbe Aufruf** (gleicher Name, gleiche
Eingabe; Read, Grep, Glob und die To-do-Werkzeuge zählen nicht). Vorgabe: 3-mal (`DEPLOYS_CONTROL_LOOP_N`) in 10 Minuten
(`DEPLOYS_CONTROL_LOOP_MIN`). Die Mac-App zeigt den Hinweis in der Zeile der Sitzung, im Menü und als eine Mitteilung je
Schleife. Angehalten wird nichts; eine Kurskorrektur schickst du mit `deploys control send`.
MCP: `deploys_control_loops(n?, min?)` und `loop` in `deploys_control_list`.

## Zu lange Sitzungen

Eine Aufgabe, eine Sitzung, dann archivieren: Eine Sitzung, die immer weiterläuft, trägt einen riesigen Kontext in
jede Antwort und vermischt Aufgaben. `deploys long-sessions` nennt die, die archiviert und neu gestartet gehören:

```bash
deploys long-sessions                # Sitzungen der letzten zwei Tage über einer Grenze, mit Gründen
deploys long-sessions --all --json   # alle Sitzungen mit Kontext, Tokens, Antworten, Nachrichten, Aufgaben, Gründen
deploys long-sessions limits         # die geltenden Grenzen
```

Grenzen (Vorgabe): `contextMax` 200000 (Kontext der letzten Antwort), `tokensMax` 40000000, `answersMax` 400,
`promptsMax` 30 (getippte Nachrichten), `compactionsMax` 1, `branchesMax` 1 und `prsMax` 1 (mehr heißt: mehr als eine
Aufgabe), `taskGapMin` 45 (eine Nachricht ab 40 Zeichen nach so vielen ruhigen Minuten gilt als neue Aufgabe). Ändern
in `~/.config/deploys/long-sessions.json`. Der Rat ist immer derselbe: archivieren und mit kurzer Übergabe neu starten.
Archiviert oder beendet wird hier nichts. MCP: `deploys_long_sessions(days?, all?)`.

## Der Tagesbericht

```bash
deploys claude-report               # heute
deploys claude-report --yesterday   # gestern
deploys claude-report --push        # und die eine Zeile aufs Handy (deploys notify)
```

Er zeigt: Tokens und geschätzte Kosten je Modell (wie `deploys claude-usage`), die Pull Requests, die die Sitzungen an
dem Tag verlinkt haben, und wie viele davon gemergt sind (über `gh api`, höchstens 20; `--offline` lässt das weg), die
fehlgeschlagenen Builds aus dem Journal, wie lange Sitzungen auf dich gewartet haben (die Zeit zwischen dem letzten
Schritt und deiner nächsten Nachricht; eine Pause zählt höchstens 4 Stunden, eine Nacht ist kein Warten) und die 3
größten Verschwender: die Sitzungen nach Kosten, zuerst die mit Hinweis (Modell passt nicht zur Aufgabe, zu lang oder
mehrere Aufgaben, 20 Antworten oder mehr ohne geänderte Datei und ohne Pull Request).

`deploys morning` zeigt die Zeile von gestern („Claude Code yesterday: …“), `deploys digest` die Claude-Code-Tokens
seiner Tage. `--push` schickt die Zeile über `deploys notify` (Mac, `DEPLOYS_NOTIFY_CMD` und Push-Webhook, was
eingerichtet ist). Der Bericht startet, stoppt und archiviert nichts. MCP: `deploys_claude_report(yesterday?, offline?)`.
