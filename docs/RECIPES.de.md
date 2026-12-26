# Rezepte

Kurze Antworten auf „wie mache ich …“, je ein paar Befehle zum Kopieren. Nichts hier startet einen Build, außer die Zeile sagt `--yes` oder nennt ein Projekt mit `deploys deploy`; mit `--dry-run` siehst du es vorher. `deploy` und `rollback` fragen im Terminal [y/N]; ohne Terminal (Cron, CI) ändern sie nichts, wenn `--yes` fehlt. Jeder Befehl steht in der [CLI-Übersicht](CLI.de.md).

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
deploys deploy mein-projekt --wait --yes                 # --yes: ohne Rückfrage, im Skript nötig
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

## Drei Setups, und was `changed` sagt

`~/.config/deploys/providers.json` sagt, welche Hosts gelesen werden. Schreib sie nicht von Hand: Das macht `deploys providers`. `deploys changed` liest nur. Die Projektnamen sind erfunden; im Repo `example/shop` wartet ein Commit.

**Nur Vercel.** Die Projekte ohne Git-Verbindung stehen in `vercel-repos.json`; `autodeploy-off` schreibt sie.

```bash
deploys providers disable render
```

```json
{ "enabled": ["vercel"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
vercel    shop-web  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

**Nur Render.** Außer dem Schlüssel (`pbpaste | deploys render set-key`) braucht es keine Datei: Render selbst kennt Repo und Branch.

```bash
deploys providers disable vercel
```

```json
{ "enabled": ["render"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
render    shop-api  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

**Beide, aus einem Monorepo.** Drei Projekte bauen aus `example/shop`: `shop-web` (`apps/web`) und `shop-docs` (`apps/docs`) bei Vercel, `shop-api` (`apps/api`) bei Render. Der wartende Commit ändert nur `apps/web/page.tsx`.

```json
{ "enabled": ["vercel", "render"] }
```

```text
PLATFORM  PROJECT   WAITING   PRS    NEWEST COMMIT
vercel    shop-web  1 commit  0 PRs  Add the order page
1 project, 1 commit, 0 pull requests waiting.
```

`shop-docs` und `shop-api` fehlen in der Liste: Der Commit ändert nichts unter ihren Root-Ordnern. Es zählen die Ordner aller Projekte eines Repos, bei jedem eingeschalteten Host. Ein Pfad unter keinem davon ist gemeinsamer Code (ein Paket, die Lockdatei), darauf wartet jedes Projekt des Repos. `deploys explain shop-api` sagt, warum ein Projekt nicht wartet. Ein Befehl zu einem Projekt oder einem Host nimmt die Ordner der anderen Hosts aus deren letztem Lesen, wenn das weniger als einen Tag her ist; fehlt es, steht ein Projekt eher in der Liste, als dass es fehlt.
