# Claude-Code-Sitzungen im Blick

Was die Claude-Code-Sitzungen auf diesem Mac verbrauchen und welche davon einen Blick brauchen. Alles hier liest nur die
lokalen Verläufe (`~/.claude/projects` oder `DEPLOYS_CLAUDE_PROJECTS`) und zeigt oder meldet: Nichts wird begrenzt,
gesperrt, beendet oder archiviert. Kein Nachrichtentext wird gezeigt oder gespeichert, nur Zahlen, Modelle, Ordner und Zeiten.

Englisch: [CLAUDE-WATCH.md](CLAUDE-WATCH.md)

## Tokens und Kosten pro Sitzung

```bash
deploys claude-usage                 # die letzten 7 Tage: je Modell, Projekt, Tag und die teuersten Sitzungen
deploys claude-usage --today         # seit Mitternacht (die Tagessumme der Menüleiste)
deploys claude-usage --days 30 --project shop-web --top 5
deploys claude-usage --session 3f2a  # eine Sitzung (ihre ID oder deren Anfang)
deploys claude-usage --today --json  # {days, from, to, priced, answers, total, byDay, byModel, byProject, sessions}
```

Jede Antwort von Claude trägt im Verlauf ihre Tokens: Eingabe, Ausgabe, Cache-Schreiben und Cache-Lesen. Eine Antwort
über mehrere Zeilen (Streaming) zählt einmal, Subagenten zählen zu ihrer Sitzung. Die Zahlen sind so aktuell wie die
Verläufe: Eine laufende Sitzung zeigt, was sie bisher verbraucht hat.

Die Kosten sind eine **Schätzung zu API-Listenpreisen** in USD je Million Tokens. Ein Claude-Abo rechnet nicht pro Token
ab: Lies sie als Gewicht einer Sitzung, nicht als Rechnung. Die eingebaute Tabelle kennt die aktuellen Opus-, Sonnet-,
Haiku- und Fable-Modelle und nimmt für andere die Familie. Eigene Preise gehören nach
`~/.config/deploys/claude-prices.json`; der längste Schlüssel, mit dem die Modell-ID beginnt, gilt:

```json
{ "claude-opus-5-5": { "in": 4, "out": 20, "cacheWrite": 5, "cacheRead": 0.2 } }
```

