# Repo-Pflege

> Gekürzte Fassung: Nicht jeder Abschnitt von [REPOS.md](REPOS.md) ist übersetzt. Vollständig und maßgeblich ist die englische Seite.

Wenn Claude-Code-Sessions in Worktrees oder in der Cloud arbeiten und über Pull Requests mergen, bleibt der
Haupt-Checkout eines Projekts auf dem Branch stehen, auf dem er zuletzt war. Ein paar Tage später liegt er Hunderte
Commits hinter `origin/main`, alte Branches sammeln sich, ebenso Worktrees, die niemand mehr nutzt. `deploys repos`
zieht diese Checkouts wieder auf den Stand von origin, und zwar nur dort, wo dabei nichts verloren gehen kann.

Kürzer und mit Beispielen: [Lokale Checkouts auf origin/main halten und liegengebliebene Arbeit retten](https://deploycenter.app/de/anleitungen/checkouts-auf-origin-main-halten-und-arbeit-retten/).

English: [REPOS.md](REPOS.md)

## Im Terminal

```bash
deploys repos status            # fetch, dann Stand je Checkout und was ein sync täte; nichts ändert sich
deploys repos sync --yes        # ausführen (ohne --yes: derselbe Bericht wie status)
deploys repos status --only needs-hand   # nur einen Stand zeigen (auch --name <repo>: nur dieser Checkout)
deploys repos unpushed          # Branches, Stashes, losgelöste Checkouts: auf keinem Remote, nicht gemergt
deploys repos last --json       # das letzte Ergebnis, ohne git und Netz (App und MCP-Server lesen es)
deploys repos schedule on       # alle 30 Minuten und beim Anmelden, mit niedriger Priorität (LaunchAgent)
deploys repos schedule off
```

## Was mit einem Checkout passiert

Nach `git fetch origin` (alte Remote-Branches werden erst gelöscht, wenn `sync` entschieden hat; so bleibt ein auf origin gelöschter Branch als vollständig gepusht erkennbar):

| Der Checkout | Was passiert |
| --- | --- |
| keine Änderungen, auf `main` und zurück | `git merge --ff-only origin/main` (nie ein Merge-Commit) |
| keine Änderungen, auf einem gemergten Branch | zurück auf `main`, fast-forward, der Branch wird gelöscht |
| keine Änderungen, Branch auf origin gelöscht, jeder Commit war gepusht | zurück auf `main`, fast-forward; der Branch bleibt |
| keine Änderungen, neuer Branch noch ohne Commit | bleibt, wie er ist, auch wenn `main` schon weiter ist |
| keine Änderungen, Branch mit eigenen Commits | wird gemeldet (wie weit vor und zurück); nichts ändert sich |
| ungespeicherte Änderungen, neue Dateien, ein Konflikt, ein laufender Merge, Rebase oder Cherry-Pick | **nie angefasst**, steht unter „Braucht dich“ |
| lokaler `main` mit Commits, die nicht auf origin sind | es wird nicht dorthin gewechselt, steht unter „Braucht dich“ |

Ein Branch gilt als gemergt, wenn seine Commits in `origin/main` sind, wenn ein Merge dorthin nichts ändern würde
(Squash-Merge) oder wenn `gh` einen gemergten Pull Request zeigt, dessen Kopf genau dieser Commit ist. Der Commit des
gelöschten Branches steht im Ergebnis und im Journal: `git branch <name> <commit>` holt ihn zurück.

Ein Checkout bleibt außerdem unberührt, wenn der Fetch scheiterte, wenn er in der letzten Stunde benutzt wurde oder ein Prozess oder eine
Claude-Session ihren Ordner darin hat (Worktrees unter `.claude/worktrees` zählen nicht; der Wechsel wartet auf einen
späteren Lauf) und wenn die Aktualisierung eine ignorierte Datei wie eine lokale `.env`
überschreiben würde, die der neue Commit enthält. Git-Hooks sind dabei aus, ein Hintergrundlauf startet also nie
`npm install`.

Verknüpfte Worktrees: `git worktree prune`, dann wird ein Worktree ohne Änderungen, einen Tag unbenutzt, ohne Prozess
darin und mit gemergtem Branch per `git worktree remove` (ohne `--force`) entfernt und sein Branch gelöscht. Worktrees
unter `.claude/worktrees` überlässt es der Claude-App. Den Speicher alter Worktrees gibt `deploys clean` frei.

## Welche Repos

`repos.json` im Konfigurationsordner (optional):

```json
{"roots": ["~/Code"], "repos": ["~/anderes/projekt"], "skip": ["ein-repo", "archiv-*"], "depth": 2}
```

Ohne sie die `roots` aus `clean.json`, ohne die `~/Documents/Claude`. Ein Repo ist ein Ordner direkt unter einer
Wurzel mit einem `.git`-Ordner; ein verknüpfter Worktree gehört zu seinem Haupt-Checkout.
`"depth": 2` (bis 4) sucht auch eine Ordnerebene tiefer (`~/Code/org/repo`); `skip` nimmt Namen, Pfade und Muster.

## In der App und für Claude

Deploy-Menü → **Repo-Pflege …**: jeder Checkout mit Branch und Rückstand, die, die dich brauchen, oben, ein Knopf
**Jetzt pflegen** und der Schalter für den Zeitplan. Das MCP-Werkzeug `deploys_repos` liefert das letzte Ergebnis (nur
lesend); `refresh: true` lässt vorher `deploys repos status` laufen.

## Liegengebliebene Arbeit retten

```bash
deploys repos stranded [--json]          # Ordner mit nicht committeten Änderungen oder Commits auf keinem Remote (nur lesen)
deploys repos stranded --cached --json   # das letzte Ergebnis, ohne git
deploys repos rescue <ordner>            # was eine Rettung tun würde
deploys repos rescue <ordner> --yes      # ausführen: neuer Branch rescue/<ordner>-<zeit> und eine Entwurfs-PR
```

`deploys repos stranded` listet Ordner (auch `.claude/worktrees`) mit nicht committeten Änderungen oder Commits, die
auf keinem Remote sind, zuerst die aus archivierten Sitzungen. `deploys repos rescue <ordner> --yes` schiebt sie auf
einen neuen Branch `rescue/<ordner>-<zeit>` und öffnet eine Entwurfs-PR; der Ordner selbst bleibt unverändert.
Abgelehnt wird bei Geheimnissen (`.env`, Schlüssel, Tokens), Dateien über 5 MB, mehr als 300 Dateien oder einem
verschachtelten Repo. Bei einem öffentlichen Repo sagt er das, denn ein Push veröffentlicht die Arbeit; dieselben Änderungen
werden nur einmal gerettet, und jede Rettung steht im Journal. In der Menüleiste: „Liegengebliebene Arbeit“ (stündlich
geprüft), ein Klick zeigt, was gepusht würde, und fragt vorher. Ein neuer Ordner aus einer archivierten Sitzung meldet
sich per Mitteilung; der erste Scan bleibt still.

### Automatisch

`deploys repos rescue schedule on` schaltet es ein (stündlich, ein LaunchAgent), `deploys repos rescue --auto`
zeigt vorher, was passieren würde. Gerettet werden ohne Rückfrage nur Ordner aus archivierten Sitzungen oder solche, die
24 Stunden unberührt sind; nie ein Ordner, in dem eine laufende Sitzung arbeitet (auch `claude agents --json`), nie ein
öffentliches Repo (das hieße veröffentlichen: von Hand retten oder `"public": true`), höchstens 3 pro Lauf und 10 pro
Tag. Direkt vor jedem Push fragt er erneut, welche Sessions laufen und ob das Repo noch privat ist; antwortet `claude agents --json` nicht, tut der Lauf (und das tägliche Aufräumen) nichts. Einstellungen in `rescue.json`: `{"auto":true,"perRun":3,"perDay":10,"idleHours":24,"public":false}`.

Grenzwerte per Umgebungsvariable: `DEPLOYS_STRANDED_MAX_FILES` (300), `DEPLOYS_STRANDED_MAX_KB` (5120) und `DEPLOYS_STRANDED_RECENT_MIN` (60: die Minuten, die ein Ordner unberührt sein muss). Mit `--json` ist eine Ablehnung eine Antwort (Exit 0, `"state": "refused"`).

## Tägliches Aufräumen

`deploys repos clean` zeigt, was gehen würde und wie viel Platz das frei macht; `--yes` macht es,
`deploys repos clean schedule on` täglich um 04:00. Zuerst läuft die automatische Rettung (wenn sie an ist). Dann
gehen Worktrees (auch unter `.claude/worktrees`), deren Branch in `origin/main` gemergt oder auf origin gelöscht ist, ohne
Änderungen, ohne ungepushte Commits, ohne laufende oder offene Sitzung und einen Tag unberührt; gemergte lokale Branches,
die kein Worktree nutzt, werden gelöscht; am Ende `git worktree prune`. Ein Ordner mit Änderungen wird nie entfernt,
ob gerettet oder nicht. Alles steht im Journal; Namen und Commits gelöschter Branches stehen in
`repos-clean-branches.log` (`git branch <name> <commit>` holt einen zurück), das Ergebnis in `repos-clean-last.json`.
