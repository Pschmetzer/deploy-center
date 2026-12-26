# Das Deploy-Journal

Die deutsche Fassung von [JOURNAL.md](JOURNAL.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Jeder Deploy, jedes Rollback und jeder Abbruch, den Deploy Center startet, steht in einem Journal auf deinem Mac, eine Zeile je Vorgang: Zeit, Plattform, Projekt, Ergebnis und ein Detail. Fehlertexte werden maskiert, bevor sie geschrieben werden. Das Journal verlässt den Mac nie.

Wo es liegt: in der Journal-Datei der App (unter Linux im Konfigurationsordner); `DEPLOYS_JOURNAL` zeigt der CLI eine andere Datei.

Zeilen, die `deploys` schreibt, sagen auch, wer den Befehl ausgeführt hat (`by`, siehe [TEAM.de.md](TEAM.de.md#wer-was-deployt-hat)).

## Weitere Ereignisse

Der Guard schaltet Auto-Deploy ab (`guard`), Ausnahmen werden erteilt und zurückgenommen (`allow`, `revoke`), fehlgeschlagene Builds gehen an Claude (`handover`), Einstellungen werden mit `deploys` geändert (`settings`: Provider, Zeitpläne von Guard und Autofix, `config import`): das steht in `events.jsonl` neben dem Journal. Nur `deploys timeline` liest die Datei und zeigt beides als einen Strom (`--result guard` behält eine Art). Sie gehört nicht zur Hash-Kette, wird nicht exportiert und behält die neuesten 2000 bis 4000 Zeilen. Was in der Mac-App ohne `deploys` umgestellt wird, steht nicht darin.

## Prüfen

```bash
deploys journal verify          # ist die Kette heil?
deploys journal verify --json
```

Jede Zeile trägt den SHA-256 der Zeile davor (`prevHash`). Eine geänderte oder entfernte Zeile zeigt sich als gebrochenes Glied, und der Befehl endet mit `1`. Die erste Zeile wird nicht geprüft, weil die App die Datei von vorn kürzt.

Wer die ganze Datei neu schreibt, kann auch die Kette neu schreiben. Damit das auffällt, bewahre den neuesten Hash woanders auf und prüfe ihn später:

```bash
deploys journal head                      # der Hash der neuesten Zeile: in eine Notiz, ein Ticket oder eine Mail
deploys journal verify --expect <hash>    # endet mit 1, wenn die Zeile mit diesem Hash fehlt
```

Zusammen mit der Prüfung der Kette deckt er die Zeilen bis zu diesem Hash ab. Spätere Zeilen deckt der nächste aufbewahrte Hash ab.

## Kurz halten

Die Mac-App verschiebt alte Zeilen selbst nach `journal-archive-JJJJ-MM.jsonl`. Wo nur die Kommandozeile läuft (Linux), geht das von Hand oder per cron:

```bash
deploys journal prune --before 2026-01-01 --dry-run   # wie viele Zeilen wandern würden
deploys journal prune --before 2026-01-01
```

Gelöscht wird nichts, `export`, `report` und `deploys audit` lesen die Archive mit, und die Kette geht von der letzten archivierten Zeile weiter.

## Exportieren

```bash
deploys journal export > journal.csv
deploys journal export --since 2026-11-01 --project my-shop > my-shop.csv
```

Die CSV hat die Spalten `time,platform,project,result,seconds,detail,note,sha,deploy_id,source,trigger,usd_estimate`; wo der Mac Dezimalzahlen mit Komma schreibt, trennt die App die Zellen mit `;`, damit eine Tabellenkalkulation sie so öffnet. Text, den eine Tabellenkalkulation als Formel lesen könnte (beginnt mit `=`, `+`, `-` oder `@`), bekommt ein `'` davor; das Öffnen der Datei führt also nichts aus. `trigger` sagt, was in der Mac-App den Deploy gestartet hat: `click`, `menubar`, `palette` oder `shortcut`; Einträge des Skripts nutzen dafür `source`.

## Sichern

```bash
deploys journal backup             # eine Kopie in backups/ im Konfigurationsordner, die 30 neuesten bleiben
deploys journal backup --keep 90 --dir /Volumes/Backup/deploys
```

Zuerst wird die Kette geprüft wie bei `journal verify`. Eine gebrochene Kette wird trotzdem kopiert (sie ist ein Beleg), mit `-broken` im Dateinamen; der Befehl sagt es und endet mit `1`. Ist das Journal gleich der neuesten Kopie, wird nichts geschrieben.

`deploys doctor --text` sagt, wie alt die neueste Kopie ist, und nennt sie nach 14 Tagen ein `FIX` (`DEPLOYS_BACKUP_DAYS`).

Eine Kopie zurückspielen:

```bash
deploys journal restore latest          # sagt, was sich ändert: Zeilen der Kopie, des Journals jetzt und wie viele wegfielen
deploys journal restore latest --yes    # sichert zuerst das Journal jetzt, dann tritt die Kopie an seine Stelle
```

Ein Name aus `backups/` oder ein Pfad geht auch. Die Kopie muss ein JSON-Objekt pro Zeile sein und ihre Kette muss halten; `--allow-broken` spielt auch eine gebrochene zurück.

## Ein Monatsbericht

```bash
deploys journal report                   # dieser Monat
deploys journal report --month 2026-10   # ein anderer Monat
```

Der Bericht ist Markdown: wie viele Einträge, eine Tabelle der Ergebnisse und eine der Projekte mit ihren Eintragszahlen. Ohne Einträge steht dort „Nothing in this month.“, ohne Journal „No journal yet.“ (englisch).

## Die Woche oder der Monat auf einen Blick

```bash
deploys report                 # die letzten 7 Tage
deploys report --month         # die letzten 30 Tage
deploys report --json          # für Skripte; --csv ist eine Zeile je Projekt
```

Der Bericht zählt Deploys und Fehler (mit Quote), die Build-Minuten (die gemessenen Sekunden der Builds, die liefen), die fünf langsamsten Builds und die Projekte, jeweils gegenüber der gleichen Spanne davor. Dazu kommt, was Auto-Deploy aus gespart hat: die Schätzung von `deploys ledger`, die GitHub und die Hosts fragt (`--no-savings` lässt sie weg).

In der Mac-App ist derselbe Bericht **Darstellung → Bericht …** (⌃⌘B): eine Woche oder ein Monat, als CSV (eine Zeile je Projekt) oder PDF exportiert. Er liest das Journal dieses Macs und das Spar-Ledger, das die App schon hat; nichts wird verschickt.

## Berichte auf dem iPhone

Die Berichtslogik der iPhone-App (`ios/App/WeeklyReport.swift`, `ReportExtras.swift`) baut denselben Bericht aus dem, was
die App bei den Hosts (und im Feed des Macs) liest, in der Zeitzone des Teams, damit alle dieselben Zahlen bekommen. Die
Ansicht zum Teilen kommt mit einer späteren Version; die Logik ist für sich getestet:

- Die Woche, der Monat oder das Quartal, oder eine beliebige Zahl von Tagen, gegenüber der gleichen Spanne davor. Die
  ersten Abschnitte sind die von `deploys report`, in derselben Reihenfolge (`scripts/check-report-sections.py` prüft
  es): Deploys, Failures, Build minutes, Rolled back, Saved, Slowest builds, Projects.
- Die vier DORA-Kennzahlen über alle Projekte, mit den Stufen von `deploys dora` (beide gegen
  `ios/Tests/fixtures/dora-bands` geprüft): eine Schätzung, keine Umfrage.
- Drei Vorlagen: *kurz* (Deploys und Fehler), *Management* (mit DORA und dem, was live ging, in einfachen Worten ohne
  Commit-Hashes), *technisch* (Build-Dauer p50/p90 nach nächstem Rang, Deploys außerhalb der Arbeitszeit, Notfall-Freigaben,
  Fehlerklassen). Eine Sparkline der Tage (▁▂▃▅▇) passt in einen Chat.
- Je Besitzer, Kostenstelle oder Konto; mit Namen ersetzt durch „Projekt A“, „Projekt B“ zum Weitergeben; als CSV.
- Ein Hygiene-Bericht mit Punktzahl, wie `deploys project-hygiene` (der Anteil der Projekte ohne Befund): seit 90 Tagen
  kein Deploy, kein Besitzer, Produktion ohne Freigabe, Branch nicht geschützt, öffentliche Previews älter als 30 Tage,
  und Schlüssel, die in 14 Tagen ablaufen.
- Der Kopf nennt, was der Bericht umfasst; der Fuß sagt, dass er auf dem iPhone entstand, mit welchem Stand und aus
  welcher Quelle. Der MDM-Schlüssel `reportRecipients` trägt ein, an wen er geht, und die Woche passt auch in einen gesprochenen Satz.

Siehe auch [CLI.de.md](CLI.de.md) und [TEAM.de.md](TEAM.de.md) (`deploys team journal`).