Ein Modell ohne Preis zeigt `-`, und `priced` ist im JSON `false`.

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
deploys model-check --json           # {rule, hints, sessions: [{session, project, model, size, why, verdict, suggest, ...}]}
```

Gelesen wird der Hauptverlauf jeder Sitzung (Subagenten wählen ihr Modell selbst): das Modell der meisten Antworten, die
erste Nachricht (nur mit den Wörtern der Regel verglichen, nie gezeigt oder gespeichert), die Antworten, die Werkzeuge,
die geänderten Dateien und die fehlgeschlagenen Tool-Aufrufe. Daraus wird eine Größe:

| Größe | Wann | Passt |
| --- | --- | --- |
| hard | die erste Nachricht enthält ein Wort aus `hardWords` (Architektur, Migration, Security, „schon wieder“ …) oder `hardMinErrors` (6) Tool-Aufrufe schlugen fehl | Opus |
| large | `largeMinFiles` (8) geänderte Dateien oder `largeMinAnswers` (80) Antworten | Sonnet |
| small | höchstens `smallMaxFiles` (2) Dateien und `smallMaxAnswers` (25) Antworten, dazu ein Wort aus `smallWords` oder gar keine Änderung | Haiku |
| normal | alles andere | Sonnet |

Opus bei small, normal oder large und Haiku bei large oder hard sind ein **Hinweis** (`use …`, mit dem Modell, das zur
Größe passt); Sonnet bei small (`maybe haiku`) und bei hard (`maybe opus`) ist nur eine Notiz. Jeden Schlüssel kannst du
in `~/.config/deploys/model-rule.json` ändern, die anderen behalten ihre Vorgabe:

```json
{ "large": "opus", "smallWords": ["look up", "format", "status"], "hardMinErrors": 4 }
```

Umgestellt wird nichts: Eine Sitzung wechselt ihr Modell selbst mit `/model`. MCP: `deploys_model_check(days?, all?)`.

## Sitzungen, die sich im Kreis drehen

Eine Sitzung, die denselben roten Test immer wieder startet oder denselben Aufruf wiederholt, verbraucht Tokens und
Zeit, ohne voranzukommen. Deploy Center markiert sie:

```bash
deploys control loops                # alle Sitzungen, mit oder ohne Plugin: derselbe Fehler oder Aufruf 3-mal in 10 min
deploys control loops --n 4 --min 30 # strenger oder großzügiger
deploys control list                 # Plugin-Sitzungen: ↻ davor und eine Zeile „in circles: …“
deploys control list --loops         # nur diese; Exit 1, solange sich eine im Kreis dreht
deploys control alert                # eine Mitteilung je Schleife (watch --notify ruft es jede Runde)
```

Gelesen werden die letzten 600 Zeilen jedes Verlaufs, der im Zeitfenster geschrieben wurde (ohne Subagenten), und
gezählt wird:

- **derselbe Fehler**: als Fehler markierte Tool-Ergebnisse mit gleichem Text, Zahlen und Leerzeichen ausgenommen
  (`expected 200 got 501` und `… got 502` sind ein Fehler);
- **derselbe Aufruf**: Tool-Aufrufe mit gleichem Namen und gleicher Eingabe. Read, Grep, Glob und die To-do-Werkzeuge
  zählen nicht: Dreimal dieselbe Datei zu lesen ist keine Schleife.

Vorgabe sind 3-mal (`DEPLOYS_CONTROL_LOOP_N`) in 10 Minuten (`DEPLOYS_CONTROL_LOOP_MIN`). Was wiederkam, wird auf 100
Zeichen gekürzt, Schlüssel werden maskiert. Die Mac-App zeigt den Hinweis in der Zeile der Sitzung, im Menü und als eine
Mitteilung je Schleife (Ruhezeiten und stummgeschaltete Sitzungen wie bei hängenden). Angehalten wird nichts; eine
Kurskorrektur schickst du mit `deploys control send <session> "stop and rethink"`. Das ist getrennt von `control nudge`,
das nur handelt, wenn du mit `--yes` darum bittest. MCP: `deploys_control_loops(n?, min?)` und `loop` in
`deploys_control_list`.

## Zu lange Sitzungen

Eine Aufgabe, eine Sitzung, dann archivieren: Eine Sitzung, die immer weiterläuft, trägt einen riesigen Kontext in
jede Antwort und vermischt Aufgaben. `deploys long-sessions` nennt die, die archiviert und neu gestartet gehören:

```bash
deploys long-sessions                # Sitzungen der letzten zwei Tage über einer Grenze, mit Gründen
deploys long-sessions --all --json   # alle Sitzungen mit Kontext, Tokens, Antworten, Nachrichten, Aufgaben, Gründen
deploys long-sessions limits         # die geltenden Grenzen
```

| Grenze | Vorgabe | Zählt |
| --- | --- | --- |
| `contextMax` | 200000 | den Kontext der letzten Antwort (Eingabe, Cache-Lesen und -Schreiben) |
| `tokensMax` | 40000000 | alle Tokens der Sitzung |
| `answersMax` | 400 | Antworten von Claude |
| `promptsMax` | 30 | von dir getippte Nachrichten (Tool-Ergebnisse zählen nicht) |
| `compactionsMax` | 1 | wie oft sie komprimiert wurde |
| `branchesMax` | 1 | Git-Branches, auf denen sie lief: mehr ist mehr als eine Aufgabe |
| `prsMax` | 1 | verlinkte Pull Requests |
| `taskGapMin` | 45 | eine Nachricht ab 40 Zeichen nach so vielen ruhigen Minuten gilt als neue Aufgabe |

Ändern kannst du jede davon in `~/.config/deploys/long-sessions.json` (`{"contextMax": 300000}`). Der Rat ist immer
derselbe: archivieren und mit kurzer Übergabe eine neue Sitzung starten. Archiviert oder beendet wird hier nichts.
MCP: `deploys_long_sessions(days?, all?)`.

## Der Tagesbericht

```bash
deploys claude-report               # heute
deploys claude-report --yesterday   # gestern
deploys claude-report --push        # und die eine Zeile aufs Handy (deploys notify)
```

```
Claude Code, today (2027-01-05)
  Sessions: 2, 6k tokens, $0.06 (estimate, API list prices)
  Models: claude-opus-5-5 5k ($0.05), claude-sonnet-5-5 1k ($0.01)
  Pull requests: 2 linked, 1 merged
  Failed builds: 1
    shop (vercel): Build failed
  Waited for you: 4 h 30 min
  Top wasters:
    1. shop s1-opus  $0.05  5k tokens  claude-opus-5-5
       Opus for a small task (the task names "status"): Haiku would do
Only a report: nothing was stopped, switched or archived.
```

| Zeile | Woher |
| --- | --- |
| Tokens, Kosten, Modelle | dieselbe Auswertung wie `deploys claude-usage` (Schätzung zu API-Listenpreisen) |
| Pull Requests | die Pull Requests, die die Sitzungen an dem Tag verlinkt haben; ob sie gemergt sind, wird über `gh api` gefragt (höchstens 20; `--offline` lässt das weg) |
| Fehlgeschlagene Builds | die Journalzeilen des Tages mit dem Ergebnis `failed` |
| Auf dich gewartet | die Zeit zwischen dem letzten Schritt einer Sitzung und deiner nächsten Nachricht; eine Pause zählt höchstens 4 Stunden, eine Nacht ist kein Warten |
| Größte Verschwender | die Sitzungen des Tages nach Kosten; zuerst die mit Hinweis: Modell passt nicht zur Aufgabe (`model-check`), zu lang oder mehrere Aufgaben (`long-sessions`), 20 Antworten oder mehr ohne geänderte Datei und ohne Pull Request |

`deploys morning` ergänzt die Zeile von gestern („Claude Code yesterday: …“), `deploys digest` die Claude-Code-Tokens
seiner Tage. `--push` schickt die Zeile über `deploys notify` (den Mac, `DEPLOYS_NOTIFY_CMD` und den Push-Webhook, was
eingerichtet ist). Der Bericht startet, stoppt und archiviert nichts. MCP: `deploys_claude_report(yesterday?, offline?)`.

Die Tests nutzen erfundene Verläufe (`DEPLOYS_CLAUDE_PROJECTS`) und eine feste Uhr (`DEPLOYS_CLAUDE_USAGE_NOW`, für Schleifen
`DEPLOYS_CONTROL_LOOP_NOW`, Epochensekunden).
