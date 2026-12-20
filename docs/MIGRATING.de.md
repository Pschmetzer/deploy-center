# Von Auto-Deploy auf Deploys per Hand umsteigen

Die deutsche Fassung von [MIGRATING.md](MIGRATING.md). Verlinkte Seiten ohne eigene deutsche Fassung sind englisch.

Eine Checkliste für alle, bei denen heute „jeder Push deployt“ gilt und die künftig „ein Deploy am Tag, mit Absicht“ wollen. Für ein paar Projekte reicht ein Nachmittag. [SAFE-START.de.md](SAFE-START.de.md) ist die kurze Tour, diese Seite der Plan drumherum. Nichts startet von selbst einen Build: `deploys deploy-changed` listet ohne `--yes` nur auf, `deploys deploy <project>` startet seinen Build, sobald du es ausführst (mit `--dry-run` siehst du vorher, was starten würde), ebenso ein Klick in der App.

## 1. Herausfinden, was heute baut

```bash
deploys doctor --text            # Werkzeuge und Logins, mit der Lösung zu jedem Problem
deploys list                     # jedes Projekt, und ob ein Push es noch deployt
deploys triggers                 # Builds, die niemand von hier gestartet hat, Workflows, Blueprints
deploys simulate --days 30       # eine Schätzung: ein Monat Auto-Deploy gegen ein Deploy am Tag
```

`deploys triggers` überrascht am meisten. Das baut weiter, auch wenn Auto-Deploy aus ist, weil es die Git-Verbindung nicht braucht:

- ein GitHub-Actions-Workflow, der deployt (`vercel deploy`, ein Deploy-Hook per `curl`, `render deploy`),
- ein Deploy-Hook, den jemand in einen Webhook eingetragen hat (ein CMS, ein Cron-Dienst),
- ein Render-Blueprint mit Auto-Sync (`autoDeployTrigger: off` bei jedem Service in `render.yaml`),
- Vorschau-Builds für Pull Requests: bei Vercel enden sie mit der Git-Verbindung; prüfe, ob deine Render-Services eigene Vorschauen haben.

Entscheide für jeden: behalten, hinter einen Klick legen oder löschen.

## 2. Die Regel festlegen

Schreibt auf, was „ein Deploy" heißt, bevor jemand etwas ausschaltet:

