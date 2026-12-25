# Docker-Image

Die deutsche Fassung von [README.md](README.md).

Eine Anleitung mit Beispielen: [Deploy-Berichte mit Docker auf einem Server](https://deploycenter.app/de/anleitungen/deploy-berichte-mit-docker-auf-einem-server/).

Das Image enthält die CLI `deploys` und was sie unter Linux braucht: bash, jq, curl, git, gh, `column` und eine fest
eingestellte Version der Vercel-CLI.

```bash
docker build -f integrations/docker/Dockerfile -t deploys .          # aus dem Stammordner des Repos
docker run --rm -e VERCEL_TOKEN -e RENDER_API_KEY -e GH_TOKEN \
  -v "$PWD/deploys-config:/config" deploys changed --json
```

- Schlüssel kommen aus der Umgebung. Keiner wird ins Image geschrieben.
- `/config` ist der Einstellungsordner (`DEPLOYS_CONFIG`). Leg deine `vercel-repos.json` dorthin, kopiert aus
  `~/.config/deploys/`.
- Das Image läuft als der Benutzer `node` ohne besondere Rechte. Ohne Argumente führt es `deploys doctor` aus.
  Ein auf `/config` eingehängter Ordner behält seinen Besitzer vom Host, also darf `node` vielleicht nicht hineinschreiben
  (`deploys ignore`, ein gemerktes Team). Dann lauf als dein eigener Benutzer:
  `docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/deploys-config:/config" …`.
- Nur `deploys`, `providers/`, `lib/` und das Healthcheck-Skript gehen in den Build (`Dockerfile.dockerignore`), nicht das
  ganze Repository.
- Eine andere Version der Vercel-CLI: `--build-arg VERCEL_CLI_VERSION=…`.
- **Ein kleineres Image**, wenn du Vercel nicht nutzt: `--build-arg WITH_VERCEL=0` lässt die Vercel-CLI und Node weg;
  die Basis ist dann schlichtes Debian. Das ist etwa die halbe Größe. Render, Netlify und die anderen Hosts brauchen nur curl; ein Vercel-Befehl sagt dann, dass `vercel`
  fehlt.

## Healthcheck

Das Image hat einen `HEALTHCHECK` (alle 60 s). [`healthcheck.sh`](healthcheck.sh) prüft, dass `deploys --version` antwortet,
dass `jq` und `curl` da sind und dass der Ordner `providers` die Hosts enthält. Es fragt nie das Netz: Ein Host, der ausfällt,
darf den Container nicht in einer Schleife neu starten lassen. `docker inspect --format '{{json .State.Health}}' <container>`
zeigt die letzte Antwort, zum Beispiel `unhealthy: the scheduler's last heartbeat is 600 s old (more than 300)`. Ein einmaliges
`docker run` ist vorbei, bevor das zählt; die Prüfung ist für einen Container, der läuft.

## Cron-Variante

[`Dockerfile.cron`](Dockerfile.cron) ist das CLI-Image plus ein kleiner Zeitplaner ([`scheduler.sh`](scheduler.sh)) und die
Skripte für Statusseite, Badges, Bericht und Benachrichtigung. Es führt nur lesende Jobs aus `/config/jobs.conf` aus und
**kann nicht deployen**: Ein Job ist einer von
`deploys <changed|status|plan|list|digest|notes|history|risk|doctor|explain|ledger|simulate|metrics|costs|window|freeze>`,
`statuspage`, `badges`, `badge-stats`, `report` oder `notify` (schickt die tägliche Zusammenfassung, `--digest` oder `--ask` an
`DEPLOYS_NOTIFY_URL`; eine Nachricht, nie ein Deploy). Eine Zeile mit `--yes`, oder `deploys deploy`, `rollback` oder etwas
anderes, wird beim Lesen der Datei abgelehnt, bevor irgendein Job läuft.

```bash
docker build -f integrations/docker/Dockerfile -t deploys .            # aus dem Stammordner des Repos
docker build -f integrations/docker/Dockerfile.cron -t deploys-cron .
cp integrations/docker/jobs.example.conf deploys-config/jobs.conf     # dann anpassen
docker run -d --name deploys-cron -e VERCEL_TOKEN -e RENDER_API_KEY -e GH_TOKEN \
  -v "$PWD/deploys-config:/config" -v "$PWD/deploys-data:/data" deploys-cron
```

```text
every 30m out=/data/changed.json deploys changed --json
every 6h  statuspage --config /config/statuspage.json --out /data/status
daily 06:10 badge-stats /data/badges --days 30
weekly mon 07:30 report --out /data/reports --period week
```

Jobs mit `daily` und `weekly` merken sich den Tag ihres letzten Laufs in `scheduler-last` im Einstellungsordner
(`DEPLOYS_SCHEDULER_STATE` für eine andere Datei), also führt ein Neustart nach ihrer Zeit sie nicht noch einmal aus.

Ein Job beginnt mit `every 30m|6h|1d`, `daily HH:MM` oder `weekly mon HH:MM` (UTC oder die Zone in `DEPLOYS_TZ`, z. B. `Europe/Berlin`), dann optional `out=DATEI` (die Ausgabe wird
dorthin geschrieben, atomar), dann der Job. Wörter werden an Leerzeichen getrennt: keine Anführungszeichen, Pipes oder
Umleitungen. Jobs mit `every` laufen beim Start und danach jeweils nach dieser Zeit; Jobs mit `daily` und `weekly` laufen
einmal ab ihrer Minute. Ein fehlgeschlagener Job wird protokolliert und zu seiner nächsten Zeit wieder versucht; ein Job, der
länger als `DEPLOYS_JOB_TIMEOUT` Sekunden (600) läuft, wird gestoppt. Das Protokoll geht an `docker logs`, ohne einen Schlüssel
darin. `docker run … deploys-cron --check` liest die Datei und gibt den Plan aus; `--once` führt jeden Job jetzt aus und endet.

Jobs lesen nur: Jeder läuft mit `DEPLOYS_READONLY=1`, und ein Schalter oder Unterbefehl, der etwas ändert, wird beim Lesen der
Datei abgelehnt (`freeze clear`, `doctor --fix`, `digest --post`). `docker stop` beendet den Zeitplaner sofort (Exit 143) und
nimmt den laufenden Job und seine halb geschriebene Ausgabe mit. Der Herzschlag kommt von einem eigenen Taktgeber, also macht
ein Job, der Minuten läuft, den Container nicht „unhealthy“.

| Variable | Bedeutung |
| --- | --- |
| `DEPLOYS_JOBS` | die Zeitplan-Datei (Standard `/config/jobs.conf`) |
| `DEPLOYS_JOB_TIMEOUT` | Sekunden, die ein Job laufen darf (Standard 600) |
| `DEPLOYS_INTEGRATIONS` | wo die Integrationen liegen (Standard `/opt/deploy-center/integrations`) |
| `DEPLOYS_DIR` | der Ordner mit `providers/` (setzt das Image) |
| `DEPLOYS_HEARTBEAT_FILE` | die Herzschlag-Datei (Standard `/tmp/scheduler.heartbeat`) |
| `DEPLOYS_HEARTBEAT_MAX` | wie alt der Herzschlag für den Healthcheck sein darf, in Sekunden (Standard 300) |
| `DEPLOYS_JOB_STATE` | wie jeder Job zuletzt lief (`rc`, `at`, Fehlschläge in Folge), als JSON; Standard: die Herzschlag-Datei plus `.jobs.json` |
| `DEPLOYS_JOB_MAX_FAILS` | ein Job, der so oft in Folge scheiterte, macht den Healthcheck „unhealthy“ (Standard 3) |
| `DEPLOYS_SCHEDULER_PARALLEL` | Wie viele Jobs gleichzeitig laufen dürfen (Standard 2), damit eine lange Prüfung der Statusseite die anderen nicht aufhält; `1`: einer nach dem anderen |
| `DEPLOYS_SCHEDULER_STAGGER` | Sekunden zwischen den ersten Läufen der `every`-Jobs nach einem Start, damit nicht alle zugleich GitHub fragen (Standard 60) |
| `DEPLOYS_PING_URL` | eine `https://`-Adresse, die nach jedem erfolgreichen Job aufgerufen wird (healthchecks.io, Uptime Kuma push): ein Totmannschalter. Nach einem fehlgeschlagenen Job wird `<url>/fail` aufgerufen (wie bei Healthchecks.io) |

Der Zeitplaner schreibt bei jedem Blick einen Herzschlag (`/tmp/scheduler.heartbeat`), und der Healthcheck sagt „unhealthy“,
wenn er älter als 5 Minuten ist. [`compose.example.yml`](compose.example.yml) führt ihn als Dienst mit schreibgeschütztem
Wurzel-Dateisystem aus, ohne Capabilities, mit Schlüsseln, die per Namen aus deiner Shell übergeben werden, und demselben
Healthcheck; sein Dienst `once` (`docker compose run --rm once`) führt jeden Job einmal aus, genauso abgesichert (beide nehmen den
Block `x-hardened`).

Hier ohne Docker getestet: Den Zeitplaner (Uhr, fällige Zeiten, abgelehnte Jobs), den Healthcheck und die Compose-Datei führt
`integrations/tests/ops.sh` gegen Stellvertreter aus. Hier nicht getestet: das Bauen der beiden Images (CI baut nur
`Dockerfile`; für `Dockerfile.cron` gibt es noch keinen Schritt) und ein Lauf gegen echte Konten.

Lokal getestet: Das Image baut, `doctor` läuft, und die Vercel-CLI liest `VERCEL_TOKEN`: Ein falsches Token bekommt von Vercel
ein 403 statt „not logged in“. Die Integrationstests bestehen auch im Image. Nicht getestet: ein Lauf gegen echte Konten.
