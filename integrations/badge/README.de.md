# Status-Badges

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Ein Deploy-Status-Badge in der README](https://deploycenter.app/de/anleitungen/deploy-status-badge-in-der-readme/).

Das Skript schreibt ein SVG je Projekt in einen Ordner:

```bash
integrations/badge/badge.sh badges/                  # jedes Projekt über deploys lesen
deploys vercel list --json > v.json && integrations/badge/badge.sh badges/ v.json
integrations/badge/badge.sh --lang de badges/        # deutsche Texte (auch DEPLOYS_LANG=de): live | 05.01.2027 · 4 Commits warten
```

Ein Badge lautet zum Beispiel `deploy | 2027-01-05 · 4 commits waiting` (das Datum des Live-Deploys in UTC: Die Datei wird
lange nach dem Schreiben gelesen). Es ist grün, wenn das Projekt aktuell ist, gelb, wenn Commits warten, rot, wenn der
neueste Build fehlgeschlagen ist, blau, während einer baut, und grau, wenn das Projekt nie deployt wurde oder sein Stand nicht lesbar war („unbekannt").
Das Alter ist das des Commits, der live ist. Bei Render setzt ein neuerer fehlgeschlagener Versuch es nicht zurück.

Neben jede `<name>.svg` kommt eine `<name>.json`, ein [shields.io-Endpoint](https://shields.io/badges/endpoint-badge) (`schemaVersion` 1:
Beschriftung, Text, Farbe). Liefere sie von einem beliebigen statischen Host aus, und eine README kann das Badge live zeigen:
`https://img.shields.io/endpoint?url=<Adresse der JSON>`.

Es gibt keinen Server. Committe die SVGs, leg sie auf einen statischen Host oder öffne sie lokal. Damit die Badges aktuell
bleiben, lass das Skript nach Zeitplan laufen: launchd auf einem Mac oder ein CI-Job mit dem Docker-Image. Projekte, die du
mit `deploys ignore` ausgelassen hast, bekommen trotzdem ein Badge. Filtere die Liste vorher, wenn du für sie keins willst.

## Badge „Deploys mit Absicht“

Für ein README, das sagen will, wie dieses Repo ausliefert, nicht seinen Zustand: ein festes Badge, ohne Skript,
ohne Server.

```markdown
[![deploys: on purpose](https://img.shields.io/badge/deploys-on%20purpose-2ea44f)](https://deploycenter.app)
```

Es ist ein einfaches shields.io-Badge; Wörter (`by%20hand`, `when%20green`) und Farbe lassen sich frei tauschen.

## Badges über den ganzen Zeitraum

[`stats.sh`](stats.sh) schreibt drei weitere Badges, nicht je Projekt: die **Fehlerquote**, die **geschätzte Ersparnis** und
die **Zeit des letzten Deploys**. Jedes ist ein SVG mit einer shields.io-Endpoint-JSON daneben, wie oben.

```bash
integrations/badge/stats.sh badges/                  # die letzten 30 Tage: failure-rate, savings, last-deploy
integrations/badge/stats.sh badges/ --days 7         # ein anderer Zeitraum (1 bis 365)
integrations/badge/stats.sh badges/ --project web    # nur die Fehlerquote eines Projekts
integrations/badge/stats.sh badges/ --no-savings     # das Ersparnis-Badge weglassen (es fragt GitHub über deploys ledger)
integrations/badge/stats.sh badges/ --digest d.json --list l.json   # gespeicherte JSON statt der CLI
```

| Badge | Lautet zum Beispiel | Farben |
|---|---|---|
| `failure-rate` | `failure rate \| 10 % (1 of 10, 30 d)` | grün bis 5 %, gelb bis 15 %, rot darüber (`isError` für shields.io), grau ohne Deploy im Zeitraum |
| `savings` | `saved (estimate) \| ~$12.40 saved` (oder `42 builds skipped`, wenn kein Preis gesetzt ist) | grün mit Ersparnis, grau ohne oder wenn unbekannt |
| `last-deploy` | `last deploy \| 2027-01-05 14:32 UTC` | grün bis 7 Tage, gelb bis 30, grau bei älter oder nie |

Die Fehlerquote ist fehlgeschlagen / (Deploys + fehlgeschlagen) aus `deploys digest --json`. Die Ersparnis ist die Schätzung von
`deploys ledger`: Builds, die nicht gelaufen sind, seit Auto-Deploy aus ist, nicht nur im Zeitraum. Der letzte Deploy ist die
neueste Live-Zeit über alle Projekte, als Datum in UTC, weil die Datei lange nach dem Schreiben gelesen wird. Liefert die CLI
keinen Digest, wird nichts geschrieben, und der Exit-Code ist 1. Nichts wird deployt; die Dateien gehen auf einen beliebigen
statischen Host, wie oben.