- **Wann**: eine feste Uhrzeit am Tag (`deploys schedule daily 17:30 --weekdays`), oder per Hand, wenn ein Fix live muss. [SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md) behandelt Deploy-Fenster und Freezes.
- **Was**: nur Commits mit grüner CI (`--when-green`), und welche Projekte nie gebündelt werden (`hold`-Regeln, [CLI.md](CLI.md#rules)).
- **Wer**: Im Team-Modus bringt eine gemeinsame `deploy-center.json` dieselben Regeln auf jeden Mac; Beobachter dürfen nur ansehen ([TEAM.de.md](TEAM.de.md)).

## 3. Ausschalten, zuerst ein Projekt

Folge [SAFE-START.de.md](SAFE-START.de.md): ein Projekt, das ein paar Minuten veraltet sein darf, eine Vorschau, dann Produktion, dann einen Commit pushen und prüfen, dass kein Build startet. Erst dann `--all`. Alles wird festgehalten, damit es sich rückgängig machen lässt: Bei Vercel landen Repo und Branch zuerst in `~/.config/deploys/vercel-repos.json` ([AUTO-DEPLOY.de.md](AUTO-DEPLOY.de.md)).

## 4. Das tägliche Deploy einrichten

```bash
deploys deploy-changed                       # zeigt, was es deployen würde
deploys deploy-changed --when-green --yes    # Commits mit bestandener CI und Commits ohne Checks nach der Schonfrist (DEPLOYS_CI_GRACE, 90 s); wartet auf laufende Checks
deploys schedule daily 17:30 --weekdays --when-green
```

`deploys plan` zeigt dieselbe Liste mit einer Kostenschätzung. `--when-green` ist eine CLI-Option; brauchst du eine harte CI-Sperre, verlange zusätzlich Status-Checks im Branch-Schutz. In der App: die geänderten Projekte auswählen, die Commit-Nachrichten in der Bestätigung prüfen, **Deploy** drücken.

## 5. Sicherheitsnetze einschalten

- `deploys deploy my-project && deploys verify my-project --path /health` fragt die Seite nach einem Deploy und rollt zurück, wenn sie mit 5xx oder gar nicht antwortet. Nimm deinen echten Health-Pfad: mit `--path` zählt auch ein 4xx (ein fehlendes `/health`) als Fehler ([SAFE-DEPLOY.de.md](SAFE-DEPLOY.de.md)).
- `deploys guard schedule on` schaltet Auto-Deploy binnen 30 Minuten wieder aus, wenn jemand es einschaltet ([GUARD.de.md](GUARD.de.md)). Für ein paar Stunden Auto-Deploy mit Absicht: `deploys autodeploy allow vercel my-project 4`.
- `deploys journal verify` prüft das Journal darüber, was gestartet wurde ([JOURNAL.de.md](JOURNAL.de.md)).

## 6. Nach einer Woche

`deploys ledger` zeigt eine Schätzung der übersprungenen Builds und des gesparten Geldes seit dem Ausschalten ([SAVINGS.de.md](SAVINGS.de.md)). Muss ein Projekt schneller als einmal am Tag live, deploye es per Hand (`deploys deploy my-project`) oder erlaube ihm Auto-Deploy; du musst nicht ganz zurück.

## Zurück

Zuerst `deploys guard schedule off`, sonst schaltet der Wächter Auto-Deploy wieder aus.

```bash
deploys vercel autodeploy-on my-project   # verbindet Git wieder aus dem gemerkten Repo
deploys render autodeploy-on my-service   # Auto-Deploy „On Commit“
```

Nenne jedes Projekt einzeln. `--all` schaltet jeden Service ein, der aus ist, auch solche, die vorher manuell waren, und setzt Render-Services auf „On Commit“, auch wenn einer „After CI Checks Pass“ hatte. Bei Render-Blueprints entferne außerdem `autoDeployTrigger: off` aus `render.yaml` und synchronisiere, sonst schaltet der nächste Sync es wieder aus.

Behalte `~/.config/deploys/vercel-repos.json`, bis jedes Vercel-Projekt wieder verbunden ist. Was die anderen Hosts können: [providers/README.de.md](providers/README.de.md).

## Ein Projekt zu einem anderen Host umziehen

Eine Checkliste für den Umzug eines Projekts, etwa von Render zu Vercel. Deploy Center liest beide Hosts, du kannst also den alten live lassen, bis der neue sich bewährt hat. Nichts hier zieht etwas von selbst um.

1. **Erst vergleichen.** `deploys host-compare` stellt die Hosts für deine Projekte nebeneinander; `deploys cloud-fit` sagt, welcher Host zu dem passt, was ein Projekt ausführt.
2. **Aufschreiben, was der alte Host für dich tut:** `deploys env-age <projekt> --all` (die Namen der Variablen und wann sie sich geändert haben, nie ihre Werte), `deploys crons` (Cron-Jobs und geplante Funktionen), `deploys domains` (eigene Domains), `deploys triggers` (Deploy-Hooks und Workflows, die den alten Host aufrufen) und die Build-Einstellungen in `vercel.json`, `render.yaml` oder `netlify.toml`.
3. **Das Projekt beim neuen Host anlegen** mit demselben Branch und Wurzelordner, dort Auto-Deploy ausschalten (`deploys <host> off <projekt>`), die Variablen von Hand aus dem Dashboard des alten Hosts übertragen und den ersten Build dort mit `deploys deploy <host>:<projekt>` starten.
4. **Die neue Adresse prüfen, bevor die Domain umzieht:** `deploys site-check`, `deploys headers-check`, `deploys health-paths` und `deploys redirect-check` auf der neuen URL; `deploys compare` stellt die beiden Builds nebeneinander.
5. **Die Domain umziehen:** die DNS-TTL einen Tag vorher senken, dann den Eintrag auf den neuen Host zeigen lassen. `deploys dns-check` und `deploys tls-check` zeigen, wann die neue Antwort und das Zertifikat da sind.
6. **Umziehen, was den Host aufruft:** Deploy-Hooks in Workflows und CMS-Webhooks (wieder `deploys triggers`), Uptime-Checks, Adressen für `deploys verify`.
7. **Den alten eine Woche behalten**, für Pushes ausgeschaltet, als Weg zurück. Dann im Dashboard des alten Hosts löschen; `deploys idle` listet, was niemand mehr deployt.
