# Deploy Center – Ideen, Runde 33 (App und CLI)

Folgerunde zu `IDEEN-23-control.md` und `IDEEN-16.md`: was beim Bauen von Verlauf, Ruhezeiten und `deploys shortcuts` auffiel.
Nichts davon startet einen Build, Deploy oder Rollback.
Status: **PR** = umgesetzt, **offen** = Idee bleibt für eine spätere Runde.

1. `deploys control history --days N`: nur Sitzungen, die in den letzten N Tagen endeten. Beleg: es gibt nur `--last`, eine Zahl von Sitzungen, keinen Zeitraum. Status: PR.
2. `deploys control history --csv` (auch mit `--summary`) für eine Tabelle. Beleg: `history` kennt nur Text und `--json`. Status: PR.
3. `deploys control history --summary` schließt mit einer Summenzeile (Sitzungen, Zeit, Werkzeugaufrufe, Fehlschläge). Beleg: die Ausgabe endet mit dem letzten Ordner. Status: PR.
4. `deploys control list --failed`: nur Sitzungen mit mindestens einem fehlgeschlagenen Werkzeugaufruf. Beleg: es gibt `--stuck` und `--waiting`, für `failures` keinen Filter. Status: PR.
5. Suche im Sitzungsfenster: `failed>N` neben `steps>N`. Beleg: die Suche kennt `steps>`, nicht die Fehlschläge. Status: offen.
6. Verlaufsblatt: Zeitraum wählen (7 Tage, 30 Tage, alles). Beleg: das Blatt zeigt immer die letzten 20 Sitzungen. Status: offen.
7. Verlaufsblatt: Summenzeile und „Als Markdown kopieren“. Beleg: das Blatt hat nur „Schließen“. Status: offen.
8. Sitzungsfenster: Hinweis „Mitteilungen still bis 07:00“, solange Ruhezeiten gelten. Beleg: während der Ruhe sieht man nicht, warum nichts kommt. Status: offen.
9. `deploys shortcuts --markdown`: Tabelle je Fenster, zum Einfügen in Doku oder Chat. Beleg: nur Text und `--json`. Status: PR.
10. ⌘/: Knopf „Kopieren“ (die gezeigte, auch gefilterte Liste als Markdown). Beleg: das Blatt hat nur „Fertig“. Status: offen.
