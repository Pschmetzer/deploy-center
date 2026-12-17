# Rezepte

Kurze Antworten auf „wie mache ich …“, je ein paar Befehle zum Kopieren. Nichts hier startet einen Build, außer die Zeile sagt `--yes` oder nennt ein Projekt mit `deploys deploy`; mit `--dry-run` siehst du es vorher. Jeder Befehl steht in der [CLI-Übersicht](CLI.de.md).

## Ein Deploy am Tag, nur bei grünem CI

```bash
deploys plan --when-green                                # was rausginge und was es kostet
deploys schedule daily 17:30 --when-green --weekdays     # dann einmal am Tag, Montag bis Freitag
```

## Keine Deploys am Freitagnachmittag oder über die Feiertage

```bash
deploys freeze add fri 15:00 --reason "Wochenende"
deploys freeze add 2026-12-24 --reason "Feiertag"
deploys freeze                                           # was gesperrt ist und ob gerade gesperrt ist
```

## Was wartet, als Notiz fürs Team

```bash
deploys waiting --out waiting.md                         # Commits, Risiko und Pull-Requests je Projekt
deploys notes mein-projekt --format slack                # Release-Notes für ein Projekt
```

## Kann das raus?

```bash
deploys risk mein-projekt                                # grün, gelb oder rot, und warum
deploys explain mein-projekt                             # warum es als geändert zählt (oder nicht)
deploys rollback mein-projekt --dry-run                  # wohin ein Rollback ginge, bevor du ihn brauchst
```

## Ein Projekt ausliefern und prüfen

```bash
deploys deploy mein-projekt --dry-run                    # was starten würde
deploys deploy mein-projekt --wait
deploys verify mein-projekt --path /health               # rollt bei 5xx zurück, außer mit --no-rollback
```

## Die Adresse für die Prüfung nach dem Deploy finden

```bash
deploys health-paths mein-projekt                        # welche von /health, /healthz, /api/health … antwortet
```

## Etwas ist kaputt: zurück

```bash
deploys rollback mein-projekt --dry-run
deploys rollback mein-projekt
deploys rollback-prs mein-projekt                        # die Pull-Requests, die damit die Produktion verlassen
```

## Auto-Deploy ist irgendwo wieder an

```bash
deploys guard --dry-run                                  # wo ein Push wieder bauen würde
deploys guard schedule on                                # alle 30 Minuten prüfen und wieder ausschalten
```

## Nach Autofix aufräumen

```bash
deploys autofix-stale                                    # Fix-PRs, deren Projekt wieder grün ist, mit dem Befehl zum Schließen
```

## Was hat es gespart?

```bash
deploys simulate --days 30                               # vorher: ein Monat Auto-Deploy gegen ein Deploy am Tag
deploys ledger                                           # nachher: Builds und Geld, gespart seit dem Ausschalten
```

## Ist das Journal unversehrt?

```bash
deploys journal verify
deploys journal report --month 2026-11
```

## Zertifikate und Seiten-Checks

```bash
deploys certs --days 14
deploys site-check
```
