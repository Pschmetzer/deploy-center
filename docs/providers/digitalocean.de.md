# DigitalOcean App Platform

DigitalOcean App Platform ist standardmäßig aus. So schaltest du es ein:

```bash
deploys providers enable digitalocean
```

## Warum es sich lohnt

App Platform baut und deployt eine App bei jedem Push auf den Branch, den es beobachtet. Jeder Build
verbraucht Build-Minuten, und jedes Deploy startet die App neu. Schaltest du das für jede Komponente
ab und deployst, wann du willst, hast du einen Build je Release statt einen je Push.

## Wie es funktioniert

Jede Komponente einer App (Service, Static Site, Worker, Job, Function), die aus einem Repo gebaut
wird, hat ihren eigenen Schalter **Autodeploy**. In der
[App-Spec](https://docs.digitalocean.com/products/app-platform/reference/app-spec/) ist das
`deploy_on_push` an der Quelle `github`, `gitlab` oder `bitbucket` der Komponente. Für DOCR-Images ist
es `image.deploy_on_push.enabled`.

Die API kann keinen einzelnen Schalter ändern. `PUT /v2/apps/{id}` nimmt die ganze Spec. Deshalb
macht `autodeploy-off` Folgendes:

1. Es liest die App mit `GET /v2/apps/{id}`.
2. Es setzt `deploy_on_push` an jeder Komponente auf `false` und ändert sonst nichts an der Spec. Die
   Tests prüfen das. Image-Quellen werden nur angefasst, wo das Flag schon steht, weil es nur für
   DOCR-Images gültig ist.
3. Es speichert die Spec, wie sie war, in `~/.config/deploys/do-specs/<app-id>.json` (Modus 0600, weil
   die Spec Umgebungswerte im Klartext enthalten kann).
4. Es schickt die Spec mit `PUT /v2/apps/{id}` und `update_all_source_versions: false` zurück, damit
   das Update keinen neueren Commit holt.
5. Es prüft die Spec, die zurückkommt: Deployt eine Komponente noch bei Push, sagt es, welche.

Deployt keine Komponente bei Push, wird nichts gesendet, und die gespeicherte Spec bleibt, wie sie ist.

App Platform kann nach einer Änderung der Spec ein Deployment starten, mit dem Commit, den die App
schon fährt. So behandelt App Platform Spec-Updates; Deploy Center startet das nicht. Beim Schreiben
dieses Anbieters wurde das nicht an einem echten Konto bestätigt.

**Deployen** ist `POST /v2/apps/{id}/deployments` mit `force_build: false`. App Platform nimmt den
neuesten Commit des Branches jeder Komponente und verwendet einen gecachten Build, wo es geht.

## Einrichten

1. Leg unter cloud.digitalocean.com > API > Tokens ein Personal Access Token an. Gib ihm Lese- und
   Update-Rechte für Apps oder vollen Zugriff. Dann speicher es. Vor dem Speichern wird es mit
   `GET /v2/account` geprüft:

   ```bash
   pbpaste | deploys digitalocean set-key
   ```

   Für CI oder einen Server kannst du stattdessen `DIGITALOCEAN_TOKEN` in der Umgebung setzen. Die
   Umgebung gewinnt vor dem Schlüsselbund (Dienst `deploy-center-digitalocean`).
   `DIGITALOCEAN_ACCESS_TOKEN` von `doctl` wird nicht gelesen.

2. Schalte Auto-Deploy für eine App ab. Die App kannst du über ihren Namen, ihre ID oder ihre Domain
   nennen:

   ```bash
   deploys digitalocean autodeploy-off <app>
   ```

3. Deploye, wann du willst:

   ```bash
   deploys digitalocean deploy <app>
   ```

## Phasen

| App Platform | Deploy Center |
|---|---|
| `PENDING_BUILD`, `PENDING_DEPLOY`, `QUEUED`, `UNKNOWN` | queued |
| `BUILDING`, `DEPLOYING` | building |
| `ACTIVE` | ready |
| `ERROR` | failed |
| `CANCELED`, `SUPERSEDED` | canceled |

`QUEUED` steht nicht in der aktuellen API-Referenz, `UNKNOWN` schon: Das zeigt ein Deployment, bevor
App Platform ihm eine Phase gibt. Beide zählen als wartend.

Die Liste zeigt das neueste Deployment jeder App (`GET /v2/apps/{id}/deployments`). Ein
fehlgeschlagenes erscheint also auch, nicht nur das, das live ist. Commit und Nachricht ("commit
abc1234 pushed to …", "manual") kommen vom Deployment, das live ist.

## Was geht und was nicht

| | |
|---|---|
| Deployen | ja: der neueste Commit des Branches jeder Komponente |
| Einen bestimmten Commit deployen (`--sha`) | nein: die Deployments-API kann keinen Commit wählen |
| Vorschau-Deploys | nein: App Platform hat keine Vorschau-Deploys |
| Ein Deploy abbrechen | ja: `POST /v2/apps/{id}/deployments/{dep}/cancel` |
| Zurückrollen | ja, siehe unten |
| Build-Log | ja, siehe unten |

**Zurückrollen** geht auf das neueste Deployment, das vor dem aktuellen live war. Fehlgeschlagene und
abgebrochene werden übersprungen. Jeder Kandidat wird zuerst mit `POST /v2/apps/{id}/rollback/validate`
geprüft, und Warnungen wie "missing an image digest" werden angezeigt. Das Zurückrollen wird mit
`skip_pin: true` gesendet und damit sofort festgeschrieben. Ein angeheftetes Zurückrollen würde jedes
neue Deployment blockieren, auch das nächste aus Deploy Center, bis jemand es im Dashboard festschreibt
oder rückgängig macht. Du kannst ein Deployment nennen:
`deploys digitalocean rollback <app> <deployment-id>`.

Eine App, die noch an ein früheres Zurückrollen angeheftet ist, erscheint als pausiert. `deploy` lehnt
sie ab und verweist aufs Dashboard.

**Build-Logs**: Für jede Komponente liefert
`GET .../deployments/{dep}/components/{c}/logs?type=BUILD` `historic_urls`, und Deploy Center lädt sie
herunter. Das sind vorsignierte Links auf einem anderen Host; das Token wird also nie dorthin gesendet.
Ein Build, der noch läuft, hat noch kein Archiv: Deploy Center sagt das und verlinkt das Deployment im
Dashboard. Mit `--component <name>` nimmst du eine Komponente, mit `--id <deployment>` ein älteres
Deployment.

## Rückgängig machen

1. Schalte Auto-Deploy mit den Flags wieder ein, wie sie waren:

   ```bash
   deploys digitalocean autodeploy-on <app>
   ```

   Das liest die gespeicherte Spec und setzt nur die `deploy_on_push`-Flags zurück, je Komponente
   zugeordnet. Alles andere, was du seitdem geändert hast (Umgebung, Größen, Domains), bleibt, wie es
   jetzt ist. Ohne gespeicherte Spec schaltest du es je Komponente in den Settings der App im
   Dashboard ein.
2. Lösch bei Bedarf `~/.config/deploys/do-specs/<app-id>.json`.
3. Das Token entfernen: `security delete-generic-password -s deploy-center-digitalocean`.
4. `deploys providers disable digitalocean` blendet DigitalOcean wieder aus.

## Fehler

| HTTP | Was es heißt |
|---|---|
| 401 | Das Token ist falsch, abgelaufen oder widerrufen. Führ `set-key` noch einmal aus oder prüf `DIGITALOCEAN_TOKEN`. |
| 403 | Das Token funktioniert, darf das aber nicht: Es braucht Update-Rechte für Apps. |
| 404 | Die App oder das Deployment ist weg oder wurde umbenannt. |
| 429 | Ratenlimit. Wird nach kurzer Wartezeit zweimal wiederholt. Ein 429 heißt, dass nichts gestartet wurde; für ein Deploy ist das also auch sicher. |

Lesezugriffe, die in eine Zeitüberschreitung laufen oder einen 5xx bekommen, werden zweimal
wiederholt. Ein `POST` wird nie wiederholt, weil einer mit Zeitüberschreitung schon ein Deployment
gestartet haben kann.
