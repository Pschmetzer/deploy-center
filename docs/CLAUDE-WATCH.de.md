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
